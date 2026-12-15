# 变更记录

本文件用于记录本仓库已经实际发生的修改、当前稳定基线、上游同步状态和仍待验证的问题，供后续维护者与 AI coding agents 在修改前确认“已经改过什么、当前做到哪里、哪些内容不能重复返工”。

记录原则：

- 只记录已经实际发生或已经明确确认的事实，不根据猜测补写历史。
- 每次提交到 `main` 的实际修改都必须在同一次任务中追加记录；仅修正本文件自身错字或排版时可不递归新增记录。
- 已有记录不得为了“整理”而覆盖、删除或改写；后续状态发生变化时应追加新记录。
- 对运行结果使用明确状态：`完成`、`CI 通过`、`实机确认`、`待实机确认`、`未解决`。
- 已知历史提交的 SHA 可以直接记录；当前提交不要为了回填自身 SHA 再制造额外提交，以本条记录所在的 Git 提交为准。
- 如果修改涉及上游代码，必须记录上游仓库、上游 commit、采用/未采用的原因以及与本地稳定基线的关系。

## 当前稳定基线

截至 2026-09-12（2026-09-18 与当前源码、README、AGENTS 对齐）：

- 项目为 `LBognanni/fasttab` 的维护分支，当前主要面向 X11，核心使用 Zig、XCB、XComposite/GLX、Raylib 和 OpenGL。
- `Alt+Tab` 用于所有已跟踪窗口，`Win+Tab` 用于当前工作区；当前工作区只有一个窗口时仍保留可视切换界面。
- 窗口预览采用所有 X11 客户端共用的实时 GLX 路径，不以 Firefox、Edge、Remmina 等应用名称添加专用捕获规则。
- FastTab 隐藏时不长期持有 XComposite/GLX 绑定；隐藏且空闲时由 `src/hidden_snapshot.zig` 为当前活动窗口、以及同工作区仍 `viewable` 的未聚焦窗口生成 `cached_snapshot`，抓完立即释放绑定。即使从未打开切换器，访问过或同工作区可见的窗口离开工作区后仍可显示最后有效预览。
- 缓存截图只作为跨工作区、窗口暂时未映射或 FastTab 隐藏期间的兜底。已有有效缓存时，GLX reacquire 成功不能立即提升为 live，必须等到真实 XDamage 后完成 rebind。
- 应用图标默认顺序为 `_NET_WM_ICON` → ICCCM `WM_HINTS` → 宿主 desktop/icon → AppImage `APPDIR` → 目标进程根目录文件图标；缓存身份使用完整 `WM_CLASS` instance + class，不为单个应用写死规则。
- kitty、BlueMail、Microsoft Edge、Zen Browser、Firefox 小图标已在真实 Linux 环境实机确认正常；Zen 与 Firefox 即使共享 `Navigator` instance 也不会串图。
- CLI 只保留默认启动、`daemon` / `--daemon` 与 `help` / `-h` / `--help`；已经删除 `version`、`-v`、`-V`、`--version` 和程序内版本显示。
- `VERSION` 文件仍保留，仅供现有打包流程内部生成包元数据和中间产物名称使用，不作为用户界面或 CLI 版本展示。
- GitHub Actions 只保留 `.github/workflows/ci.yml`。
- GitHub Release 使用固定 `latest` tag，标题为 `FastTab`，正文为空；对外只保留一个 x86_64 资产 `fasttab.AppImage`。
- `README.md` 与 `README.zh-CN.md` 当前保持相同内容，修改时必须同步检查。
- `spec.md` 作为历史设计与架构参考；如果与当前源码、README、CI 或本文件记录冲突，以当前已验证实现为准，不得因为旧规范回退现有行为。

## 上游同步核查

### 2026-09-10 — 核查 `LBognanni/fasttab`

- 状态：完成。
- 上游：`LBognanni/fasttab`，默认分支 `main`。
- 上游当前 HEAD：`e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`。
- 上游最后提交时间：2026-05-16。
- 对比结果：本仓库 `main` 已包含该上游 HEAD；相对上游为 `ahead 126 / behind 0`。
- 结论：当前没有任何上游新提交需要合并或移植，禁止为了“同步上游”重新合并旧代码。
- 后续要求：以后涉及核心窗口逻辑、X11/GLX、输入处理或准备同步上游时，必须重新比较最新上游状态；若上游出现新提交，只逐项审查并选择性移植与本地基线兼容的部分，不直接整体覆盖本地实现。

## 2026-09-10

### 删除无用版本命令

- 状态：完成，CI 通过。
- Commit：`29293a9997a84f568e04529ab951eb0d50f362f1`。
- 修改文件：`src/main.zig`、`.github/workflows/ci.yml`、`README.md`、`README.zh-CN.md`。
- 原因：当前发布策略固定使用 `latest`，程序不再维护面向用户的具体版本显示。
- 修改内容：删除 `FASTTAB_VERSION`、`printVersion()`、`version` 子命令以及 `-v`、`-V`、`--version`；帮助输出同步移除版本号和版本命令；README 与 CI 检查同步更新。
- 结果：`--help` 不再显示 `FastTab 2.0.7`；`--version` 作为未知参数返回退出码 `2`。Actions #199 完整成功。

### 修复 AppImage 应用图标回退

- 状态：完成，CI 通过；具体第三方 AppImage 的最终显示效果仍以真实 Linux 环境反馈为准。
- Commit：`a7b48b6f72bfa69d0202cd7bc424b91239532dc2`。
- 修改文件：`src/desktop_icon.zig`。
- 原因：部分 AppImage 窗口无法仅通过宿主系统 desktop/icon 数据找到应用图标。
- 修改内容：在现有宿主图标解析失败后，增加通用 AppImage 回退：扫描运行进程的 `APPDIR`，匹配 `.desktop` / `StartupWMClass`，优先读取 `.DirIcon`，再读取 AppImage 内置图标。
- 结果：修复逻辑不绑定 kitty 或其他单一应用名称，不改变已有宿主图标查找优先级。

### 精简 Latest 发布内容

- 状态：完成，CI 通过。
- Commit：`85a9a6599b081e09e4a2a6e20a84b4d14440c450`。
- 主要修改文件：`.github/workflows/ci.yml`、`README.md`、`README.zh-CN.md`。
- 原因：对外发布只需要一个稳定 AppImage，不再维护多架构、多包格式和一组带版本号的 Release 资产。
- 修改内容：发布 Job 只构建并上传 x86_64 AppImage；最终资产统一为 `fasttab.AppImage`；Release 使用 `latest` tag；旧 Release、旧版本 tag 和多余资产由发布流程清理；Release 正文保持为空。
- 结果：当前 Latest Release 只包含 `fasttab.AppImage`。

### 统一 Latest 展示并移除固定版本号

- 状态：完成。
- Commit：`be99bc143c97d57d487e6e4bbe8b527a541ce7ae`。
- 主要修改文件：`.github/workflows/ci.yml`、`README.md`、`README.zh-CN.md`。
- 原因：避免 README、Release 标题和命令示例绑定某个具体版本号。
- 修改内容：Release 标题统一为 `FastTab`；README 使用“最新版本”表述；CI 不再要求固定 `2.0.7`。
- 结果：对外展示与后续发布不再依赖固定版本字符串。

### 建立仓库级 AI 维护规范和持续变更记录

- 状态：完成。
- 修改文件：`AGENTS.md`、`CHANGELOG.md`、`README.md`、`README.zh-CN.md`。
- 原因：原 `AGENTS.md` 仍是上游时期的英文开发说明，部分结构与当前仓库已经不一致，也没有强制记录后续修改和上游同步状态。
- 修改内容：按当前仓库实际状态重写中文 `AGENTS.md`；建立本文件作为持续变更记录；README 增加变更记录入口；明确本地稳定基线、上游选择性同步规则、单一 CI/Release 合约和提交前检查要求。
- 结果：后续 AI 修改前必须先读取本文件，任何提交到 `main` 的实际修改都必须同步追加记录。

## 2026-09-11

### 修正自定义窗口类名和 AppImage 图标回退

