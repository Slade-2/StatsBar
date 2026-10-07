# StatsBar 开发记录

## 硬件资源历史曲线图（2026-10-02）

### 功能

- 新增 `HistoryStore`，使用 `~/Library/Application Support/StatsBar/history.db` 保存硬件历史。
- SQLite 通过 Swift Package `systemLibrary` target `CSQLite` 桥接系统 `libsqlite3`，无第三方依赖。
- `samples` 保存秒级原始数据，`samples_minute` 保存分钟均值；数据库启用 WAL。
- 每秒采样先进入内存缓冲，每 30 条在单事务中批量写入。
- 每小时后执行维护：补齐分钟聚合、删除 24 小时前原始数据、删除 30 天前分钟数据并截断 WAL。
- 查询接口为 `fetch(metric:timeRange:)`，10m/1h 读取 `samples`，6h/24h 读取 `samples_minute`；10m 约 600 点，渲染前降采样到约 500 点。
- 启动时执行 SQLite `quick_check`；数据库损坏时关闭连接、删除损坏文件并重建空库。
- CPU 采样模型新增用户态、系统态占比，供历史总览卡片实时显示。
- 内存采样新增内存压力近似值 `(wire_count + compressor_page_count) / total_pages`、可用内存和 `kern.memorystatus_vm_pressure_level` 状态；数据库通过 `ALTER TABLE` 为旧库补充 `mem_pressure` 列，旧数据的 NULL 值在查询时跳过。
- CPU 温度每 5 秒采样一次，通过独立 `CSMC` C target 枚举 AppleSMC `Tp*`/`Te*` 的 `flt `/`sp78` 传感器，过滤 0–150℃ 后取最高值；无可用传感器时返回 nil。

### UI

- 新增 SwiftUI Charts“总览 + 曲线”卡片，替换 CPU、内存原先的总览卡片以及硬盘、网络的分散总览/速率卡片。
- 时间范围改为设置页全局项，10m / 1h / 6h / 24h 默认 10m，随 AppSettings Codable 快照持久化，四张卡片统一跟随；旧 `history.range.<metric>` key 启动时清理。
- 卡片改为左上角 `icon + 指标名` 13pt 标题、右上角 24pt 主数值、下方副指标和图表；CPU 右上角数值下方仅显示小号温度值，并保留 User/System 双列，移除卡片内时间选择器和 Live 标识。
- 四个卡片均支持鼠标 hover 最近点、垂直参考线和边界内提示卡；10m/1h 显示到秒，6h 显示到分钟，24h 附带日期。
- 内存卡片显示绿/橙/红压力状态和 3% 颜色迟滞，副指标显示可用内存，曲线改用 `mem_pressure`。
- 状态栏内存图标改为直接复用采样器 `MemoryUsage.pressure`，显示内存压力百分比；Tooltip 与 Accessibility Value 使用同一数值文本，CPU、硬盘和网络状态栏显示不变。
- 曲线按采样间隔拆分为独立 segment；睡眠或关机造成长间隔时线和面积自然断开，不跨空白补线。
- 修复菜单型 `Picker` 选择时间范围后，`NSPopover.transient` 偶尔不再响应外部点击的问题：Popover 展示期间增加应用内鼠标监听，并在应用失活时兜底关闭；状态栏按钮和弹出菜单事件被排除。
- 状态栏模板图由延迟 drawing handler 改为预生成 bitmap representation，避免网络速率变化时 AppKit 每帧重新 rasterize SF Symbol。
- 单指标最多渲染 500 点，双指标每条最多 250 点；使用 LTTB 降采样保持峰值和曲线形状。
- 图表仅在对应 Popover 打开时创建，关闭后释放内容，避免四个隐藏 Charts 视图常驻。
- Popover 改为按需创建，避免空闲时持有四个 `NSHostingView`。
- 硬盘、网络设置项合并为“总览与历史曲线”，并兼容旧版 UserDefaults 字段。

### 遇到的问题

- 首次实现将四个 Popover 全部提前创建，Charts 视图图在空闲时仍常驻，Release 物理内存一度升至约 170MB。
- 改为按需创建并释放 Popover 后，空闲 CPU 恢复到约 1.2–1.6%，`top` 内存约 37MB，堆栈中不再常驻 Charts/NSHostingView。
- 故意写入损坏的 `history.db` 后启动，应用成功重建 `samples`、`samples_minute` 并继续采样。
- 菜单型 `Picker` 会改变 Popover 的 key window 状态，导致系统自带的 transient 外部点击关闭不可靠；本次显式监听应用内外窗口点击，并确保 Popover 打开后 App 处于 active 状态。第一版使用的全局鼠标监听会收到无窗口号的菜单事件，导致首次点击切换闪现但不展开，已改为本地监听加 App 失活兜底。
- `goodolclint/swift-soc-metrics` 的公开 CPU 温度 API 返回 P/E 传感器均值，无法满足最高值要求，因此只参考其 AppleSMC 思路，项目内独立实现 key 枚举与最大值读取。

### 验证

- `swift build`：通过，无编译警告。
- `swift build -c release`：通过，无编译警告。
- `scripts/build-app.sh release`：通过。
- `codesign --verify --deep --strict build/StatsBar.app`：通过。
- `otool -L`：确认只链接系统 `libsqlite3.dylib` 和系统框架。
- 实际运行采样：30 条原始数据批量落库，下一阶段生成对应分钟均值。
- 实际运行资源：最终 Release `.app` 稳态约 3% CPU / 39.7MB physical footprint；同一环境下未包含本轮改动的 baseline 约 1.5% / 36.8MB，状态栏 bitmap 缓存修复后未再出现持续增长。
- 本轮完整清理构建：`swift build` 与 `swift build -c release` 均通过且无 warning。
- `scripts/build-app.sh release`、`codesign --verify --deep --strict build/StatsBar.app` 通过。
- 离屏渲染核对 CPU、内存、硬盘、网络四张卡片，确认菜单选择、主副指标、彩色图例、2pt 曲线和渐变面积正常。
- 构造 10 分钟无数据间隔后离屏渲染，确认曲线与面积在该区间断开。
- Release 实际运行持续写入 `mem_pressure`，分钟表聚合值正确；进程稳定运行。
- 修复后再次通过 `swift build`、`swift build -c release`、`scripts/build-app.sh release` 和 `codesign --verify --deep --strict build/StatsBar.app`。
- 本轮重新清理构建，Debug/Release 均无 warning，打包与严格签名校验通过。
- AppleSMC 临时探针读到 CPU 集群最高温度 `97.6℃`；同一时刻 `swift-soc-metrics` 的均值 API 返回 `85.8℃`，确认最大值口径生效。
- 设置迁移探针确认：旧 Codable 快照缺省为 10 分钟、旧 `history.range.<metric>` key 被清理、新时间范围写入后可重新加载。
- 离屏渲染核对四张新布局卡片，确认 CPU 温度、User/System 双列、大数值、圆点图例和曲线均正常。
- 状态栏内存压力值复用弹窗同一 `SystemMetrics.memory.pressure` 数据源，构建通过与弹窗大数值保持一致。
- 无窗口菜单栏应用的系统 UI 自动化读取不稳定，四张卡片的真实鼠标 hover 仍需人工最终点验；代码路径、提示卡布局和格式化分支已通过编译与离屏渲染核对。

## 当前任务

在 `codex/Setting` 分支新增设置界面，将状态栏改为 CPU、内存、硬盘、网络四个独立图标，并支持按硬件配置详情区块。

## 设置与独立状态栏详情（2026-09-29）

### 功能

