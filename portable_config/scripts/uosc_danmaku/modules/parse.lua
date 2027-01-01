local msg   = require 'mp.msg'
local utils = require 'mp.utils'
local s2t   = require("dicts/s2t_chars")
local t2s   = require("dicts/t2s_chars")
local string_byte = string.byte
local mp = require("mp")

-- Instrument only requests that can be part of danmaku matching/loading.
-- call_cmd_async is provided by the upstream utils module, loaded before parse.lua.
if type(call_cmd_async) == "function"
    and not rawget(_G, "__uosc_danmaku_request_timing_installed") then
    local original_call_cmd_async = call_cmd_async
    call_cmd_async = function(args, callback)
        local request_kind
        if type(args) == "table" then
            for _, arg in ipairs(args) do
                if type(arg) == "string" then
                    if arg:find("/api/v2/comment/", 1, true)
                        or arg:find("/api/v2/extcomment", 1, true)
                        or arg:find("?ac=dm&url=", 1, true) then
                        request_kind = "comment fetch"
                        break
                    elseif arg:find("/api/v2/match", 1, true) then
                        request_kind = "episode match"
                    elseif arg:find("/api/v2/bangumi/", 1, true) then
                        request_kind = "episode list"
                    end
                end
            end
        end

        if not request_kind then
            return original_call_cmd_async(args, callback)
        end

        local started_at = mp.get_time()
        msg.verbose("[danmaku request] start: " .. request_kind)
        return original_call_cmd_async(args, function(err, output)
            local elapsed = math.max(0, mp.get_time() - started_at)
            local output_bytes = type(output) == "string" and #output or 0
            msg.verbose(string.format(
                "[danmaku request] %s completed in %.3fs (%s, %d bytes)",
                request_kind, elapsed, err and "error" or "ok", output_bytes
            ))
            if callback then return callback(err, output) end
        end)
    end
    rawset(_G, "__uosc_danmaku_request_timing_installed", true)
end

-- Match the upstream get_str_width heuristic without its unused first byte-counting pass.
-- A bounded per-conversion cache below avoids remeasuring common repeated comments.
local function danmaku_text_width(text, font_size)
    local unicode_width = 0
    local i, text_length = 1, #text
    while i <= text_length do
        local b = string_byte(text, i)
        local char_len
        if b < 128 then
            char_len = 1
            unicode_width = unicode_width + 1
        elseif b >= 192 and b < 224 then
            char_len = 2
            unicode_width = unicode_width + 2
        elseif b >= 224 and b < 240 then
            char_len = 3
            unicode_width = unicode_width + 2
        elseif b >= 240 and b < 248 then
            char_len = 4
            unicode_width = unicode_width + 2
        else
            char_len = 1
            unicode_width = unicode_width + 1
        end
        i = i + char_len
    end
    return unicode_width * (font_size / 2)
end

local function make_danmaku_width_cache(max_entries)
    local by_size, keys = {}, {}
    local next_index = 1
    return function(text, font_size)
        local bucket = by_size[font_size]
        local cached = bucket and bucket[text]
        if cached ~= nil then return cached end

        local width = danmaku_text_width(text, font_size)
        local old = keys[next_index]
        if old then
            local old_bucket = by_size[old.font_size]
            if old_bucket then old_bucket[old.text] = nil end
        end

        if not bucket then
            bucket = {}
            by_size[font_size] = bucket
        end
        bucket[text] = width
        keys[next_index] = {font_size = font_size, text = text}
        next_index = (next_index % max_entries) + 1
        return width
    end
end

local function ass_escape(text)
    return text:gsub("\\", "\\\\")
               :gsub("{", "\\{")
               :gsub("}", "\\}")
               :gsub("\n", "\\N")
end

-- 构建 per-source 的延迟查询函数
local function make_delay_lookup(source)
    local segments = nil
    local prefix = nil
    if source and source.delay_segments and #source.delay_segments > 0 then
        segments = {}
        for i, v in ipairs(source.delay_segments) do segments[i] = v end
        table.sort(segments, function(a, b) return (a.start or 0) < (b.start or 0) end)
        prefix = {}
        local s = 0
        for i, v in ipairs(segments) do
            s = s + (v.delay or 0)
            prefix[i] = s
        end
    end

    return function(t)
        local segs = segments or {}
        local pre = prefix or {}
        if #segs == 0 then return 0 end
        local idx = binary_search(segs, t, function(s) return (s and s.start) or 0 end)
        local target = idx - 1
        if target < 1 then return 0 end
        return pre[target] or 0
    end
end

local function xml_unescape(str)
    return str:gsub("&quot;", "\"")
              :gsub("&apos;", "'")
              :gsub("&gt;", ">")
              :gsub("&lt;", "<")
              :gsub("&amp;", "&")
end

local function decode_html_entities(text)
    return text:gsub("&#x([%x]+);", function(hex)
        local codepoint = tonumber(hex, 16)
        return unicode_to_utf8(codepoint)
    end):gsub("&#(%d+);", function(dec)
        local codepoint = tonumber(dec, 10)
        return unicode_to_utf8(codepoint)
    end)