- 状态：待实机确认。
- 修改文件：`src/desktop_icon.zig`、`src/x11.zig`、`build.zig`、`README.md`、`README.zh-CN.md`、`CHANGELOG.md`。
- 原始现象：kitty 在 FastTab 中仍缺少小图标，而参考 alttab 能显示；此前 `a7b48b6f72bfa69d0202cd7bc424b91239532dc2` 的回退不足以覆盖该反馈。
- 检查结果：原代码只查询 `WM_CLASS` 的实例名，忽略应用类名；AppImage 回退扫描所有进程，并要求桌面文件名或 `StartupWMClass` 匹配后才读取 `.DirIcon`，因此自定义类名或缺少桌面元数据时仍会漏图标。
- 修改内容：宿主解析依次尝试实例名和应用类名；参照 `newyorkthink/linux-packaging` 的 alttab 通用实现，仅从窗口 PID 对应的进程读取 `APPDIR`，直接尝试 `.DirIcon`，并支持根目录相对的绝对符号链接、内嵌 desktop、hicolor 和 pixmaps PNG 回退；desktop 元数据限定读取 `[Desktop Entry]`；同时校验 PID 格式和范围，避免无效整数转换。
- 验证：独立工作目录完成 Zig 测试及 ReleaseSafe 构建；新增测试覆盖双 WM_CLASS、APPDIR 解析、目录边界、desktop action 隔离、无 desktop 的 `.DirIcon`、绝对符号链接、内嵌主题 PNG，以及受控子进程 PID 回退。真实 Linux GUI 中 kitty 的最终显示仍待确认，CI 状态以本提交 Actions 结果为准。
- 限制：保留现有 STB 解码能力，未新增 SVG/XPM 解码；原有浏览器预览已知问题不在本次修复范围内。
- 上游核查：`LBognanni/fasttab` 当前 `main` HEAD 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；修改前本仓库相对上游为 `ahead 127 / behind 0`，merge base 为该上游 HEAD。没有新提交需要采用，不重复合并，不改变现有窗口切换、实时预览、CLI 和 Release 基线。

### 确认图标修复并调整工作区排序与占位底色

- 状态：kitty 图标修复实机确认；本次排序和占位样式待实机确认。
- 已确认基线：用户确认 `222e945bb63406235247dcf393337dde19614708` 修复了 kitty 图标，本次不再改动图标解析。
- 修改文件：`src/app.zig`、`src/ui.zig`、`src/tests/app_filter_test.zig`、`README.md`、`README.zh-CN.md`、`AGENTS.md`、`CHANGELOG.md`。
- 原因：全局 MRU 排序会拆散同一工作区的窗口；没有预览时的近黑色占位卡片过暗。
- 修改内容：当前工作区优先，其他工作区按与顶部标签一致的 EWMH 索引稳定分组，组内保留 MRU 顺序；跨全部工作区的 sticky 窗口归入优先组，缺少工作区信息的窗口放在最后。打开前刷新工作区信息，后续分组保留当前选中的窗口身份。
- 样式：仅将没有实时预览且没有缓存画面的占位底色改为半透明中灰（RGBA 128/128/128/128），保留图标和标题；不更改有效预览、着色器的 Alpha 修复或 GLX 生命周期，不把真实黑色画面误判为空白。
- 验证：本地排序回归测试覆盖交错工作区、组内顺序、sticky/未知工作区、当前工作区变化和选中窗口保持；执行现有完整测试与 ReleaseSafe 构建，GUI 样式仍待实机确认。
- Actions：按用户要求，今后默认本地检查、提交和推送后结束，不手动触发、重跑或监控 Actions；本次未修改 workflow，不宣称 CI 或 Release 已完成。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`，本次修改前 `ahead 128 / behind 0`，merge base 为该 HEAD；无新提交需要采用。

### 修复跨工作区后浏览器预览灰屏/黑屏

- 状态：待实机确认。
- 修改文件：`src/app.zig`、`CHANGELOG.md`。
- 原始现象：Chrome、Vivaldi、Firefox 等窗口在一个 i3 工作区中已经显示过正常缩略图后，切换到其他工作区再打开 FastTab，原有预览可能退化为灰色占位或黑色画面。
- 根因：GLX 渐进重获取和截图缓存没有把窗口是否仍为 X11 `VIEWABLE` 作为前置条件，i3 已经 unmap 的跨工作区窗口仍可能被重新绑定并标记为实时预览；无效或黑色 backing pixmap 随后还可能覆盖原有 `cached_snapshot`。跨工作区确认切换时又先激活目标窗口、后执行隐藏阶段批量截图，旧工作区可能已被 i3 unmap 才开始保存最后一帧。
- 修改内容：仅对当前仍 mapped/viewable 的窗口创建或重获取实时 GLX 纹理、处理 damage 和更新 snapshot；已知位于其他工作区的窗口不进入 pending reacquire，并继续使用最后一张有效缓存；不可见窗口禁止覆盖已有缓存。跨工作区激活目标窗口前先缓存当前仍可见窗口，隐藏状态下为活动窗口临时重获取的 GLX 绑定在截图后立即释放，新加入窗口也不再在 FastTab 隐藏期间建立绑定。
- 验证：已完整核对 `src/app.zig`、`src/x11.zig`、`src/ui.zig`、`src/main.zig` 的调用链、XComposite/GLX 资源生命周期和相关测试逻辑，并更新重获取选择测试以覆盖“全局窗口列表中跳过已知其他工作区窗口”。当前连接器会话没有可用的 Zig 本地编译环境，因此不把静态检查描述为本地构建或 GUI 实机验证；真实 Linux/i3 下的浏览器预览效果仍待确认。
- Actions：未修改 workflow；按仓库约定不手动触发、重跑或监控 GitHub Actions。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；本次修改前本仓库相对上游为 `ahead 129 / behind 0`，merge base 为该上游 HEAD，无新提交需要采用。

### 修复宿主 desktop ID 与大尺寸图标查找

- 状态：待实机确认。
- 修改文件：`src/desktop_icon.zig`、`CHANGELOG.md`。
- 原始现象：BlueMail 在 FastTab 中没有小图标，而同一环境中的 alttab 可以显示；kitty 图标修复已经实机确认，本次不改动该已验证路径。
- 根因：对照 `newyorkthink/linux-packaging/alttab` 后确认 FastTab 的宿主 desktop 查找仍比 alttab 窄：desktop 文件 ID 使用区分大小写的精确文件名匹配，缺少或不匹配 `StartupWMClass` 时会漏掉仅大小写不同的桌面项；hicolor 尺寸表只到 `512x512`，而 BlueMail 的公开 Linux RPM 安装记录包含 `bluemail.desktop` 和 `hicolor/1024x1024/apps/bluemail.png`；此外宿主 `Icon=` 已带 `.png` 时旧逻辑还会重复追加扩展名。
- 修改内容：宿主 desktop 文件 ID 改为大小写不敏感匹配，同时保留现有 `StartupWMClass` 第二阶段匹配；补齐常见 hicolor 尺寸到 `1024x1024`，优先请求尺寸及更大图标，找不到时再向较小尺寸回退；`Icon=*.png` 保留已有扩展名，不再生成 `.png.png`。现有“窗口实例名 + 应用类名 → 宿主 desktop/icon → 目标 PID 的 AppImage APPDIR → `_NET_WM_ICON`”优先级和 kitty 已验证逻辑不变，不增加 BlueMail 名称硬编码。
- 验证：新增纯函数回归测试覆盖 desktop ID 大小写匹配、已有 PNG 扩展名保留及 `1024x1024` 尺寸表；并重新核对 `src/x11.zig`、`src/worker.zig` 和 `build.zig` 的调用/测试入口。当前连接器会话没有可用的 Zig 本地编译环境，因此仅完成静态检查，不宣称本地测试或 GUI 实机验证通过；BlueMail 最终显示仍待实机确认。
- Actions：未修改 workflow；按仓库约定不手动触发、重跑或监控 GitHub Actions。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；本次修改前本仓库相对上游为 `ahead 130 / behind 0`，merge base 为该上游 HEAD，无新提交需要采用。

### 补齐 alttab 的 WM_CLASS 直接图标匹配

- 状态：待实机确认。
- 修改文件：`src/desktop_icon.zig`、`CHANGELOG.md`。
- 原始现象：用户实机确认上一版宿主 desktop ID / 大尺寸图标修复后，BlueMail 在 FastTab 中仍没有小图标，而同一环境中的 alttab 能正常显示；因此上一条 BlueMail 根因判断并不完整。
- 根因：重新逐行对照 `newyorkthink/linux-packaging/alttab/patches/desktop-icons.patch` 后确认，alttab 不只依赖 desktop 文件 ID 和 `StartupWMClass`：它会先把窗口 app / WM_CLASS 转成小写，直接在已扫描的宿主图标文件索引中查找同名图标，再回退到 desktop 元数据映射。FastTab 此前缺少这条“WM_CLASS → 图标文件名”的直接路径，所以即使系统已有同名 hicolor / pixmaps PNG，只要 desktop 关联不命中，仍会漏图标。
- 修改内容：保留现有 desktop 映射优先级，在每个窗口实例名 / 应用类名的 desktop 查找失败或图标加载失败后，新增与 alttab 等价的通用小写名称直接查找，复用现有 XDG hicolor / pixmaps 路径和尺寸策略；同时在精确 desktop ID 与 `StartupWMClass` 之后增加限定分隔符的 qualified desktop ID 尾段匹配，用于包名、vendor、reverse-DNS 或 sandbox 前缀的 desktop ID，不把任何具体应用名称写入运行逻辑。既有 kitty、AppImage `APPDIR` 和 `_NET_WM_ICON` 回退顺序保持不变。
- 验证：新增纯函数回归测试覆盖 WM_CLASS 小写归一化、带 `.desktop` 后缀归一化、qualified desktop ID 的 `_` / `-` / `.` 尾段匹配以及无分隔符误匹配拒绝；并完整复核 `src/desktop_icon.zig`、`src/x11.zig`、`src/worker.zig`、`build.zig` 与 alttab 两份图标补丁的调用链。当前连接器会话没有可用的 Zig 本地编译环境，因此不宣称本地测试、ReleaseSafe 构建或 GUI 实机验证通过；最终效果仍需 Linux/i3 实机确认。
- Actions：未修改 workflow；按仓库约定不手动触发、重跑或监控 GitHub Actions。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；本次修改前本仓库相对上游为 `ahead 132 / behind 0`，merge base 为该上游 HEAD，无新提交需要采用。

### 修复 GLX 重获取黑屏并补上延迟图标重试

- 状态：待实机确认。
- 修改文件：`src/app.zig`、`src/worker.zig`、`CHANGELOG.md`。
- 原始现象：用户实机确认此前预览修复仍不完整：同一 i3 工作区中 Edge 等浏览器在 FastTab 隐藏后再次打开仍会出现黑色预览，跨工作区同样可以出现；BlueMail 在 FastTab 中仍缺少小图标，而 alttab 可以显示。
- 根因：① `processReacquireQueue()` 把 GLX reacquire 成功直接当成有效实时画面，但 Chromium 类窗口可能返回可绑定却暂时全黑的 backing pixmap，导致已有正常 `cached_snapshot` 被黑色 live texture 遮住，并可能在后续隐藏时被黑帧覆盖。② 后台 worker 只在窗口首次进入跟踪列表时尝试获取图标；如果应用在首轮扫描时尚未发布 `_NET_WM_ICON` 或可用 desktop/AppImage 元数据，之后该窗口不会再次尝试，因此前面的图标路径补强仍可能无法生效。
- 修改内容：已有 `cached_snapshot` 的窗口在 GLX reacquire 成功后继续显示该缓存，不再仅凭“绑定成功”立即提升为 live；只有后续真实 XDamage 并完成 rebind 后才恢复实时预览；隐藏状态下也不再为了截图重新获取并覆盖已有缓存。没有缓存的首次窗口仍沿用原实时路径。图标 worker 新增通用延迟重试：尚未成功发布图标的已跟踪窗口最多每 1 秒重新走一次现有 desktop / AppImage / `_NET_WM_ICON` 解析，成功后停止，不增加 BlueMail 或其他应用名称硬编码。
- 验证：新增纯逻辑回归测试覆盖“存在缓存时，reacquire 不立即提升为 live”；完整复核 `src/app.zig` 与 `src/worker.zig` 的资源生命周期、缓存所有权、任务所有权和重试节流。当前连接器执行环境没有 Zig 编译器，因此不宣称本地测试、ReleaseSafe 构建或 GUI 实机验证通过；浏览器预览和 BlueMail 图标最终效果仍待 Linux/i3 实机确认。
- Actions：未修改 workflow；按仓库约定不手动触发、重跑或监控 GitHub Actions。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`，没有新上游提交需要采用。