- 将原来的单一状态栏项和混合详情弹窗拆分为四个独立 `NSStatusItem`。
- CPU、内存、硬盘状态栏图标显示百分比，网络图标使用上下两行显示下载和上传速率。
- 每个图标左键打开对应详情 Popover，右键菜单可进入设置或退出。
- 新增侧边栏设置窗口，包含“通用、CPU、内存、硬盘、网络”。
- 通用设置支持启用或关闭各硬件图标、调整 `0–24pt` 额外图标间距并恢复默认值。
- CPU 详情区块：总览、逐核心使用率、Top10 CPU 进程。
- 内存详情区块：使用总览、内存分类、Top10 内存进程。
- 硬盘详情区块：容量使用率、读取速率、写入速率。
- 网络详情区块：下载速率、上传速率。
- 设置使用带版本号的 Codable 快照保存在 UserDefaults，修改后立即生效和持久化。
- 设置界面禁止关闭最后一个硬件图标，避免应用失去状态栏入口。
- 完全移除电池采样器、模型字段和电池界面。

### 实现方式

- 新增 `MonitorMetric`、`AppSettings`、`SettingsStore`，统一管理状态栏项目和详情配置。
- 新增 `ProcessSampler`，通过 `proc_listallpids`、`proc_pid_rusage` 和 `proc_name` 获取进程数据。
- 进程 CPU 使用相邻采样的用户态与系统态时间差计算，采用单核心 100% 口径。
- 进程内存排行使用 `ri_phys_footprint`，列表只读。
- 进程采样仅在 CPU 或内存详情需要 Top10 且 Popover 打开时启用，关闭后停止。
- 状态栏使用原生 `NSStatusBarButton.image` 和 `attributedTitle`，避免自定义子视图触发菜单栏 replicant 持续重绘。
- 网络状态栏仅显示箭头和速率，上传在上、下载在下；CPU、内存、硬盘三项显示图标和百分比，四项基础宽度统一为 `30pt`。
- 间距滑块变化时只更新现有 `NSStatusItem.length`，仅在启用项变化时重建图标。
- Top10 进程详情始终先显示最后一次缓存数据，打开详情后等待下一次有效 CPU 差分采样再无缝更新，不再显示“正在采样”。

### 遇到的问题

- 初始实现使用自定义 `NSStackView` 作为四个状态栏项内容，触发 AppKit 菜单栏 replicant 高频快照，运行 CPU 一度达到约 40%。
- 改为原生按钮图片和 attributed title 后，空闲 CPU 降至约 2–3%（四个独立菜单栏项合计）。
- 进程 CPU 初次实现把 `rusage` 时间字段误当作纳秒，单核满载测试显示为 `2.4%`；改用 `mach_timebase_info` 转换后恢复为约 `100%`。

### 验证

- `swift build`：通过，无编译警告。
- `swift build -c release`：通过。
- `scripts/build-app.sh release`：通过，并完成 ad-hoc 签名。
- `codesign --verify --deep --strict build/StatsBar.app`：通过。
- 临时进程采样探针：首次采样返回等待状态，第二次返回 780 余个进程，CPU 与内存排序正常。
- 单核 `yes` 压力测试：ProcessSampler 报告约 `99.9%`，符合单核心 100% 口径。
- 临时设置存储探针：默认值、最后一图标保护、间距上限、持久化重载与恢复默认值均通过。
- 离屏渲染检查：设置窗口为 `640 × 480`，CPU 详情约 `420 × 653`，未发现固定宽度裁切。
- 紧凑状态栏离屏渲染确认四项 `30pt` 基础宽度下内容缩放后仍完整显示，网络上传、下载两行上下排列且整体垂直居中。
- 进程缓存探针确认启动后已有旧数据缓存，打开 Top10 时不会先清空，下一次有效 CPU 差分采样后才更新。
- Release 应用实际启动后进程稳定，状态栏采样持续更新。

## 应用图标

- 保留源文件 `Resources/icon001.png`，尺寸为 `1024 x 1024`、PNG 格式。
- 在 `Resources/Info.plist` 中增加 `CFBundleIconFile = AppIcon`。
- 打包脚本自动通过 `sips` 生成 16、32、128、256、512、1024 像素图标集。
- 打包脚本通过 `iconutil` 生成 `Contents/Resources/AppIcon.icns` 并纳入代码签名。
- 后续替换 `Resources/icon001.png` 后重新运行打包脚本即可更新应用图标。

## 状态栏显示优化

- 状态栏标题由普通 `button.title` 改为 `NSAttributedString`。
- 状态栏标题改为 AppKit `NSStackView` 组件，不再使用单一 attributed title 统一字体。
- CPU、内存、磁盘分别使用 `cpu`、`memorychip`、`internaldrive` SF Symbols 图标。
- 图标使用 11pt Symbol Configuration，视图尺寸为 `13 x 13pt`，并设置 `isTemplate = true`。
- 图标与数值间距为 `3pt`，每个指标组件固定宽度 `54pt`。
- CPU、内存、磁盘数值独立使用 12pt `monospacedDigitSystemFont`。
- 网络上传、下载独立包装为垂直 `NSStackView`，仅该组件使用 9pt 等宽数字字体和 `58pt` 固定宽度。
- 外层水平 `NSStackView` 使用 `.centerY`，使单行 C/M/D 与双行网络组件中轴线严格垂直居中。
- 将 `NSStatusItem.length` 固定为 `260pt`，不再使用 `variableLength` 自动重算整体宽度。
- 固定格式为：
  - CPU、内存、磁盘：`C: 11%  M: 60%  D: 77%`
  - 网络组件第一行：`↑ 1.0 K/s`
  - 网络组件第二行：`↓ 0.0 K/s`
- 标签和 `NSStackView` 均重写 `hitTest` 返回 `nil`，确保点击状态栏任意文字区域仍能打开 Popover。
- 状态栏不再显示独立图标，使用 `C/M/D` 和上传下载箭头直接表达指标，减少菜单栏占用。
- 网速新增 `statusRate` 格式：
  - 固定保留 1 位小数。
  - 单位始终使用单字符 `K/M/G/T/P`，避免单位变化导致列宽抖动。
  - `0 B/s` 显示为 `0.0 K/s`。
- 百分比统一使用 POSIX locale，避免系统区域格式改变数字宽度。
- 状态栏 ToolTip 和 Accessibility Value 同步显示完整指标文本。

## 本轮修改

- 修正状态栏 Popover 锚点：
  - 根据 `NSStatusBarButton.isFlipped` 选择视觉底边对应的 preferred edge。
  - 锚点矩形保持在按钮可见区域内，箭头横向对准状态栏图标中心。
  - Popover 内容顶部与 StatusItem 底边实测间距约 13.5pt，箭头尖端位于按钮底边。
- 将单一长列表改为 CPU、内存、磁盘、网络、电池五张独立卡片：
  - 卡片使用 `Color.white.opacity(0.06)` 背景、10pt 连续圆角和 12pt 内边距。
  - 二级标签使用 11pt secondary，动态数值使用 13pt semibold primary 并启用 `.monospacedDigit()`。
- CPU 核心网格改为 5 列，10 核心稳定排成 2 行。
- 内存增加活跃、联动、压缩、空闲四段彩色组建，并保留 4 列等宽指标。
- 磁盘速率改为“读 R:”和“写 W:”，网络速率改为“下载 D:”和“上传 U:”，避免语义混淆。
- 使用 `NSHostingController.sizingOptions = [.preferredContentSize]` 让 Popover 跟随 SwiftUI 内容尺寸。

## 遇到的问题