end

-- 加载黑名单模式
local function load_blacklist_patterns(filepath)
    local patterns = {}
    if not file_exists(filepath) then
        return patterns
    end
    local file = io.open(filepath, "r")
    if not file then
        msg.error("无法打开黑名单文件: " .. filepath)
        return patterns
    end

    if string.match(filepath, "%.xml$") then
        -- xml文件格式示例
        --<?xml version="1.0" encoding="utf-8"?>
        --<filters>
        --  <item enabled="true">t=卡在</item>
        --  <item enabled="true">t=进度条</item>
        --</filters>
        print("加载黑名单文件: " .. filepath)
        for line in file:lines() do
            local pattern = line:match('<item%s+enabled="true">t=(.-)</item>')
            if pattern then
                print("加载黑名单模式: " .. pattern)
                table.insert(patterns, pattern)
            end
        end
    end

    if string.match(filepath, "%.json$") then
        -- json文件格式示例
        -- [{"type":0,"filter":"开门","opened":true,"id":15628936}
        -- ,{"type":0,"filter":"tony","opened":true,"id":15628939}
        -- ,{"type":1,"filter":"0+.1","opened":true,"id":15628951}]
        local content = read_file(filepath)
        if content then
            local json = utils.parse_json(content)
            if json and type(json) == "table" then
                for _, entry in ipairs(json) do
                    if entry.opened and entry.filter and entry.type == 0 then
                        table.insert(patterns, entry.filter)
                    end
                end
            end
        end
    end

    if string.match(filepath, "%.txt$") then
        -- 文本文件格式示例
        -- 卡在
        -- 进度条
        for line in file:lines() do
            line = line:match("^%s*(.-)%s*$")
            if line ~= "" then
                table.insert(patterns, line)
            end
        end
    end

    file:close()
    return patterns
end

local black_patterns = {}
local black_pattern_entries = {}

local function is_plain_blacklist_pattern(pattern)
    for i = 1, #pattern do
        local c = pattern:sub(i, i)
        if c == "%" or c == "(" or c == ")" or c == "." or c == "[" or c == "]"
            or c == "*" or c == "+" or c == "-" or c == "?" or c == "^" or c == "$" then
            return false
        end
    end
    return true
end