### 补齐 alttab 的 WM_HINTS 窗口图标回退

- 状态：待实机确认。
- 修改文件：`src/wm_hints_icon.zig`、`src/worker.zig`、`CHANGELOG.md`。
- 原始现象：用户实机确认前面的 desktop ID、hicolor、WM_CLASS 直接匹配和延迟重试后，BlueMail 仍没有小图标，而同机 alttab 可以显示。
- 根因：再次对照 `sagb/alttab` 的实际 `src/win.c` 后确认，上游 alttab 的窗口图标来源并不止 `_NET_WM_ICON` 和文件图标：`addWindowInfo()` 会先尝试 `_NET_WM_ICON`，失败后调用 `addIconFromHints()` 读取 ICCCM `WM_HINTS` 的 `IconPixmapHint` / `IconMaskHint`。FastTab 此前完全缺少这条 X11 原生回退，因此继续扩大 desktop 文件匹配无法覆盖只通过 WM_HINTS 提供图标的客户端。
- 修改内容：新增通用、应用无关的 XCB `WM_HINTS` 图标读取模块；只在现有 desktop/AppImage/`_NET_WM_ICON` 全部失败后读取 `IconPixmapHint`，可选读取 `IconMaskHint` 生成透明度，通过 `xcb-image` 读取 pixmap，并按 root TrueColor visual mask 转换成 FastTab 现有 ARGB 图标格式。worker 继续复用上一版每秒一次的延迟重试，成功后停止；kitty 已实机确认的 desktop/AppImage 路径和既有优先级不变。
- 验证：新增纯逻辑测试覆盖 WM_HINTS flags / pixmap / mask 解析和 TrueColor channel mask 缩放；静态核对 XCB pixmap 尺寸限制、像素数量上限、mask 生命周期及 worker 图标缓存所有权。当前执行环境没有 Zig 编译器，因此不宣称本地测试、ReleaseSafe 构建或 GUI 实机验证通过；BlueMail 最终显示仍待 Linux/i3 实机确认。
- Actions：未修改 workflow；未手动触发、重跑或监控 GitHub Actions。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；本次没有上游新提交需要采用。

### 固化已确认基线并补充 RunImage / 容器进程根图标回退

- 状态：kitty、BlueMail、Edge 小图标已由真实 Linux 环境确认正常；Zen Browser 小图标本次修复待实机确认。父提交 `1123b5d0f3b7d71dca85f18e76860737b0c672fc` 的 Actions #214 已成功。
- 修改文件：`src/desktop_icon.zig`、`AGENTS.md`、`README.md`、`README.zh-CN.md`、`CHANGELOG.md`。
- 当前现象：同一个 browser RunImage 中 Edge 已能显示小图标，但 Zen Browser 在 FastTab 中没有小图标；同机 alttab 也没有 Zen Browser 小图标。当前截图中浏览器窗口预览已经可见，因此本次不改 `src/app.zig`、GLX 生命周期、缓存截图、XDamage 或窗口排序逻辑。
- 根因：browser RunImage 把浏览器及其 desktop/icon 安装在容器内；`RIM_SHARE_ICONS=1` 是把宿主图标共享进容器，并不能让宿主 FastTab 的 XDG desktop/icon 扫描自动看到容器内部文件。现有 FastTab 在宿主 desktop/icon、AppImage `APPDIR` 之后直接进入 `_NET_WM_ICON` / `WM_HINTS`，缺少“只读取目标窗口进程自身容器根目录”的通用路径。alttab 同样缺失 Zen 图标，因此本次不再以 alttab 是否显示作为继续修改既有 WM_HINTS 路径的依据。
- 修改内容：保留已经生效的宿主 desktop/icon、AppImage、`_NET_WM_ICON`、`WM_HINTS` 顺序和实现不变，仅在 AppImage 回退失败后新增目标 PID 的 `/proc/<pid>/root` 回退；在该进程根目录中复用现有 desktop 文件 ID、`StartupWMClass`、qualified desktop ID、WM_CLASS 直接图标名、hicolor 尺寸和 pixmaps 规则。容器内绝对图标符号链接按目标进程根目录语义解析，不错误跳回宿主绝对路径。运行逻辑不包含 Zen、Edge、BlueMail、kitty 等应用名称，也不遍历其他进程。
- 基线固化：`AGENTS.md` 明确记录已确认的浏览器黑帧缓存保护，以及 kitty、BlueMail、Edge 图标属于不得无故回退的稳定行为；图标优先级固定为“宿主 desktop/icon → AppImage `APPDIR` → 目标 PID 进程根 desktop/icon → `_NET_WM_ICON` → `WM_HINTS`”。
- 验证：新增纯逻辑文件系统测试，用通用容器应用名构造目标根目录、desktop、hicolor 图标和指向容器 `/opt/...` 的绝对符号链接，覆盖进程根解析的关键路径；同时完整复核 `src/desktop_icon.zig`、`src/x11.zig`、`src/worker.zig` 的调用顺序。当前连接器执行环境没有 Zig 编译器，因此不宣称本次新代码已经本地构建或实机验证通过；未修改 workflow，也不手动触发、重跑或监控 Actions。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；父提交相对上游为 `ahead 139 / behind 0`，merge base 为该上游 HEAD，没有新上游提交需要采用。