- `NSStatusBarButton` 的 flipped 坐标系使原来的 `.minY` 指向视觉顶边，导致 Popover 向上覆盖菜单栏。
- 在 `NSPopover.show` 前设置 `positioningRect` 会触发 `window must exist` 异常，已移除重复赋值，仅在 `show` 时传入锚点矩形。
- 位于按钮底边外部的 1pt 矩形会被 AppKit 视为不可见，导致 `show` 被忽略；现改为放在底边内侧 1pt。

## 本次修改

- 建立 Swift Package 可执行工程，最低支持 macOS 13。
- 使用 AppKit `NSStatusItem` 创建常驻菜单栏入口，使用 SwiftUI 展示详情弹窗。
- 实现每秒后台采样：
  - CPU 总体及逐核心利用率（Mach `host_processor_info`）。
  - 内存总量与活跃、联动、压缩、空闲内存（`host_statistics64`、`sysctlbyname`）。
  - 根卷容量及磁盘读写速率（Foundation 资源 API、IOKit）。
  - 网络上下行速率（`getifaddrs`）。
- 温度采样器通过 AppleSMC 私有用户客户端读取 CPU 集群最高温度；风扇读取仍返回不可用。
- 增加 `.app` 打包脚本，启用 `LSUIElement` 并保持 App Sandbox 关闭。

## 已知限制

- CPU 温度依赖私有 `AppleSMC` 用户客户端及 `Tp*` / `Te*` key 约定，macOS 或芯片变更后可能只能显示 `--`；不读取风扇或 GPU 温度。
- 进程列表不提供结束进程、提权、按应用聚合、逐进程磁盘 I/O 或网络流量排行。
- 独立状态栏图标使用 macOS 原生最小间距，设置中的 `0pt` 表示不增加额外间距。
- Swift Package 运行产物不是 Xcode GUI 工程；可通过仓库内脚本生成标准 `.app`。

## 验证

- `swift build`：通过，无编译警告。
- `swift build -c release`：通过。
- `scripts/build-app.sh release`：通过，生成最终 `build/StatsBar.app`。
- `plutil -p build/StatsBar.app/Contents/Info.plist`：确认 `LSUIElement` 为 `true`。
- 打包后确认 `Contents/Resources/AppIcon.icns` 已生成，大小约 1.4 MB。
- `plutil -extract CFBundleIconFile raw`：返回 `AppIcon`。
- `codesign --verify --deep --strict`：通过，图标资源已包含在签名内。
- `codesign -dv --verbose=4 build/StatsBar.app`：确认 ad-hoc 签名有效。
- 实际启动 Release 版后进程稳定运行，CPU 约 0.4%，常驻内存约 57 MB。
- 状态栏重构后的 Release 版持续运行，`top` 实时采样 CPU 约 1.6%，常驻内存约 14 MB。
- 12pt 指标最大宽度约 `51pt`，9pt 网速最大宽度约 `54pt`；固定 `260pt` 外框可容纳组件、8pt 间距和按钮边距。
- `swift build` 与 `scripts/build-app.sh release` 均通过。
- 临时几何探针实测：StatusItem 底边 `y=1082`，Popover 窗口顶部 `y=1082`，箭头区域高约 13.5pt，内容顶部与 StatusItem 底边间距约 13.5pt。
- 应用内离屏渲染 `720 x 1399` 面板截图，确认五张卡片、CPU 5 列 2 行、内存 4 列指标及磁盘/网络速率布局无裁切。
- 所有临时测试参数、几何输出和截图钩子均已移除。

## GitHub 私人仓库接入

- 使用 GitHub CLI 登录个人账号 `Slade-2`，Git 协议为 HTTPS。
- 为 Swift Package 新增 `.gitignore`，排除 `.DS_Store`、`.build/`、`build/`、`.swiftpm/`、`DerivedData/` 和 Xcode 用户状态文件。
- 新增 `README.md`，记录环境要求、构建命令和 `.app` 打包命令。
- 在仓库内使用 GitHub noreply 邮箱配置提交身份，不修改全局 Git 身份。
- 创建 `main` 分支和初始提交，并推送到私人仓库 `StatsBar`。

## 内置径向启动器（2026-10-04，分支 codex/radial-launcher）

### 功能

- 以 QuickRing（MIT）为底子移植圆环菜单，语义改为启动器：启动器条目由用户固定，不再列出正在运行的应用。
- 按住 ⌥Tab 在鼠标位置弹出 3000×3000 的 borderless、nonactivating Panel，`.popUpMenu` level，`orderFrontRegardless`；悬停扇形高亮并在中央显示图标与名称，松开后启动 hovered 条目，无 hover 时直接隐藏。
- 数据模型 `PinnedLaunchItem`（`id: UUID`、`name`、`kind`）支持 `.app(bookmark: Data)` 与 `.web(url: URL)`；应用用 security-scoped bookmark 保存，移动或改名后仍可启动，图标运行时通过 `NSWorkspace.icon(forFile:)` 获取；网页使用系统 globe 图标。
- 启动逻辑：应用走 `NSWorkspace.openApplication`（启动前 `startAccessingSecurityScopedResource`），网页走 `NSWorkspace.open(url)`。
- `AppSettings` 新增 `radialLauncher: { enabled, pinnedItems }`，schema 版本 1 → 2，旧数据迁移为 `enabled: true`、空列表并回写新版本；条目上限 12，超出在 `normalized()` 截断。
- 设置新增“径向菜单”区：总开关、条目列表（图标、内联改名、删除、路径/URL 副标题）、`添加应用`（NSOpenPanel 从 /Applications 选择 .app）、`添加网页`（名称 + URL sheet，缺 scheme 自动补 `https://`）、`n/12` 计数与满额禁用。
- 热键 v1 固定 ⌥Tab，不做自定义；设置开关切换时立即注册或注销 Carbon 热键，未申请辅助功能权限。

### 实现方式

- 新增 `Sources/StatsBar/Launcher/`：`RadialLauncherMath.swift`（QuickRingMath 改名，含 `PieSliceShape`）、`RadialLauncherPanel.swift`（`RadialLauncherPanel` / `RadialLauncherPanelController`）、`RadialLauncherMenuView.swift`（`onContinuousHover` + `activeIndex`，outerRadius 传 9999 实现无限追踪）、`RadialLauncherStore.swift`（`@Published` pinned 条目与 `hoveredItem`、图标解析与启动逻辑）、`PinnedLaunchItem.swift`。
- 不复制 QuickRingApp：热键注册放进现有 `AppDelegate`，通过 `settingsStore.$settings.map(\.radialLauncher.enabled)` 订阅开关，`HotKey(key: .tab, modifiers: [.option])` 的 keyDown → show、keyUp → 启动并隐藏；Carbon 回调在主线程，使用 `MainActor.assumeIsolated` 进入主 actor。
- `Package.swift` 最低版本升到 macOS 14（`.onContinuousHover` 要求），新增依赖 `soffes/HotKey` 0.2.1（`Package.resolved` 一并提交）。
- 每次 `show()` 先 `store.refresh()` 从设置重读 pinned 列表，空列表时环内显示“去设置里添加应用/网页”。

### 遇到的问题

- 平台最低版本升到 14 后，`HistoryOverviewCard` 原有的 `onChange(of:perform:)` 与 `ChartProxy.plotAreaFrame` 变成弃用 API，产生编译警告；改为双参数 `onChange` 与 `plotFrame`（可选锚点，空值时不渲染 hover 层），恢复零警告。
- 委派的环 UI 子代理首次执行被中断且未落盘文件，改由主代理直接实现该三个文件；设置页子代理按接口独立完成并通过构建。

### 验证

