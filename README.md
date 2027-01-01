# uosc_danmaku：mpv 弹幕增强补丁

本仓库为现有 `uosc_danmaku` 脚本提供一组模块更新和配置覆盖，重点改进弹幕样式菜单、设置持久化、滚动轨道布局、智能密度筛选、屏蔽词管理、加载诊断、ASS 字幕轨保护和提示显示时间。

> **注意：这不是一份完整的 mpv 配置包，也不是可独立运行的弹幕插件。** 仓库只包含 5 个模块文件和 2 个配置文件；它们依赖你已有的、与这些模块接口兼容的完整 `uosc_danmaku` 安装。请勿把本仓库当作完整的 `portable_config` 直接替换使用。

## 目录

- [仓库内容](#仓库内容)
- [前置条件](#前置条件)
- [安装与更新](#安装与更新)
- [与 luoxue03/mpv-lazy-2026-custom 的兼容边界](#与-luoxue03mpv-lazy-2026-custom-的兼容边界)
- [菜单入口与设置项](#菜单入口与设置项)
- [设置保存、加载与重置](#设置保存加载与重置)
- [布局与智能密度](#布局与智能密度)
- [屏蔽词与弹幕源屏蔽](#屏蔽词与弹幕源屏蔽)
- [直播弹幕](#直播弹幕)
- [ASS 字幕保护与提示时间](#ass-字幕保护与提示时间)
- [性能日志](#性能日志)
- [功能边界与验证](#功能边界与验证)

## 仓库内容

| 文件 | 用途 |
| --- | --- |
| `portable_config/scripts/uosc_danmaku/modules/menu.lua` | 弹幕总菜单、样式菜单、屏蔽词管理，以及 uosc 快捷按钮注册 |
| `portable_config/scripts/uosc_danmaku/modules/parse.lua` | XML/JSON 弹幕解析、屏蔽词匹配、智能密度、轨道布局和 ASS 事件生成 |
| `portable_config/scripts/uosc_danmaku/modules/options.lua` | 脚本选项定义，以及样式/过滤设置的统一代码默认值 |
| `portable_config/scripts/uosc_danmaku/modules/style.lua` | 样式 JSON 的读取、保存、校验、清除和运行时恢复 |
| `portable_config/scripts/uosc_danmaku/modules/render.lua` | ASS 弹幕轨加载与卸载、主/次字幕状态保护、弹幕 OSD 提示时长 |
| `portable_config/script-opts/uosc_danmaku.conf` | 本仓库采用的脚本选项覆盖 |
| `portable_config/script-opts/uosc.conf` | uosc 控制栏布局示例，加入「弹幕设置」按钮 |

另外，仓库根目录包含 `.gitignore` 和 MIT `LICENSE`。以下两个文件属于本机用户状态，不随仓库分发：

- `script-opts/uosc_danmaku_style.json`：菜单保存的样式和过滤设置。
- `script-opts/uosc_danmaku_blacklist.txt`：由菜单管理的屏蔽词规则。

这两个文件已加入仓库的忽略规则，更新模块时应保留本机已有文件。

## 前置条件

1. 已有可正常工作的 mpv 和完整的 `uosc_danmaku` 插件安装。本仓库没有包含插件入口脚本、其他模块、字典文件或上游工具函数；其中的模块会调用主脚本初始化的全局函数和数据。
2. 建议同时安装并启用 uosc，以使用完整的图形菜单和控制栏快捷按钮。菜单代码也保留了 `mp.input` 回退路径，但 `uosc.conf` 中的控制栏按钮只对 uosc 生效。
3. 使用与现有插件版本相匹配的模块。不要只把这 5 个模块文件放进一个空的 mpv 配置目录后期待插件独立启动。

## 安装与更新

先备份当前配置，尤其是已有的 `modules` 文件和两个 `.conf` 文件。

将仓库的 `portable_config/` **内部内容**复制到 mpv 实际使用的配置目录，保留相对路径。目标结构应类似：

```text
<mpv-config>/
├─ scripts/
│  └─ uosc_danmaku/
│     └─ modules/
│        ├─ menu.lua
│        ├─ options.lua
│        ├─ parse.lua
│        └─ style.lua
└─ script-opts/
   ├─ uosc_danmaku.conf
   └─ uosc.conf
```

其中 `<mpv-config>` 指 mpv 当前实际读取的配置目录；便携版通常是 mpv 程序目录下的 `portable_config`，其他安装方式则使用其对应的 mpv 配置目录。不要把仓库中的 `portable_config` 再套一层复制成 `portable_config/portable_config`。

### 配置文件合并

- **`uosc_danmaku.conf`**：本仓库显式设置以下 5 项。若你已有同名文件，请保留自己的其他设置，将需要的键合并进去，并避免同一个键重复定义。

  ```ini
  fontname=Microsoft YaHei
  autoload_for_url=yes
  render_mode=ass
  vf_fps=yes
  history_path=~~/_cache/danmaku-history.json
  ```

- **`uosc.conf`**：若你没有自己的 uosc 配置，可参考仓库文件使用完整的 `controls=` 行。若已有 `uosc.conf`，不要直接用本仓库文件覆盖它，也不要保留两条互相冲突的 `controls=`；请把 `button:danmaku_menu` 合并进原有 controls 列表。仓库示例将按钮放在章节按钮后面：

  ```ini
  controls=menu,ST-stats_tog,ST-thumb_tog,gap,play_pause,gap,subtitles,audio,<has_chapter>chapters,button:danmaku_menu,<has_many_edition>editions,<has_many_video>video,<stream>stream-quality,gap,space,speed,space,shuffle,loop-playlist,loop-file,gap,prev,items,next,gap,fullscreen
  ```

- **5 个 Lua 模块**：作为一组更新，分别覆盖目标目录中的同名文件：`menu.lua`、`options.lua`、`parse.lua`、`style.lua` 和 `render.lua`。不要删除其他插件模块或主脚本。

复制完成后重启 mpv，使脚本和配置重新加载。打开「弹幕设置」总菜单，再进入「弹幕样式」即可查看设置。

### 与 luoxue03/mpv-lazy-2026-custom 的兼容边界

本补丁只覆盖五个 `uosc_danmaku/modules/*.lua` 模块和两个脚本配置，不替换或修改上游 `main.lua`、`modules/live.lua`，也不接管它们的加载、网络请求或直播输入协议。

已对照 `luoxue03/mpv-lazy-2026-custom` 的 `main.lua` 与 `modules/live.lua` 当前版本核对接口：
- `main.lua` 的加载顺序为 `options → style → utils → parse → live → guess → render → menu`，满足本补丁模块的初始化顺序和全局依赖。
- `main.lua` 继续提供 `DANMAKU`、`COMMENTS`、`ENABLED`、`DELAY`、`PID`、`DANMAKU_PATH` 等全局状态，以及 `load_danmaku`、`show_loaded`、`hide_danmaku_func` 等调用接口。
- `modules/live.lua` 通过 `build_live_ass_events(items)` 生成实时事件，再调用 `render()`；样式变更仍经 `refresh_live_danmaku_style()` 延迟刷新。本补丁保留这些函数签名和数据结构，不修改直播协议。
- 上游 `main.lua` 没有注册 ASS 副字幕轨的 `end-file` 清理；`modules/live.lua` 自己的 `end-file` 回调只负责停止直播弹幕。本补丁在自己的 `render.lua` 增加 ASS 副字幕轨清理监听，并与既有 `on_unload` 清理保持幂等。

ASS 模式仍由 `render.lua` 写入临时 ASS 文件并挂载为 `secondary-sid`，保留加载前的次字幕状态并恢复主字幕 `sid`；Overlay 模式继续使用原有 `overlay_low` / `overlay_high`。字体名统一由渲染层安全处理，`parse.lua` 不把字体族写入弹幕事件文本。

## 菜单入口与设置项

使用 uosc 时，控制栏中的「弹幕设置」按钮会打开插件总菜单；选择「弹幕样式」进入统一设置页。菜单修改会立即作用于当前播放，只有执行底部的保存动作才会写入跨进程 JSON。

样式菜单当前提供以下项目：

| 菜单项目 | 可设置范围 / 选项 | 代码默认值 | 说明 |
| --- | --- | --- | --- |
| 字体 | Microsoft YaHei、SimHei、LXGW WenKai Mono、LXGW WenKai Mono Lite、Source Han Sans、sans-serif；也可输入自定义名称 | `Microsoft YaHei` | 点击字体项循环预设；控制台可输入 1–6、字体名或 y/cycle |
| 繁简转换 | 转简体 / 转繁体 / 不转换 | 转简体 | 点击循环切换，对应 `chConvert=1/2/0` |
| 粗体 | `false` / `true` | `true` | 切换字体粗体 |
| 大小 | 1–500 | `46` | 弹幕字号 |
| 描边 | 0–4 | `1` | 字体描边 |
| 阴影 | 0–20 | `0` | 字体阴影 |
| 速度 | 1–120 秒 | `10` | 滚动弹幕的显示时长；数值越大，滚动越慢 |
| 透明度 | 0–1 | `0.70` | 0 为全透明，1 为不透明 |
| 弹幕显示范围 | 0–1 | `0.25` | 弹幕布局可使用的画面高度比例 |
| 直播帧率 | `auto` / `60` / `80` / `120` / `display` | `auto` | 直播弹幕帧率模式 |
| 智能弹幕密度 | 0–100 | `100` | 100 完全跳过智能密度筛选 |
| 弹幕行间距 | 1.0–2.0 | `1.0` | 轨道高度相对字号的倍数 |
| 均匀分布弹幕轨道 | 开 / 关 | 开 | 开启时优先使用靠近布局中心的安全轨道 |
| 同屏弹幕上限 | 0–500 | `0` | 0 不限制同时显示数量 |
| 屏蔽词过滤 | 开 / 关 | 开 | 整体启用或暂停两类屏蔽规则 |
| 管理屏蔽词规则 | 打开子菜单 | — | 添加、查看和删除菜单维护的规则 |

补充说明：

- 默认字体名为 `Microsoft YaHei`，并可在「弹幕样式」菜单的「字体」项目中循环切换预设，也可以输入自定义字体名。控制台菜单支持输入 1–6 选预设，或输入 `y` / `cycle` 切换下一个预设。
- 繁简转换默认转为简体，可在菜单中循环切换，也可在 `.conf` 中设置 `chConvert=0/1/2`。当前转换使用逐字字典，不做 OpenCC 式词语消歧。
- `Microsoft YaHei` 是常见 Windows 系统字体，但精简系统或自定义 Windows 镜像仍可能缺少它；如需使用 `Source Han Sans` 等外部字体，必须先安装到 Windows 系统字体库或放入 `portable_config/fonts/`。当前 `flash-font-ass` 只处理主字幕轨，不能据此假定它会自动扫描 uosc_danmaku 使用的 `secondary-sid` 弹幕轨。
- 固定在顶部或底部的弹幕默认显示时长为 5 秒（脚本选项 `fixtime`）；样式菜单中的「速度」调整的是滚动弹幕的 `scrolltime`。
- `displayarea` 的有效设置范围为 0–1。布局计算会至少保留一行字号高度，因此设为 0 并不等于彻底关闭弹幕显示。
- 若用户在 `.conf` 中显式设置某个样式键，该值会成为清除 JSON 后恢复的基准；未显式覆盖的项目使用上表的代码默认值。

## 设置保存、加载与重置

样式和过滤设置共用一份 JSON 文件，默认路径为：

```text
<mpv-config>/script-opts/uosc_danmaku_style.json
```

也可通过脚本选项 `style_path` 指定其他路径。

### 启动时的优先级

脚本先读取 `uosc_danmaku.conf` 和命令行选项，再加载 JSON。对于 JSON 中存在且通过校验的字段，JSON 值优先。因此优先级为：

启动日志会明确输出样式 JSON 是否成功加载，以及最终生效的 `fontname` 和 `render_mode`。旧 JSON 中仍然有效的字体/字号等设置会继续覆盖新 `.conf`；这是为了保留用户主动保存的持久化设置，不会静默迁移或擅自删除旧文件。若日志显示加载了旧字体，可在菜单切换并保存，或使用菜单底部的清除动作恢复当前 `.conf` / 代码基准值。非法或空的 `fontname` 不会覆盖基准字体。

```text
有效的 uosc_danmaku_style.json
        ↓ 覆盖
uosc_danmaku.conf / 命令行显式设置
        ↓ 覆盖
options.lua 中的 DANMAKU_STYLE_DEFAULTS
```

JSON 中缺失或无效的字段不会覆盖当前基础值。样式默认值集中维护在 `options.lua` 的 `DANMAKU_STYLE_DEFAULTS` 表中，`uosc_danmaku.conf` 不重复声明这些默认值，只保留需要覆盖的选项。

### 保存与清除

- **保存当前样式和过滤设置**：将当前整组样式/过滤状态写入 JSON，而不只是保存本次改动的单个项目。保存内容包括字体、繁简转换、字号、粗体、描边、阴影、滚动时长、透明度、显示范围、密度、轨道间距、同屏上限、屏蔽词开关及直播帧率模式等。
- **清除已保存样式和过滤设置**：删除 JSON，并立即把当前运行中的设置恢复为启动时读取 `.conf`/命令行选项后的基础值；同时刷新当前弹幕和相关帧率滤镜。菜单中的单项「恢复默认值」基准也会更新为清除后的基础值。
- 保存失败时，菜单会显示具体错误信息；常见原因是目标目录不存在或没有写入权限。

## 布局与智能密度

### 滚动轨道

- 弹幕只在 `displayarea` 指定的高度范围内排布。
- 开启「均匀分布弹幕轨道」时，先从尚未使用过的安全轨道中选择靠近布局中心的位置；空轨道用完后，再优先复用最久未使用的安全轨道。关闭时则按从上到下的顺序寻找可用轨道。
- 碰撞检查根据该轨道上一条弹幕的出现时间、文字宽度和移动速度估算是否可能追尾，不遍历整条屏幕内的历史弹幕队列。
- 「弹幕行间距」控制轨道高度，约等于字号乘以行间距系数。例如字号 55、行间距 1.2 时，轨道高度约为 66 像素。行间距越大，可用轨道越少。

插件不会为了等待安全轨道而延迟弹幕播放。若当前没有可安全放置的轨道，该条弹幕可能被跳过；这与智能密度筛选导致的过滤是两个不同阶段。

### 智能密度

智能密度筛选发生在轨道分配之前：

- `100`：完全不执行智能密度筛选。
- 小于 `100`：先按布局使用的字号、行间距和 `displayarea` 算出当前显示区域的可见轨道数，再把容量预算设为 `可见轨道数 × density ÷ 100`。
- 每条弹幕按布局同一测宽函数得到的文字宽度占 1920 像素宽度的比例计算负荷，并限制在 `0–1`。这里的宽度是现有布局的预计宽度（区分 ASCII 与中日韩字符等），不是读取字体文件后逐字形测得的精确像素宽度。
- 弹幕按出现时间依次处理，显示结束的负荷及时移出；当前弹幕若会使同时显示的负荷超过预算，就在这一阶段跳过。
- 判定只使用显示起止时间和文字宽度，不再猜测“信息量”、重复字符比例或使用稳定哈希随机丢弃；同一批输入得到确定结果。数值不是“保留百分之多少弹幕”，也不保证每个时间段留下相同数量。
- 例如将 `density` 设为 50，字号 45、行间距 1.0、`displayarea=0.25` 时，当前显示区域有 6 条轨道，对应 `6 × 50 ÷ 100 = 3` 的并发宽度负荷预算。预算随显示范围和轨道容量变化，不按整屏轨道数折算。

这一阶段通常只遍历一次输入，活动负荷队列也只会前进；仅在输入实际乱序时才排序。通过密度筛选不代表一定能显示：后续轨道分配仍可能因为暂时找不到安全轨道而跳过弹幕，布局不会为了等待轨道而延迟它。若调到 100 后弹幕变得连续，即可判断此前确实有弹幕在密度阶段被筛掉。

### 同屏弹幕上限

`max_screen_danmaku` 控制同一时间段内允许同时显示的数量，不是整集弹幕总数限制。它在智能密度筛选之后执行；超过上限时，会依据弹幕预计结束时间筛选，尽量保留显示时长较短的项目。设为 0 时不启用该限制。

## 屏蔽词与弹幕源屏蔽

插件同时读取两类文字屏蔽规则，并将它们合并使用：

| 来源 | 默认路径 / 配置项 | 管理方式 |
| --- | --- | --- |
| 原有外部规则文件 | `blacklist_path` | 保留原配置；支持 XML、JSON、TXT |
| 菜单维护的规则文件 | `~~/script-opts/uosc_danmaku_blacklist.txt` | 在「管理屏蔽词规则」菜单中添加或删除 |

菜单维护的 TXT 文件每行一条规则，默认位于 mpv 配置目录的 `script-opts` 下。该文件由菜单写入；修改后会重新加载屏蔽规则并刷新弹幕。菜单规则不会覆盖原有 `blacklist_path` 文件。

规则使用 Lua 的 pattern 语法，不是 PCRE 正则表达式：

- 普通文字（不含 Lua pattern 元字符）按字面子串查找。
- 含有 Lua pattern 元字符的规则按 Lua pattern 匹配。
- 无效的 Lua pattern 不会作为有效规则参与匹配。

「屏蔽词过滤」开关会整体启用或暂停两类文字规则。暂停时不会删除规则文件或规则内容。

「从源添加弹幕」菜单中的屏蔽动作则是屏蔽或解除屏蔽**整个弹幕源**，并非按弹幕文字过滤；两者互不替代。

## 直播弹幕

直播弹幕使用独立的实时事件生成路径。当前代码会在实时弹幕路径中应用屏蔽词、智能密度和滚动轨道分配，但不会执行普通视频的同屏弹幕上限算法。

「直播帧率」支持 `auto`、`60`、`80`、`120`、`display` 五种模式，默认 `auto`。本仓库的 `uosc_danmaku.conf` 同时启用了 `vf_fps=yes`；实际帧率滤镜效果仍取决于 mpv 当前视频、显示设备和主脚本的滤镜同步逻辑。

## ASS 字幕保护与提示时间

### ASS 字幕轨重载

本仓库的 `render.lua` 以你设备上的版本为基础，并合入 Luoxue 上游在 2026-11-14 的修复（`df51aa9795c0184719d01aeb4287746780f59f47`，`preserve primary subtitle on reload`）：

- 重载弹幕 ASS 字幕轨前，先记录当前主字幕轨（`sid`）。
- 移除旧弹幕轨后，通过 `sync sub-add` 等待 mpv 注册新轨。
- 注册完成后恢复原主字幕轨，再将弹幕轨设为次字幕轨。
- 重新生成 ASS 弹幕文件时，不会意外把弹幕轨切成主字幕或打乱用户原来的主字幕选择。

### 弹幕提示显示时间

由 `render.lua` 的统一 `show_message()` 入口管理：

| 提示类型 | 显示时间 |
| --- | ---: |
| 加载弹幕初始化 / 弹幕加载中 | 0.5 秒 |
| 关闭弹幕（首次匹配成功提示出现前） | 0.5 秒 |
| 关闭弹幕（首次匹配成功提示出现后） | 不再显示 |
| 首次匹配成功 / 弹幕加载成功（每个视频） | 2 秒 |
| 同一视频首次成功提示之后再次匹配成功 / 弹幕加载成功 | 不再显示 |

每次打开视频后，只显示一次首次匹配成功提示（2 秒）；本次播放期间再次匹配成功时不再显示。首次成功提示出现后，后续关闭弹幕时也不再显示“关闭弹幕”提示；在弹幕尚未加载、首次成功提示尚未出现前，关闭弹幕提示仍为 0.5 秒。关闭提示同时检查首次成功提示状态和当前视频的弹幕数据是否已加载，避免不同回调路径漏判。切换/卸载当前视频后会重置状态，重新打开同一视频也会重新计算。其他加载提示和不属于上述类别的菜单提示仍按原规则显示。

## 性能日志

将 mpv 日志级别调到 verbose 后，可在日志中查找以下标记：

- `[danmaku load]`：记录 XML/JSON 解析、各来源筛选与排序、合并来源时间线、密度/同屏限制、轨道布局和事件生成等阶段的耗时。
- `[danmaku density]`：启用智能密度后记录输入、保留、密度丢弃、无效跳过数量，以及可见轨道数、预算、峰值负荷和密度阶段耗时。
- `[danmaku request]`：记录弹幕匹配、剧集列表和弹幕内容请求的开始/完成时间、请求类型、结果状态及响应字节数。

这些日志用于区分网络等待和本地解析/布局耗时；它们不是播放性能测试报告。

当前实现还包含若干加载路径优化：已按时间排序的数据仅在检测到乱序时才排序；弹幕文字宽度和简繁转换使用有界缓存；同一次加载的密度计算与轨道布局复用转换后的文本和测宽结果；普通屏蔽词使用纯文本查找，复杂规则继续走 Lua pattern 匹配。

## 功能边界与验证

以下能力目前不属于本仓库实现范围：

- 白名单优先级规则。
- 为等待空闲轨道而延迟弹幕播放。

智能密度算法是面向 LuaJIT 的适配实现，不是浏览器版算法的完整逐字节等价移植，也不执行完整 Unicode NFKC 规范化。

本 README 根据仓库当前的 5 个 Lua 模块和 2 个配置文件核对整理。此次兼容性核对读取了 `luoxue03/mpv-lazy-2026-custom` 的 `main.lua` 与 `modules/live.lua`，但没有启动真实 mpv/uosc 环境进行播放验证。更新后请在自己的环境中检查字体实际匹配、菜单操作、ASS 主/次字幕轨恢复、Overlay/ASS 合并字号、直播刷新、控制栏按钮及 mpv 日志。

## 许可证

本项目采用 [MIT License](LICENSE)。