### 最终状态整理：保留已生效修复，Zen Browser 图标标记未解决

- 状态：文档整理完成；Zen Browser 小图标未解决。
- 修改文件：`README.md`、`README.zh-CN.md`、`CHANGELOG.md`；本次不修改任何源码、workflow、打包脚本或 Release 配置。
- 实机结论：kitty、BlueMail、Microsoft Edge 小图标已经在真实 Linux 环境确认正常；Zen Browser 在当前 browser RunImage 中仍没有小图标，且同机 alttab 也没有该图标。提交 `6d68624cffeb401d8ca6fb584fefd048ae5e5152` 新增的目标 PID `/proc/<pid>/root` 通用回退未解决 Zen Browser 图标，因此该问题明确标记为 `未解决`，不再继续扩大图标解析链路。
- 稳定基线：继续保留宿主 desktop/icon、AppImage `APPDIR`、目标 PID 进程根、`_NET_WM_ICON`、`WM_HINTS` 的现有优先级；不得为了 Zen Browser 重写或删减已经让 kitty、BlueMail、Edge 正常工作的路径。
- 浏览器预览：继续保留已有 `cached_snapshot`、XDamage、viewable/workspace 保护；README 仍把浏览器偶发黑屏列为已知兼容性问题，不把当前缓解逻辑描述成已经彻底解决所有浏览器黑屏。
- 后续处理：除非拿到新的可核实线索，例如 Zen Browser 实际 `WM_CLASS`、desktop 文件内容、容器内图标真实路径或 X11 图标属性，否则不再针对 Zen Browser 做猜测性代码修改。
- 验证：本次仅整理文档，没有代码行为变化，因此不需要新增构建验证；未手动触发、重跑或监控 GitHub Actions。


## 2026-09-12

### 补齐 damage 重获取缓存保护与容器图标目录链接解析

- 状态：待实机确认。
- 修改文件：`src/app.zig`、`src/desktop_icon.zig`、`CHANGELOG.md`。
- 原因：核查 `ded83ef` 发现 damage 处理中的 rebind 失败后，reacquire 成功仍会立即标记 live，绕过已有缓存保护；进程根图标解析仅处理最终文件的符号链接，父目录为绝对符号链接时会错误返回宿主路径，已在独立副本复现。
- 修改内容：失败的 rebind 不再尝试从失效纹理覆盖缓存；重新获取后有缓存则继续显示缓存，后续 damage 成功 rebind 才恢复 live。图标路径逐组件解析目录和文件符号链接，绝对链接从目标进程根开始，相对链接从所在目录开始；在展开链接后处理 `..` 并限制在目标根，循环链接仍有深度上限。
- 验证：本地 84 项测试与 ReleaseSafe 构建通过；新增回归覆盖失败 rebind 的缓存保留、后续恢复、绝对目录链接、相对链接、链接后父目录解析、根边界及循环链接。
- 限制：本次仅修复核查中确认的通用遗漏，不宣称彻底解决浏览器黑屏或 Zen Browser 图标；现有图标优先级、工作区排序及灰色占位保持原样。
- Actions：按用户要求由用户自行执行；提交使用 `[skip ci]` 避免 push 自动触发，不修改 workflow、不监控 Actions。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；修改前 `ahead 141 / behind 0`，无新上游提交需要采用。

### 修复共享 WM_CLASS instance 导致的浏览器图标串用

- 状态：待实机确认。
- 修改文件：`src/x11.zig`、`src/worker.zig`、`CHANGELOG.md`。
- 根因：只读检查实际窗口属性发现 Firefox 为 `Navigator / firefox`，Zen 为 `Navigator / zen`；旧缓存仅使用第一段 `Navigator`，导致 Zen 复用 Firefox 已缓存、已发布的图标，跳过自身图标解析。
- 修改内容：通用缓存键同时包含 WM_CLASS instance 与 class，以 NUL 分隔；worker 缓存、发布去重和传递给主线程的图标 ID 使用同一完整身份。现有图标来源优先级、已确认应用图标路径、预览和工作区排序不变，没有运行时应用名称特判。
- 验证：本地 86 项测试与 ReleaseSafe 构建通过；新增回归验证相同 instance 的不同应用图标独立缓存、同一完整身份继续复用。实际 GUI 显示仍待用户确认，不据此宣称所有 Zen 缺图标问题已解决。
- Actions：提交使用 `[skip ci]`，由用户自行执行，不触发或监控。
- 上游核查：`LBognanni/fasttab` main 为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；修改前 `ahead 142 / behind 0`，无新上游提交需要采用。

### 撤销无效缓存修改并明确将 Zen 小图标留空

- 状态：撤销与文档整理完成；Zen 图标来源识别仍未解决，留空策略待实机确认。
- 修改文件：`src/x11.zig`、`src/worker.zig`、`README.md`、`README.zh-CN.md`、`AGENTS.md`、`CHANGELOG.md`。
- 用户反馈：`032fd5957b85b59a5189964377fc7f8a8737bf2b` 后 Zen 仍显示 Firefox 图标，前条缓存冲突说明不足以解释全部原因，不再宣称该方案有效。
- 修改内容：撤销该提交的复合缓存键、相关测试和注释，恢复此前缓存机制；仅撤销不能保证留空，因此按用户明确要求，对应用类名 `zen` / `zen-browser` 使用空图标 ID，跳过加载、缓存复用和重试，保留标题、预览及窗口切换。新增中文注释说明这是明确的留空策略，不是新的图标识别尝试。
- 保留基线：kitty、BlueMail、Edge 已确认图标路径，以及 `3e62ac8` 的 damage 缓存保护和容器目录链接解析均保留；工作区分组、组内最近使用顺序、半透明灰色占位、CLI 和 Release 规则不变。两份 README 同步整理当前功能和已知问题，AGENTS 记录用户要求的留空例外。
- 验证：本地 86 项测试与 ReleaseSafe 构建通过；完整检查 diff、空 ID 的缓存隔离和停止重试路径，两份 README 内容一致。未运行桌面程序，未安装软件，不宣称 GUI 实机验证通过。
- Actions：使用 `[skip ci]` 提交并推送 main，由用户自行执行，不触发或监控；保留历史提交及历史变更记录。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；修改前 `ahead 143 / behind 0`，没有新上游提交需要采用。

### 用户确认浏览器预览修复，移除过时已知问题

- 状态：实机确认（依据用户反馈）；文档整理完成。
- 修改文件：`README.md`、`README.zh-CN.md`、`AGENTS.md`、`CHANGELOG.md`。
- 修改内容：用户确认此前浏览器窗口预览黑屏问题已经修复，两份 README 删除仍将其列为已知问题的旧说明；AGENTS 固化当前缓存与 XDamage 恢复保护，禁止无故改动已验证代码。
- 保留内容：全部源码及注释、Zen 图标留空策略和其他已修复功能保持不变；历史变更记录保留，以本条用户确认更新当前状态。
- 验证：检查完整文档 diff，两份 README 内容一致；仅文档变更，不重复运行编译或测试。提交使用 `[skip ci]`，不触发或监控 Actions。

### 补齐 Zen 已有图标的显示端清除