- `swift package clean && swift build`：通过，无 warning；`swift build -c release`：通过。
- `scripts/build-app.sh release`：通过；`codesign --verify --deep --strict build/StatsBar.app`：通过；`LSMinimumSystemVersion = 14.0`。
- 设置迁移探针：v1 旧快照解码后 `radialLauncher.enabled == true`、列表为空、旧字段保留，并回写 version 2；`PinnedLaunchItem` 关联值枚举 Codable 往返一致；15 条归一化截断到 12 且顺序保持；损坏数据回退默认值。
- bookmark 探针（/Applications/AlDente.app）：security-scoped bookmark 创建、解析回原路径、`startAccessingSecurityScopedResource` 返回 true、图标与 bundle 可读。
- 扇形数学探针：4/12 分片下 12 点方向为 index 0、顺时针递增、边界与中心空洞判定正确，且与 `getSliceMath` 绘制角度一致。
- 离屏渲染核对：空态提示文案、两条目 + hover 蓝色高亮 + 中央预览、设置页布局（开关、条目行、添加按钮、`2/12` 计数）均正常。
- 新构建二进制启动冒烟测试 8 秒存活、无错误输出后退出；已被用户占用运行的旧实例未受影响。
- 未自动化验证：真机按住 ⌥Tab 弹出、hover 追踪与松手启动需要人工点验（Carbon 热键 + 无窗口 Panel 无法脚本化）。

## 径向启动器自定义全局热键（2026-10-04，分支 codex/radial-launcher）

### 功能

- `RadialLauncherSettings` 新增 `hotkey: HotkeyConfig`，默认 ⌘`；`HotkeyConfig` 保存 Carbon 键码、Carbon 修饰位与显示文本，可 Codable 持久化。
- 设置页“径向菜单”新增“启动快捷键”一行：按钮显示当前快捷键，点击进入录制态并显示“请按下快捷键…（Esc 取消）”，Esc 取消，按其他键立即保存并重注册。
- 录制用 `NSEvent.addLocalMonitorForEvents(matching: .keyDown)`，事件一律 `return nil` 吞掉；离开设置分区时自动移除监视器。
- 硬校验：无修饰键（纯单键）拒收并提示需至少一个修饰键；缺少 ⌘/⌃ 的纯 Option/Shift 组合拒收并提示“macOS Sequoia 起，纯 Option/Shift 的全局热键在其他应用内无效”。拒绝时保持录制态，可继续按其他键。
- 弱提示（接受但显示橙色小字）：⌘Tab、⌘Space、⌃Tab。
- displayString 生成：按 ⌃⌥⇧⌘ 顺序拼修饰键 + `charactersIgnoringModifiers`；Tab/Space/方向键/F1–F12 等特殊键用固定名称，取不到字符时回退 `按键#keyCode`。
- 热键改动立即生效（旧 HotKey 实例释放即 unregister，新实例注册），重启后从 AppSettings 恢复。

### 实现方式

- 新增 `Sources/StatsBar/Launcher/HotkeyConfig.swift`：模型 + `from(event:)`、`carbonModifiers(from:)`、`displayString`、`isCancelKey`、`rejectionMessage`、`conflictWarning`，修饰位全部用 Carbon 的 `cmdKey` / `optionKey` / `controlKey` / `shiftKey` 常量，键码用 `kVK_*` 常量。
- `RadialLauncherSettings` 改为手写 `init(from:)`，`hotkey` 用 `decodeIfPresent` 回退默认值；`SettingsStore.schemaVersion` 2 → 3，旧快照迁移后回写新版本。
- `AppDelegate` 订阅 `settingsStore.$settings.map(\.radialLauncher)`（`removeDuplicates`）：关闭时清空 HotKey 并隐藏面板，开启且配置变化时调用 `applyHotkey(_:)`，直接 `hotKey = HotKey(carbonKeyCode:carbonModifiers:)` 赋新实例，keyDown/keyUp 回调保持不变。

### 遇到的问题

- 修饰位常量只有 Carbon 提供，`NSEvent.ModifierFlags` 需要显式映射，集中在 `HotkeyConfig.carbonModifiers(from:)`，避免散落手写数字。

### 验证

- `swift package clean && swift build`、`swift build -c release`：通过，无 warning。
- `scripts/build-app.sh release` + `codesign --verify --deep --strict`：通过。
- 探针（合成 `NSEvent.keyEvent`）：⌃⌥T → keyCode 17、修饰位 `controlKey|optionKey`、显示 “⌃⌥T”、接受且无警告；⌥Tab 被拒并给出 Sequoia 文案；无修饰键的 Tab 被拒且提示修饰键；⌘Tab / ⌘Space / ⌃Tab 均产生弱警告；四修饰键顺序为 ⌃⌥⇧⌘；未知键回退 `⌘按键#200`；Tab/Space 显示为 ⇥ / Space；Esc 识别为取消键。
- 迁移探针：v1（无 radialLauncher）与 v2（有 radialLauncher 无 hotkey）快照均填充默认 ⌘`（keyCode 50、cmdKey），并回写 version 3；`HotkeyConfig` 与 `RadialLauncherSettings` Codable 往返一致。
- 离屏渲染：设置页“启动快捷键”分组显示当前 ⌃⌥T，布局与原有分组一致。
- 未自动化验证：真机录制 ⌃⌥T 后老热键失效、新热键在各应用内触发、重启后保持，需要人工点验；另外录制“当前正在生效的那个组合”时会被 Carbon 先截获（系统不会把该按键交给 local monitor），可先换一个组合再录回。真机 ⌥Tab 弹出/hover/松手启动仍待人工点验。
- 用户真机点验通过后，本轮提交已推送到远端 `origin/codex/radial-launcher`。
- 2026-10-06 用户确认可合并，将 `codex/radial-launcher` 合并回 `main` 并推送；`main` 合入前的内存压力修复（`2a5c54f`）保持不变。

## 拉取最新代码并重新打包运行（2026-10-06）

- 拉取 `origin/main`：执行 `git pull --ff-only origin main`，远端已是最新提交 `b86c632`，无新增代码；拉取前工作区干净。
- 本地打包：执行 `bash scripts/build-app.sh release`，成功生成 `build/StatsBar.app`，`codesign --verify --deep --strict` 通过。
- 重新运行：结束旧进程 PID `91609`，启动新构建 PID `92920`；启动后进程持续存活并正常提供菜单栏功能。
- 本轮只执行拉取、Release 打包和进程替换，未修改业务代码。

## 径向菜单网页书签图标（2026-10-06，分支 codex/radial-launcher）

### 功能

- `PinnedLaunchItem` 新增可选 `customIconName: String?`，沿用现有 Codable 快照；旧快照缺少该字段时解码为 `nil`，无需迁移版本。
- 新增 `LauncherIconStore`：自动 favicon 缓存位于 `~/Library/Application Support/StatsBar/icons/favicons/<safe-host>.png`，自定义图标位于 `~/Library/Application Support/StatsBar/icons/custom/<item-id>.png`；host 小写并替换非 ASCII 字母数字、点、连字符、下划线。
- 新增 `FaviconService`：URLSession 以桌面浏览器 User-Agent、10 秒超时抓取页面；按 `apple-touch-icon`（多个 sizes 取最大）、`rel=icon`（跳过 SVG）、`{scheme}://{host}/favicon.ico` 的优先级解析和下载，相对 href 按页面 URL 解析，校验为有效 NSImage 后转 PNG 原子写入；同 host 请求合并，失败静默。
- 设置页 URL 条目显示当前图标缩略图，新增内联网址编辑、`自定图标…`、`恢复自动`；添加或修改网址后后台刷新 favicon，失败显示灰色“未获取到图标”，自定图标保存后立即覆盖显示，删除条目或恢复默认值时清理自定义图标文件。
- 圆环渲染统一使用 favicon 缓存或自定义 PNG，优先级为自定义 > favicon > 默认 globe；网页图标按尺寸做连续圆角裁剪，应用图标保持原系统形状。每次弹出圆环重新解析磁盘图标，确保设置中的覆盖立即生效。