-- Validate pattern rules once when the files are loaded. Most menu-added rules are
-- literal words, so they can use plain substring search in the per-comment hot path.
local function prepare_blacklist_entries(patterns)
    local entries = {}
    for _, pattern in ipairs(patterns) do
        local plain = is_plain_blacklist_pattern(pattern)
        if not plain then
            plain = not pcall(string.match, "", pattern)
        end
        entries[#entries + 1] = {pattern = pattern, plain = plain}
    end
    return entries
end

local function expand_configured_path(path)
    path = tostring(path or "")
    if path == "" then return nil end
    local ok, expanded = pcall(mp.command_native, { "expand-path", path })
    if ok and type(expanded) == "string" and expanded ~= "" then return expanded end
    return path
end

-- 支持运行中从菜单重新加载规则。既有外部文件与菜单维护的 TXT 文件会合并，
-- 不会覆盖用户已有的 blacklist_path 配置。
function reload_danmaku_blacklist()
    local combined, seen_paths = {}, {}
    local paths = {}
    local external_path = expand_configured_path(options.blacklist_path)
    if external_path then paths[#paths + 1] = external_path end
    local menu_path = expand_configured_path(options.blacklist_menu_path)
    if menu_path then paths[#paths + 1] = menu_path end
    for _, path in ipairs(paths) do
        if path and not seen_paths[path] then
            seen_paths[path] = true
            local loaded = load_blacklist_patterns(path)
            msg.verbose(string.format(
                "[danmaku blacklist] path=%s raw=%d", tostring(path), #loaded
            ))
            for _, pattern in ipairs(loaded) do
                combined[#combined + 1] = pattern
            end
        end
    end
    black_patterns = combined
    black_pattern_entries = prepare_blacklist_entries(black_patterns)
    msg.info("弹幕屏蔽规则已加载：" .. tostring(#black_patterns) .. " 条")
    msg.verbose(string.format(
        "[danmaku blacklist] menu_path=%s enabled=%s effective=%d",
        tostring(options.blacklist_menu_path), tostring(options.blacklist_enabled ~= false),
        #black_pattern_entries
    ))
    return #black_patterns
end

function get_danmaku_blacklist_patterns()
    local result = {}
    for i, pattern in ipairs(black_patterns) do result[i] = pattern end
    return result
end

reload_danmaku_blacklist()

-- 检查字符串是否在黑名单中
function is_blacklisted(str, patterns)
    if options.blacklist_enabled == false then return false end
    local active_patterns = patterns or black_patterns
    if #active_patterns == 0 then return false end

    if active_patterns == black_patterns then
        for _, entry in ipairs(black_pattern_entries) do
            if entry.plain then
                if str:find(entry.pattern, 1, true) then
                    return true, entry.pattern
                end
            else
                -- Keep protection for runtime-dependent pattern complexity errors.
                local ok, result = pcall(string.match, str, entry.pattern)
                if ok and result then
                    return true, entry.pattern
                end
            end
        end
        return false
    end

    -- Preserve compatibility for callers that pass a custom pattern list.
    for _, pattern in ipairs(active_patterns) do
        local ok, result = pcall(string.match, str, pattern)
        if ok and result then return true, pattern end
    end
    return false
end

-- 简繁转换
local function convert(text, dict)
    return text:gsub("[%z\1-\127\194-\244][\128-\191]*", function(c)
        return dict[c] or c
    end)
end

local function ch_convert_mode()
    local mode = tonumber(options.chConvert)
    if mode == 1 or mode == 2 then return mode end
    return 0
end

local function ch_convert(str, mode)
    mode = mode or ch_convert_mode()
    if mode == 1 then
        return convert(str, t2s)
    elseif mode == 2 then
        return convert(str, s2t)
    end
    return str
end

-- 固定的环形 FIFO 按转换模式分开，避免运行时切换后命中旧模式结果。
local ch_cache_max = 5000
local ch_convert_caches, ch_cache_keys, ch_cache_next = {}, {}, {}
for mode = 0, 2 do
    ch_convert_caches[mode] = {}
    ch_cache_keys[mode] = {}
    ch_cache_next[mode] = 1
end

local function ch_convert_cached(text)
    if type(text) ~= "string" or text == "" then return text end
    local mode = ch_convert_mode()
    if mode == 0 then return text end

    local cache = ch_convert_caches[mode]
    local cached = cache[text]
    if cached ~= nil then return cached end

    local converted = ch_convert(text, mode)
    local keys = ch_cache_keys[mode]
    local next_index = ch_cache_next[mode]
    local old_key = keys[next_index]
    if old_key ~= nil then
        cache[old_key] = nil
    end
    keys[next_index] = text
    ch_cache_next[mode] = (next_index % ch_cache_max) + 1
    cache[text] = converted

    return converted
end

local function check_danmaku_blacklist(raw_text)
    if options.blacklist_enabled == false then return false end
    raw_text = tostring(raw_text or "")
    local decoded_text = decode_html_entities(raw_text)
    local visible_text = ch_convert_cached(decoded_text)
    if is_blacklisted(visible_text, black_patterns) then return true, visible_text end
    if decoded_text ~= visible_text and is_blacklisted(decoded_text, black_patterns) then
        return true, visible_text
    end
    if raw_text ~= decoded_text and raw_text ~= visible_text
        and is_blacklisted(raw_text, black_patterns) then
        return true, visible_text
    end
    return false, visible_text
end

-- 限制每屏弹幕条数
local function limit_danmaku(danmakus, limit)
    if not limit or limit <= 0 then
        return danmakus
    end

    local window = {}
    for _, d in ipairs(danmakus) do
        for i = #window, 1, -1 do
            if window[i].end_time <= d.start_time then
                table.remove(window, i)
            end
        end

        if #window < limit then
            table.insert(window, d)
        else
            local max_idx = 1
            for i = 2, #window do
                if window[i].end_time > window[max_idx].end_time then
                    max_idx = i
                end
            end
            if window[max_idx].end_time > d.end_time then
                window[max_idx].drop = true
                window[max_idx] = d
            else
                d.drop = true
            end
        end
    end

    local result = {}
    for _, d in ipairs(danmakus) do
        if not d.drop then
            table.insert(result, d)
        end
    end
    return result
end

-- 智能密度过滤：按实际显示时长和预计文字宽度做顺序准入。
-- 密度 100 完全跳过；其余值把可用区域折算成同时显示的宽度容量。
local function density_clamp(value, lower, upper)
    return math.max(lower, math.min(upper, value))
end

local function danmaku_row_height(font_size, row_spacing)
    local safe_font_size = math.max(1, tonumber(font_size) or 1)
    local spacing = tonumber(row_spacing) or tonumber(options.row_spacing) or 1.2
    spacing = math.max(1.0, math.min(2.0, spacing))
    return math.max(1, math.floor(safe_font_size * spacing + 0.5))
end

local function danmaku_row_count(res_y, font_size, row_spacing)
    local row_height = danmaku_row_height(font_size, row_spacing)
    return math.max(1, math.floor((tonumber(res_y) or row_height) / row_height))
end

-- 与 DanmakuArray 使用相同的轨道计算，使密度容量以显示区域实际可容纳的轨道数为准。
local function danmaku_visible_row_count(res_y, font_size, row_spacing, displayarea)
    local resolution_y = tonumber(res_y) or 1080
    local layout_res_y = math.floor(resolution_y * (tonumber(displayarea) or 1.0))
    layout_res_y = math.max(tonumber(font_size) or 1, math.min(resolution_y, layout_res_y))
    return danmaku_row_count(layout_res_y, font_size, row_spacing)
end

local function apply_smart_density(
    items, font_size, displayarea, row_spacing, resolution_x, resolution_y, get_cached_width
)
    local density = density_clamp(tonumber(options.density) or 100, 0, 100)
    if density >= 100 or #items < 2 then return items end

    local started_at = os.clock()
    local candidates = {}
    local invalid_count = 0
    local width_basis = math.max(1, tonumber(resolution_x) or 1920)
    for index, item in ipairs(items) do
        local danmaku = item.danmaku or item
        local time = tonumber(item.start_time) or tonumber(danmaku.time)
        local end_time = tonumber(item.end_time)
        if time and end_time and end_time > time then
            local clean_text = item.clean_text
            if clean_text == nil then
                clean_text = ch_convert_cached(decode_html_entities(tostring(danmaku.text or "")))
                item.clean_text = clean_text
            end
            local render_text = item.render_text
            if render_text == nil then
                render_text = ass_escape(clean_text)
                item.render_text = render_text
            end
            local width = (get_cached_width or danmaku_text_width)(render_text, font_size)
            candidates[#candidates + 1] = {
                index = index,
                time = time,
                end_time = end_time,
                kind = tonumber(danmaku.type) or 1,
                protected = item.protected == true or danmaku.protected == true,
                cost = math.min(1, math.max(0, width / width_basis)),
            }
        else
            invalid_count = invalid_count + 1
        end
    end
    if #candidates < 2 then return items end

    -- 输入通常已经按时间排序；仅在实际发现逆序时才重新排序。
    local candidates_sorted = true
    for i = 2, #candidates do
        local previous, current = candidates[i - 1], candidates[i]
        if current.time < previous.time
            or (current.time == previous.time and current.index < previous.index) then
            candidates_sorted = false
            break
        end
    end
    if not candidates_sorted then
        table.sort(candidates, function(a, b)
            if a.time == b.time then return a.index < b.index end
            return a.time < b.time
        end)
    end

    local visible_rows = danmaku_visible_row_count(resolution_y, font_size, row_spacing, displayarea)
    local budget = visible_rows * density / 100
    local active_load = 0
    local peak_load = 0
    local dropped = {}
    local rolling_end, rolling_cost, rolling_head, rolling_tail = {}, {}, 1, 0
    local fixed_end, fixed_cost, fixed_head, fixed_tail = {}, {}, 1, 0
    local dropped_count = 0

    for _, candidate in ipairs(candidates) do
        while rolling_head <= rolling_tail and rolling_end[rolling_head] <= candidate.time do
            active_load = active_load - rolling_cost[rolling_head]
            rolling_head = rolling_head + 1
        end
        while fixed_head <= fixed_tail and fixed_end[fixed_head] <= candidate.time do
            active_load = active_load - fixed_cost[fixed_head]
            fixed_head = fixed_head + 1
        end

        local accepted_load = active_load + candidate.cost
        if not candidate.protected and accepted_load > budget then
            dropped[candidate.index] = true
            dropped_count = dropped_count + 1
        else
            active_load = accepted_load
            if active_load > peak_load then peak_load = active_load end
            if candidate.cost > 0 then
                if candidate.kind >= 1 and candidate.kind <= 3 then
                    rolling_tail = rolling_tail + 1
                    rolling_end[rolling_tail] = candidate.end_time
                    rolling_cost[rolling_tail] = candidate.cost
                else
                    fixed_tail = fixed_tail + 1
                    fixed_end[fixed_tail] = candidate.end_time
                    fixed_cost[fixed_tail] = candidate.cost
                end
            end
        end
    end

    msg.verbose(string.format(
        "[danmaku density] input=%d kept=%d dropped=%d skipped=%d rows=%d density=%d budget=%.3f peak=%.3f (%.1f%%) time=%.4fs",
        #items, #candidates - dropped_count, dropped_count, invalid_count, visible_rows, density,
        budget, peak_load, budget > 0 and peak_load / budget * 100 or 0, os.clock() - started_at
    ))

    if next(dropped) == nil then return items end
    local filtered = {}
    for index, item in ipairs(items) do
        if not dropped[index] then filtered[#filtered + 1] = item end
    end
    return filtered
end

-- Inputs from common danmaku providers are usually ordered already.
-- Keep the defensive sort for genuinely out-of-order XML/JSON input.
local function sort_danmakus_if_needed(danmakus)
    for i = 2, #danmakus do
        if danmakus[i].time < danmakus[i - 1].time then
            table.sort(danmakus, function(a, b) return a.time < b.time end)
            return
        end
    end
end

-- 解析 XML 弹幕
function parse_xml_danmaku(xml_string)
    local parse_start = os.clock()
    local danmakus = {}
    if not xml_string then
        msg.verbose(string.format("[danmaku load] XML parse: %.3fs (0 comments)", os.clock() - parse_start))
        return danmakus
    end
    -- [^>]* 匹配其他 attributes
    -- %f[^%s] 确保 p= 前面是空白字符
    for p_attr, text in xml_string:gmatch('<d%s+[^>]*%f[^%s]p="([^"]+)"[^>]*>([^<]+)</d>') do
        local params = {}
        local i = 1
        for val in p_attr:gmatch("([^,]+)") do
            params[i] = tonumber(val)
            i = i + 1
        end

        if params[1] and params[2]  and params[3] and params[4] then
            table.insert(danmakus, {
                time = params[1],
                type = params[2] or 1,
                size = params[3] or 25,
                color = params[4] or 0xFFFFFF,
                text = xml_unescape(text)
            })
        end
    end

    sort_danmakus_if_needed(danmakus)
    msg.verbose(string.format("[danmaku load] XML parse: %.3fs (%d comments)", os.clock() - parse_start, #danmakus))
    return danmakus
end

-- 解析 JSON 弹幕
function parse_json_danmaku(json_string)
    local parse_start = os.clock()
    local danmakus = {}
    if json_string:sub(1, 3) == "\239\187\191" then
        json_string = json_string:sub(4)
    end

    local json = utils.parse_json(json_string)
    if not json or type(json) ~= "table" then
        msg.info("JSON 解析失败")
        msg.verbose(string.format("[danmaku load] JSON parse: %.3fs (0 comments)", os.clock() - parse_start))
        return danmakus
    end

    for _, entry in ipairs(json) do
        local c = entry.c
        local text = entry.m or ""
        if type(c) == "string" then
            local params = {}
            local i = 1
            for val in c:gmatch("([^,]+)") do
                params[i] = tonumber(val)
                i = i + 1
            end

            if params[1] and params[2] and params[3] and params[4] then
                table.insert(danmakus, {
                    time = params[1],
                    color = params[2] or 0xFFFFFF,
                    type = params[3] or 1,
                    size = params[4] or 25,
                    text = text
                })
            end
        end
    end

    sort_danmakus_if_needed(danmakus)
    msg.verbose(string.format("[danmaku load] JSON parse: %.3fs (%d comments)", os.clock() - parse_start, #danmakus))
    return danmakus
end

-- 解析弹幕文件
function parse_danmaku_file(danmaku_input)
    local danmakus = {}

    if file_exists(danmaku_input) then
        local content = read_file(danmaku_input)
        if content then
            if danmaku_input:match("%.xml$") then
                danmakus = parse_xml_danmaku(content)
            elseif danmaku_input:match("%.json$") then
                danmakus = parse_json_danmaku(content)
            end
        else
            msg.info("无法读取文件内容: " .. danmaku_input)
        end
    else
        msg.info("文件不存在: " .. danmaku_input)
    end

    for _, d in ipairs(danmakus) do
        if d.orig_time == nil then d.orig_time = d.time end
    end

    if #danmakus == 0 then
        msg.info("未能解析任何弹幕")
        return nil
    end

    return danmakus
end

--# 弹幕数组与布局算法 (Danmaku Array & Layout Algorithms)
local DanmakuArray = {}
DanmakuArray.__index = DanmakuArray

function DanmakuArray:new(res_x, res_y, font_size, row_spacing)
    local safe_font_size = math.max(1, tonumber(font_size) or 1)
    local row_height = danmaku_row_height(safe_font_size, row_spacing)
    local obj = {
        solution_y = res_y,
        font_size = safe_font_size,
        row_height = row_height,
        rows = danmaku_row_count(res_y, safe_font_size, row_spacing),
        time_length_array = {},
        -- 平衡分配时用于打破对称轨道的平局，避免持续偏向上侧。
        next_side = -1,
    }
    for i = 1, obj.rows do
        obj.time_length_array[i] = { time = 0, length = 0, empty = true }
    end
    setmetatable(obj, self)
    return obj
end

function DanmakuArray:set_time_length(row, time, length)
    if row > 0 and row <= self.rows then
        self.time_length_array[row] = { time = time, length = length, empty = false }
    end
end

function DanmakuArray:get_time(row)
    if row > 0 and row <= self.rows then
        return self.time_length_array[row].time
    end
    return -1
end

function DanmakuArray:get_length(row)
    if row > 0 and row <= self.rows then
        return self.time_length_array[row].length
    end
    return 0
end

function DanmakuArray:is_empty(row)
    if row > 0 and row <= self.rows then
        return self.time_length_array[row].empty
    end
    return false
end

local function can_use_scrolling_row(row, appear_time, text_length, resolution_x, roll_time, array)
    if array:is_empty(row) then return true end

    local previous_appear_time = array:get_time(row)
    local previous_length = array:get_length(row)
    local velocity = (text_length + resolution_x) / roll_time
    local previous_velocity = (previous_length + resolution_x) / roll_time
    local delta_velocity = velocity - previous_velocity
    local delta_x = (appear_time - previous_appear_time) * previous_velocity - previous_length

    if delta_x >= 0 then
        if delta_velocity <= 0 then return true end
        local delta_time = delta_x / delta_velocity
        if delta_time >= roll_time then return true end
    end
    return false
end

-- 滚动弹幕 Y 坐标算法。
-- 均匀分布模式优先填充靠近布局中心的安全空轨道，空轨道用完后再复用较早使用的安全轨道。
-- 不使用固定区域权重；碰撞判断只检查每条轨道上一条弹幕，保持轻量。
function get_position_y(font_size, appear_time, text_length, resolution_x, roll_time, array)
    if not options.balanced_lanes then
        for i = 1, array.rows do
            if can_use_scrolling_row(i, appear_time, text_length, resolution_x, roll_time, array) then
                array:set_time_length(i, appear_time, text_length)
                return 1 + (i - 1) * array.row_height
            end
        end
        return nil
    end

    local best_row, best_empty, best_time, best_distance = nil, false, math.huge, math.huge
    local center = (array.rows + 1) / 2
    local preferred_side = array.next_side or -1
    for i = 1, array.rows do
        if can_use_scrolling_row(i, appear_time, text_length, resolution_x, roll_time, array) then
            local empty = array:is_empty(i)
            local previous_time = array:get_time(i)
            local distance = math.abs(i - center)
            local choose = false
            if best_row == nil then
                choose = true
            elseif empty and not best_empty then
                choose = true
            elseif not empty and best_empty then
                choose = false
            elseif empty and best_empty then
                if distance < best_distance then
                    choose = true
                elseif distance == best_distance then
                    local side = i - center
                    local best_side = best_row - center
                    if side ~= 0 and ((side > 0 and preferred_side > 0) or (side < 0 and preferred_side < 0)) and
                       not ((best_side > 0 and preferred_side > 0) or (best_side < 0 and preferred_side < 0)) then
                        choose = true
                    end
                end
            else
                if previous_time < best_time then
                    choose = true
                elseif previous_time == best_time and distance < best_distance then
                    choose = true
                elseif previous_time == best_time and distance == best_distance then
                    local side = i - center
                    local best_side = best_row - center
                    if side ~= 0 and ((side > 0 and preferred_side > 0) or (side < 0 and preferred_side < 0)) and
                       not ((best_side > 0 and preferred_side > 0) or (best_side < 0 and preferred_side < 0)) then
                        choose = true
                    end
                end
            end
            if choose then
                best_row, best_empty, best_time, best_distance = i, empty, previous_time, distance
            end
        end
    end

    if best_row then
        array:set_time_length(best_row, appear_time, text_length)
        array.next_side = -preferred_side
        return 1 + (best_row - 1) * array.row_height
    end
    return nil
end

-- 固定弹幕 Y 坐标算法
function get_fixed_y(font_size, appear_time, fixtime, array, from_top)
    local row_start, row_end, row_step
    if from_top then
        row_start, row_end, row_step = 1, array.rows, 1
    else
        row_start, row_end, row_step = array.rows, 1, -1
    end

    for i = row_start, row_end, row_step do
        local previous_appear_time = array:get_time(i)
        if array:is_empty(i) then
            array:set_time_length(i, appear_time, 0)
            return (i - 1) * array.row_height + 1
        else
            local delta_time = appear_time - previous_appear_time
            if delta_time > fixtime then
                array:set_time_length(i, appear_time, 0)
                return (i - 1) * array.row_height + 1
            end
        end
    end
    -- 所有行都被占用，放弃渲染
    return nil
end

-- 将弹幕转换为 XML 格式
function convert_danmaku_to_xml(danmaku_out)
    local danmakus = {}
    for url, source in pairs(DANMAKU.sources) do
        if not source.blocked and source.data then
            local get_cached_delay = make_delay_lookup(source)

            for _, d in ipairs(source.data) do
                local base_time = d.orig_time or d.time
                local adjusted_time = base_time + get_cached_delay(base_time)
                table.insert(danmakus, {
                    orig_time = d.orig_time,
                    time = adjusted_time,
                    type = d.type,
                    size = d.size,
                    color = d.color,
                    text = d.text,
                    source = url,
                })
            end
        end
    end

    if #danmakus == 0 then
        show_message("弹幕内容为空，无法保存", 3)
        msg.verbose("弹幕内容为空，无法保存")
        COMMENTS = {}
        return false
    end

    -- 拼接为 XML 内容
    local xml = { '<?xml version="1.0" encoding="UTF-8"?><i>\n' }
    for _, d in ipairs(danmakus) do
       local time = d.time
       local type = d.type or 1
       local size = d.size or 25
       local color = d.color or 0xFFFFFF
       local text = d.text or ""

       text = text:gsub("&", "&amp;")
                  :gsub("<", "&lt;")
                  :gsub(">", "&gt;")
                  :gsub("\"", "&quot;")
                  :gsub("'", "&apos;")

       table.insert(xml, string.format('<d p="%s,%s,%s,%s">%s</d>\n', time, type, size, color, text))
    end
    table.insert(xml, '</i>')

    -- 写入 XML 文件
    local file = io.open(danmaku_out, "w")
    if not file then
       show_message("无法写入目标 XML 文件", 3)
       msg.info("无法写入目标 XML 文件: " .. danmaku_out)
       return false
    end
    file:write(table.concat(xml))
    file:close()
    show_message("转换 XML 弹幕成功： " .. danmaku_out, 3)
    msg.info("转换 XML 弹幕成功： " .. danmaku_out)
    return true
end

function convert_danmaku_to_ass_events(force)
    -- Verbose-only timings isolate conversion/layout cost from work outside this function.
    local profile_start = os.clock()
    local profile_last = profile_start
    local function profile_stage(name)
        local now = os.clock()
        msg.verbose(string.format("[danmaku load] %s: %.3fs", name, now - profile_last))
        profile_last = now
    end

    local per_source_lists = {}
    for url, source in pairs(DANMAKU.sources) do
        if not source.blocked and source.data then
            local get_cached_delay = make_delay_lookup(source)

            local list = {}
            for _, d in ipairs(source.data) do
                local base_time = d.orig_time or d.time
                if d.orig_time == nil then d.orig_time = base_time end
                local adjusted_time = base_time + get_cached_delay(base_time)
                local entry = {
                    orig_time = d.orig_time,
                    time = adjusted_time,
                    type = d.type,
                    size = d.size,
                    color = d.color,
                    text = d.text,
                    source = url,
                }
                local blocked, clean_text = check_danmaku_blacklist(d.text)
                if not blocked then
                    entry.clean_text = clean_text
                    table.insert(list, entry)
                end
            end

            if #list > 0 then
                -- Sources parsed from XML/JSON are already ordered. Delay segments can
                -- make a list unsorted, so only sort when the adjusted timestamps require it.
                local sorted = true
                for i = 2, #list do
                    if list[i].time < list[i - 1].time then
                        sorted = false
                        break
                    end
                end
                if not sorted then
                    table.sort(list, function(a, b) return a.time < b.time end)
                end
                per_source_lists[#per_source_lists + 1] = list
            end
        end
    end
    profile_stage("source filtering and ordering")

    local danmakus = {}

    local heap = new_min_heap()
    for li = 1, #per_source_lists do
        local lst = per_source_lists[li]
        if lst and #lst > 0 then
            heap.push({ time = lst[1].time, list_idx = li, pos = 1, entry = lst[1] })
        end
    end

    while true do
        local node = heap.pop()
        if not node then break end
        table.insert(danmakus, node.entry)
        local li = node.list_idx
        local next_pos = node.pos + 1
        local lst = per_source_lists[li]
        if lst and lst[next_pos] then
            heap.push({ time = lst[next_pos].time, list_idx = li, pos = next_pos, entry = lst[next_pos] })
        end
    end
    profile_stage("merge source timelines")

    if #danmakus == 0 then
        msg.verbose(string.format("[danmaku load] total before empty return: %.3fs", os.clock() - profile_start))
        if not force then
            show_message("该集弹幕内容为空，结束加载", 3)
            msg.verbose("该集弹幕内容为空，结束加载")
        end
        COMMENTS = {}
        return
    end

    if not force then
        msg.info("已解析 " .. #danmakus .. " 条弹幕")
    end

    local fontsize = tonumber(options.fontsize) or 55
    local scrolltime = tonumber(options.scrolltime) or 15
    local fixtime = tonumber(options.fixtime) or 5

    local res_x = 1920
    local res_y = 1080
    local layout_res_y = math.floor(res_y * (tonumber(options.displayarea) or 1.0))
    layout_res_y = math.max(fontsize, math.min(res_y, layout_res_y))

    local row_spacing = tonumber(options.row_spacing) or 1.2
    local roll_array = DanmakuArray:new(res_x, layout_res_y, fontsize, row_spacing)
    local top_array = DanmakuArray:new(res_x, layout_res_y, fontsize, row_spacing)
    local get_cached_danmaku_width = make_danmaku_width_cache(8192)

    -- 预处理弹幕，先计算时间段以便进行数量限制
    local pre_events = {}
    for _, d in ipairs(danmakus) do
        local time = d.type == 1 and math.floor(d.time + 0.5) or d.time
        local orig_time = d.type == 1 and math.floor(d.orig_time + 0.5) or d.orig_time
        local appear_time = time
        local danmaku_type = d.type

        local end_time = nil
        if danmaku_type >= 1 and danmaku_type <= 3 then
            end_time = appear_time + scrolltime
        elseif danmaku_type == 5 or danmaku_type == 4 then
            end_time = appear_time + fixtime
        end

        if end_time then
            table.insert(pre_events, {orig_time = orig_time, start_time = appear_time, end_time = end_time, danmaku = d})
        end
    end

    pre_events = apply_smart_density(
        pre_events, fontsize, tonumber(options.displayarea) or 1.0, row_spacing,
        res_x, res_y, get_cached_danmaku_width
    )

    if options.max_screen_danmaku > 0 then
        pre_events = limit_danmaku(pre_events, options.max_screen_danmaku)
    end
    profile_stage("density filtering and screen cap")

    local ass_events = {}
    for _, ev in ipairs(pre_events) do
        local d = ev.danmaku
        local appear_time = ev.start_time
        local danmaku_type = d.type
        local clean_text = ev.clean_text or ch_convert_cached(decode_html_entities(d.text))
        local text = ev.render_text or ass_escape(clean_text)

        -- 颜色从十进制转为 BGR Hex
        local color = math.max(0, math.min(d.color or 0xFFFFFF, 0xFFFFFF))
        local color_hex = string.format("%06X", color)
        local r = string.sub(color_hex, 1, 2)
        local g = string.sub(color_hex, 3, 4)
        local b = string.sub(color_hex, 5, 6)
        local color_text = string.format("{\\c&H%s%s%s&}", b, g, r)

        local style, effect
        local pos, move = nil, nil

        -- 滚动弹幕 (类型 1, 2, 3)
        if danmaku_type >= 1 and danmaku_type <= 3 then
            style = "R2L"
            local text_length = get_cached_danmaku_width(text, fontsize)
            local x1 = res_x + text_length / 2
            local x2 = -text_length / 2
            local y = get_position_y(fontsize, appear_time, text_length, res_x, scrolltime, roll_array)
            if y then
                effect = string.format("{\\move(%d, %d, %d, %d)}", x1, y, x2, y)
                move = {x1, y, x2, y}
            end

        -- 顶部弹幕 (类型 5)
        elseif danmaku_type == 5 then
            style = "TOP"
            local x = res_x / 2
            local y = get_fixed_y(fontsize, appear_time, fixtime, top_array, true)
            if y then
                effect = string.format("{\\pos(%d, %d)}", x, y)
                pos = {x, y}
            end

        -- 底部弹幕 (类型 4)
        elseif danmaku_type == 4 then
            style = "BTM"
            local x = res_x / 2
            local y = get_fixed_y(fontsize, appear_time, fixtime, top_array, false)
            if y then
                effect = string.format("{\\pos(%d, %d)}", x, y)
                pos = {x, y}
            end
        end

        if style and effect then
            text = effect .. color_text .. text
            local event = {
                orig_time = ev.orig_time,
                start_time = ev.start_time,
                end_time = ev.end_time,
                delay = ev.start_time - (ev.orig_time or ev.start_time),
                style = style,
                text = text,
                clean_text = clean_text,
                pos = pos,
                move = move,
                layer = (style == "R2L") and 0 or 1,
                source = d.source,
            }
            table.insert(ass_events, event)
        end
    end
    COMMENTS = ass_events
    profile_stage("layout and event generation")
    msg.verbose(string.format("[danmaku load] total: %.3fs (%d rendered events)", os.clock() - profile_start, #ass_events))
end

-- Build a transient live stream from already validated input.  It deliberately
-- shares the static parser's conversion, blacklist, font measurement and lane
-- selection code, but never touches COMMENTS or DANMAKU.sources.
function build_live_ass_events(danmakus)
    local fontsize = tonumber(options.fontsize) or 55
    local scrolltime = tonumber(options.scrolltime) or 15
    local res_x, res_y = 1920, 1080
    local layout_res_y = math.floor(res_y * (tonumber(options.displayarea) or 1.0))
    layout_res_y = math.max(fontsize, math.min(res_y, layout_res_y))
    local row_spacing = tonumber(options.row_spacing) or 1.2
    local roll_array = DanmakuArray:new(res_x, layout_res_y, fontsize, row_spacing)
    local events = {}
    local get_cached_danmaku_width = make_danmaku_width_cache(2048)
    local density_input = {}
    for _, d in ipairs(danmakus or {}) do
        if type(d.time) == "number" and type(d.text) == "string" then
            local blocked, clean_text = check_danmaku_blacklist(d.text)
            if not blocked then
                density_input[#density_input + 1] = {
                    orig_time = d.orig_time or d.time,
                    start_time = d.time,
                    end_time = d.time + scrolltime,
                    danmaku = d,
                    clean_text = clean_text,
                }
            end
        end
    end
    density_input = apply_smart_density(
        density_input, fontsize, tonumber(options.displayarea) or 1.0, row_spacing,
        res_x, res_y, get_cached_danmaku_width
    )

    for _, density_event in ipairs(density_input) do
        local d = density_event.danmaku
        if type(d.time) == "number" and type(d.text) == "string" then
            local clean_text = density_event.clean_text or ch_convert_cached(decode_html_entities(d.text))
            local text = density_event.render_text or ass_escape(clean_text)
            local color = math.max(0, math.min(d.color or 0xFFFFFF, 0xFFFFFF))
            local color_hex = string.format("%06X", color)
            local color_text = string.format("{\\c&H%s%s%s&}", color_hex:sub(5, 6), color_hex:sub(3, 4), color_hex:sub(1, 2))
            local text_length = get_cached_danmaku_width(text, fontsize)
            local x1, x2 = res_x + text_length / 2, -text_length / 2
            local y = get_position_y(fontsize, density_event.start_time, text_length, res_x, scrolltime, roll_array)
            if y then
                local event = {
                    orig_time = density_event.orig_time,
                    start_time = density_event.start_time,
                    end_time = density_event.end_time,
                    delay = 0,
                    style = "R2L",
                    text = string.format("{\\move(%d,%d,%d,%d)}%s%s", x1, y, x2, y, color_text, text),
                    clean_text = clean_text,
                    move = {x1, y, x2, y},
                    layer = 0,
                    source = "live",
                }
                events[#events + 1] = event
            end
        end
    end
    return events
end
