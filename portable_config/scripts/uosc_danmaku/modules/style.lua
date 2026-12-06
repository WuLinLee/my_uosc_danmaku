local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")

local STYLE_PATH_PROPERTY = "user-data/uosc_danmaku/style-defaults-path"
local STYLE_STATUS_PROPERTY = "user-data/uosc_danmaku/style-defaults-status"
local LIVE_FPS_MODE_PROPERTY = "user-data/uosc_danmaku/live-fps-mode"

-- The canonical table in options.lua defines both the defaults and persisted style schema.
-- main.lua loads options.lua before style.lua; fail early if that contract ever changes.
local STYLE_DEFAULTS = DANMAKU_STYLE_DEFAULTS
if type(STYLE_DEFAULTS) ~= "table" then
    error("DANMAKU_STYLE_DEFAULTS must be initialized before modules/style.lua")
end

local STYLE_KEYS = {}
for key in pairs(STYLE_DEFAULTS) do
    STYLE_KEYS[#STYLE_KEYS + 1] = key
end
table.sort(STYLE_KEYS)

-- Capture values after mp.options has read .conf/command-line overrides, but before JSON.
-- Clearing JSON restores this base in the current process as well.
local STYLE_BASE_DEFAULTS = {}
for _, key in ipairs(STYLE_KEYS) do
    STYLE_BASE_DEFAULTS[key] = options[key]
end

local LIVE_FPS_MODES = {
    auto = true,
    ["60"] = true,
    ["80"] = true,
    ["120"] = true,
    display = true,
}

local function style_path()
    local configured = tostring(options.style_path or "")
    local path = configured ~= "" and configured or "~~/script-opts/uosc_danmaku_style.json"
    return mp.command_native({ "expand-path", path })
end

local function publish_style_state(status)
    mp.set_property_native(STYLE_PATH_PROPERTY, style_path())
    mp.set_property_native(STYLE_STATUS_PROPERTY, status)
    mp.set_property_native(LIVE_FPS_MODE_PROPERTY, options.live_fps_mode)
end

local function is_finite_number(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function is_valid_fontname(value)
    if type(value) ~= "string" then return false end
    local trimmed = value:match("^%s*(.-)%s*$")
    if not trimmed or trimmed == "" or #trimmed > 128 then return false end
    if value:find(",", 1, true) or value:find("{", 1, true)
        or value:find("}", 1, true) or value:find("\\", 1, true) then
        return false
    end
    for i = 1, #value do
        local byte = value:byte(i)
        if byte == 0 or byte < 32 or byte == 127 then return false end
    end
    return true
end

local function valid_style_value(key, value)
    if key == "bold" or key == "merge_without_style" or key == "blacklist_enabled" or key == "balanced_lanes" then
        return type(value) == "boolean"
    end
    if key == "fontname" then
        return is_valid_fontname(value)
    end
    if key == "live_fps_mode" then
        return type(value) == "string" and LIVE_FPS_MODES[value] == true
    end
    if not is_finite_number(value) then
        return false
    end
    local ranges = {
        fontsize = { 1, 500 },
        outline = { 0, 20 },
        shadow = { 0, 20 },
        scrolltime = { 1, 120 },
        opacity = { 0, 1 },
        displayarea = { 0, 1 },
        density = { 0, 100 },
        row_spacing = { 1, 2 },
        merge_tolerance = { -1, 30 },
        max_screen_danmaku = { 0, 500 },
    }
    local range = ranges[key]
    if not range or value < range[1] or value > range[2] then
        return false
    end
    if (key == "density" or key == "max_screen_danmaku") and value ~= math.floor(value) then
        return false
    end
    return true
end

local function normalized_style_value(key, value)
    if key == "bold" then return value == true end
    if key == "fontname" then return value:match("^%s*(.-)%s*$") end
    if key == "live_fps_mode"
        or key == "merge_without_style" or key == "blacklist_enabled" or key == "balanced_lanes" then
        return value
    end
    return tonumber(value)
end

local function ensure_base_fontname()
    local base_fontname = STYLE_BASE_DEFAULTS.fontname
    if not is_valid_fontname(base_fontname) then
        base_fontname = STYLE_DEFAULTS.fontname
    end
    if not is_valid_fontname(base_fontname) then
        base_fontname = "Microsoft YaHei"
    end
    STYLE_BASE_DEFAULTS.fontname = base_fontname
    if not is_valid_fontname(options.fontname) then
        options.fontname = base_fontname
    end
end

local function log_style_source(source)
    msg.info(string.format(
        "[uosc_danmaku style] %s; fontname=%s; render_mode=%s",
        tostring(source), tostring(options.fontname), tostring(options.render_mode or "overlay")
    ))
end

function load_danmaku_style_defaults()
    ensure_base_fontname()
    local path = style_path()
    local file = io.open(path, "r")
    if not file then
        publish_style_state("missing")
        log_style_source("样式 JSON 不可读取（文件不存在或无法打开），使用 .conf / options.lua 基准值")
        return false
    end
    local content = file:read("*a")
    file:close()
    local decoded = utils.parse_json(content)
    if type(decoded) ~= "table" then
        msg.warn("danmaku style defaults ignored: invalid JSON")
        publish_style_state("invalid")
        log_style_source("样式 JSON 无效，已忽略并使用 .conf / options.lua 基准值")
        return false
    end

    local invalid_fontname = false
    for _, key in ipairs(STYLE_KEYS) do
        local value = decoded[key]
        if value ~= nil and valid_style_value(key, value) then
            options[key] = normalized_style_value(key, value)
        elseif key == "fontname" and value ~= nil then
            options.fontname = STYLE_BASE_DEFAULTS.fontname
            invalid_fontname = true
            msg.warn("danmaku style defaults ignored invalid fontname; restored .conf/options.lua baseline")
        end
    end
    publish_style_state("loaded")
    log_style_source(invalid_fontname
        and "已加载样式 JSON（非法 fontname 已回退到 .conf / options.lua）"
        or "已加载样式 JSON（有效字段优先于 .conf / options.lua）")
    return true
end

function save_danmaku_style_defaults()
    local values = {}
    for _, key in ipairs(STYLE_KEYS) do
        local source_value = options[key]
        -- Use the canonical options.lua defaults if a mixed-version option is absent.
        if source_value == nil then source_value = STYLE_DEFAULTS[key] end
        local value = normalized_style_value(key, source_value)
        if not valid_style_value(key, value) then
            local err = "跨进程默认保存失败：字段 " .. key .. " 的值无效（" .. tostring(source_value) .. "）"
            msg.error("danmaku style defaults not saved: " .. err)
            publish_style_state("save-error")
            return false, err
        end
        values[key] = value
    end

    local encoded = utils.format_json(values)
    if type(encoded) ~= "string" or encoded == "" then
        local err = "跨进程默认保存失败：无法生成 JSON"
        msg.error("danmaku style defaults not saved: " .. err)
        publish_style_state("save-error")
        return false, err
    end

    local path = style_path()
    if type(path) ~= "string" or path == "" then
        local err = "跨进程默认保存失败：无法解析 JSON 路径"
        msg.error("danmaku style defaults not saved: " .. err)
        publish_style_state("save-error")
        return false, err
    end

    local file, open_err = io.open(path, "w")
    if not file then
        local err = "跨进程默认保存失败，无法写入：" .. path .. "（" .. tostring(open_err) .. "）"
        msg.error("danmaku style defaults not saved: " .. err)
        publish_style_state("save-error")
        return false, err
    end

    local write_ok, write_err = file:write(encoded, "\n")
    local close_ok, close_err = file:close()
    if not write_ok or not close_ok then
        local err = "跨进程默认保存失败，写入 JSON 出错：" .. tostring(write_err or close_err or "未知错误")
        msg.error("danmaku style defaults not saved: " .. err)
        publish_style_state("save-error")
        return false, err
    end

    publish_style_state("saved")
    msg.info("danmaku style defaults saved to " .. path)
    return true, path
end

function clear_danmaku_style_defaults()
    local path = style_path()
    if type(path) ~= "string" or path == "" then
        local err = "无法解析跨进程默认 JSON 路径"
        msg.error("danmaku style defaults not cleared: " .. err)
        publish_style_state("clear-error")
        return false, err
    end

    local exists = io.open(path, "r")
    if exists then
        exists:close()
        local ok, err = os.remove(path)
        if not ok then
            local message = "无法删除默认配置：" .. path .. "（" .. tostring(err or "未知错误") .. "）"
            msg.error("danmaku style defaults not cleared: " .. message)
            publish_style_state("clear-error")
            return false, message
        end
    end

    -- Clearing is also an immediate runtime reset, not just a file deletion.
    for _, key in ipairs(STYLE_KEYS) do
        if STYLE_BASE_DEFAULTS[key] ~= nil then
            options[key] = STYLE_BASE_DEFAULTS[key]
        end
    end

    publish_style_state("cleared")

    -- Update external FPS/filter state and redraw currently visible danmaku.
    if sync_smooth_fps_filter then
        pcall(sync_smooth_fps_filter)
    end
    local refreshed_live = false
    if refresh_live_danmaku_style then
        local ok, result = pcall(refresh_live_danmaku_style)
        refreshed_live = ok and result == true
    end
    if not refreshed_live and load_danmaku then
        pcall(load_danmaku, true, true)
    end

    msg.info("danmaku style defaults cleared and runtime style reset to base options: " .. path)
    return true, path
end

function set_live_fps_mode(mode)
    mode = tostring(mode or "")
    if not LIVE_FPS_MODES[mode] then
        return false
    end
    options.live_fps_mode = mode
    publish_style_state("changed")
    if refresh_live_danmaku_style then
        refresh_live_danmaku_style()
    end
    if sync_smooth_fps_filter then
        sync_smooth_fps_filter()
    end
    return true
end

function get_live_fps_modes()
    return LIVE_FPS_MODES
end

mp.register_script_message("save-danmaku-style-default", function()
    local ok, detail = save_danmaku_style_defaults()
    if show_message then
        show_message(ok and "已保存跨进程默认配置" or tostring(detail), ok and 2 or 4)
    end
end)
mp.register_script_message("clear-danmaku-style-default", function()
    local ok, detail = clear_danmaku_style_defaults()
    if show_message then
        show_message(ok and "已清除跨进程默认配置，并恢复当前弹幕样式默认值" or tostring(detail), ok and 2 or 4)
    end
end)
mp.register_script_message("set-live-fps-mode", set_live_fps_mode)

load_danmaku_style_defaults()