### 实现方式

- favicon 的网络、HTML 解析和 PNG 转换在 `Task.detached(priority: .utility)` 后台执行；设置页 `Task`/`taskGroup` 只负责并发发起和主线程更新状态。
- HTML 使用 `NSRegularExpression` 解析 `<link>` 标签及属性，避免引入第三方依赖；候选 URL 去重后逐个尝试，全部失败返回 `false`，缓存文件在重启后直接读取。
- 自定图标使用 `NSOpenPanel`（`.image`）读取，经 `NSImage`、`TIFF`、`NSBitmapImageRep` 转 PNG；`customIconName` 只作为启用标记，实际文件名始终由 item UUID 推导。

### 遇到的问题

- 初次探针对相对 `href` 的预期写错，实际按页面 URL 正确解析为 `/news/touch-180.png`；修正探针后确认逻辑无问题。
- 并行子代理曾直接改动设置页和圆环缓存，已中断代理并人工逐段审查；新增的 URL 内联编辑正好补齐“修改 URL 后重新获取”，予以保留。

### 验证

- `swift package clean && swift build`：通过，无 warning；`swift build -c release`：通过，无 warning。
- `scripts/build-app.sh release`：通过；`codesign --verify --deep --strict build/StatsBar.app`：通过；`LSUIElement = true`、`LSMinimumSystemVersion = 14.0`。
- 独立 favicon 探针：验证 apple 多尺寸取最大、apple 优先于普通 icon、跳过 SVG、相对/协议相对 href、fallback；真实抓取 `www.apple.com`、`www.wikipedia.org` 并生成可读取 PNG；`nonexistent.invalid` 静默返回 false；自定义 PNG 覆盖、删除后回退、旧 JSON 缺字段解码均通过。
- 圆环 store 探针：缓存 favicon → 保存自定图标 → `refresh()` 后图标变化 → 删除自定义并刷新 → 精确回到 favicon，确认缓存失效和优先级正确。
- Release `.app` 启动冒烟：签名进程稳定运行；稳态 `phys_footprint` 约 41 MB、CPU 约 2.3%，峰值约 102 MB 后回落，无持续增长。
- 未自动化验证：设置窗口行的实际鼠标布局、NSOpenPanel 人工选图后的真实圆环视觉，以及断网重启后从磁盘读取 favicon 的人工点验；代码路径、缓存文件和圆环 store 行为已用探针覆盖。

## GPU 监控与 CPU+GPU 合并状态栏项（2026-10-07，分支 codex/gpu-monitor）

### 功能

- 状态栏 CPU 项改为合并显示 `[cpu 图标] CPU%  GPU%`（CPU 值在前、GPU 值在后，中间恰好两个空格），ToolTip 与 Accessibility Value 同为 `CPU 23% / GPU 45%`；内存、硬盘、网络项宽度仍为 30pt，CPU 开关继续控制该合并项并保留“不能关闭最后一个硬件图标”保护。
- 引入 `goodolclint/swift-soc-metrics` 0.4.0（MIT）：GPU 使用率取 active residency（0–100%），同一次采样取 GPU die 温度、GPU 有效频率与 CPU P 集群频率；每 5 秒采样一次（与 CPU 温度同节奏），任一项读不到即显示 `--`，Intel/不可用环境不崩溃。
- 历史库新增 `gpu` 列（`samples` 与 `samples_minute`，只存使用率），旧库通过 `ALTER TABLE` 自动补列。
- CPU 弹窗新增两张卡片并以圆环卡打头：圆环卡为 CPU/GPU 两个 110pt 圆环（底环 white 0.12、进度弧 #0A84FF、线宽 10pt、round caps、顶部起画），环心三行 = 标签（secondary 小字）/温度（primary 大号加粗，如 `45°`）/频率（secondary，如 `3.28GHz`；CPU 取 P 集群）；GPU 历史曲线卡位于 CPU 历史卡之后，大数值为 GPU 使用率，副指标 `45° · 0.81GHz`，单线面积图、Y 轴 0–100、跟随全局时间范围。
- 硬盘弹窗新增 “Top10 磁盘进程”（列：进程 / PID / 读 / 写，按读+写排序）；网络弹窗新增 “Top10 网络进程”（列：进程 / PID / 下载 / 上传，按下载+上传排序）。
- 磁盘速率仅在磁盘弹窗打开时采样（沿用现有 gating）；nettop 子进程仅在网络弹窗打开时启动，弹窗关闭/切换/退出应用时终止，无残留。

### 实现方式

- 新增 `Sources/StatsBar/Samplers/GPUSampler.swift`：IOReport/SMC 采样跑在私有串行队列，5 秒定时、1 秒测量窗口；`sample()` 只读取锁保护的缓存快照、立即返回，因此不阻塞 SystemMonitor 的 1 秒采样队列。P 集群频率优先取键名含 `PCPU` 的簇均值（实测本机键为 `ECPU`/`PCPU`），无匹配时回退到非 `ECPU` 簇。`SystemMonitor` 沿用现有 5 秒 gate，把 `gpuSnapshot` 与 `cpuPClusterFrequencyMHz` 并入 `SystemMetrics`。
- 状态栏合并项：`cpuStatusImage` 按 `"cpu  gpu"` 单串绘制（保证恰好两个空格），位图宽度与项宽统一取 12pt `monospacedDigit` 下最大文本 `100%  100%` 的测量值（文本 76.2pt + 图标 13pt + 间距 3pt = 93pt），宽度恒定不随数值抖动，最大值不裁切不缩放。
- 新增 `Sources/StatsBar/Samplers/NetworkProcessSampler.swift`：`/usr/bin/nettop -P -x -n -l 0 -s 1 -J bytes_in,bytes_out` 子进程流式输出，Pipe + readabilityHandler 按行拆包；每块以 header 行（`bytes_in/bytes_out`）为界，取块内 `name.pid` 行的累计字节与上一块差分除以实际 elapsed 得速率，按块重建列表以自动移除已退出进程；`stop()` 置空 handler → SIGTERM → 500ms 后仍在则 SIGKILL，并清空状态、回调空列表。回调切回主队列。
- `HistoryStore`：`SampleRecord`/`insert`/`aggregateSamples`/`value(for:)` 全链路加入 `gpu`（percent 0–100）；`createSchema` 建表即含该列，`ensureColumn("gpu REAL", ...)` 负责旧库 `ALTER TABLE` 迁移。`HistoryMetric` 新增 `.gpu`，`HistoryOverviewCard` 抽出 `HistoryCardMetric`（cpu/gpu/memory/disk/network）以复用同一图表实现，GPU 卡副指标走新增的 `ByteFormatting.temperature/frequency`。
- 新增 `Sources/StatsBar/UI/RingGaugeCard.swift`：与其它卡片一致的容器（white 0.06、10pt 圆角、12pt 内边距），两个 `RingGauge`（trim + `rotationEffect(-90°)`），环心三行文本。
- `ProcessSampler`：`CPUState` 增记 `ri_diskio_bytesread/byteswritten`，与 CPU 同口径相邻差分（`processStartTime` 变化或首见时记 0、防回绕），补齐 `ProcessUsage` 新字段。`StatusItemController.updateProcessSampling` 对 `.disk` 打开进程采样、对 `.network` 启停 nettop，`stopDetailSampling()` 统一收尾。
- 新增设置项：无。CPU 开关即合并项开关；磁盘/网络 Top10 卡片常驻各自弹窗，不新增开关。