- 状态：待实机确认；用户确认新版仍显示 Firefox 图标，上一版留空处理不完整。
- 修改文件：`src/app.zig`、`CHANGELOG.md`。
- 核查：当前窗口属性仍为 `Navigator / zen`。代码中留空判断只在 worker 首次发现窗口时执行，后续不会重新检查或清除已经分配的图标；首次扫描时的属性时序尚未实机捕获，不能将其描述为已经复现的唯一原因。
- 修改内容：主线程每次显示前重新检查窗口类名，可见期间最多每秒复查一次；识别到 Zen 时清除已有图标引用并将图标 ID 置空，阻止后续 Navigator 缓存通知重新赋值。同步当前工作区视图的图标 ID；不释放其他窗口仍使用的共享纹理，不修改窗口预览、XDamage、排序或其他应用图标解析。
- 验证：本地 87 项测试与 ReleaseSafe 构建通过；新增回归覆盖已有图标清除、共享键脱离、重复清除及标题和预览状态保留。未安装软件、未替换或重启用户正在运行的程序；实际 GUI 效果仍待确认。
- Actions：使用 `[skip ci]` 提交推送，不触发或监控。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`，修改前 `ahead 145 / behind 0`，无新上游提交需要采用。

### 固化 Public 仓库自动 Actions 提交规则

- 状态：完成。
- 修改文件：`AGENTS.md`、`CHANGELOG.md`。
- 原因：Public 仓库现有 `ci.yml` 已配置 `push` 到 `main` 自动触发，后续提交不应通过提交信息绕过自动 CI，也不需要 AI 在推送后持续查询运行状态。
- 修改内容：`AGENTS.md` 明确要求所有提交到 `main` 的 commit message 不得包含任何跳过 CI / GitHub Actions 的标记或等价写法；正常 push 后由现有 workflow 自动运行。除非用户明确要求，不手动触发、重跑、查询、轮询、监控或等待 Actions。
- 验证：完整读取当前 `AGENTS.md`、`CHANGELOG.md` 和 `.github/workflows/ci.yml`；确认本次不修改 workflow，不改动源码、README、打包或 Release 逻辑。本次提交信息不包含任何跳过 CI / Actions 的标记，push 后不主动监控自动运行结果。

### 按已验证 AltTab 顺序修复 Zen/Firefox 图标来源与缓存隔离

- 状态：待实机确认。
- 修改文件：`src/window_icon.zig`、`src/x11.zig`、`src/worker.zig`、`src/app.zig`、`README.md`、`README.zh-CN.md`、`AGENTS.md`、`CHANGELOG.md`。
- 新依据：用户确认当前同机 AltTab 已能正确显示 Zen Browser 图标；重新核对 `newyorkthink/linux-packaging` 的 AltTab 稳定补丁与 `sagb/alttab` 源码后，确认其默认 `ISRC_FALLBACK` 顺序为 `_NET_WM_ICON` → `WM_HINTS` → 文件图标。FastTab 此前仍是文件图标优先，并且当前代码还主动将 `zen` / `zen-browser` 图标清空，因此无法复用该已验证行为。
- 根因补充：`032fd5957b85b59a5189964377fc7f8a8737bf2b` 只解决了共享 `WM_CLASS` instance 的缓存冲突，但当时仍先用 `Navigator` 走 desktop/icon 文件映射；该阶段若已经得到 Firefox 图标，完整缓存 key 也只能把“错误来源”隔离缓存，不能纠正图标来源本身。上一轮随后加入的 Zen 强制留空只是规避错误显示，不是图标识别修复。
- 修改内容：恢复并保留完整 `WM_CLASS` instance + class 缓存身份；移除 worker 与主线程的 Zen 专用留空/清除逻辑；新增通用窗口图标入口，默认先读取 `_NET_WM_ICON`，再读取 ICCCM `WM_HINTS`，两者都失败后才进入现有宿主 desktop/icon、AppImage `APPDIR` 和目标进程根文件图标链路。既有 desktop/AppImage/进程根解析实现本身不删除、不改写，预览、XDamage、工作区排序与 CLI 不变。
- 检查：新增纯逻辑回归测试覆盖 `_NET_WM_ICON` 多尺寸选择和截断数据拒绝；完整 diff 只涉及图标路径及同步文档，没有修改 workflow、Release、GLX 预览或窗口切换语义。由于当前连接器执行环境无法下载仓库依赖并运行 Zig，本条不声称本地 `zig build test` / ReleaseSafe 构建已经完成；push 后由现有 Public CI 自动运行，最终 Zen GUI 显示仍需真实 Linux/i3 环境确认。
- 上游核查：`LBognanni/fasttab` main 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；当前仓库相对上游为 `ahead 147 / behind 0`，没有新的上游提交需要采用。此次图标顺序依据来自用户当前已验证的 `newyorkthink/linux-packaging` AltTab 打包补丁和对应 `sagb/alttab` 图标调用链，不整体合并上游 FastTab。

### 最终核对并固化 Zen/Firefox 图标稳定基线

- 状态：实机确认，CI 通过。
- 修改文件：`README.md`、`README.zh-CN.md`、`AGENTS.md`、`CHANGELOG.md`、`src/wm_hints_icon.zig`、`src/thumbnail.zig`。
- 实机确认：提交 `852866cd4c04308bd2846cd164322d4feba060f9` 后，真实 Linux/i3 环境确认 Zen Browser 与 Firefox 均显示各自正确图标；系统完整重启后再次确认仍正常，没有再出现共享 `Navigator` instance 导致的串图。
- CI / Release：该提交对应 Actions #227 的测试、ReleaseSafe 构建、AppImage 构建和 Latest 发布均成功；Latest 仍只包含 `fasttab.AppImage`。因此 `_NET_WM_ICON` → `WM_HINTS` → 文件图标链路以及完整 `WM_CLASS` instance + class 缓存身份正式固化为稳定基线。
- 最终审计：完整复核当前 `AGENTS.md`、CHANGELOG、两份 README、全部核心 Zig 调用链、现有测试、`build.zig`、`ci.yml`、安装/打包脚本、desktop 元数据、Release 合约及历史 `spec.md` 定位；未发现需要再次修改的运行时代码问题。为避免破坏已实机确认行为，本次不改 X11/GLX、预览、窗口排序、输入、CLI、打包或 workflow 逻辑，只同步最终实机状态并修正两处已经过时的图标来源注释。
- 文档一致性：`README.md` 与 `README.zh-CN.md` 保持相同内容；AGENTS 明确记录 Zen/Firefox 重启后仍正常，并禁止恢复 Zen 专用留空逻辑或无依据改动已确认图标链路。
- 上游核查：`LBognanni/fasttab` `main` HEAD 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；本次审计前本仓库相对上游为 `ahead 148 / behind 0`，merge base 为上游 HEAD，没有新提交需要采用。

### 恢复 FastTab 隐藏时的访问窗口预览缓存

- 状态：待实机确认。
- 修改文件：`src/main.zig`、`src/hidden_snapshot.zig`、`CHANGELOG.md`。
- 原始现象：用户确认当前版本在 FastTab 从未打开时，普通切换访问过的窗口在离开工作区后可能只有应用图标，没有此前应保存的窗口预览；旧行为是窗口只要实际切换过去一次，即使未打开 FastTab，之后也能显示缓存预览。
- 根因：为修复浏览器跨工作区灰黑预览，隐藏态改为不为新窗口建立长期 XComposite/GLX 绑定；`_NET_ACTIVE_WINDOW` 变化时当前实现只更新 MRU，没有为实际访问过的窗口生成 `cached_snapshot`，因此这些窗口离开当前工作区后已无法再抓取有效 backing pixmap。
- 修改内容：保持隐藏态不长期持有 GLX/XComposite backing pixmap；新增隐藏态活动窗口预览跟踪，窗口成为前台时只临时 acquire/reacquire 并建立 Damage 监视，短暂稳定后对首次无缓存窗口保存一张预览并立即 release。已有缓存只有在该活动窗口观察到 XDamage 后才允许刷新；焦点离开前若窗口仍 viewable 且内容发生变化，再补抓最后一帧。该逻辑不修改 Zen/Firefox 图标来源、完整 `WM_CLASS` 缓存身份、工作区排序、CLI、workflow 或 Release。
- 保护：跨工作区后已不可见的窗口不会被重新抓取；旧的有效缓存不会仅因 GLX reacquire 成功而被覆盖，从而继续保留已经实机确认的浏览器黑帧保护。
- 验证：新增纯逻辑回归测试覆盖“首次无缓存允许生成预览”和“已有缓存必须收到 damage 才替换”；完整静态核对主事件循环、Damage 处理、GLX `release/reacquire` 生命周期与最终 diff。当前连接器环境没有可用 Zig 编译器，因此不宣称本地 `zig build test` 或 GUI 实机验证通过；push 后由现有 Public CI 正常自动验证，最终行为待真实 Linux/i3 实机确认。
- 上游核查：`LBognanni/fasttab` `main` HEAD 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；修改前本仓库相对上游为 `ahead 149 / behind 0`，merge base 为上游 HEAD，没有新提交需要采用。

### 补齐同一工作区多窗口隐藏态预览缓存

- 状态：上一版跨工作区访问窗口缓存已由用户实机确认有效；本次多窗口补齐待实机确认。
- 修改文件：`src/hidden_snapshot.zig`、`CHANGELOG.md`。
- 用户反馈：提交 `00dbc40a9ecfcd07988c8d60ece0bf185935ac7c` 后，切换到其他工作区时，之前工作区的缓存预览已恢复；但一个工作区同时存在多个可见窗口时，仍会有个别未聚焦窗口只显示应用图标，没有缓存预览。
- 根因：上一版隐藏态跟踪器只围绕 `_NET_ACTIVE_WINDOW` 生成和刷新快照；同一工作区里从未成为活动窗口、但实际一直可见的兄弟窗口，在离开该工作区前没有 `cached_snapshot`，工作区 unmap 后就无法再抓取。
- 修改内容：保留活动窗口的 settle / Damage / 离开前最后一帧逻辑；FastTab 隐藏且空闲时，每个 daemon loop 最多额外处理一个“当前仍 viewable 且尚无缓存”的已跟踪窗口，分帧补齐同一可见工作区中的其他窗口。活动窗口在 settle 完成前不会被 sweep 抢先抓取；每次临时 acquire/reacquire、复制快照后仍立即 release GLX/XComposite 绑定。
- 保护：sweep 只填补缺失缓存，不覆盖已有 `cached_snapshot`，也不触碰已不可见的跨工作区窗口；因此不恢复隐藏态长期绑定，也不削弱已实机确认的浏览器黑帧保护。Zen/Firefox 图标来源、完整 `WM_CLASS` 缓存身份、排序、CLI、workflow 与 Release 均未修改。
- 验证：新增纯逻辑回归测试覆盖“未聚焦但可见且无缓存的兄弟窗口可被 sweep”“已有缓存和不可见窗口跳过”“活动窗口 settle 完成前不被 sweep 抢先抓取”。当前连接器环境无 Zig 编译器，因此不宣称本地 `zig build test` / ReleaseSafe 构建通过；push 后沿用现有 Public CI 自动验证，GUI 结果仍待 Linux/i3 实机确认。
- 上游核查：`LBognanni/fasttab` `main` HEAD 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；本次无新上游提交需要采用。

### 实机确认隐藏态多窗口预览缓存并固化稳定基线

- 状态：实机确认；基准文档整理完成。
- 修改文件：`AGENTS.md`、`CHANGELOG.md`；本次不修改任何源码、README、workflow、打包或 Release 配置。
- 实机确认：用户确认 `00dbc40a9ecfcd07988c8d60ece0bf185935ac7c` 已恢复“FastTab 从未打开时，普通切换/使用过的窗口在离开工作区后仍保留预览”；随后确认 `883657dd925557e48e5b88103d129787d368a3a8` 已补齐“同一工作区存在多个同时可见窗口时，未聚焦窗口也不会漏掉缓存预览”。这两项行为正式并入当前稳定基线。
- 稳定语义：FastTab 隐藏且空闲时不长期持有 XComposite/GLX binding。活动窗口在 settle 后临时抓取首次缓存，已有缓存只在观察到 XDamage 后允许刷新，焦点离开前如内容变化且窗口仍 `viewable` 可补抓最后一帧；同一可见工作区中的其他 `viewable` 且无缓存窗口由 sweep 每个 daemon loop 最多分帧补齐一个。每次隐藏态抓图完成后立即 release GLX/XComposite binding。
- 保护边界：sweep 只填补缺失 `cached_snapshot`，不得覆盖已有有效缓存；已不可见或已经切到其他工作区的窗口不得重新抓取。现有“reacquire 成功不能直接把可能黑帧的纹理提升为 live，需等真实 XDamage 后 rebind”的浏览器黑帧保护继续保留。
- 后续维护：`src/hidden_snapshot.zig` 与 `src/app.zig` 的上述职责共同组成当前预览稳定基线；以后修复浏览器、工作区或 GLX 生命周期问题时，不得再次以“隐藏时完全不处理预览”为由删除这套行为，也不得恢复隐藏态长期 GLX/XComposite binding。
- 文档整理：`AGENTS.md` 的实时预览基线补齐活动窗口缓存、同工作区多窗口 sweep、资源释放边界和禁止回退要求；项目结构补入现有 `src/hidden_snapshot.zig`。历史记录保持原样，本条只追加最终实机状态。
- 上游核查：重新检查 `LBognanni/fasttab` `main`，HEAD 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`，没有新的上游提交需要采用。
- 验证：完整核对当前 `src/hidden_snapshot.zig`、`AGENTS.md`、CHANGELOG 与已确认实机行为，文档描述与当前实现一致。本次仅固化文档，不宣称新增代码测试或新的 CI 结果；正常 push 后仍由现有 Public workflow 自动运行，按仓库规则不主动监控。