### 遇到的问题

- nettop 的 usable 组合与直觉不同：`-P`（仅每进程汇总）与 `-J` 列选择在 CSV 模式（`-L`）下组合会输出空；实测确认 `-P -x -n -l 0 -s 1 -J bytes_in,bytes_out`（不带 `-L` 的日志模式）输出 `time/name.pid + bytes_in bytes_out` 的定宽文本、每秒一块且每块带 header，故解析改为按空白分词、以 header 行分块。计数为进程启动以来累计值，实测限速下载 5s 差分≈1.0MB（与 200KB/s 限速吻合）。
- 合并项宽度与需求中“约 50–70pt”的估计冲突：12pt monospacedDigit 下最大值文本 `100%  100%` 占 76.2pt，加图标后最少 93pt，无法同时满足 12pt 字体与 ≤70pt。按硬性验证项优先“最大数值不裁切”，项宽取测量值 93pt 并在 agent.md 记录该假设。
- GPU 温度/频率与使用率来自不同子系统（SMC 与 IOReport）：`GPUSampler.readSample()` 在整轮全 nil 时保留上一轮读数而不是覆盖为全 `--`。
- 并行子代理协作期间出现过采样器文件缺失导致的中间态编译失败与一次 nettop 残留误报（来自另一个子代理的并发自测进程），均以外层进程（父 PID）核对排除。
- 空闲 CPU 复核时先出现“新构建 4.2–6.7% vs 基线 2.2%”的假回归：原因是两次测量启动方式不同（基线用裸二进制直跑，新构建用 `open` 启动 .app）。改成同方式对照后消除：直跑 2.2% → 2.3%，`open` 启动 5.2% → 4.4%，本轮改动未带来常驻 CPU/内存增长。`open` 启动比裸二进制多约 2% 属启动上下文差异（LaunchServices 环境，`MallocNanoZone=0` 等），与本轮改动无关。
- 临时验证钩子（`DevCardRender` 离屏渲染 harness、CPU 回归排查用的 `STATSBAR_DEBUG_*` 开关）已在交付前全部删除，最终源码不含任何调试开关。

### 验证

- `swift package clean && swift build`：通过，无 warning；`swift build -c release`：通过，无 warning。
- `scripts/build-app.sh release`：通过；`codesign --verify --deep --strict build/StatsBar.app`：通过。
- GPUSampler 独立 probe（编译真实源文件 + 探针）：`sample()` 首次返回 nil，之后每 5s 更新；实测 usage 21–31%、GPU 温度 54–77℃、GPU 338MHz、P 集群 3.8–4.5GHz，读取延迟 0.000s（非阻塞）。
- GPU 数据源负载响应（同源 asmetrics CLI，本机 M4）：空载 `gpu_mhz=338 / active=46% / gpu_temp=56.9℃ / pkg=0.55W`；Metal compute 负载（12s、约 5059 次 command buffer）期间 `gpu_mhz=1469 / active=100% / gpu_temp=63.9℃ / pkg=5.12W`，频率与占用随负载单调上升，量级与 powermetrics 口径一致。
- 离屏渲染（临时 DevCardRender harness，交付前已移除）：CPU 弹窗自上而下为圆环卡（CPU 53%/4.46GHz、GPU 36%/0.34GHz、弧长与使用率一致）→ CPU 曲线卡 → GPU 曲线卡（副指标 `71° · 0.34GHz`）→ 核心使用率 → Top10 CPU；磁盘弹窗为硬盘曲线 + Top10 磁盘（ChatGPT 写 4.17MB/s 居首，按读+写排序）；网络弹窗为网络曲线 + Top10 网络（codex 下载 89.3KB/s 居首，按下载+上传排序）。
- 菜单栏合并项离屏渲染（最终两空格实现，4× 放大三组样本）：`100%  100%` 位图 93×16pt、与项宽 93pt 一致且不裁切不缩放；`23%  45%`、`5%  100%` 均按“CPU 值 + 两个空格 + GPU 值”绘制；内存/网络项宽度仍为 30pt；Accessibility Value 为 `CPU 23% / GPU 45%`。
- 历史库迁移 probe：旧 schema（无 `gpu` 列）打开后自动 `ALTER TABLE` 给 `samples`/`samples_minute` 补 `gpu REAL`，写入 `usage=0.42` 的记录后 `fetch(.gpu)` 返回 42.0；真实库中两表已有 `gpu` 列并有 1166 条非空 GPU 记录（最高 54.8%）。
- nettop 生命周期 probe（直接编译真实 sampler）：采样中 `pgrep -P <pid>` 可见 `nettop` 子进程 → `stop()` 后子进程为空且列表回调清空 → 重复 `stop()` / 再次 `start()`+`stop()` 均无残留；应用运行且弹窗关闭时全机 `nettop` 进程数为 0。
- 常驻资源同口径对照（同机、同一时段各 45–50s）：裸二进制直跑 基线 2.2% → 本轮 2.3%；`open` 启动 .app 基线 5.2% → 本轮 4.4%；RSS 基线约 98MB、本轮约 102MB。弹窗关闭时无 nettop 子进程，未观察到常驻 CPU/内存增长。
- 未自动化验证：GPU 数值/温度与 iStat Menus 的逐项人工对照（数据源同为 IOReport + SMC，温度口径为 `Tg*` 传感器均值，已做空载/负载量级核对）；真机点开菜单栏项与弹窗的鼠标交互、hover 视觉仍建议人工点验一次。

## 状态栏合并项收窄、网络 Top10 缓存与卡片开关/排序（2026-10-07，分支 codex/gpu-monitor）

### 功能

- CPU+GPU 合并项宽度从按最大值实测的 93pt 改为固定 `NSStatusItem.length = 50pt`，用户设置的图标间距照常叠加（本机间距 12pt，实际 62pt）；12pt 位图交由状态栏按钮等比缩小到项宽，常用数值与 `100%  100%` 都完整显示、无裁切，有效字号约 6.5pt。
- 网络 Top10“缓存优先”：打开弹窗先渲染内存中的上次快照并显示 subtle 的“更新中…”，首个 live 采样到达后无缝替换；快照（按下载+上传排序取前 20）持久化到 UserDefaults，冷启动后首次打开即可显示；nettop 仍仅弹窗打开时启动、关闭即 kill。
- 每张卡片独立开关：CPU（圆环卡片 / CPU 历史曲线 / GPU 历史曲线 / 核心使用率 / Top10 CPU 进程）、内存（历史曲线 / 内存分类 / Top10 内存进程）、硬盘（历史曲线 / Top10 磁盘进程）、网络（历史曲线 / Top10 网络进程）；每个弹窗至少保留一张可见卡片，最后一张可见卡片的开关置灰。
- 设置各指标分区改为同一份“卡片列表”承载开关与排序：每行 = 卡片名 + ↑/↓ + Switch，顶/底端箭头置灰；行顺序即弹窗卡片顺序，弹窗跳过隐藏卡片。

### 实现方式

- 新增 `Sources/StatsBar/Models/DetailCards.swift`：`DetailCard` 协议（`CaseIterable + Identifiable + RawRepresentable<String>`）、四个卡片枚举、`CardPreference`（id + visible）与泛型 `CardPreferences`（`visibleCards`/`setVisible`/`move`/`normalize`；normalize 负责补全新卡片、去重、保证至少一张可见）。
- 四个 `*DetailSettings` 只存储 `cards`，手写 `init(from:)` 兼容 v3 的旧字段（CPU `showOverview` 同时映射 CPU/GPU 两张历史卡、`showCores`/`showTopProcesses` 各映射一张；内存 `showBreakdown`；硬盘/网络更早的 `showCapacity/showReadRate/showWriteRate`、`showDownloadRate/showUploadRate` 映射历史卡）；`SettingsStore.schemaVersion` 3 → 4，新增泛型 `updateCards(_:_:)`，`AppSettings.normalized()` 统一 normalize 四组卡片。
- `SettingsView` 四个分区改用 `detailCardList`/`detailCardRow`（名称 + ↑/↓ + Switch，`canHide` 为假时开关禁用）。
- `MetricDetailView` 按 `settings.<metric>.cards.visibleCards` 顺序 `ForEach` 渲染并跳过隐藏卡片；`StatusItemController.updateProcessSampling` 改为按卡片可见性 gating：隐藏 Top10 卡片时不再采样进程、也不再启动 nettop。
- 新增 `Sources/StatsBar/Store/NetworkProcessCache.swift`：UserDefaults 存 Top20（2 秒节流 + `flush()`），`SystemMonitor` 冷启动载入缓存、新增 `networkProcessesAreLive` 标记 live 状态，停止采样时保留快照只把 live 置回 false。
- `StatusItemController.statusContentWidth(.cpu)` 固定返回 50pt（合并项位图仍按 12pt 最大值绘制，供按钮等比缩放）。

### 遇到的问题

- 状态栏按钮无法离屏截图：`NSStatusBarButton.cacheDisplay` 与其所在 window 的 contentView 截图均返回空白，改为打印真实几何（button 50×22、图片 93×16、`imageScaling = .scaleProportionallyDown`）并用等比缩放预览渲染核对；50pt 缩放系数 0.54、62pt 为 0.67。
- 50pt 下 12pt 字号必然缩到约 6.5pt：用户给出的常用样例（`26%  20%`、`5%  100%`）在 12pt 下文本本身就有约 60–61pt 宽，加图标后约 77pt，50pt 内只能等比缩小（不裁切）；如希望字号更大，只能去掉图标/百分号或放宽宽度，已记录为待用户决定的取舍。

### 验证

- `swift package clean && swift build`、`swift build -c release`：通过，0 warning；`scripts/build-app.sh release` + `codesign --verify --deep --strict`：通过。
- 迁移探针（真实 `SettingsStore` + 独立 UserDefaults 域）：v3 快照 `cpu{showOverview:false,showCores:true,showTopProcesses:false}` → v4 `["ring","cores"]`；`memory{showOverview:true,showBreakdown:false,showTopProcesses:true}` → `["history","topProcesses"]`；`disk{showOverview:false}` → `["topProcesses"]`；`network{showOverview:true}` → `["history","topProcesses"]`；`iconSpacing`/时间范围保留，persistedVersion=4。
- 卡片规则探针：隐藏到只剩一张时再次隐藏被拒绝（仍为 `["cpuHistory"]`）；顶部 ↑ 无效果、↓ 生效；重新打开可见性计数恢复。
- 网络缓存探针：写入后从 UserDefaults 重新加载一致；冷启动 `networkProcesses.count=2`、`live=false`。
- 网络缓存集成探针（真实 `SystemMonitor` + nettop）：开始前 0 行/未 live/缓存为空；7 秒后 30 行、`live=true`、缓存 20 条（CodexPlusPlus 等按总量排序）；停止后保留 30 行、`live=false`、缓存仍在，且全机无 nettop 残留。
- 离屏渲染：自定义顺序（GPU 历史置顶、圆环隐藏）的 CPU 弹窗按序渲染并跳过隐藏卡；内存（隐藏分类）、硬盘（仅 Top10 磁盘）、网络（缓存行 + 右上角“更新中…”）均正常；设置页 CPU 分区显示卡片名/↑↓/开关，隐藏卡的开关为关。
- 50pt 合并项：等比缩放预览下 `26%  20%`、`5%  100%`、`100%  100%` 在 50pt 与 62pt 两档均完整显示、无裁切（缩放系数 0.54 / 0.67）。
- 真实用户设置迁移：本机 `com.example.StatsBar` 快照已从 v3 升到 v4（`iconSpacing = 12` 保留，CPU 卡片 `ring/cpuHistory/gpuHistory/topProcesses` 可见、`cores` 隐藏），说明迁移保留用户既有选择。
- 常驻资源：新 Release `.app`（`open` 启动、弹窗关闭）稳态约 4.6% CPU / 118MB RSS，与上一轮同口径基线（5.2% / 约 98MB）无明显增长；`nettop` 进程数为 0。
- 未自动化验证：50pt 合并项与卡片开关/排序的真机鼠标操作与观感（状态栏按钮无法离屏截图），建议人工点验一次字号是否可接受。

## 状态栏合并项字号与间距修正（2026-10-07，分支 codex/gpu-monitor）

### 功能

- CPU+GPU 合并项改回与内存/硬盘项完全相同的字体（11pt `monospacedDigitSystemFont(weight: .medium)`），不再缩小。
- 取消“固定 50pt”：四项状态栏项宽度改为“实际内容宽 + 用户图标间距”，内容按 1:1 渲染（不再被按钮等比缩小）——因此合并项与内存/硬盘字号视觉一致、四项间距恒等于用户设置的间距、内容结束后不再有多余空白。
- 合并项内容仍为 `[cpu 图标] CPU%  GPU%`（CPU 值后两个空格），以 `100%  100%` 为上限基准，1:1 渲染不裁切。

### 实现方式

- `StatusItemController.statusFont`：`.cpu` 与 `.memory/.disk` 合并为同一分支（11pt medium）。
- `cpuStatusImage` 改为按实际文本宽度（`ceil(textSize.width)`）生成位图，不再按最大值填充空白。
- `updateStatusItems` 每次采样后按 `image.size.width + statusItemExtraSpacing(for:)` 设置 `NSStatusItem.length`（差值 > 0.5pt 才写入，避免无谓布局）；`measuredStatusWidths` 记录当前宽度，供首次采样前（用上限宽度兜底）与间距变更时复用。
- `statusContentWidth(for:)` = 已测宽度 ?? 上限宽度（CPU `100%  100%`、内存/硬盘 `100%`、网络 `↑1000.0`）。
- 网络项同样改为内容宽度（不再固定 30pt），四项间距保持一致。

### 遇到的问题

- 根因确认：状态栏按钮会把超过 `NSStatusItem.length` 的图片等比缩小（用 `NSButtonCell.imageRect(forBounds:)` 实测：30pt 项 + 41pt 图片 → 0.73 倍；50pt 项 + 93pt 图片 → 0.54 倍），这既是此前“合并项字号偏小”的原因，也让固定 30pt 的内存/硬盘项在间距较小时被压小。改为“项宽 = 内容宽 + 间距”后四项均为 1:1 渲染（scale = 1.00），字号与间距才真正一致。
- 内容宽度会随数值位数变化（如 9% → 10%）改变几 pt，这是“宽度必须与内容匹配、不留空白”的必然结果；`monospacedDigit` 只保证数字本身不抖动。

### 验证

- `swift package clean && swift build`、`swift build -c release`：通过，0 warning；`scripts/build-app.sh release` + `codesign --verify --deep --strict`：通过。
- 真实控制器几何探针（iconSpacing = 12、实时采样 7.5s）：`cpu length=85/image=73`、`memory 54/42`、`disk 54/42`、`network 29/29`，四项 `imageRect.width == image.size.width`、缩放均为 `1.00`（无裁剪、无缩小），相邻项视觉间距恒为 12pt。
- 菜单栏模拟条（同一批真实图片、1:1、按设置间距拼版）离屏渲染：`🖥 15%  19%` 与内存 `44%`、硬盘 `82%` 字号视觉一致，四项间距均匀，合并项末尾无空白。
- 上限基准：11pt 下 `100%  100%` 文本约 71pt + 图标 16pt = 87pt 位图，item = 87 + 间距，1:1 渲染，`100%  100%` 不裁切。
- 常驻资源：新 Release `.app`（`open` 启动、弹窗关闭）稳态约 4.4% CPU / 99MB RSS，与上一轮同口径（4.6% / 118MB）无增长；`nettop` 进程数 0。
- 未自动化验证：真机菜单栏观感（状态栏按钮无法离屏截图、本机 screencapture 无权限），建议人工确认字号与间距。