## 2026-09-18

### 核查 `LBognanni/fasttab`

- 状态：完成。
- 上游：`LBognanni/fasttab`，默认分支 `main`。
- 上游当前 HEAD：`e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`。
- 上游最后提交时间：2026-05-16。
- 对比结果：本仓库 `main` 已包含该上游 HEAD；相对上游为 `ahead 178 / behind 0`。
- 结论：当前没有任何上游新提交需要合并或移植，禁止为了“同步上游”重新合并旧代码。

### 对齐稳定基线文档并清理仓库卫生问题

- 状态：完成。
- 修改文件：`CHANGELOG.md`、`README.md`、`README.zh-CN.md`、`src/x11.zig`、`.gitignore`；删除 `.github/scripts/__pycache__/apply_live_preview_restore_2_0_5.cpython-312.pyc`。
- 原因：2026-09-18 核查确认运行时实现与已实机基线一致，没有需要立即修复的功能错误；但顶部稳定基线摘要仍停留在 2026-09-10 的旧图标顺序，README 未说明隐藏态预览缓存，`src/x11.zig` 文件图标回退仍写 desktop 优先，仓库里还残留一份已删除脚本的 Python 字节码。
- 修改内容：把本文件顶部「当前稳定基线」与当前源码、`AGENTS.md` 对齐（隐藏态预览缓存、`_NET_WM_ICON` → `WM_HINTS` → 文件图标、完整 `WM_CLASS` 缓存身份）；两份 README 补上“从未打开切换器也会为当前可见窗口保留最后预览”；更正 `x11.getWindowIcon` 注释，明确它是 `_NET_WM_ICON` / `WM_HINTS` 之后的文件图标回退，不改运行时查找顺序；`.gitignore` 忽略 `__pycache__/` 与 `*.pyc`，并删除已无对应源文件的 pyc。
- 未改内容：窗口切换、GLX 生命周期、图标解析实现、测试、workflow、打包和 Release 逻辑均未改动。历史变更记录保持原样，只更新顶部当前基线摘要并追加本条。
- 验证：静态核对 README、AGENTS、源码入口 `window_icon.getWindowIcon` 与隐藏态 `src/hidden_snapshot.zig` 描述一致；两份 README 内容相同。本次不宣称新的 GUI 实机结果。
- 上游核查：见上一条；无新上游提交需要采用。

## 2026-09-30

### 参考 skippy-xd 补齐实时预览的窗口结构变化处理

- 状态：待实机确认；本地测试、构建和隔离 X11/GLX 验证通过。
- 修改文件：`src/x11.zig`、`src/main.zig`、`src/app.zig`、`README.md`、`README.zh-CN.md`、`CHANGELOG.md`。
- 用户现象：在同一工作区播放视频后切换到其他浏览器，FastTab 中的预览似乎停在图片；用户提供 `felixfung/skippy-xd` 作为动态预览参考。静态截图不能确定停帧原因，本次不把工作区不同或窗口被覆盖当作已经确认的根因。
- 参考核查：阅读 `felixfung/skippy-xd` master `a135eca1c540c646d0214dd4d235eb33ab792835` 的 `src/clientwin.c`、`src/mainwin.c` 与主事件循环。它用当前窗口的 XRender Picture 提供 live 画面，用保留的 pixmap 为不可见窗口提供 shadow，并在结构变化后重建资源。借鉴“跟随当前窗口画面、结构变化不能只依赖绑定报错”的原则，保留 FastTab 原有 GLX/GPU 路径。
- 确认的代码缺口：FastTab 此前没有监听客户端 ConfigureNotify / MapNotify。窗口缩放或重新映射可替换 backing pixmap，而旧的命名 pixmap 仍然有效；GLX rebind 成功并不能证明它还是当前画面。隔离验证中，窗口从旧颜色绘制到新颜色并缩放后，旧 binding 的 rebind 返回成功，但像素仍为旧颜色。
- 修改内容：创建窗口纹理时选择客户端 StructureNotify 事件；主循环将尺寸变化和重新映射交给 App。尺寸变化或 MapNotify 到来时释放旧绑定并撤下 live 标记，可见态沿用既有分帧队列重新获取当前 pixmap；单纯移动、未跟踪窗口不重新获取。隐藏态不建立新绑定，也不删除或覆盖已有缓存。
- 缓存保护：重新获取成功本身仍不能替换有效 `cached_snapshot`，继续等真实 XDamage 后成功 rebind 才恢复 live。隐藏态活动窗口缓存、同工作区缺失缓存 sweep、完整 WM_CLASS 图标身份、快捷键、CLI、workflow 与 Release 合约保持现有基线。
- 验证：Zig 0.14.0 下 `zig build test` 的 87 项测试全部通过，`ReleaseSafe` / baseline 构建通过；在隔离 Xvfb/GLX 环境使用实际 WindowTexture 与 App 事件处理验证了旧 binding 停帧、缩放恢复、同尺寸客户端重新映射恢复、移动不更换绑定、隐藏态不保留绑定，以及缓存等待后续 Damage 才恢复 live。两份 README 内容相同，完整 diff 与空白检查通过。
- 范围与限制：隔离验证确认的是通用资源生命周期缺口，不等于已经在真实 Firefox/i3 视频场景确认停帧根因或效果。源窗口仍需 viewable 且持续绘制；隐藏工作区、最小化或应用自身停止绘制时，不能凭旧缓存生成动态视频。未采用根窗口全局重定向或按应用名称的捕获规则。
- 上游核查：`LBognanni/fasttab` main HEAD 为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；修改前 `ahead 153 / behind 0`，merge base 为该上游 HEAD，没有新上游提交需要采用。
- Actions：正常提交到 main，由现有 Public workflow 自动运行；不手动触发、重跑、查询或监控运行结果。本条不宣称新的 CI 或真实桌面验证通过，以本条所在 Git commit 为准。