## 状态栏数值定宽，消除位数变化跳动（2026-10-07，分支 codex/gpu-monitor）

### 功能

- 百分比类（CPU、GPU、内存、硬盘）数值统一补位到 2 位数字宽，不足位左侧补 figure space（U+2007，实测与数字等宽）：`" 9%"`、`"23%"`；`100%` 为 3 位，仅满载时出现轻微位移。
- CPU+GPU 合并项两个值各自补位，中间保持两个空格分隔。
- 网络速率数字部分恒为 4 字符、右对齐、自适应精度：`< 99.95` 用 `%.1f`（`" 1.0"`、`"23.4"`），`≥ 99.95` 用 `%.0f`（`" 345"`、`"1023"`），后接单字符单位 K/M/G/T/P；↑ / ↓ 上下两行结构不变。
- ToolTip / Accessibility 仍显示实际数值，不受补位影响。

### 实现方式

- `StatusItemController` 新增 `statusPercentagePadding`（运行时实测 figure space 与数字宽度，等宽才使用，否则回退普通空格）与 `paddedStatusPercentage(_:)`（只处理以 `%` 结尾且不足两位的文本，`--`、`100%` 原样返回）；`metricStatusImage`/`cpuStatusImage` 在绘制时使用补位文本，缓存键与 tooltip 仍用原值。
- 网络项字体由 `monospacedDigitSystemFont` 改为 `monospacedSystemFont`（SF Mono，9pt）：实测 SF 比例字体中小数点与空格并不与数字等宽（`" 1.0"=17.573` vs `"23.4"=20.925` vs `" 345"=20.540`），无法靠字符补位做到等宽；SF Mono 下所有字符（含 ↑ ↓ . 空格 K/M）均为 5.563pt，6 字符行恒等宽。
- `ByteFormatting.compactStatusRate` 改为固定 4 字符数字域（右对齐、`< 99.95` 判据）+ 单字符单位，原有 K→P 进位逻辑不变。

### 遇到的问题

- 直接用 `%4.1f` 格式化在 SF 比例字体下并不等宽（见上），且前导空格比数字窄；改为 figure space（百分比）+ SF Mono（网络）后才真正恒宽。
- 99.95 边界：`%.1f` 会把 99.95 舍入为 `"100.0"`（5 字符）撑宽，因此必须用 `< 99.95` 切到整数分支（`" 100"`）。

### 验证

- `swift package clean && swift build`、`swift build -c release`：通过，0 warning；`scripts/build-app.sh release` + `codesign --verify --deep --strict`：通过。
- 离屏测量（调用真实绘制代码）：内存/硬盘 `9%`、`10%`、`99%` 位图均为 42.000pt，`100%` 为 49.000pt；合并项 `9%/45%`、`23%/5%`、`23%/45%` 均为 73.000pt（`100%/100%` 为 87.000pt）。
- 网络（9pt SF Mono）：`" 0.0K"`、`" 1.0K"`、`"23.4K"`、`" 346K"`、`"1000K"`、`"12.3M"` 等文本宽度全部 27.817pt，位图恒为 34.000×20.000pt（高度 20pt 说明仍是 ↑/↓ 两行）。
- 拼版离屏渲染：`9%` 与 `23%`、合并项两种取值、五组网络样例（含 `↑12.3M/↓1000K`）并排宽度一致、无跳动，网络保持上下两行。
- 常驻资源：新 Release `.app`（`open` 启动、弹窗关闭）稳态约 4.3% CPU / 99MB RSS，与上一轮同口径（4.4% / 99MB）持平；`nettop` 进程数 0。
- 未自动化验证：真机菜单栏观察（状态栏按钮无法离屏截图、本机 screencapture 无权限），建议人工确认 9%↔10%、几 KB↔几百 KB 波动时各项无位移。

## 合并回 main（2026-10-07）

- 用户确认状态栏数值定宽版本通过，将 `codex/gpu-monitor` 合并回 `main`（merge commit `d04a2db`）并推送远端。
- 合并内容：GPU 监控（`goodolclint/swift-soc-metrics`）、CPU+GPU 合并状态栏项（内容宽度 + 数值定宽、与内存/硬盘同字号）、CPU 弹窗圆环卡与 GPU 历史曲线卡、磁盘/网络 Top10 进程卡（网络含缓存优先与 nettop 生命周期管理）、每张卡片独立开关与排序。
- 合并后在 `main` 重新执行 `swift build` / `swift build -c release`：通过且 0 warning；`scripts/build-app.sh release` + `codesign --verify --deep --strict`：通过，并用 main 构建替换本机运行实例。

## CPU/GPU 圆环过渡动画（2026-10-07，分支 codex/ring-animation）

### 功能

- CPU、GPU 圆环弧线的 `trim` 值变化时使用 0.5 秒 `easeInOut` 过渡，使用率波动不再直接跳到新值。
- 温度、频率等环心文本继续直接更新，不参与补间。
- 动画修饰符只挂在进度弧线上，圆环视图 identity 保持不变。

### 实现方式

- 在 `Sources/StatsBar/UI/RingGaugeCard.swift` 的 `Circle().trim(...).stroke(...).rotationEffect(...)` 链末添加 `.animation(.easeInOut(duration: 0.5), value: usage)`。
- 0.5 秒小于 CPU 1 秒、GPU 5 秒采样间隔；Popover 关闭时 `StatusItemController.popoverDidClose` 会释放 `NSPopover` 和 hosting controller，动画状态随视图销毁。

### 遇到的问题

- 状态栏应用为 `LSUIElement`，Computer Use 无法绑定无普通窗口的 StatusItem/Popover；因此用仓库真实 `RingGaugeCard.swift` 编译临时宿主进行帧级渲染观察。
- 临时宿主最初直接以默认 Swift 工具链目标构建，低于本机 macOS 时 LaunchServices 拒绝打开；改用 14.0 deployment target 后完成观察。临时源码与宿主均已删除，不进入最终改动。

### 验证

- `swift package clean && swift build`、`swift build -c release`：通过，0 warning。
- `scripts/build-app.sh release` + `codesign --verify --deep --strict build/StatsBar.app`：通过。
- 真机帧级渲染：临时宿主加载真实圆环视图，CPU 目标值从 85% 切到 30% 时连续捕获到多档中间弧长，弧线平滑从长弧过渡到短弧；同帧 GPU 固定 50% 的圆环保持不变，确认视图未被重建。
- 动画仅作用于弧线；中心文本没有动画修饰符，仍按新采样值直接更新。
- 新 Release `.app` 空闲稳态采样约 3.5% CPU / 45MB RSS，未观察到常驻资源增长；弹窗关闭时动画已随内容释放。
- 未自动化验证：菜单栏 Popover 的整体鼠标打开/关闭观感仍需人工点验；圆环视图本身已通过真实源码帧级渲染验证。

## 合并回 main（2026-10-07）

- 用户确认后将 `codex/ring-animation` 以 `--no-ff` 合并到 `main`，merge commit `43d6a97`，并推送到 `origin/main`。
- 已删除本地和远端的 `codex/ring-animation` 分支。