### 取消 Zig 固定版本并适配最新稳定版

- 状态：待实机确认；取消固定版本和本地适配完成。
- 修改文件：`.github/workflows/ci.yml`、`.devcontainer/Dockerfile`、`build.zig`、`src/runtime.zig`、`src/main.zig`、`src/app.zig`、`src/worker.zig`、`src/x11.zig`、`src/ui.zig`、`src/window_scanner.zig`、`src/desktop_icon.zig`、`src/tests/app_filter_test.zig`、`README.md`、`README.zh-CN.md`、`AGENTS.md`、`CHANGELOG.md`。
- 原因：用户明确要求不锁 Zig 版本；仅将 CI 的版本值改成 `latest` 会遇到新版 Zig 已移除的构建、I/O、线程同步和容器接口，必须同步适配实际源码。
- 修改内容：CI 的两个 Zig 配置均使用 `version: latest`；开发容器从 Zig 官方下载索引选择最新稳定版并校验 SHA256。构建使用 `root_module` 接口；新增公共运行时接入 `std.process.Init` 提供的 `std.Io`，迁移文件、时钟、等待、互斥锁、环境变量和既有测试的子进程接口，保留显式 allocator 与资源释放。使用新版托管列表和 C 调用约定，并补齐 XCB extension 声明；主循环的 poll 与单实例锁继续使用现有 libc 语义。源码构建说明和维护规范同步取消版本固定。
- 本地验证：官方最新稳定版 Zig 0.16.0 下 87 项既有测试全部通过，ReleaseSafe / baseline 构建通过；`--help` 成功，`--version` 和未知参数仍返回退出码 2。开发容器下载命令通过 shell 语法与官方索引选择校验，未声称完整 Docker 镜像已构建。
- 隔离运行验证：在独立 Xvfb/i3 会话运行本次编译的实际 daemon，触发 Alt+Tab 后，5 秒内 100 次界面采样得到 89 种不同画面，按 Esc 撤销后 daemon 继续运行；第二次启动 daemon 被单实例锁拒绝，返回退出码 1，原进程继续运行。实际 WindowTexture / App 验证继续通过尺寸变化恢复、同尺寸重新映射恢复、移动不更换绑定、隐藏态不保留绑定，以及已有缓存等待真实 Damage 才恢复 live 的保护。
- 限制：上述隔离测试不等于用户真实环境确认，也不代表下条记录中的后台标签视频问题已经解决。未新增应用名称专用捕获、CPU 截图路径或后台长期 GLX 绑定；图标来源、快捷键路由、CLI 和 Release 合约保持既有行为。
- 上游核查：`LBognanni/fasttab` main HEAD 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`；提交前本仓库为 `ahead 154 / behind 0`，merge base 为该上游 HEAD，无新上游提交需要采用。
- Actions：正常提交到 main，由现有 Public workflow 自动运行；推送后不主动查询、等待、监控、触发或重跑。本条不宣称 CI 通过，以本条所在 Git commit 为准。

### 复现 i3 后台标签视频停帧并纠正上一版修复范围

- 状态：未解决；停帧原因已在隔离环境复现。
- 修改文件：`README.md`、`README.zh-CN.md`、`AGENTS.md`、`CHANGELOG.md`；没有把隔离状态修改实验加入正式预览逻辑。
- 用户反馈：提交 `041cacbdf1dbe86d25ee1eb2d2ce22612a44846a` 后可以看到预览，但仍只是一张图片；用户使用 i3 标签／堆叠布局。上一条窗口尺寸与重新映射处理修复了真实的资源生命周期缺口，但没有解决这次视频停帧。
- 复现：在独立 Xvfb、i3 4.23、Firefox 157.0 和循环测试视频中，后台标签的客户端仍为 `viewable`、ICCCM `WM_STATE` 仍为 Normal，但 i3 设置了 `_NET_WM_STATE_HIDDEN`；Firefox 页面变为 `document.hidden = true`，视频播放时间继续前进，窗口却不再提交新画面。实际最新版 Zig 编译的 GLX 捕获探针在 5 秒内只有初始 1 次 Damage / 1 帧变化；堆叠布局复测同样只有 1 次 Damage / 1 帧变化；改成并排布局后为 134 次 Damage / 134 帧变化。
- 原因验证：仅在独立测试窗口临时移除 `HIDDEN`，Firefox 恢复可见状态，5 秒内得到 129 次 Damage / 129 帧变化；恢复该标志后再次隐藏。这个实验确认源应用停止绘制是停帧原因，不是正式解决方案。`HIDDEN` 由窗口管理器维护，直接改写会绕过 EWMH 状态管理，不能仅凭一次实验将其加入通用捕获路径。
- 参考对照：实际编译并运行 `felixfung/skippy-xd` master `a135eca1c540c646d0214dd4d235eb33ab792835` 的 daemon / expose，同一后台标签视频也未恢复连续绘制；picom 10.2 的隔离对照同样没有解除 `HIDDEN` 或恢复该视频更新。因此本次不把照搬 skippy-xd 或启用 picom 描述成已验证修复。
- 当前行为：源窗口持续绘制时，FastTab 的通用 GLX/GPU 路径提供动态预览；同工作区本身不足以保证源应用持续绘制。后台标签、最小化或不可见工作区的源应用停止更新时，只能保留最后有效画面。两份 README 与 AGENTS 明确记录此限制，历史记录保持原样。
- 保护：继续保留上一版结构变化恢复、隐藏态临时抓图、缺失缓存 sweep 和 Damage 后恢复 live 的已验证逻辑；不采用根窗口全局捕获、应用名称分支或强制修改用户浏览器配置。所有实验均使用独立测试进程，未修改用户桌面或正在运行的浏览器。
- 上游核查：同上一条；当前上游没有可采用的新提交，本问题仍不得标记为完成或实机确认。

## 2026-10-08

### 适配 Zig 0.17 的 `zig build run` 参数

- 状态：待 CI 确认。
- 修改文件：`build.zig`、`CHANGELOG.md`。
- 现象：手动运行「持续集成与发布」时，测试在编译 `build.zig` 失败：`no field named 'args' in struct 'Build'`。Zig latest 已是 0.17.0。
- 修改内容：`if (b.args) |args| run_cmd.addArgs(args)` 改为 `run_cmd.addPassthruArgs()`。不改图标、快捷键和切换逻辑。
- 本地验证：Zig 0.17.0 下 `zig build --help` 通过。

### 强化 AI 修改授权与稳定基线保护规则

- 状态：完成；文档规则更新，未进行构建或实机验证。
- 修改文件：`AGENTS.md»、`CHANGELOG.md»。
- 原因：原有规范缺少不可豁免的逐次修改授权要求，且上游核查记录、变更记录、提交及标准任务流程存在可能被解释为直接写入的条款。
- 修改内容：在 `AGENTS.md» 文首增加永久有效、不可豁免的逐次审批规则，规定修改前完整只读核查、逐文件提出清单、等待用户同意、严格限制授权范围、禁止自动修复或借测试间接写入、提交前核对和越界操作处理。
- 执行顺序：同步明确上游核查、CHANGELOG 更新、Git 提交和标准任务流程均须服从事前授权；未经批准保持只读。
- 保留内容：已有稳定基线、X11/GLX 预览、窗口切换、图标解析、Zig 版本策略、AppImage、GitHub Actions 和 Release 配置均未改动。
- 验证：仅核对文档和实际修改范围，不宣称新增 CI 或实机验证结果。

### 去掉已经删除的 `@cImport`

- 状态：待 CI 确认。
- 修改文件：`build.zig`、`src/cabi/`、`src/main.zig`、`src/x11.zig`、`src/ui.zig`、`src/desktop_icon.zig`、`src/thumbnail.zig`、`src/window_icon.zig`、`CHANGELOG.md`。
- 现象：上一笔只改了 `b.args`。Zig 0.17 还删除了 `@cImport`，测试在翻译 C 头文件时失败。
- 修改内容：用 `b.addTranslateC` 翻译原来的头文件。`bufPrintZ` 改为 `bufPrintSentinel`。数组重复 `**` 改为 `@splat`。`indexOfIgnoreCase` 改为 `findIgnoreCase`。不改图标和切换逻辑。
- 记录：删掉误留的 `<<<<<<< HEAD`。

## 2026-10-25

### 打开时不再拉伸背景，面板大小跟随当前屏幕

- 状态：待实机确认。
- 修改文件：`src/app.zig`、`src/ui.zig`、`src/layout.zig`、`src/tests/ui_test.zig`、`CHANGELOG.md`。
- 现象：第一次 Alt+Tab 时，切换窗口先按启动时的 800×600 显示，再立刻拉成真实大小。底部和半透明背景会扭一下。面板上限写死为约 1840×1040，2K 和 4K 不能变大。
- 修改内容：仍处于隐藏状态时先按当前布局设置大小和位置，处理完尺寸变化并画出一帧，然后再显示。面板上限改为当前屏幕四边留 80 像素；预览宽高按屏幕高度相对 1080p 缩放。1080p 仍使用原来的 200×356 基准。窗口过多时仍会把预览高度降到不低于 60。
- 未改动：Alt+Tab / Win+Tab、选中窗口、GLX 实时预览、隐藏态缓存、图标、快捷键、字号、CI 和 Release。
- 验证：Zig 0.17.0 下 `zig build test` 通过。没有真实桌面确认第一次打开的画面，也没有在 2K、4K 或 12 寸屏幕上确认外观。
- 上游核查：`LBognanni/fasttab` 的 `main` HEAD 仍为 `e8aceb726c45dbf8d491e4a7eac79ec1cd97e363`，相对本地为 behind 0。没有新提交需要采用。

### 固定已经搬走的 `stb_image_resize2.h` 下载地址

- 状态：待 CI 确认。
- 修改文件：`setup.sh`、`CHANGELOG.md`。
- 现象：`d666d97` 的「持续集成与发布」在 `./setup.sh` 失败。`nothings/stb` 于 2026-10-19 把 `stb_image_resize2.h` 移出仓库根目录，原地址返回 404。
- 修改内容：缩放头文件改为下载仍含该文件的提交 `2b2e64bc4778df6a06fbea3a5dbe61f7a76ecf19`。`stb_image.h` 仍从 `master` 下载。不改缩放函数和窗口逻辑。
- 验证：该地址可以下载，且仍包含 `stbir_resize_uint8_linear`。CI 结果以这次推送后的工作流为准。

### 缩放头文件改为跟随新仓库的 `main`

- 状态：待 CI 确认。
- 修改文件：`setup.sh`、`CHANGELOG.md`。
- 原因：用户要求不固定这个头文件的版本。`AGENTS.md` 里不固定版本只约束 Zig；按本次要求，缩放头文件也不再钉提交。
- 修改内容：`stb_image_resize2.h` 改为从 `nothings/stb_image_resize` 的 `main` 下载。`stb_image.h` 仍从 `nothings/stb` 的 `master` 下载。不改缩放调用和窗口逻辑。
- 核对：新地址上的 `stbir_resize_uint8_linear` 和 `STBIR_RGBA` 仍在；步长参数现为 64 位整数，现有调用使用 `@intCast`，不需要改调用处。
- 已知结果：上一笔固定地址的持续集成已经成功。这次是否通过，以推送后的工作流为准。




### 实机确认首次打开背景与面板缩放

- 状态：实机确认。
- 修改文件：`CHANGELOG.md`。
- 对应代码：`d666d9747d757275908a29a232aef1f7a17290df`；实机确认时的版本为 `855706e430de437bd54bb4550ed133e64aefc87e`。
- 实机确认：用户已在真实 Linux 环境验证，首次打开时背景显示正常，面板随当前屏幕缩放的效果正常。
- 稳定基线：以上两项已验证有效，保留当前实现，后续不得无故改动。
- 验证：本次依据用户实机反馈追加记录，仅修改本文件，未重新运行本地测试或构建。

## 2026-12-08

### 自动淘汰已关闭应用的图标缓存并增加空窗口标题回退

- 状态：待实机确认。
- 修改文件：`src/worker.zig`、`src/app.zig`、`src/desktop_icon.zig`、`src/x11.zig`、`src/window_scanner.zig`、`CHANGELOG.md`。
- 现象：
  1. 常驻 FastTab 在某个 `WM_CLASS` 对应的全部窗口关闭后仍永久保留旧图标缓存；应用更新图标（如新版 `Gemini.AppImage` 从原子图改为官方星标）后不重启 FastTab 仍显示旧缓存图标。
  2. 未设置 `_NET_WM_NAME` 与 `WM_NAME` 的窗口（如 `CC Switch`）在卡片标题栏显示 `(unknown)`。
- 修改内容：
  - `src/worker.zig` 与 `src/app.zig`：当窗口移除后对应 `icon_id` 不再被任何存活窗口引用时，自动从 `icon_cache`、`pushed_icons` 与 `icon_texture_cache` 淘汰并释放纹理，重新打开应用时按更新后的窗口图标重新加载；`icon_added` 改用 `fetchPut` 防止重复键纹理泄漏。
  - `src/desktop_icon.zig`、`src/x11.zig`、`src/window_scanner.zig`：`getWindowTitleWithPidCache` 在 `_NET_WM_NAME` / `WM_NAME` 为空或纯空白时，依次回退到 AppImage `APPDIR` 中 `.desktop` 的 `Name=`、宿主 XDG `.desktop` 的 `Name=`（跳过 `Hidden=true`），以及 `WM_CLASS`（先 `class` 后 `instance`），仍无可用信息时再返回 `(unknown)`。
- 验证：本地运行 `zig build test` 与 `zig build -Doptimize=ReleaseSafe -Dcpu=baseline` 全部通过（含新增的图标缓存淘汰、`.desktop` `Name=` 回退与 `WM_CLASS` 回退单元测试）；GUI 显示待 Linux 实机确认。

### 修复 Ubuntu 24.04 CI 下 quick-sharun 的 Mesa/LLVM 打包拦截

- 状态：待 CI 确认。
- 修改文件：`build_packages.sh`、`CHANGELOG.md`。
- 现象：GitHub Actions（run `48073123820`）在测试与 ReleaseSafe 编译通过后，`quick-sharun` 打包阶段因 `ERROR: Detected the bundled libgallium links to libLLVM.so!` 退出。
- 根因：上游 `quick-sharun` 将原先的 `libgallium -> libLLVM.so` 警告升级为硬报错；本仓库 CI 使用 Ubuntu 24.04 系统 Mesa 并开启 `DEPLOY_OPENGL=1`，触发该拦截。
- 修改内容：在 `build_packages.sh` 的 `build_appimage()` 中补充 `export I_WANT_FAT_APPIMAGE=1`，保持与既有已验证 `DEPLOY_OPENGL=1` 产物一致的运行行为，不修改 Zig 源码、测试或 CI 流程。
- 验证：已通过 `bash -n build_packages.sh` 与 `git apply --check`；CI 构建结果以推送后工作流为准。

### 实机确认图标缓存淘汰、空窗口标题回退与 CI 打包修复

- 状态：CI 通过，实机确认。
- 修改文件：`CHANGELOG.md`。
- 对应代码：`57fcd42d9168f18f93ab9bb6eb0bf3764e63811c`。
- 实机确认：GitHub Actions 已完成测试、AppImage 构建与 Latest Release 发布；用户已在真实 Linux 环境通过新版 `fasttab.AppImage` 截图确认：
  - `Gemini` 正常显示官方四芒星图标与窗口预览（不再停留在旧的 Electron 原子图缓存）；
  - `CC Switch` 正常显示 `CC Switch` 标题与图标（不再显示 `(unknown)`）；
  - 其余窗口的图标、实时/缓存预览与标题均显示正常。
- 稳定基线：以上图标缓存淘汰、空窗口标题回退与 `I_WANT_FAT_APPIMAGE=1` 打包配置已验证有效，保留当前实现。
- 验证：本次依据 CI 结果与用户实机截图追加记录，仅修改本文件，未改动任何源码或构建配置。

## 2026-12-15

### 补充最终稳定版本维护说明

- 状态：完成。
- 修改文件：`README.md`、`README.zh-CN.md`、`CHANGELOG.md`。
- 原因：当前 `latest` 的核心功能已完成实机验证，需要明确后续维护范围。
- 修改内容：两份 README 同步补充 `latest` 的最终稳定版本说明与严重缺陷维护策略。
- 结果与限制：两份 README 内容一致。i3 标签／堆叠布局中，源应用停止绘制时，后台标签的预览保留最后画面。
