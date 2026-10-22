# StatsBar 开发记录（精简版，2026-10-09）

> 只保留对后续开发有用的架构、设计约束与经验教训；重复的构建验证日志与已被推翻的中间方案已删除。
> 构建验证统一：`swift package clean` 后 `swift build` / `swift build -c release`（0 warning）→ `scripts/build-app.sh release` → `codesign --verify --deep --strict` 通过。类型检查结论必须以 clean build 为准，增量构建会漏报。

## 1. 项目概览

- macOS 菜单栏常驻应用，Swift Package 可执行 target，最低 macOS 14。
- 四个独立 `NSStatusItem`：CPU（合并显示 `CPU%  GPU%`）、内存（压力%）、硬盘（使用率%）、网络（↑/↓ 两行速率）。
- 左键开对应详情 Popover，右键菜单进设置/退出。
- 设置窗口侧边栏四组：仪表盘 / 硬件（硬件监控设置、CPU和GPU、内存、硬盘、网络）/ 功能（径向菜单）/ 其他（通用）。
- `LSUIElement=true`，App Sandbox 关闭，ad-hoc 签名；设置窗口打开期间临时切 `.regular` 显示 Dock 图标（见 3.7）。

## 2. 构建与打包

- `scripts/build-app.sh release` 生成 `build/StatsBar.app` 并签名。
- 应用图标：替换 `Resources/icon001.png`（1024×1024 PNG）后重跑打包脚本（sips 生成多尺寸 + iconutil 生成 `AppIcon.icns`，`Info.plist` 中 `CFBundleIconFile=AppIcon`）。现行图标为四色渐变曲线图（蓝→紫→绿→橙，对应四指标主题色）。

## 3. 核心架构

### 3.1 采样

- `SystemMonitor`：1 秒 utility 队列采样 CPU（`host_processor_info`，含 user/system 拆分）、内存（`host_statistics64` + `sysctlbyname`）、硬盘（IOKit 容量 + 读写速率）、网络（`getifaddrs`）。
- `GPUSampler`：5 秒独立私有队列（`goodolclint/swift-soc-metrics` 0.4.0，MIT）：GPU 使用率 = active residency，另取 GPU die 温度、GPU 频率、CPU P 集群频率；`sample()` 只读锁保护的快照、不阻塞 1 秒队列；任一项读不到显示 `--`；整轮全 nil 时保留上一轮（温度/频率/使用率来自不同子系统）。
- CPU 温度：5 秒，独立 CSMC target 枚举 AppleSMC `Tp*`/`Te*`（`flt`/`sp78`），过滤 0–150℃ 后取最高值（swift-soc-metrics 公开 API 返回 P/E 均值，不满足要求，故独立实现）。

### 3.2 进程 Top10

- `ProcessSampler`：`proc_listallpids` / `proc_pid_rusage` / `proc_name`；CPU 用相邻采样用户态+系统态差分（`mach_timebase_info` 换算，单核 100% 口径）；内存按 `ri_phys_footprint`；磁盘 Top10 按 `ri_diskio` 读写差分。
- 仅在 Top10 弹窗打开时采样，关闭即停；打开先显示上次缓存。
- 网络 Top10：`/usr/bin/nettop -P -x -n -l 0 -s 1 -J bytes_in,bytes_out` 子进程（固定参数数组，不走 shell），Pipe + readabilityHandler 按行解析、按 header 行分块、累计值差分除以实际 elapsed 得速率；仅网络弹窗打开时运行，关闭 → SIGTERM → 500ms 后 SIGKILL 兜底；打开先显示 UserDefaults 缓存（Top20）+ "更新中…"。

### 3.3 历史曲线

- `HistoryStore`：`~/Library/Application Support/StatsBar/history.db`（WAL），CSQLite systemLibrary 桥接系统 `libsqlite3`（无第三方依赖）。
- `samples` 秒级（保留 24h）+ `samples_minute` 分钟级（保留 30d）；内存缓冲每 30 条单事务批量写；每小时维护（补分钟聚合、删过期、截断 WAL）。
- 列：cpu/user/system、mem_pressure、disk usage、net up/down、gpu（旧库 `ALTER TABLE` 补列，NULL 查询时跳过）。
- 查询 `fetch(metric:timeRange)`：10m/1h 读秒表，6h/24h 读分钟表；渲染前 LTTB 降采样到约 500 点（双指标各 250）。
- 取数/降采样管线已抽为共享 `HistoryChartData`（`HistorySeriesLoader`：load / appendLiveSample / 断段 / nice 上界），弹窗曲线卡与仪表盘 sparkline 共用。
- 启动 `quick_check`，损坏则删库重建；时间范围是全局设置（硬件监控设置页 → 10m/1h/6h/24h，默认 10m）。

### 3.4 设置与卡片

- `AppSettings` 版本化 Codable 快照存 UserDefaults，schema 当前 v5（v1→v2 radialLauncher →v3 hotkey →v4 卡片 →v5 tokenUsageEnabled，缺键默认 true）。
- 每弹窗卡片独立开关 + 排序：`CardPreference(id+visible)`；每弹窗至少保留一张可见卡片；不能关闭最后一个硬件图标。
- 硬件四页为左右两区：左 = 卡片列表（仅可见性开关），右 = 420pt 弹窗预览（`DetailCardPreviewPane`，与弹窗共用 `MetricDetailCardContent` 渲染真实卡片 + 实时指标；隐藏卡同步消失；历史曲线卡跟随全局时间范围；进程卡只读缓存）；预览内拖动排序，松手单次写回 `CardPreferences`（隐藏卡保留原槽位）。
- 采样 gating 跟随卡片可见性（隐藏 Top10 卡片就不采样对应进程/nettop）；设置预览不触发进程/nettop 采样。
- 全设置页开关统一 `.toggleStyle(.switch)` 滑动样式，不用复选框。
- 硬件监控设置页（硬件组第一位）：状态栏显示项目开关、图标间距、历史曲线时间范围、恢复默认值。

### 3.5 径向启动器

- QuickRing（MIT）移植：用户 pinned 条目（应用走 security-scoped bookmark + 网页 URL），3000×3000 borderless nonactivating Panel。
- 全局热键 soffes/HotKey，默认 ⌘`，设置可录制自定义；硬校验必须含 ⌘/⌃（Sequoia+ 纯 ⌥/⇧ 全局热键在其他应用内无效）。
- 网页图标：favicon 自动抓取（`apple-touch-icon` → `rel=icon` → `/favicon.ico`，桌面 UA，跳过 SVG，缓存在 `icons/favicons/`）+ 自定义图标（`icons/custom/`）；优先级：自定义 > favicon > 默认。抓取有三层限额：Content-Length 预检 + 流式累计 2MB 中止（`URLSession.bytes`）、解码前用 ImageIO 只读元数据校验像素（单边 ≤4096、总像素 ≤16.7M）；超限/失败一律静默回退默认图标。
- 设置页为圆环预览编辑器（`RadialRingEditorView`）：扇形角度严格按条目数计算，与真实启动器共用 `RadialLauncherMath`（index 0 在 12 点、顺时针）；hover 高亮 + 圆心预览、点击选中、下方编辑区（改名/路径/网址编辑/自定图标/恢复自动/删除）；按住拖动插入式重排（`activeIndex` 换算 + spring 让位动画），松手经 `SettingsStore.update` 持久化。上限 12 条；圆环内无 "+" 元素，添加走「固定条目」标题行右侧的「+ 添加」按钮（菜单：添加应用 / 添加网页，满 12 禁用）。

### 3.6 仪表盘

- 设置窗口默认落地页（`DashboardView`），仅选中仪表盘分区时构建，切走或关窗即释放；不开启进程/nettop 采样。
- 顶部系统信息卡：设备型号（`hw.model`）/ 芯片（`machdep.cpu.brand_string`）/ 内存总量 / macOS 版本 / 运行时长，5 等宽列排布（value 带 `minimumScaleFactor` 防截断），运行时长每分钟刷新。
- 实时指标卡固定 290×200pt、间距 16、左对齐自动换行（列数随可用宽度变，卡片不拉伸；宽取 290 是为了内容宽 920 时恰好 3 列）。大数值 30pt；副指标：CPU 仅温度，GPU 温度/频率，内存 可用/已用 GB，硬盘 可用容量/读速率/写速率，网络 下载↓/上传↑ 双列同级同字号。
- 每卡 sparkline 固定最近 10 分钟（不跟随全局时间范围），带 hover 查看（竖线 + 点 + 时间/数值浮动提示，`chartOverlay` + `onContinuousHover`，提示位置按绘图区夹取）；数据走共享 `HistorySeriesLoader`，随 `historyStore.$revision` 1 秒节拍追加。
- 主题色：CPU #0A84FF / GPU #BF5AF2 / 内存 #30D158 / 硬盘 #FF9F0A / 网络 #64D2FF（内存大数值仍用压力色，见 5）；卡片圆角 16pt、`white 0.07` 填充 + 0.5pt `white 0.09` 描边 + 顶部主题色渐变。

### 3.7 设置窗口与主菜单

- 窗口延迟到第一次打开设置时才创建（`NSWindow(contentViewController:)` + `setContentSize`），默认 1160×760、最小宽 920；关窗释放内容视图（`contentViewController = nil`），重开恢复上次 frame（显示后再 `setFrame`）。
- 通顶透明外观：`styleMask` 含 `.fullSizeContentView`、`titlebarAppearsTransparent = true`、`titleVisibility = .hidden`、`isMovableByWindowBackground = true`；侧边栏不加额外顶部内边距（系统安全区已给约 32pt，自加会过深）。
- Dock 图标：`present()` 切 `.regular` 并 activate + 前置；`windowWillClose` 在下一轮 runloop 切回 `.accessory`，且加 `window?.isVisible != true` 守卫（防关后立刻重开误切、图标闪烁）；窗口对象复用（`isReleasedWhenClosed = false`），重复点"设置…"只前置不新建。
- 主菜单：`applicationDidFinishLaunching` 安装标准主菜单（`App/MainMenu.swift`：App + 编辑 + 窗口），编辑项（⌘Z/⇧⌘Z/⌘X/⌘C/⌘V/⌘A）target 全为 nil 走 responder chain——没有它，LSUIElement 应用的文本框编辑快捷键全部失效。菜单常驻不随激活策略卸载；安装必须在 `NSApplication.shared` 就绪后，过早访问 `NSApp.windowsMenu` 会崩溃。

### 3.8 通用页（其他组，全软件级设置）

- 版本号：只读，读 Info.plist `CFBundleShortVersionString`（有 `CFBundleVersion` 时显示为 `1.0.0 (1)` 形式）。
- 开机自启（`App/LaunchAtLogin.swift`）：`SMAppService.mainApp` register/unregister，状态只读系统 `status`、不落 AppSettings；`.requiresApproval` 单独建模并提示去系统设置允许；非 .app 运行（裸二进制）时开关禁用并小字说明。
- 检查更新（`App/UpdateChecker.swift`）：点击触发，请求 `api.github.com/repos/Slade-2/StatsBar/releases/latest`（硬编码 https、无令牌、10s 超时、防重入），`VersionNumber` 逐段数字比较（支持 `v` 前缀与预发布后缀）；四态：已是最新 / 发现新版本（打开下载页）/ 暂时无法检查更新（404 → 打开仓库）/ 检查失败（中文原因）。仓库为私有，免登录请求必然 404，属预期降级不是 bug。

### 3.9 Tokens 用量（Codex 日志解析 + 增量扫描 + 费用估算）

- 数据源：只读解析 `~/.codex/sessions/**/*.jsonl` 与 `~/.codex/archived_sessions/**/*.jsonl`（`sessions + archived_sessions` 两目录），不联网、不调 API；`TokenUsage/CodexLogParser` 行级取 `session_meta.model_provider`、`turn_context.model`、`event_msg.token_count` 的 `info.total_token_usage` 与 `rate_limits`；`JSONLLineFramer` 流式分帧：坏行跳过、尾部半行不消费（下次续读）、单行 >1MB 整行丢弃、空文件无操作。
- 归属与口径：相邻 `token_count` 累计值做差分，按事件 timestamp 的本地日期入 `token_usage_daily`（主键 day+provider+model，前缀 upsert 增量累加）；累计回退视为文件重置、按当前累计计入。存储口径以 token-monitor 的 tokscale 语义为准：`input` 与 `cached` 互斥、`reasoning` 是 `output` 子集不重复计，恒有 `input+cached+output==total` 且 `total` 等于日志 `total_tokens`。真实日志存在两种约定（OpenAI 系 `total=input+output` 且 input 含缓存；自定义提供方 `total=input+cache+output` 且 input 不含缓存），只能在 **delta 级**用该恒等式判别（全量 10.5k delta 零例外），事件级绝对值判别会误判；判不出时按 `cached<=input ? input-cached : input` 兜底。
- 分组：`model_provider` 优先（含 deepseek → DeepSeek，含 openai → GPT），否则模型前缀兜底（deepseek*/gpt*/o*/codex*），都对不上归「其他」（计入总量、汇总与模型表单独列行；本机 MiMo 会话即落此组）。
- 增量状态：`token_scan_state` 每文件存 offset + size/mtime + 累计快照 + provider/model + 事件数/是否有用量；稳态仅 `stat` 比对，变化文件从 offset 续读（读到文件尾，写回时重取 size/mtime 防止漏尾）；单次扫描的「日聚合 + 状态」在同一事务。文件被删除只剪枝状态、已聚合数据长期保留；Codex 把会话从 `sessions/` 移到 `archived_sessions/`（同名不同目录）时按文件名对账重挂状态，避免整文件重计。
- 费用：`TokenUsage/TokenPricing` 前缀匹配价表（USD/1M tokens；DeepSeek 官方价 + OpenAI 官方 API 价），**扫描时按每个 delta 的事件时间戳计价**并累加进 `token_usage_daily.cost_usd`，因此 DeepSeek 现行峰谷价（峰值窗口 UTC 周一至周五 01:00-04:00 与 06:00-10:00，谷值半价）按实际时段计入；未知模型只统计 tokens、费用显示 `—`。价格表属人工维护，调价需改 `TokenPricing`（中国法定节假日未建模，假期按峰值价估算）。
- 节奏与存储：`Store/TokenUsageStore`（MainActor）负责开关门控（关闭即停扫）、启动后台首扫不阻塞、60 秒定时、打开仪表盘/Tokens 页补扫；解析在私有 utility 串行队列、结果回主线程发布快照；GPT 额度快照（最新一条 `rate_limits` + 捕获时间）JSON 存 UserDefaults `StatsBar.TokenRateLimitSnapshot`。三张 token 表在历史库 `history.db` 内（`HistoryStore` 同文件扩展：`token_usage_daily` / `token_scan_state` / `token_meta`），复用现有连接、WAL 与损坏恢复；旧库缺 `cost_usd` 列时一次性清空 token 聚合与状态、下次扫描按新口径重建。
- UI：仪表盘 Tokens 卡（290×200、#FFD60A，排网络卡之后，功能关闭不显示；大数值=今日总量、DeepSeek/GPT/其他行 + GPT 行尾「额度剩 x%」、费用估算行、近 14 天堆叠柱图 + hover）；「功能」组「Tokens 用量」页（开关、今日/7 天/30 天汇总表、GPT 额度块（有快照才显示，自绘分色进度条）、按模型明细、近 30 天柱状图、数据来源状态 + 重新扫描）；费用一律标注估算，GPT 订阅场景注明是 API 等值。卡片抽成 internal `DashboardTokensCard(snapshot:)` 便于离屏注入数据核对；页面渲染用浅/深色无关的自绘额度条。

## 4. 状态栏（硬性约束，勿违反）

- 用原生 `button.image` + `attributedTitle`，**禁止自定义 NSStackView**（曾致 ~40% CPU，AppKit replicant 高频重绘）。现实现把文字预渲染进 bitmap 作为 `button.image`（延迟 drawing handler 会在数值变化时每帧重 rasterize SF Symbol，故预生成）。
- 状态栏按钮会等比缩小超宽图片 → **项宽必须 = 内容宽 + 用户间距**，做到 1:1 渲染。
- 字体：百分比 11pt `monospacedDigitSystemFont(.medium)`；网络 9pt SF Mono。
- 数值定宽防抖动：百分比补 figure space（U+2007，运行时实测与数字等宽才用）到 2 位（`" 9%"`）；网络数字域 4 字符右对齐自适应精度（`< 99.95` 用 `%.1f`，`≥ 99.95` 用 `%.0f`）+ 单字符单位 K/M/G/T/P。
- 网络保持 ↑/↓ 上下两行竖排；合并项格式 `[cpu图标] CPU%  GPU%`（中间两个空格），ToolTip `CPU 23% / GPU 45%`。
- 图标用 SF Symbols（cpu / memorychip / internaldrive），11pt 配置，13×13pt，template；图标与数值间距 3pt。
- 间距滑块 0–24pt：只更新 `NSStatusItem.length`，不重建图标。

## 5. 弹窗与图表

- Popover 按需创建/释放；图表只在对应弹窗打开时创建（四个 Charts 常驻曾致 170MB）。
- 锚点：按钮底边内侧 1pt（`NSStatusBarButton` flipped 坐标系，`.minY` 是视觉顶边）。
- 菜单型 Picker 会破坏 transient 的外部点击关闭 → Popover 展示期间加应用内鼠标监听 + 应用失活兜底关闭。
- 曲线卡 Peakmon 风格（大数值 + 副指标 + 面积图）；% 类 Y 轴固定 0–100，速率类 nice-number 自适应；hover tooltip 经 `chartOverlay`；睡眠/关机造成的大间隔按采样间隔拆 segment，不断线。Chart 内容表达式过大时 clean build 会报类型检查超时 → mark 分组拆成独立 `@ChartContentBuilder` 属性。
- 内存 headline = 压力% = `(wire_count + compressor_page_count) / total_pages`，`kern.memorystatus_vm_pressure_level` 覆盖；绿<60 / 橙60–80 / 红>80，3pt 颜色迟滞（`MemoryPressureBand` 为弹窗与仪表盘共享口径）；副指标为可用内存 GB。
- CPU 弹窗圆环卡：CPU/GPU 双 110pt 圆环，弧长 = 使用率（0.5s `easeInOut` 过渡动画，中心温度/频率文本不补间），环心三行 = 标签 / 温度 / 频率。

## 6. 已知限制

- CPU 温度依赖私有 AppleSMC（`Tp*`/`Te*` key 约定），系统/芯片变更后可能显示 `--`；ad-hoc 签名无上架审核风险。
- 无 Apple Silicon 私有传感器：风扇不可读；GPU 温度经由 IOReport（非 SMC）。
- 进程列表：无结束进程、提权、按应用聚合；逐进程磁盘 I/O 用 `ri_diskio` 差分实现；逐进程网络用 nettop 子进程实现（无公开 API）。
- 检查更新对私有仓库只能走到"无法检查"降级态；要有真实新版本提示，需先把仓库/Release 改为公开或另设公开版本文件。
- Tokens 费用为**估算**：价格表人工录入的官方价，未联网校验；GPT 若走 ChatGPT 订阅，费用是 API 等值、非实际支出。DeepSeek 峰谷规则未建模中国法定节假日（假期按峰值估算）。
- Tokens 口径依赖 Codex 日志字段（`total_token_usage`/`rate_limits`）与两种既有约定；若上游改字段名或引入第三种约定，需要同步更新 `CodexLogParser`/`TokenUsageCounts` 的判别与兜底。

## 7. 经验教训

- 测 idle CPU 必须统一启动方式：`open` 启动 .app vs 裸二进制直跑差几个百分点（LaunchServices 上下文差异）。
- 验证新构建前先 kill 旧实例：已在运行的旧 StatsBar 会让 `open build/StatsBar.app` 只激活旧进程，新代码根本没被测到。
- 内存对比用 physical footprint；RSS 读数噪声大（共享页记账），不可作结论依据。
- `proc_pid_rusage` 时间字段用 `mach_timebase_info` 换算（曾误当纳秒，满载显示 2.4%）。
- SF 比例字体的小数点/空格与数字不等宽 → 定宽排版用 figure space 或 SF Mono，且运行时实测确认。
- `%.1f` 在 99.95 会舍入为 `"100.0"`（5 字符）→ 用 `< 99.95` 切整数分支。
- nettop `-P`/`-J` 在 `-L` CSV 模式下组合输出为空 → 用日志模式按空白分词、以 header 行分块解析。
- LSUIElement 应用做不了状态栏/Popover/Dock 的 UI 自动化点验，真机观感需人工确认；离屏渲染另有限制：`ImageRenderer` 渲染不了 `NavigationSplitView`，侧边栏 List 的 vibrancy 文字在 `cacheDisplay` 等抓帧下不可见，设置窗口布局核对需真实窗口 + 图层渲染或视图行结构读取。
- 在已存在的 NSWindow 上赋值 `contentViewController` 会把窗口撑到视图拟合高度且 `setContentSize` 被约束顶回 → 创建窗口时即带 contentViewController 并设尺寸。
- 临时探针与调试开关（`STATSBAR_DEBUG_*`、离屏渲染 harness）交付前必须删除，最终源码不含调试代码。
- `ImageRenderer` 渲染 `GroupBox` 会把内容压成 0 高度（只剩分组标题）→ 设置类页面离屏核对改用 `NSHostingView` + 屏幕外 `NSWindow` + `cacheDisplay`，并在抓帧前等页面 `onAppear` 触发的异步工作结束（`isScanning == false`）再截图。
- 增量扫描的“每文件状态”若按路径存，文件被移动/归档就会当成新文件整文件重计 → 先按文件名对账重挂接状态（强制一次 stat 失配 pass 落新路径，offset 未变所以不读内容）。

## 8. Git 工作流

- 私人仓库 `Slade-2/StatsBar`，HTTPS，GitHub noreply 邮箱。
- 功能分支 `codex/<name>`，本地测试 → PR → 合并；功能做完才合入 main。
- 合并记录（均 `--no-ff`，已推送 origin/main）：dashboard `af29216`、polish `def73a1`、settings-regroup `17bc01d`、token-usage `a150cd7`。

## 2026-10-11 Tokens 状态栏项

- 从 `main` 创建 `codex/token-status-item`。新增第 5 个 Tokens 状态栏项和约 350pt 弹窗：额度剩余条与重置倒计时、今日/本月用量费用、最近 5 个会话、本月模型 Top 4，并可直接打开 Tokens 设置页。
- `AppSettings` schema 升至 v6，新增默认开启的状态栏开关；总开关关闭时强制隐藏状态项。设置页两个开关继续使用 `.toggleStyle(.switch)`。
- `history.db` 新增 `token_sessions` 表；扫描增量沿用日聚合 delta 同事务写入；已有扫描状态的老库由 utility 扫描队列流式回填，只更新会话表；重扫清理会话聚合；每轮扫描剪枝 90 天及 300 条上限。用户标题从首条 user message 规范空白并截断 60 字，缺失时使用会话时间标题。
- 首次编译发现导航状态 optional binding、数值类型和方法声明错误，已修正；最终 clean debug/release build 与 app 打包无警告。
- 验证：`swift package clean && swift build`、`swift build -c release`、`scripts/build-app.sh release`、`codesign --verify --deep --strict build/StatsBar.app`、`git diff --check` 均通过。尚未人工点验状态栏交互、设置开关、真实会话计数和空闲 CPU 对比；本应用的状态栏 UI 自动化受限。

## 2026-10-11 Tokens 弹窗修复轮

- 从最新 `main` 新建 `codex/token-popover-ui`，按用户要求只在该分支提交，等待用户本地测试后再决定是否合并；不创建 PR、不推送、不合并。
- 新增只读 `state_*.sqlite` 标题查询，标题按侧栏标题、过滤注入块后的首条真实用户消息、会话开始时间回退三级选择；会话 ID 统一到日志 `session_meta.id`/rollout UUID，并对已有错误标题后台迁移修正，不改日聚合及扫描状态。
- 弹窗按 330pt 紧凑卡片布局重排；额度条按 `window_minutes` 标注，重置时间用 m / h+m / d+h 格式；运行中判定调整为最近 5 分钟。
- 原始 payload 核对：本机最新 GPT `gpt-6-luna` `rate_limits` primary 为 `used_percent=8.0`、`window_minutes=43200`、`resets_at=1794287210`，secondary 缺省。43200 分钟是 30 天窗口，约 719 小时的剩余时间本身合理，原问题是固定显示 Session 标签及小时格式；改为 Monthly 标签与 d+h。原始事件位于 `rollout-2026-10-11T01-06-29-01a1295a-f4d3-7803-96e3-37a37705ffa4.jsonl`。
- 首次编译过程中修正标题解析文件的编译问题；当前 clean debug/release 构建、app release 打包、codesign 校验及 `git diff --check` 均通过且无编译警告。
- 待用户本地确认真实 UI 密度/不透明背景、三条会话标题和旧标题迁移、m/h/d 倒计时、5 分钟运行态、开关联动、图标与页面数值及 idle CPU；本轮未重启正在运行的旧实例，未对生产 history.db 执行升级验证。

## 2026-10-11 Tokens 用量卡片页

- 按用户流程继续在 `codex/token-popover-ui` 开发，弹窗修复保持为上一条独立提交；本轮变更将单独提交，不推送、不建 PR、不合并。
- `TokenUsageSettingsView` 改为仪表盘风格卡片布局：整宽开关/柱状图/活动/数据来源卡，今日/近 7 天/近 30 天汇总卡，按宽度换行的 ChatGPT 额度与模型明细卡；沿用现有 summary、费用、模型及日柱图数据口径。
- 30 天柱状图改用 DeepSeek 黄、ChatGPT 青绿、其他灰的自定义图例，并补上日期、分组量、日总量 hover；provider 的用户界面标题统一为 ChatGPT，内部 `.gpt` key 和模型名不变。
- `HistoryStore` 新增只读 `GROUP BY day` 总量查询；快照生成 53×7 日格，按近一年日总量 P99 分档，计算年度总量、活跃天数、单日峰值和完整历史连续天数。无新增定时器或写入/保留策略。
- clean debug/release 构建、`scripts/build-app.sh release`、`codesign --verify --deep --strict`、`git diff --check` 和 UI 裸 `GPT` 文案搜索均通过，无编译警告。构建未遇到错误。
- 待用户抽查汇总与数据库、柱图堆叠/hover、热力图颜色/连续天数/月标，以及真实窗口深浅色观感和滚动；未运行应用做手工交互点验。保留开始工作前已有的 `Resources/icon001.png` 工作区修改，不纳入本轮提交。

## 2026-10-11 Tokens 弹窗样式统一

- 继续在 `codex/token-popover-ui`，设置页卡片化已在上一条提交中；本轮单独提交，不推送、不创建 PR、不合并，保留原有 `Resources/icon001.png` 修改。
- 从设置页抽出共享 `TokenUsageCardBackground` / `tokenUsageCard`，默认圆角、填充、顶部渐变、描边参数原样保留；额度阈值抽为共享 `TokenUsageQuotaStyle`。底部按钮通过同一背景组件使用 10pt 圆角并关闭渐变，无平行样式常量。
- 弹窗额度、今日/本月、最近会话和模型 Top 4 全部卡片化，统一间距/内边距、字号与占比条。Store、扫描、费用、快照、会话读取、状态图标无改动；会话行、额度标签、Reset/相对时间格式、60 秒 tick、5 条会话/4 条模型限制、5 分钟运行中判定与按钮回调已逐项复核。
- `swift package clean && swift build`、`swift build -c release`、`scripts/build-app.sh release`、`codesign --verify --deep --strict build/StatsBar.app` 和 `git diff --check` 全部通过，编译日志无 warning。
- 独立临时 harness 注入测试数据离屏渲染深浅色设置页/弹窗和空状态；设置页与 HEAD 旧实现的 PNG 在深浅色下分别 SHA-256 完全一致。弹窗双窗口额度、5 条会话、Top 4 的 40/30/20/10% 占比及两张等高汇总卡排版已看图核对；图片位于忽略目录 `build/verification/token-popover-style/`，无调试代码进入项目。
- 应用构建未遇到错误；临时渲染 fixture 曾触发 Swift 表达式类型检查超时，拆开构造后通过。原生 UI 工具报 `Sky Computer Use native pipe closed before response`；ImageRenderer 不支持原生开关渲染，真实窗口观感、Reset 走字、按钮跳转、真实数据和统一启动方式 idle CPU 对比仍待用户测试。

## 2026-10-11 更新应用图标

- 按用户补充要求，将工作区中的 `Resources/icon001.png` 新应用图标提交到 `main`，与此前保留的 UI 改动分开提交。
- PNG 为 1024×1024 RGBA；`scripts/build-app.sh release` 与 `codesign --verify --deep --strict build/StatsBar.app` 通过，`git diff --check` 通过。

## 2026-10-11 GPT 价格与历史重算（合并修复轮：价格提交）

- 从最新 origin/main f47125c 新建 codex/pricing-spacing-anim；按价格 / 间距 / 动画分三提交，完成停在分支等待用户测试，不推送、不合并。
- 按用户给定 2026-10-11 价表新增 13 个 GPT 前缀，全部先于 gpt-5；旧条目数值原样保留。注明 5.6 至少持续至 2026-11-21 的促销及标准价、短上下文与 cache write 简化。
- createTokenSchema 后复用 BEGIN IMMEDIATE 事务：无 pricing_v2=1 时清三张数据/状态/会话表，再写标记，保留其余 metadata；手动重扫也保留价格版本，避免下一次启动再次清表。源日志与 UserDefaults 额度快照不修改。
- 独立 Swift harness 使用真实 HistoryStore/Scanner 和冻结日志副本：53 条日聚合逐字段计数相同，共 1,275,696,745 tokens；迁移后状态为空，metadata 哨兵保留，重扫后再次初始化保留 149 个文件状态。Luna 524538/19316352/130717 tokens 手算 $0.31097582，Terra 322320/3020160/30008 手算 $1.608768，与库一致。无真实 5.6-sol，合成会话 1M/2M/3M 得 $64.80。验证产物在 build/verification/pricing-spacing-anim，未修改生产库。
- clean debug build 已通过无 warning。临时 harness 首次编译缺 SensorUsage，补入与源码同结构的 fixture 后通过；无调试代码进入产品。

## 2026-10-11 Tokens 状态项间距（合并修复轮：间距提交）

- 创建、设置间距更新、今日数值变化三处共用 tokensStatusLength(spacing:)，统一内容宽 + iconSpacing；硬件项原有间距与绘制逻辑不动。
- 实际 main 创建时 extraSpacing 也传 0，与需求背景不一致；按用户验收（12pt 且数值变动后不回缩）改为读取设置。已在 commentary 说明此判断。
- 含该改动的 clean debug build 无 warning；源码核对三条路径均共用长度计算。真实状态栏 12pt 截图及长度档位变化验收仍待完成。

## 2026-10-11 数字与 Popover 动画（合并修复轮：动画提交）

- 新增共享 ValueAnimations：numericText + 0.4 秒 easeOut，仅绑定显示值变化；覆盖 Tokens 汇总/分组/输入输出缓存/费用/额度/会话/模型/活动数字，以及仪表盘 Tokens 与五张硬件卡主副数值。额度与模型条宽度按值 0.3 秒 easeOut；不改状态栏模板图动画。
- 五个 Popover 共用 PopoverEntrance：内容从顶部锚点 0.95 缩放并淡入，spring response=0.32、dampingFraction=0.72。常规模式禁用 NSPopover 自带动画，关闭即时完成；减少动态效果时跳过内容动画并回退系统默认。窗口位置与锚点代码未改，不新增任何计时器/轮询。
- 数字、条形与入口均读取 accessibilityReduceMotion，并禁用对应 transaction 动画。popover 创建时通过 NSWorkspace 读取系统设置选择是否采用系统动画。
- 验证：clean swift build、swift build -c release、scripts/build-app.sh release、codesign --verify --deep --strict、git diff --check 通过；编译日志 0 warning / 0 error。最后仅调整 modifier 缩进，再次 debug/app release 构建与签名验证通过。
- 补充价格测试：13 个前缀（含大小写与日期后缀）正确命中；19 个旧条目逐行保持；通过临时 harness 暴露迁移方法、SQLite trigger 注入删除失败，验证三表与标记全部回滚；成功后手动 reset 保留 pricing_v2。fixture 和暴露方法仅在 build/verification 中，产品代码无测试入口。
- 已备份真实 history.db 后用 open 启动新 app；生产库 pricing_v2=1、149 个扫描状态、Luna 成本 $0.31097582，首次重建已完成。冻结日志的逐字段计数对比和二次初始化验证见价格记录；真实数据会继续随正在运行的 Codex 会话变化，无真实 5.6-sol，不能声称完成真实 Sol 页面核对。
- main 基线由 git archive origin/main 单独 release 打包，两版本均通过 open .app 启动、无设置/弹窗；预热 10 秒后各测 3×20 秒进程累计 CPU 时间。main 3.448/11.744/5.847%（平均 7.013%），分支 3.249/3.498/4.748%（平均 3.832%）。未观察到 CPU 增长；短时基线波动大，不代表长期统计上完全一致。原始记录在 build/verification/pricing-spacing-anim/idle-*.log。
- 原生 UI 工具最初成功读取旧版 Tokens 弹窗及截图；关闭设置后 AX 调用报 timeoutReached，SystemUIServer 无可选 app，未能完成状态项操作。因此 12pt 间距截图/数值档位变化、数字/条形/弹出动画观感、减少动态效果系统开关实测、五个弹窗各连续开关 10 次仍待用户测试；不把源码检查当作目测通过。
- 交付停在 codex/pricing-spacing-anim，三主题各一提交，不推送、不创建 PR、不合并。新构建 app 已运行供本机测试。

## 2026-10-11 跟进修复：共享实时卡

- 继续 codex/pricing-spacing-anim，按换卡 / 数字动画 / 关闭动画追加三个提交，不新建分支、不推送、不合并。
- 将仪表盘硬件数值、副指标、10 分钟 sparkline/hover、主题色与卡片背景抽到 MetricCards.swift；HardwareMetricCard 为两处共享实现。DashboardMetricCard 宽度可选：仪表盘固定 290，详情与设置预览传 nil 撑满内容宽；高度统一 200。
- 原历史卡 ID、可见性与排序保留，渲染替换为共享实时卡，设置卡片标题同步为实时指标；旧 HistoryOverviewCard 保留为已有代码，但详情与预览均不再实例化长时段曲线。底部工具条不改。
- 非曲线卡容器及 CPU/GPU 圆环改用同一 dashboardCardBackground（16pt、填充/描边/顶部渐变）；进程、核心、内存分类功能保留。
- swift build 通过无 warning；运行布局、hover 与最终 clean/release 验证将在本轮交付前执行。实现阶段未遇到编译错误。

## 2026-10-11 跟进修复：Tokens 数字 Text

- 核对确认上一轮 Tokens 设置页与弹窗已有 animatedNumber/animatedBar 调用，缺少实际过渡帧验证，不能将问题描述简单视为缺调用。
- 将 NumericValueTransition 从作用于 opaque ViewModifier.Content 改成直接渲染具体 Text 的 View，animatedNumber 仅提供给 Text；调用移到字体/字重/颜色等 Text 样式之后、布局修饰器之前，确保 contentTransition 在数字 Text 上。共用原有 0.4 秒 easeOut 与减少动态效果门控，不增加计时器。
- 设置页输入/输出/缓存、额度及活动页脚统计改为独立数字 Text，说明和日期不参与翻位；设置页汇总/模型、弹窗 tile/会话/模型/占比继续复用同一套方法，条形保留 0.3 秒过渡。ForEach 继续使用 provider、sessionID、provider+model 的稳定身份，未引入按数值重建的 id。
- swift build 通过无 warning。真实刷新及过渡帧观察将在统一运行验证阶段进行；此时尚不将修饰器接入等同于动画验收通过。


## 2026-10-11 跟进修复：统一 Popover 关闭

- 五个弹窗改为 applicationDefined，外部点击由仅在弹窗显示期间安装的 local/global 鼠标监听与已有失活通知收口；Esc、AppKit Cancel、同图标切换、换弹窗、设置/退出动作共用 closeCurrentPopover。
- PopoverPresentation 驱动内容顶部锚点 scale 1→0.96、opacity 1→0，0.18 秒 easeIn；单次 DispatchWorkItem 到期才关闭窗口并执行设置/退出/打开另一个弹窗的后续动作。保留原有打开 spring，不移动窗口；没有常驻动画计时器或轮询。
- 重复外部点击/失活通知保留正在进行的关闭；关闭中再次点击图标立即完成关闭，切换目标则完成旧关闭后打开目标。取消旧任务并核对弹窗身份，防止延迟回调关闭新弹窗。关闭释放 hosting 内容、presentation、鼠标监听与进程采样。
- 减少动态效果开启时开/关均直接完成（本轮最新要求），数字/条形继续读取 SwiftUI accessibilityReduceMotion；产品中没有测试开关。
- clean debug、release、app 打包、严格签名及 diff 检查通过，日志无 warning/error。隔离验证副本复用真实 UI、扫描器、存储与控制器，测试入口仅在 ignored build/verification/followup，不进入产品；生产源日志未修改。
- 原生 UI 已逐个查看 CPU/GPU、内存、硬盘、网络实时卡及 Top10；发现硬盘三行副指标压缩 headline，已在换卡提交通过固定内容纵向理想尺寸修复。共享 sparkline 有最近十分钟数据；hover 鼠标动作因工具窗口定位失败未实测。
- 实际追加 fixture 日志并扫描，Tokens 弹窗和设置页数字刷新。原生截图会等待约 0.5 秒，无法可靠捕获产品 0.4 秒过渡；图层直接渲染又漏掉 SwiftUI 数字文字，故不作为动画证据。在隔离副本放慢相同动画后，原生截图看到弹窗会话/模型、设置页分组数字的翻位中间帧，以及额度条中间宽度；产品仍为数字 0.4 秒、条形 0.3 秒、关闭 0.18 秒。未据此声称所有文字逐项及产品速度的观感验收完成。
- 产品速度副本中五个弹窗各开关 10 次，共 50 次，均正常展示和关闭；最终 shown=0、presentations=0、pending=false、local=false、global=false。Esc、换弹窗、硬件设置及退出按钮路径已运行，退出后测试进程消失；失活关闭也在 UI 检查过程中触发。未逐一目测所有真实鼠标外部点击路径的 0.18 秒中间帧。
- 测试副本首次编译因移除 @main 丢失隐式 actor 隔离，补测试 enum 的 @MainActor 后通过；fixture resets_at 浮点导致整条事件解码跳过，改整数后扫描通过。另一次测试脚本误用相对路径，修正工作目录后重建；这些问题没有修改生产解析逻辑。
- 系统设置「无障碍 → 动态效果 → 减弱动态效果」实测从 off 临时切 on：隔离副本数字与额度条直接跳到最终值，五个弹窗关闭立即完成（副本原本关闭 1.8 秒用于诊断，减少动态效果下没有等待）；最终所有资源状态为零。已通过 UI 将系统开关恢复 off。未逐项捕获所有设置页数字，但复用同一门控。
- 本轮同 open .app、无设置/弹窗、预热 10 秒、各 3×20 秒 CPU：main 3.449/3.798/3.898%（均值 3.715%），分支 3.648/4.048/4.248%（均值 3.981%），差 0.266 个百分点。短时采样不能证明严格一致；动画稳态无任务，长期 CPU 仍待用户同环境观察。原始记录在 build/verification/followup/idle-main.log 与 idle-branch.log。
- 仍待用户确认：产品速度下逐项数字/条形与所有鼠标关闭路径的观感、sparkline hover、长期 CPU 一致性。最新 build/StatsBar.app 已通过 open 启动供测试；停在原分支，不推送、不合并。

## 2026-10-11 硬件小修：330pt 宽度

- 继续 codex/pricing-spacing-anim；硬件 MetricDetailView 与设置页真实预览统一从 420 改为 330pt，Tokens 不变。控制器由 preferredContentSize 自动跟随，无另一处 420 尺寸常量。
- 圆环容器取消 Spacer 两侧额外的 HStack 间距，只保留两环间 28pt；Top10 表头/行同步采用 6pt 列间距、40pt PID、64pt 速率列，保留进程名中间省略。大数字与 sparkline 的共享实现不改。
- swift build 通过；完整构建与运行布局核对在第三主题交付前统一执行。实现阶段未遇到编译错误。

## 2026-10-11 硬件小修：圆环数字动画

- 源码核对发现环心实际是温度与频率、仪表盘使用普通实时卡；用户明确确认「保留现有布局，仅给温度和频率补数字动画」。因此未新增百分比或改仪表盘结构。
- RingGauge 两个数字 Text 在字体/颜色之后、布局之前直接调用已有 animatedNumber；CPU/GPU 位置固定、无按数值变化的 id 或条件分支，不重建 Text。无功耗字段；弧线现有动画不改。仪表盘百分比和副指标原本已有同一动画。
- swift build 通过无 warning；减少动态效果继续使用 ValueAnimations 内置门控，运行观察将在交付前记录。实现阶段未遇到错误。

## 2026-10-11 硬件小修：CPU/GPU 两行状态项与统一验证

- CPU/GPU 模板图改为上 CPU、下 GPU，两行右对齐；CPU 图标仍为原 13×13pt、11pt symbol 配置，纵向居中。与网络共用 twoLineStatusImage 的 10pt 行高 / 20pt 总高；CPU 数字沿用 11pt monospacedDigit，网络沿用 9pt。最大宽度兜底改为一行 100%，百分比补齐、GPU 缺失占位、缓存、原生 bitmap 与点击路径不改。
- clean swift build、swift build -c release、scripts/build-app.sh release、codesign --verify --deep --strict、git diff --check 通过，产品日志无 warning/error。
- ignored build/verification/followup/harness 复制最新产品源码，仅在副本加控制入口/确定性样本；原生 UI 逐个打开四硬件弹窗：圆环、内存分类、内存/硬盘/网络大数字和副指标、sparkline、Top10 与底部工具条均已看图核对。长进程名继续中间省略；CPU 卡按屏幕高度分开核对，没有把所有 CPU 卡一起展开。
- 每秒注入确定性 CPU/GPU 使用率、温度、频率，保持产品 0.4 秒速度；CPU 弹窗与仪表盘分别观察超过 3 秒，原生截图捕获圆环温度/频率与仪表盘百分比/副指标数字翻位中间帧。系统设置减少动态效果实际从 off 切 on 检查，开启时数字显示最终值；最终恢复 off。
- 运行状态项长度：间距 0 时 CPU 内容/总宽 42/42pt、网络 34/34pt；间距 24 时分别 42/66pt、34/58pt。点击测试入口调用原状态按钮 action 后打开 CPU 弹窗。提取真实绘制函数生成 CPU/网络并排 PNG：确认上 CPU/下 GPU、右对齐、图标居中，20pt 总高且 template=true，见 build/hardware-status.png。真实菜单栏深浅色截图与物理鼠标点击仍待用户确认。
- 临时 harness 曾因 SensorUsage 缺 fanRPM 编译失败、Timer closure 触发 MainActor warning，补 nil 参数并切回 MainActor 后副本构建通过；测试修改均在 ignored build 中。基线打包首次指定尚不存在的工作目录，创建目录后修正；重启副本遇到旧进程退出中的 -600，进程结束后重新 open 成功。产品代码未遇到编译错误。
- 最新 origin/main 96ed604 独立 archive/release 打包，两个版本均仅一个 StatsBar 实例、同 open .app 启动、无设置/弹窗、预热 10 秒，各测 3×20 秒进程累计 CPU 时间：main 3.947/5.148/4.248%（均值 4.448%），本分支 3.548/3.898/4.248%（均值 3.898%）。未见空闲 CPU 回退；短时样本不证明长期严格一致。日志在 build/hardware-idle-main.log、build/hardware-idle-branch.log。
- 三主题按宽度 / 圆环动画 / 状态栏布局各提交一次；保留当前 codex/pricing-spacing-anim，不推送、不合并。最新 build/StatsBar.app 已通过 open 启动，供用户测试。验证进度与边界记于 ignored build/hardware-fixes-progress.md、build/hardware-verification-notes.md。

## 2026-10-11 跟进修复：两行百分号削顶

- 继续 codex/pricing-spacing-anim，定位根因：CPU/GPU 的 11pt 字体完整行高约 12.96pt，共享绘制固定为 10pt，两个文字行重叠且上行超出 20pt 画布；此前缩略图检查漏掉了百分号上沿。
- CPU 每行改为 ceil(ascender − descender + leading) + 2，上下各留 1pt；继续 draw(at:) 绘制，右边额外留 1pt，首次最大宽度估算同步增加该 1pt。当前字体度量得到 15pt 行高、30pt 总高；图标保持垂直居中。网络仍传原 10pt 行高、零额外内边距，内存单行绘制不变。
- 临时验证脚本仅存于 ignored build/verification/percent-clipping，直接提取修复前后真实绘图函数，生成 100% / 100% 模板图及 800% 放大对照：两个百分号四周完整；两行文字逐像素与 50pt 参考行高的完整字形匹配。内存 100% 与网络上下行的 PNG 字节分别与修复前完全一致。
- CPU 满值模板由 49×20 变为 50×30pt；完整行高超过原菜单栏图像高度，实际菜单栏的缩放/字号观感尚需用户确认，未把模板图核对声称为真实菜单栏截图。验证图见 build/verification/percent-clipping/comparison-800.png。
- 验证：clean debug build 及宽度估算调整后的增量 debug、release、scripts/build-app.sh release、codesign 严格校验、git diff --check 全通过，产品 0 warning / 0 error。实现及临时字形对比未遇到编译错误。单独追加修复提交，不推送、不合并，停在原分支等待测试。
- 新 App 首次 open 与旧进程退出撞车，返回 -600；旧进程结束后重试 open 成功，新版本已运行供测试。

## 2026-10-12 弹窗背景同步

- 从最新 main/origin/main dd3f5777 新建 codex/popover-bg-noanim；按背景 / 去动画分开提交，不推送、不合并。
- 根因：TokensStatusPopoverView 自带不透明深浅色底与 14pt 圆角，MetricDetailView 根视图没有背景，透出 NSPopover 材质。抽成共享 popoverBackground modifier，两类根视图调用同一定义，颜色保留 Tokens 原值；卡片填充、描边、渐变和 330pt 宽度不改。原生箭头/边框继续由 NSPopover 绘制。
- swift build 与 git diff --check 通过；实现阶段无编译错误。深浅色实际窗口、圆角/箭头连接处待运行核对，未将源码一致当作视觉验收。

## 2026-10-12 移除 Popover 开关动画

- 五个弹窗直接 NSHostingController(rootView:)，统一 .transient / animates=false。删除 PopoverEntrance、PopoverPresentation、spring/opacity/scale、0.18 秒关闭任务、关闭回调状态，以及 local/global 鼠标与 Esc 拦截、失活兜底、popoverShouldClose 拦截；同图标、换弹窗、设置/退出直接 performClose 后执行后续动作。外部点击与 Esc 交回 NSPopover 默认行为。
- ValueAnimations 的数字/条形部分与 dd3f5777 逐字节一致；卡片/圆环绘制与状态栏代码未修改，330pt 保持。
- clean swift build、swift build -c release、scripts/build-app.sh release、codesign --verify --deep --strict、git diff --check 通过，产品日志 0 warning / 0 error。
- ignored build/verification/popover-bg-noanim/harness 复制最终源码，仅副本加入口。五个弹窗各同步开关 10 次，断言 isShown / animates=false / behavior=transient / width=330，通过；关闭调用返回即 isShown=false，最终 shown=0、retained=0、visibleMetric=nil，切换五弹窗再关闭也为零。cycles.log 保存 50 次记录。未把同步控制器测试当成真实鼠标/动画帧验收。
- 验证副本去掉 @main 后丢失隐式 actor 隔离，显式 @MainActor 修复；两次临时脚本工作目录下相对路径错误，修正后执行。副本 SQLite 在 Documents 下的 guarded_open 阻塞，sample 确认后将测试库移至 /tmp，循环测试通过。上述问题均未修改产品代码或生产库。
- 原生 UI 工具读取隔离窗口报 timeoutReached；未完成深浅色真实截图并排对比、圆角/箭头接缝、外部点击/Esc 真实事件、残影视觉与数字/圆环动画观感、状态栏两行与百分号真实显示验收。这些需用户本机确认。原生箭头与边框保留系统实现，没有更改 AppKit 私有层级。
- dd3f5777 独立 archive/release 打包，两个版本同 open .app 启动、无设置/弹窗、预热 10 秒，各 3×20 秒累计进程 CPU：main 5.345/4.196/4.396%（均值 4.646%），分支 3.796/3.947/4.096%（均值 3.946%）。未观察到 CPU 回退，短时样本不能证明长期严格一致；原始结果见 build/verification/popover-bg-noanim/idle-result.json。最新产品 App 已 open 启动供测试。
- 背景与去动画各一提交，交付停在 codex/popover-bg-noanim；不推送、不合并，等待用户测试确认。

## 2026-10-12 回归修复：外部点击未关闭

- 用户实测上一提交弹窗外点击无法自动关闭。回查记录与差异，上一轮把原有的 transient 兼容兜底也作为动画代码一并删掉，遗漏项目既有外部关闭约束；同步开关测试没有覆盖真实事件，不能证明外部关闭正常。
- 保留 .transient、animates=false 和即时 performClose。恢复仅显示期间安装的 local/global 鼠标监听，覆盖应用内外鼠标按下；local 原样返回事件、不吞点击，排除弹窗本身、状态按钮和菜单窗口，避免干扰内部操作/图标切换。恢复 didResignActive 即时关闭兜底；所有显式和原生关闭均移除监听。没有 keyDown 拦截、延迟关闭、内容动画或新计时器。
- clean debug、release、App 打包、严格签名、git diff --check 通过；产品日志 0 warning / 0 error。数字动画、背景、宽度和状态栏代码未改。
- 隔离副本使用最终控制器：五个弹窗各 10 次开关，并逐个直接调用鼠标处理函数传入内部/外部窗口 NSEvent、发送失活通知。内部点击保持打开、外部/失活关闭立即完成、关闭后 shown=0/retained=0/local=false/global=false；连续切换也释放干净。此为事件处理与通知测试，未伪称真实系统鼠标事件验证；记录在 build/verification/popover-bg-noanim/outside-cycles.log。
- 临时副本插入测试方法时缺换行导致编译失败，补换行后构建与测试通过，产品代码未报错。原生 UI 工具报 Invalid app / Running application not found / Ambiguous app identifier，未能执行物理鼠标关闭验收；全局监听真实事件、Esc 和菜单交互仍需用户确认。验证副本已退出，最新产品 App 重启供测试。
- 继续 codex/popover-bg-noanim 追加回归修复提交，不推送、不合并。此修复撤销上一条记录中「删除所有外部监听」的做法，仍不恢复任何开关动画。

## 2026-10-12 验收与合并

- 用户确认弹窗改动验收合格，授权提交合并；解除本任务此前「等待测试、不推送、不合并」的限制。
- 合并前工作区干净，fetch 后 main/origin/main 仍为 dd3f5777；按项目 PR → merge 工作流交付背景、移除动画及外部关闭回归修复。
- 沿用本轮已通过的 clean debug/release、App 打包、签名与事件处理测试结果；本次仅追加验收记录，不改产品代码，不重复构建。真实交互由用户验收确认；短时 CPU 对比不代表长期严格一致。

## 2026-10-13 网络 IP 信息卡

- 从 main `667bacde` 新建 `codex/network-ip-card`，按本地卡片与公网拉取分两个提交；不推送、不合并，待用户真机测试。
- `DetailCards` 新增默认可见 `ipInfo`，旧配置归一化在目录位置插入新卡，保留旧卡相对顺序和后续隐藏/排序持久化；弹窗与设置预览沿用共享卡片渲染，未接仪表盘。
- 本地信息从 SCDynamicStore 默认路由及当前服务读取接口名、网关、DNS，getifaddrs 读取主接口 IPv4、掩码与全球单播 IPv6；卡片可见时每 5 秒更新。各行点击复制，约 1 秒显示勾选标记。
- 公网 IPv4/IPv6 仅由可见卡片触发 HTTPS ipify 请求，3 秒超时、5 分钟内存缓存、in-flight 去重；隐藏/关闭取消请求，手动刷新绕过缓存。断网时清除旧公网缓存并显示失败，恢复网络后重新拉取；IPv6 失败静默隐藏。
- 最终 clean `swift build`、`swift build -c release`、`scripts/build-app.sh release`、严格签名、`git diff --check` 通过，0 warning。独立脚本验证旧配置插入与隐藏持久化、本机 local IP/掩码/网关/DNS 与 networksetup/scutil 一致、公网 IPv4 请求成功及断网缓存失效；本机公网 IPv6 DNS 不可达，符合 best effort。
- 同样从 `.app` 启动、无弹窗时 25 秒累计 CPU：原 main 进程 4.52%，最终分支进程 4.08%；短时结果未见回退，不代表长期严格一致。代码走查确认只有卡片 onAppear 与手动按钮能发起公网请求，隐藏/关闭后取消进行中的请求；未使用代理抓包。
- 首次构建遇到 SystemConfiguration Router 常量名和泛型 ID 推断错误，改用 `kSCPropNetIPv4Router`、`rawValue` 后通过；临时配置测试脚本有多行字符串语法错误，修正后测试通过。真机弹窗视觉、逐行剪贴板、关 Wi-Fi/恢复、用户旧配置实际启动路径与浏览器公网 IP 对比待用户验收。

## 2026-10-15 CPU/GPU 状态栏字号

- 从最新 main/origin/main `69eb03b8` 新建 `codex/statusbar-font-drag-anim`，按字号、拖动动画两主题提交；停在分支等待用户测试，不推送、不合并。
- CPU/GPU 双行改用与网络相同的 9pt medium SF Mono；仍由同一字体测宽和绘制，保留完整 ascender/descender/leading 行盒与上下各 1pt。内存、硬盘、Tokens 及 symbol 尺寸不变。
- CPU/GPU 数字域补齐至三位，避免个位数与 100% 切换改变项宽；占位 -- 同宽。
- clean debug、release、App 打包与严格签名通过，0 warning；使用从实际源码提取的绘制方法核对 CPU/网络字体相等，0/9/44/99/100%/-- 均为 40×26pt，生成位图自查完整百分号及居中。真实状态栏观感与 10 秒项宽观察仍待真机验收。
- 原生 UI 工具读取正式 App 时连接中断（native pipe closed），未能操作状态栏；没有将离屏位图当作真机截图。工作区原有 agent.md 分支清理记录保持未提交。

## 2026-10-15 预览拖动跟随与让位动画

- 仅修改共享 DetailCardPreviewPane：拖动使用手势纵向位移，并补偿重排产生的布局位移；保留 zIndex、1.01 放大、阴影及等高布局占位。拖动开始冻结未变换的卡片高度，按当前逻辑顺序计算布局槽位，继续使用指针 Y 跨相邻卡中线判定，避免渲染偏移和动画中的 frame 干扰判断。
- 其他卡片以 response 0.25 秒 spring 让位，松手 offset 动画归零并沿用 onEnded 单次提交；GestureState 取消路径复位、回滚且不提交，离开页面清理状态。visibleCards 拖动期间忽略更新的 guard 保留。Reduce Motion 时让位/落位无动画，跟随偏移正常。
- 最终再次 clean swift build、swift build -c release、scripts/build-app.sh release、严格签名、git diff --check 全部通过，产品日志 0 warning / 0 error。
- 忽略目录 build/verification/statusbar-font-drag-anim 内临时副本通过 NSHostingView 安装真实共享组件、注入与原手势一致的更新代码：验证三张不同高度卡片跨中线边界、拖动补偿、20 次来回换位、松手单次提交、取消回滚，以及硬盘两卡上下边界。另在副本注入 Reduce Motion=true 验证动画为 nil 且跟随及排序逻辑不变；未修改产品环境读取。
- main 与分支均由 open .app 启动，预热 8 秒、各 2×15 秒累计 CPU：main 11.06/5.26%（均值 8.16%），分支 4.26/4.46%（均值 4.36%）；未见增长，但短时样本及扫描缓存预热差异不能证明长期严格一致。原始记录在 idle.json。
- 验证阶段错误：首次基线构建工作目录尚不存在，先创建后重跑通过；测试副本试图写入只读 accessibilityReduceMotion Environment 编译失败，改为仅在副本注入布尔值后通过。离屏 cacheDisplay 动画抓帧结果不可靠，未作动画观感通过依据。
- 原生 UI 工具重置后曾读取正式 App 弹窗，但 bundle ID 因历史验证副本重复而歧义，完整路径读取后后续操作又 timeoutReached；未完成真实网络/硬盘鼠标拖动、弹窗与预览顺序一致性、状态栏截图与 10 秒观察、真实系统 Reduce Motion 开关验收，需用户测试。产品源码不含探针、无新增轮询或计时器。
- 两个主题各一提交，停在 codex/statusbar-font-drag-anim，不推送、不合并；保留原先未提交的 agent.md 分支清理记录。


## 2026-10-21 截图与钉图：提交 1（引擎）

- 从最新 origin/main ccab71fd 新建 codex/screenshot-pin；原有 agent.md 未提交记录单独 stash 保留，交付时恢复。
- 从 Shotnix 1658678 裁剪单屏拖选 overlay，删除多模式、微调、放大镜及其 Settings/History/Annotation 等引用；补入原仓库 MIT 版权与许可正文，根目录添加 THIRD_PARTY_NOTICES.md。上游这几个 Swift 文件无逐文件版权头，采用上游 LICENSE 原文。
- ScreenshotEngine 仅触发时运行：CGPreflight/CGRequest 权限路径；缺权限一次请求和中文引导、设置直达与重启提示。鼠标屏幕选区，松手完成，Esc/右键取消并拆除视图和窗口。
- 按该屏全局 frame / backingScaleFactor 换算 display-local top-left 像素矩形；SCK sourceRect 按 SDK 要求用 point，width/height 用原生像素。orderOut 后等 compositor 100ms，同时用 SCContentFilter 排除 overlay ID。无常驻轮询。
- swift build 与独立真实源码坐标 harness 通过：1×/2×、200×100pt → 400×200px、负坐标/上方副屏、越界裁剪和空选区。最初误用 NSBezierPath.fill(using:) 编译失败，改成 NSRect.fill(using:) 修复。新 SDK 对既有 NetworkIPInfoCard 的 Combine 隐式导入发出 warning，补显式 import Combine 以满足零警告要求。权限/真实多屏与内容对位留待最终桌面验收。


## 2026-10-21 截图与钉图：提交 2（悬浮条与钉图）

- 裁剪 Shotnix PinnedWindow 与 QuickAccessOverlay，仅保留四动作条与无边框 nonactivating 浮窗，附上游 MIT 原文；删除自有 Settings/History/Hotkeys/Annotation 依赖。无弹簧或入场动画。
- 悬浮条在选区右下附近按 visibleFrame 钳制；单次 6 秒 Timer（仅窗口存在时），Esc/关闭清理；复制/保存后台 PNG 编码，完成态 0.9 秒后消失；失败显示反馈，钉图满 10 张提示且不执行。保存到 ~/Pictures，独占写入防同秒覆盖，冲突追加 _1/_2。
- 钉图 .floating + canJoinAllSpaces/fullScreenAuxiliary，可拖动，采用上游 resizable + aspectRatio 拖边角等比缩放；右键原生菜单仅复制/保存/关闭。每张仅持有同一 ScreenshotImage/CGImage，视图直接绘制原图，不生成缩放位图；关闭清空 image、contentView 和管理器引用，无历史或自动落盘。
- swift build 通过无 warning。独立 harness 编译真实源码，验证上限/拒绝第 11 张、关闭弱引用释放与槽位复用、30 次选区 Esc/右键取消（完成仅一次、窗口及视图拆除）、松手全局 200×100pt 选区、PNG 400×200px 往返、Pictures 同秒两文件及内容、剪贴板 PNG、悬浮条边缘位置/6 秒超时/Esc 清理，全部通过；测试保存文件已删除。
- 最初调用 beginSheetModal 命中 async 重载，改用显式 completionHandler 修复；临时 harness 的 throwing precondition 改为先读 Data 后断言。真机拖动/拖角缩放/跨桌面、在其他 app 粘贴和 RSS 仍待交互验收；程序窗口测试不等于物理鼠标测试。


## 2026-10-21 截图与钉图：提交 3（设置、热键及迁移）

- 功能组 radial → screenshot → tokens；截图页包含总开关、热键录制器、CGPreflight权限状态（进入页/激活时刷新，不请求权限）、未授权直达系统设置、重启说明与 ~/Pictures。AppSettings 新增 ScreenshotSettings，decodeIfPresent 默认 enabled=true / ⌥⌘A，schema 6→7；现有设置原样保留。
- AppDelegate 独立 ScreenshotController / HotKey，沿用 Carbon 注册与deinit注销；改键先释放旧实例，关闭开关注销并取消当前选区/悬浮条。两页录制期间暂时暂停全局键，Esc/离页恢复；SettingsStore 拒绝与另一功能相同 keyCode+modifiers 的后保存操作并返回中文错误，不改变旧键。旧v6径向菜单已占⌥⌘A时保留旧绑定，截图热键不注册并在页面提示，防止双触发。
- 最终 clean swift build、swift build -c release、scripts/build-app.sh release、codesign --verify --deep --strict、git diff --check 通过，产品0 warning/0 error；Package.swift/Package.resolved与ccab71fd完全一致。MIT声明进入App Resources，内容与根目录一致；截图回调返回像素对齐后的全局选区坐标。这两项收进第一提交，最终仍严格三个提交。
- 独立UserDefaults迁移harness：v6缺字段启动、v7落盘/重读、所有旧字段JSON逐项相同、缺子字段默认、双方冲突拒绝不改设置、按键显示字符串不影响组合身份、⌘/⌃校验、改键与关开持久化，全通过。没有改用户配置作测试。
- 实际AppDelegate复制到独立harness，仅将UI/采样控制器换test double并隔离设置，使用依赖原始HotKey与Carbon注册：句柄非空，改键旧对象释放且注销，关开注册数量正确，录制暂停/恢复，冲突只保留一项，回调门控，均通过；这不是其他app前台真实物理按键验收。直接编译依赖源码的harness有依赖retroactive及测试weak变量警告，未改第三方源码；产品SwiftPM无警告。
- 第二提交的窗口harness补验全部四个真实按钮performClick、钉图上限提示、复制/保存完成态及消失，全部通过；测试PNG已清理。弱引用断言证明图像释放，不冒充RSS验收。
- main ccab71fd独立archive打包，两版本同open -n .app启动，仅单实例，无设置或弹窗，预热10秒，2×15秒累计CPU：main 4.330/4.264%（均值4.297%），分支3.997/4.065%（均值4.031%）；未见回退，不能证明长期严格一致。初次脚本用/tmp路径匹配不到真实/private/tmp进程，改realpath后重新测量。
- 原生UI工具通过正式App完整路径读取报timeoutReached；NSHostingView离屏cacheDisplay内容不完整，不作视觉通过依据。权限撤销/重授权及重启、设置状态、浏览器前台全局键、真实副屏/Retina内容对位无黑边与overlay不入镜、外部粘贴/文件打开、真实拖动/拖角/跨桌面/右键和RSS回落仍需用户测试。相关日志和测试代码在ignored build/verification/screenshot-pin，详细边界见VERIFICATION.md。
- 最终停在codex/screenshot-pin，按引擎/悬浮条钉图/设置热键迁移三提交，不推送、不合并；原工作区agent.md记录恢复为未提交。新App重启供用户测试。


## 2026-10-21 截图 v2：提交 1（四工具编辑器）

- 用户真机验收 v1 后授权推送/PR/merge。已推送 codex/screenshot-pin，PR #8（https://github.com/Slade-2/StatsBar/pull/8）以 merge commit 合并为 main b4362dc；祖先检查确认包含3a67aae/b0810b3/259bc3d。从最新 main 新建 codex/screenshot-annotate。原有agent.md未提交差异逐字节保持，不进入任何提交。
- 读取 v1 固定 Shotnix 1658678 的 Annotation 六文件；仅摘 AnnotationObject 的四工具几何/文字布局与 AnnotationRenderer 的箭头、统一原生导出、正向绘制、遮挡失败不露原图等路径，保留 MIT 全文。Canvas/Window/文字输入/工具条按四工具重新实现，无其他工具或自有历史/设置耦合，无新依赖。
- 标注对象采用左上角像素坐标的值类型；原始ScreenshotImage不可变，撤销/重做为对象数组快照，一次拖动仅落一个快照。六色默认红、细中粗三档默认中，控制线宽/字号/像素化块大小；点选可移动、Delete删除、点击输入文字与双击文字重编，Command Return确认，Esc/取消/关窗直接取消，无未保存弹窗。
- 视图只做等比显示变换；完成时按原CGImage width/height在1px坐标上下文中绘制，输出pointSize不变。马赛克为40/64/96px档降采样后最近邻放大，只缓存很小的低分辨率tile，替换区域不透明，分配失败盖灰色不显示原文。预览与导出使用同一Renderer。
- swift build通过，产品0 warning。独立真实源码harness验证1200×800px四工具输出、上下角像素/方向、取消PNG逐字节不变、三档马赛克不同且块内像素均匀不透明、10步撤销重做与分叉清redo、真实canvas NSEvent绘制/移动/Delete/文字双击重编、6次CmdZ/ShiftCmdZ、改变窗口大小前后导出PNG完全相同、完成回图，全部通过。100%看native-all-tools.png，箭头/矩形/文字锐利；三档对示例账号/密码文字打码后不可辨认。
- 3600×2200原图→1200pt预览，连续60帧变化的马赛克区域绘制，中位3.51ms/p95 3.79ms；此为离屏同渲染管线计时，不代替真实触控板/副屏交互。源码未遇编译错误；临时harness的weak变量有未变更警告，不属于产品。未接入悬浮条，留在第二提交；最终clean/release/打包及CPU比较将在第二提交后验证。


## 2026-10-21 截图 v2：提交 2（悬浮条接入与验证）

- 悬浮条在钉图前加入铅笔图标“标注”，条宽同步增加并保留边缘钳制。点击先关条，再创建唯一AnnotationWindowController；编辑时再次触发只前置当前编辑器。完成回流新ScreenshotImage，取消/Esc/关窗回流同一个原图对象，原选区与屏幕位置继续用于回条；已有钉图不改。关闭截图总流程时抑制回条，退出时释放所有。
- THIRD_PARTY_NOTICES扩大Shotnix范围到AnnotationObject/Renderer四工具子集，并说明Canvas/Toolbar/Window/TextEditor仅参考；许可证正文不改并随App Resources打包。Package.swift/Package.resolved无差异，不新增依赖或设置持久化。
- 第一提交补上窗口级⌘Return处理，避免文本系统不同command selector影响文字确认；最终harness覆盖按键。最终clean swift build、swift build -c release、scripts/build-app.sh release、codesign --verify --deep --strict、git diff --check全部通过，产品及两个harness均0 warning/0 error。
- 真实源码集成harness：五按钮顺序、悬浮条钳制/先关条再开窗、单编辑器；取消/Esc/关窗回同一原图对象且复制PNG字节相同；完成→回条→钉图/保存与预期原生合成PNG逐字节一致；旧钉图始终持有同一图像；关闭总流程不复活条且释放控制器，closeAll清理，全部通过。保存测试文件已删除，生产源码不含测试入口。
- 最初释放测试要求close当下weak立即nil而失败；排查时bar/editor字段已nil、窗口已不可见，下一轮runloop后weak为nil，确认AppKit延迟自动释放而非持有环，改在runloop后验证并保留即时/后续日志，未改产品绕过。临时harness的weak未修改warning也已清理。
- 最终四工具输出仍1200×800px，改显示尺寸前后PNG相同；100%导出样例箭头/框/文字锐利，账号/密码三档打码不可辨认。10步快照撤销重做、6次真实Window键处理CmdZ/ShiftCmdZ、文字双击重编/移动/Delete、取消原图PNG字节相同均通过。3600×2200原图60帧变化马赛克预览计时中位3.94ms/p95 4.38ms，非物理交互验收。
- main b4362dc与最终v2均同open -n .app启动、仅单实例、无窗口、预热10秒、2×15秒累计CPU。首轮main3.999%、v2 4.332%有差异，主动复测后main 4.065/4.199%（均值4.132%）、v2 4.133/4.199%（均值4.166%），未见持续回退，不证明长期严格一致；原始首轮与复测日志均保留。源码新增逻辑无空闲定时器或轮询。
- 浏览器本地file URL被策略拒绝，未绕过，改用公开页尝试前台触发；正式StatsBar完整路径AX读取仍timeoutReached，无法确认真实选区/编辑器交互。测试页已关闭。editor-preview.png的cacheDisplay原生控件文字不完整，不作为完整UI视觉验收；native-all-tools.png是真实Renderer原生导出。中文输入法/真实鼠标与键盘、接近全屏Retina流畅性、真实副屏对位及外部保存/钉图交互仍待用户实测。
- 详细证据和harness在ignored build/verification/screenshot-annotate/VERIFICATION.md。v2按核心编辑器/悬浮条接入两个提交停在codex/screenshot-annotate，不推送、不合并，最终App已运行供测试。原有agent.md差异仅比较时HEAD blob hash变更，归一化后逐字节相同，未纳入任一提交。


## 2026-10-21 截图 v2 修复：提交 3（原地冻结选区）

- 用户反馈原来的“悬浮条→标注新窗口”操作割裂。本轮继续39a862d上的codex/screenshot-annotate，追加提交，不新建分支、不推送、不合并。原有agent.md未提交记录保持原样，采用HEAD正文加本次追加记录单独暂存，不包含原差异。
- ScreenshotEngine先按鼠标所在屏幕抓一次原生分辨率整屏，再由ScreenshotController显示唯一AreaSelectionWindow；overlay尚未创建，因此不会入镜。权限预检/单次请求及引导不改，无新增常驻计时器。所有后续选区从同一冻结帧裁出，不再读取桌面。
- 改造原选区overlay：框选后保留，选区外暗化、八手柄缩放、边框/内部拖动、方向键1pt/Shift10pt、选区外重新框选。一行工具栏默认下方、底部放不下翻上方、近全屏贴内部底边，根视图承载不受选区裁剪；双击内部完成，Esc/右键/✗取消，复制/保存/钉图直接结束。删除QuickAccessOverlay及旧二段入口，钉图本体、上限和设置不动。
- 仅给原Renderer补sourceRect和releaseSource：对象绘图路径保留，完成在原选区像素尺寸上下文里直接输出独立图像，不把CGImage.cropping共享的整屏底层数据带进钉图。关闭显式清空view/Renderer冻结引用和临时Esc监听，即便AppKit仍持有window或测试持有旧view也不持有冻结帧。输出编码期间锁选区，取消继续可用，失败保留会话提示。
- swift build、独立真实源码harness通过（零warning）：移动前后输出像素对应冻结帧不同位置；200×100pt→400×200px；八方向手柄和缩放输出尺寸、1/10pt微调、负坐标屏幕转换、外部重选、工具栏下/上/内翻转与钳制、双击完成、三条取消路径、持有输出/旧view时冻结对象仍立即释放。标注融合和标准field editor在提交4进行。
- 工具编辑第一次试图在同一个apply_patch里Delete/Add同一路径被拒绝，未改文件；改用整段替换后成功。产品编译未遇错误。验证代码和日志在ignored build/verification/screenshot-inplace。


## 2026-10-21 截图 v2 修复：提交 4（原地标注融合）

- 复用现有AnnotationCanvas/Object/Document/Renderer：原选区成为canvas视图边界，去掉独立窗口fit留白，坐标仍为选区左上角原生像素；移动/缩放仅改frame/sourceRect，不重建或缩放标注对象，完成由既有Renderer在当前原生裁切尺寸合成并裁掉越界内容。保持模型、箭头/矩形/文字/像素化算法及快照撤销逻辑，不复制全图作预览。
- 一行工具栏补齐四工具、直接可见六色和三档、撤销/重做、钉图/保存/取消/完成；工具可再点关闭回到内部拖框。独立chrome层显示完整边框/八手柄，canvas裁剪而toolbar为根视图兄弟，近全屏贴内仍可点。事件优先工具栏→手柄/边框→标注/文字→无工具内部移动，外部重选清对象和历史；按键1/10pt、CmdZ/ShiftCmdZ和Delete保留。
- 文字用NSWindow标准共享fieldEditor、NSTextViewDelegate命令和原地布局，原有文字对象提交/重编逻辑沿用；不在每次组合输入更新时反复改字体。双击文字重编，其余内部双击完成并复制。删AnnotationWindowController及自定义文字输入子类，QuickAccessOverlay已在提交3移除，无独立窗口或二段入口。第三方声明改为一体化canvas；钉图本体/上限、设置、依赖不变。
- 三套最终真实源码harness零warning/error全部PASS：冻结移动后新位置像素；400×200px原生输出与缩放；八手柄、负坐标屏幕、方向键、工具栏翻转钳制；相对箭头移动及缩小裁剪；四工具/真马赛克三档、10步撤销重做和10次窗口快捷键；toolbar真实action、标准fieldEditor身份/marked text中文模拟/双击重编、对象移动Delete、外部重选清历史；编码busy禁止编辑且可取消；三个取消路径不改原图/剪贴板/旧pin，待编码取消不写剪贴板；✓/保存/钉图PNG逐字节匹配合成，第11张拦截且保留会话，关闭清源并保持旧pin。保存测试文件已删除。
- clean swift build、swift build -c release、scripts/build-app.sh release、codesign严格校验、git diff --check全部通过，产品0 warning；没有新增依赖或空闲计时器。3600×2200原图60帧变化马赛克预览中位3.57ms/p95 3.64ms，为离屏同渲染路径，原生导出边缘100%检查锐利，示例文字打码不可辨认。
- 同open -n .app启动预热10秒、2×15秒累计CPU：main b4362dc 4.266/4.465%（均值4.365%），本分支3.933/4.265%（均值4.099%），短时未见回退。main归档73个源码/构建文件逐blob匹配main。首个main测量在尚未完成时误启动branch导致进程退出，样本作废，改为等branch结束后单独完整重测main；未改产品绕过。
- 原生合成UI验证App的AX及真实截图成功，确认完整八手柄、选区暗化、六色三档及单行工具条外观；随后的鼠标自动化30秒timeout，harness已关闭。真实热键冻结、鼠标/中文输入法、副屏对位和大Retina实际流畅性仍待用户真机确认，不把NSEvent/marked text模拟当成物理通过。临时harness弱变量warning修掉后最终编译0warning；产品没有编译错误。证据在ignored build/verification/screenshot-inplace/VERIFICATION.md。
- 两个追加提交留在codex/screenshot-annotate，不推送、不合并，最终App供用户测试。原有agent.md未提交差异保持原样，单独暂存本次追加记录，不纳入原差异。


## 2026-10-21 截图修复轮2：提交5（透明文字与逐工具菜单）

- 继续4972fde上的codex/screenshot-annotate，按5/6/7三提交，不新分支/推送/合并。原有agent.md差异保留且不纳入提交；进度追踪沿用SCREENSHOT_ANNOTATION_TASK.md。
- 标准field editor关闭drawsBackground、背景clear、无focus ring，markedTextAttributes背景clear且保留标准下划线；文字/光标与标注色同步，调色/字号时保留当前输入控件。未改文字对象提交及原生绘图算法。
- 一级移除六色色板和细中粗分段，只留四工具/撤销重做/四出口。新增独立AnnotationOptionsBar作根视图兄弟，下/上/近全屏内按两条总高度布局并保持6pt邻接，不受选区裁剪。六色预设及NSColorWell自定义色进入二级，系统取色panel高于捕获窗，结束恢复其层级并关闭；每工具会话内独立颜色和pt数值，切回/选中对象回显，下一会话重置。
- 删除AnnotationWeight及全部旧三档映射，值对象保存sRGB颜色与原生像素size，Canvas统一points×pixelsPerPoint。默认箭头/框3pt、字16pt、马赛克12pt，对应范围1–20/8–96/2–60。统一AnnotationThicknessControl预览+pt数值，滚轮1pt/事件、精细delta累计10才走一步，单事件最多1步并钳制；只在滚动期间用300ms一次性任务收尾。Document沿用数组快照，增加连续修改前后两个快照合一，实时预览不生成图像副本，不新增空闲轮询。
- swift build与真实源码OptionsChecks通过，0warning：一级10按钮无旧控件、每工具互不串值、自定义色单次undo、5pt→10px、连续滚动一次undo、精细delta/极值、fieldEditor身份/中文marked text透明、保留输入时改色字号/光标、二级下/上/内邻接与事件优先、重选清历史、原生尺寸与关闭释放。
- 产品未遇编译错误；临时harness首次对可选markedTextAttributes漏解包导致编译错误，按真实SDK可选类型修正后通过。截图取证、模糊和箭头三点及最终clean/release/CPU验证留后两提交。源码实际只有矩形/打码包围框与移动，缺缩放柄，已向用户说明提交7补上区域对象手柄以满足验收。


## 2026-10-21 截图修复轮2：提交6（马赛克/模糊双模式）

- 打码对象新增redactionMode（默认.mosaic，省略字段的现有构造仍为像素化）；size继续原生像素。二级菜单用马赛克/模糊分段与同一滚轮控件，分别2–60/1–60pt、默认12pt，两个模式会话内各记强度；选中对象切模式/强度即时更新并可撤销。一级工具名称改为“打码”，不引入额外工具。
- 原像素化仍为降采样+最近邻放大和小tile缓存，只改强度来源。新增CoreImage CIGaussianBlur：先从冻结帧裁出打码区域，再clampedToExtent模糊并cropped回原区域，框外像素无法进入滤波；预览和合成共走同路径。仅缓存一个处理后的模糊区域，CIContext按需创建、关闭clearCaches并释放；保留不透明安全底色/失败盖灰逻辑，不加依赖/空闲工作。
- swift build、OptionsChecks和RedactionChecks均通过且0warning：同段示例账号/密码默认12pt（Retina24px）分别马赛克/模糊后100%查看不可辨认；强度改变输出不同；像素化实测块24px；1200×800原生输出；缺mode默认马赛克；大半径120px处理全蓝区域，四边每像素仍纯蓝不透明，框外纯红完全未被拉入且保持不变；模式菜单真实action、独立强度、选中联动及6步undo、输出和释放。未遇编译/测试错误。
- 证据与两种原生PNG在ignored build/verification/screenshot-options；最终三项clean构建和CPU/真实透明文字截图于提交7收尾。


## 2026-10-21 截图修复轮2：提交7（三点箭头及最终验证）

- 箭头对象补可空control，未设时自动中点直线。预览/导出同走二次贝塞尔曲线，头部向量取end-control的终点切线；按末端弧长收短shaft防止圆头伸出箭尖。曲线命中/边界、整体移动含control同步，像素坐标和原生导出尺寸不变。
- 箭头选中只画起/终两个方柄与曲线上中点圆柄，无蓝色包围框；弯曲柄按B(0.5)=P0/4+C/2+P1/4反算C，保留抓柄偏移防跳变。一拖只在mouseup落一个既有快照。矩形/打码补八柄区域缩放（原代码只有框/移动，已预先说明），文字继续点选移动/双击重编。
- 控件收尾修正：NSColorWell.super.activate实测会把预设的1001重置为3，修为激活后再设置1001/orderFrontRegardless；最后验证高于截图1000且可见，关闭恢复旧level。滚轮控件在目标或外部值变化时结束旧交互，覆盖“未停滚即undo再滚”的新分组边界；暴露标准可访问标签/pt值，无新增空闲计时器。
- 最终clean swift build、swift build -c release、scripts/build-app.sh release、codesign严格验证、git diff --check通过，产品及6套源码harness均0warning/0error。旧AnnotationWeight/chooseWeight/mosaicBlock/三档映射检索为空；Package.swift/Package.resolved、引擎/controller、钉图及设置未改。模型/renderer原MIT头保留，不引入第三方依赖。
- Options/Redaction/Arrow/Flow全部PASS：每工具状态隔离/自定义色和选中实时属性undo、精细delta累计/1pt步进/限值/连续滚动合一（含中途undo再滚）；标准fieldEditor透明marked text/输入中改色字号/光标；双菜单翻转邻接钳制与优先级；模式/强度切换undo、默认12pt=24px马赛克、模糊四边纯蓝不混框外红；端点/弯点无跳变、切线箭头、一拖一undo、曲线移动/区域八柄缩放、10步快照、显示缩放前后导出PNG逐字节相同；冻结选区移动缩小裁剪、三个取消/异步取消、曲线+框+文字+模糊合成后复制/保存/钉图PNG逐字节一致、10张上限和资源释放。
- 原生验证App使用生产控件与已知渐变底图，截图transparent-marked-text.png取证key=true/fieldResponder=true/marked=true/background=false的组合态模拟、文字无白底边框；transparent-live-color.png展示原生点击后输入文字即时变蓝；three-point-arrow.png仅三点且一级瘦身/二级设置可见。原生改色/撤销和✗关闭已成功，验证App已退出。原生导出曲线100%查看锐利，默认两种打码示例账号密码均不可辨认。
- 3600×2200图60帧变化mask+曲线，同Renderer离屏预览：马赛克首次12.78ms/中位3.40ms/p95 3.63ms，模糊首次23.69ms/中位6.15ms/p95 7.30ms；非实体设备帧率。
- 同open -n .app、预热10秒、2×15秒累计CPU：main4.465/4.265%（均值4.365%），分支4.000/4.665%（均值4.332%）。归档main73个源码/构建文件逐blob匹配b4362dc；顺序完整测量，未见短时回退，不代表长期严格相等。

- 产品无编译错误；取色器测试暴露上述层级重置根因已修。临时区域夹具两次失败分别为新打码与旧矩形角重叠、边框移动落在中手柄5pt内，按现有规则分别命中对象/进入缩放；改为非重叠区域和远离柄的边框后通过，未改产品命中规则绕过。UI harness迁入Task的局部函数actor warning补显式@MainActor后最终0warning。
- 原生滚轮API两入口AXError.notImplemented，原生拖拽尝试也未观察到形状变化；只将对应NSEvent注入验证记程序通过。真实中文输入法/候选窗、实体滚轮/触控板及拖柄手感、真实副屏与大Retina/SCK端到端待用户测试；不把setMarkedText模拟当真实IME验收。详细证据在ignored build/verification/screenshot-options/VERIFICATION.md。
- 最终5/6/7三提交留codex/screenshot-annotate，不推送、不合并；最新App已运行供测试。原agent.md未提交差异原样保留，仅单独暂存这次追加记录。


## 2026-10-21 截图修复轮3：提交8（画布滚轮、文字角标与双击）

- 继续632e14c上的codex/screenshot-annotate，按8–11追加四提交，不建分支/推送/合并；原agent.md差异单独保留不进提交，沿用任务文件跟踪。
- Window scrollWheel按事件位置分流，选区画布（包括field editor上方）激活工具/选中标注时转发到同一个AnnotationThicknessControl；canvas直接事件也复用该回调，无第二份调值/累积/undo逻辑。文字四角手柄按对角锚点投影比例更新8–96pt字号并预览二级数值，mouseup仅落一次既有快照，原生像素渲染不改。
- 文字按钮用模板T字形避免textformat符号本地化成“格式”，提示/无障碍为“文字”，其余工具不改。
- 双击单独核查：632e14c实际在AreaSelectionWindow/AnnotationCanvas已有clickCount分支，与反馈“全仓没有”不符，已在commentary说明；缺陷是工具激活时也完成。本轮明确补齐两处无工具条件、文字优先重编、进行中拖动保护，继续调用原onAction(.copy)出口。最终还会通过Controller注入会话核验合成PNG/剪贴板/关闭，不把单回调当端到端验收。
- swift build与CoreChecks实际源码harness通过（0warning）：非数值框画布滚轮对箭头/文字/打码同步pt与undo；文字四角16→24pt且一撤销还原；无工具双击完成、文字重编、箭头激活及拖动中不完成，模板T标签正确。临时NSEvent子类首轮漏覆写hasPreciseScrollingDeltas导致探针访问空底层事件崩溃，补齐测试事件属性后通过；产品无编译错误，未改产品绕过。


## 2026-10-21 截图修复轮3：提交9（钉图热键与保存目录）

- ScreenshotSettings增pinHotkey默认⌥⌘P、saveDirectory默认~/Pictures，decodeIfPresent并schema7→8自动回写。截图页两热键录制复用原规则/录制暂停，保存目录NSOpenPanel仅选文件夹+恢复默认。三个setter对另两功能按keyCode/modifiers（忽略显示标签）拒绝冲突，加载异常配置时注册优先级避免同时触发。
- AppDelegate独立pin HotKey实例注册/注销/暂停/换键，跟随截图总开关。会话有选区走原合成钉图出口；无选区提示先选区，不误读剪贴板；无会话读PNG/TIFF/JPEG/NSImage可解码内容，按主屏backing scale给pointSize并走原Store尺寸钳制。无图/10张上限非模态短HUD，不改钉图拖动/缩放/图像持有行为。
- ScreenshotOutput.save接目录参数；自定义目录不存在/非目录/不可写或实际写失败回退~/Pictures；原独占同秒加序号规则保留。截图与钉图右键保存都传当前设置目录，成功HUD始终注明实际保存目录（包括回退）。HUD仅展示期间有一次性1.8秒收尾，无常驻轮询。
- swift build（0warning）、Settings/IO/Registration源码harness通过：隔离UserDefaults v7→8保留全部原设置并回写/重载；三方冲突拒绝不改配置；实际AppDelegate+已编译HotKey实例换键旧对象释放、开关、录制暂停与handler门控、加载冲突单路注册；纯文本HUD/PNG主屏scale钉图/带标注会话钉图/10张与释放；新目录/同秒序号/删除后回退和HUD实际Pictures路径。
- 双击独立端到端验证已通过：无工具选区内部clickCount2驱动真实Controller→合成含矩形PNG→剪贴板逐字节相同且session关闭；位置在AreaSelectionWindow.mouseDown/AnnotationCanvas.mouseDown，优先级详见提交8及最终报告。
- 临时IO夹具首次用带/不带目录标志URL直接比较导致断言失败，改比较标准path后通过，产品目录正确；临时Hotkey harness直接临时对象调用产生weak生命周期warning，改持有delegate后最终0warning。生产未遇编译错误。所有保存测试文件已删，失败夹具仅留OS临时目录待收尾清理，不含用户数据。


## 2026-10-21 截图修复轮3：提交10（窗口/元素候选）

- 会话创建前保存CG普通层窗口的前后顺序/边界，排除桌面/系统小窗与非0层；Quartz全局→当前显示器左上pt转换支持负坐标/上下副屏。候选高亮取冻结时窗口边界，<4pt单击确认，达到阈值手选覆盖候选，已确认选区原移动/缩放/重选逻辑不改。
- 已有AX授权时按目标窗口pid查询元素并沿父链去重构建包含层级；窗口已移动则回退冻结窗口边界，未授权直接窗口级无授权弹窗。串行后台最多一个查询和一个最新pending，100ms触发节流、单消息80ms/总查询350ms预算，generation丢旧结果；确认/关闭取消pending并使在途结果失效，不持有冻结图像。Tab/ShiftTab与悬停滚轮按同一累积步进切层级；截图设置页辅助功能状态/系统设置深链随激活刷新。
- swift build与Core/Candidate/Async源码harness通过0warning：负/上下屏坐标、层级去重包含、Tab反向/极值、精细滚轮累积、单击/拖动阈值；真实CGWindowList普通NSWindow命中；81次快速hover仅两次查询、旧结果/关闭后回调丢弃（AX查询夹具替换，调度为生产代码）。当前系统AX已授权，真实外部应用三个点父链分别1/11/5层，未读取文字内容。
- 真实AX检查发现Electron大量同边界父节点会超过最初24层上限、使小元素回退整窗；扩大到64层并保持350ms总预算后得到11/5级候选。测试窗口需等WindowServer提交后再取列表，首次立即取列表导致前台旧窗口命中，夹具等待300ms后通过；未改产品窗口次序规避。


## 2026-10-21 截图修复轮3：提交11（放大镜、色值与提示卡收尾）

- 新增根overlay兄弟NSView放大镜/两列提示卡，不截获鼠标、不进入renderer导出。ScreenshotGeometry统一全局→原生像素位置，冻结帧仅裁15×15 sRGB小tile（网格/中心描边），显示坐标与HEX/RGB；位置偏移/翻转/屏内钳制，框选/绘制/移框/缩放拖动隐藏、抬手恢复。只缓存小tile及像素坐标，不复制整屏；close清tile/任务，保留已关root的weak ScreenshotImage也归零。
- Shift独按释放时切换格式，遇其他按键/修饰键组合/拖动取消切换，避免Shift+方向键/Tab误触；C逐字复制当前显示格式的色值、800ms“已复制”。live标准field editor期间两个快捷键不截获，C照常输入、组合态逻辑未改。
- 提示卡列本应用实际支持的Tab/ShiftTab、滚轮、色值Shift/C、1/10pt方向键、无工具双击、CmdZ/ShiftCmdZ、当前pin绑定、Esc/右键；光标/选区与固定卡区域重叠时120ms淡出、离开恢复。pin设置经Controller透传当前会话/后续会话。冻结先于UI，SCK同时显式排除本进程statusBar及以上overlay/HUD/color-panel窗口；原有floating钉图及普通窗仍可入镜，无新增常驻timer。
- 像素探针发现贴顶小tile用top-left偏移绘入bottom-left bitmap会采到第7行，改requested.maxY-clipped.maxY后四角/边缘/内部均精确，纯黑#000000/纯白#FFFFFF。补4pt确认距离用原始事件坐标、选区仍沿用整pt取整，微小无选区点击后恢复hover。
- 最终clean swift build、swift build -c release、scripts/build-app.sh release、codesign --verify --deep --strict、git diff --check通过；全部产品/harness构建日志0warning/0error；Package.swift/Package.resolved相对632e14c无改动。Core/Settings/Registration/IO/Candidate/Async/Accessory/Options/Arrow/Redaction十套PASS，另Performance离屏大图60帧：马赛克中位3.56ms/p95 3.68ms，模糊中位6.68ms/p95 7.13ms。三点箭头、十步undo、透明marked text、二级菜单、原生分辨率/打码/区域调整/保存钉图10张及释放回归均通过。
- 原生UI验证App用生产控件+合成冻结图：C显示已复制、鼠标进卡片区域隐藏、T按钮与工具菜单清楚；关闭箭头工具后真实双击选区空白处触发复制/close，740×440px PNG与系统剪贴板逐字节相同。另真实Controller程序事件双击合成带标注PNG并关闭session通过。双击实现位置为SelectionOverlayView.mouseDown（AreaSelectionWindow.swift）及AnnotationCanvas.mouseDown；基线实际已有clickCount，但缺工具/拖动优先级，本轮明确修正，未附和“从未有代码”的错误定位。
- 当前外部应用真实AX边界链1/11/5级；本应用普通窗保留窗口级避免AX命中自身overlay，超时/不支持/窗口移动也安全降级。CUA纯Shift返回keyPressIncludedNoNonModifierKeys，实体滚轮/拖动此前接口不支持，所以只记NSEvent注入通过；真实中文IME、副屏/Retina实体输入、权限撤销/重启和SCK端到端仍待用户，不把合成图截图当完整屏幕采集实测。
- 临时harness pngData抛错/可选类型与private属性误用编译错误修正；weak资源探针warning通过显式释放测试弱引用后归零。曾在Options编译期间改同一源文件触发modified during build，等源码稳定后单独重编全通过，无产品绕过。
- 顺序同open -n .app、预热10秒、2×15秒累计CPU：main4.133/4.132%（均值4.133%），分支3.665/3.800%（均值3.733%）；74个基线源码/构建文件逐blob匹配b4362dc，先schema7主线再分支实际回写8，不并行跑编译/UI；短测未见回退。完整证据ignored build/verification/screenshot-round3/VERIFICATION.md，临时保存测试文件/目录已清。
- 按8/9/10/11四个追加提交停在codex/screenshot-annotate，未推送/合并/main改动；最终测试App保持运行。原agent.md未提交5行差异原样保留，仅本任务追加记录独立入提交。


## 2026-10-21 钉图修复轮4：提交12（滚轮缩放）

- 继续766be91上的codex/screenshot-annotate，按12/13/14追加、不推送/合并。原agent.md未提交差异保存并原样保留，仅追加记录独立暂存；任务沿用SCREENSHOT_ANNOTATION_TASK.md。
- 钉图view→panel滚轮直接转发，不makeKey/activate；复用ScreenshotScrollSteps的离散1格/精细delta累计10/每事件最多一步。乘1.1或其倒数，300ms静默后下次事件重置（无计时器）；修改原window frame，拖角仍用同一frame，无显示bitmap副本。
- 按当前显示器visibleFrame与原aspect计算100pt最小宽/屏幕最大尺寸，中心锚点后钳位置；考虑content/frame差和screen backing像素对齐。AppKit会把440.00000000000006向上变441、origin半pt也取整；像素对齐并在一段滚动内携带未取整中心，避免逐事件累积漂移，边缘钳制/外部拖角尺寸变化后更新锚点。
- swift build、WheelChecks实际源码harness通过0warning：非key面板的view→panel路径不激活、1.1及倒数、中心误差≤半pt、精细2delta×5一步/静默重置、单事件大delta仅一步、100pt与最大边界、负坐标/极长竖图、模拟拖角后的下一滚轮用新尺寸。实体滚轮/触控板仍待用户（原生自动化接口此前不支持）。
- 初次边界探针对浮点CGRect.contains严格比较失败，容差0.001后覆盖不足1e-12边界误差；随后真实NSPanel探针暴露上述441pt向上取整与初始1pt差，已按根因修复，未放宽1.1尺寸断言。原生NSPanel位置最多半pt对齐误差写入断言，非声称亚像素窗口可定位。


## 2026-10-21 钉图修复轮4：提交13（本地Vision与全部文字）

- 每张Pin初始化后utility串行队列一次VNRecognizeTextRequest（accurate、zh-Hans/zh-Hant/en-US、usesLanguageCorrection=false、preferBackgroundProcessing=true），不阻塞orderFront。串行限制十张图并发峰值；>4096px只在worker栈临时缩图识别，窗口显示继续共享原CGImage。
- 只保存每行最佳候选字符串、逐Character的boundingBox(for:)归一化框；缺失/空框用行框按字符数比例切分。按视觉行分组后从上到下/左到右排序，避免模糊Y比较器非传递。结果不持有VNObservation、CGImage或识别副本。
- NSLock保护job的source/request/取消标记和completion，弱引用排队；close清source/callback并cancel当前VNRequest，迟到回调无作用；运行中框架用图在cancel返回后随autoreleasepool清理。窗口清recognizedText，与原图片生命周期一致；失败/无文字静默降级，无角标、转圈、弹窗或轮询。菜单复制改“复制图片”，加“拷贝全部文字”，autoenablesItems=false保证无结果真正禁用。
- swift build与OCRChecks实际源码harness通过0warning：真实Vision输出三行“StatsBar OCR 12345”/“let count = 42; code_AB9”/“中文测试 繁體文字”逐字等于测试图；顺序、每字符数/归一化非空框、菜单/纯文本剪贴板正确。orderFront立即可见且OCR未回调；纯白图无文字禁用；5000×2000只生成临时4096×1638输入；关闭后ScreenshotImage弱引用和已识别结果弱引用均释放，保留旧view不留图片，取消的job不交付。
- Vision在本机实际提供拉丁字逐字框；空格存在缺框且比例fallback与字框重叠，这是第14步命中时要优先真实字框的依据。测试图及完整框日志在ignored build/verification/screenshot-round4；本提交没有改截图/标注会话或依赖，无编译/运行错误。


## 2026-10-21 钉图修复轮4：提交14（文字拖选与最终验证）

- 新增按行/字位置的轻量选择区间；Vision归一化bottom-left框每次按当前flipped view bounds映射，背景CGImage用坐标变换保持原显示方向，缩放不存像素框/不复制底图。文字按下拖选、逆向/跨行、系统选择色半透明复合path高亮；空白清选择后走原performDrag。空格比例兜底框会压到实际字框，命中优先真实非空格字，再取最近中心，避免点O变成空格。
- CmdC有选区纯文本/无选区原PNG，CmdA全选；Window sendEvent/performKeyEquivalent与标准responder action共用处理，nonactivating面板不依赖App激活。右键“复制图片”始终原图，新增“拷所选文字”，无选区/无结果禁用；保存仍为原图。正在编码旧PNG时复制文字会取消旧图片剪贴板写入，避免迟到覆盖新文本，保留原任务gate至defer，保存任务不受影响。
- 文本鼠标I-beam与空白arrow，动态cursorRects及activeAlways mouseMoved/entered/exited保证非key悬停；SDK明确activeAlways不支持cursorUpdate组合，去掉无效组合。文字按下不把窗口自动拖走，非文字手动窗口拖动/原resizable与跨Space等参数保留。
- 最终clean swift build、swift build -c release、scripts/build-app.sh release、codesign严格校验、git diff --check通过，产品及最终harness构建0warning/0error；Package.swift/Package.resolved不变，仅Pin相关3个源码文件与任务/agent记录改变，不改截图/标注/设置。
- Wheel/OCR/Selection/Lifecycle/Flow实际源码harness通过：粗/精细步进与静默reset、非keyview→panel不激活、最小最大/负坐标/中心；真实Vision中英简繁/代码数字逐字匹配、逐字框/顺序/空白图禁用与图片复制、5000px临时4096px；词/繁体字/反向/跨行、CmdC/CmdA、菜单、缩放归一化贴合、原图复制保存无高亮、旧PNG竞争；原Controller钉图10张/释放、保存路径与双击PNG回归。
- 原生CUA成功拖选count并CmdC剪贴板精确等于count；CmdA/CmdC三行混排代码逐字一致；原生滚轮窗口截图宽1200→1320px（×1.1）且高亮贴合；点击空白后CmdC为原生原图PNG字节相同；无文字图片右键两个文字项AX明确disabled。生产控件+已知合成图证据native-*.png/log，不声称已在真实截图/任意字体上达到100%准确率。
- 生命周期扩到56张完成+10张中途取消，CGDataProvider释放回调确认每块原生像素分配释放；结果/窗口弱引用全部nil、每批NSApp.windows为0。短16张RSS仍升，扩展后暖机约110→325MiB，取消峰值后约351MiB，后3批×5稳定351MiB，表现符合框架驻留缓存，未见按张持有图/结果；测试诊断malloc pressure relief=0，产品没有该调用或强制清缓存轮询。未把RSS立即回落当已通过。
- 大图真实OCR新增首轮文本断言未匹配，当时未打印结果，无法确认是识别误差或框架错误；不改生产代码/配置单次复测及随后连续3次均匹配（末轮无框架error日志）。保留这项不确定性，Vision准确率不能对小字/模糊图作保证；程序按最佳候选原样复制，不做二次纠错。
- 原生窗口移位/拖角自动化尝试frame未改变；用766be91原PinnedWindow同helper对照也完全不变，说明不能将该接口算实体通过。选字拖动/滚轮本轮原生有效，与之前接口不支持区分。非激活悬停、实体触控板、移窗/拖角/跨屏/桌面仍待用户确认，程序路由及变更尺寸后的贴合已通过。
- 首次selectAll遗漏NSResponder override导致产品编译错误，补齐后最终clean通过；临时profile helper的try放precondition autoclosure错误改先读取；临时Python转义SyntaxWarning不属于产品Swift且已结束，最终日志0warning。完整证据ignored build/verification/screenshot-round4/VERIFICATION.md。
- 同open -n .app、预热10秒、2×15秒CPU：main3.599/4.066%（均值3.833%），本分支3.932/4.065%（均值3.999%），短测同量级、均值差0.17百分点，不声称统计严格相等。74个main基线源码/构建文件逐blob匹配b4362dc；main仅能读schema7，复制App仅隔离bundle ID/偏好域并复制同设置（只在隔离域降封套7），避免读取用户8时退默认；结束删除隔离域，原StatsBar.Settings字节SHA不变。
- 12/13/14三个追加提交停codex/screenshot-annotate，不推送/合并/main变更；最终release App运行供用户测试。原agent.md五行未提交差异逐字保持，仅本任务追加记录独立入提交。


## 2026-10-22 钉图修复轮5：提交15（OCR取证与定向重试）

- 先只加OSLog Logger（subsystem com.example.StatsBar/category PinOCR），保留旧识别配置跑真实App两来源；来源由ScreenshotController标记capture/clipboard。常驻记录job UUID、像素/bpc/bpp/row、排队等待、perform耗时/行数、NSError domain/code/localizedDescription与原错误全文、取消和主线程deliver执行/抑制；不记录OCR文字或图片内容。
- 定位结论为(a)：2026-10-21 23:58:32的真实StatsBar截图直钉job 8FC4BA81（828×420）在0.036313秒抛TextRecognition.CRImageReaderError/code1，原错误e5rt_execution_stream_operation_create_precompiled_compute_operation_with_options call failed/13，之后deliver=true/0行。真实深色聊天原图经Preview复制、实体钉图键的job C4589D12（1384×1248）0.408384秒/30行/deliver=true，另一真实深色图0.155秒/13行且原生右键“拷贝全部文字”启用。没有把纯色392×358返回0行当深色文字失败；也没有将正常交付误判为菜单断链。证据diagnostic-oslog.txt与framework-failure-detail.txt在ignored round5目录。
- 修复保留默认revision3/accurate/zh-Hans、zh-Hant、en-US/无语言纠错；仅该domain且原错误含e5rt时，新建请求通过supportedComputeStageDevices选择main CPU、关闭preferBackgroundProcessing后重试一次。每次尝试独立autoreleasepool，先释放失败请求临时资源；其他错误及重试失败也永久记日志，UI照旧静默。没有为未命中(b)/(c)/(d)的情况加入反色、轮询或额外并发。初次模型编译确实约14–15秒，之后多图排队约15秒的证据保留，不声称冷启动数秒或已经复现永不返回。
- CPU旧revision2试验虽然单图成功，却在连续请求出现同一e5rt以及系统“Unexpected attempt to load V2”日志，已废弃，产品没有旧revision2/魔数/弃用调用。单变量backgroundHint A/B两组都成功，不能宣称关闭hint单独就是根因；最终采用同识别器的新CPU请求作为错误恢复。仅在ignored测试副本注入同domain/error以走失败分支，之后对真实原图跑真实Vision得到30行；该注入不属于真实App恢复证据，修复后App实际截图回归另验。
- 同文件mouseUp仅在正在文字拖选且extent==anchor时清掉单字残留；CmdA以及真正跨字拖选保留。Selection源码harness已验单击文字后CmdC原PNG逐字节一致、多字/反向/跨行/繁體、CmdC/CmdA、归一化高亮、原图复制保存与迟到编码竞争。OCR普通图/空白图/3轮5000px→4096临时输入通过；LifeCycle 56完成+10取消的每块CGDataProvider/文字结果/窗口弱引用全释放，RSS暖机后末三批363MiB稳定（非强制立即回落）。swift build及上述harness最终日志0warning/0error，最终clean与实际签名App/TCC回归留后续步骤。
- 自动化发键没有触发系统Carbon全局热键，真实App两来源取证由用户实体触发；已提前汇报(a)及日志后才试修。分支保持codex/screenshot-annotate，无推送/合并。原agent.md五行未提交差异单独保留不暂存。

- 提交15补充：识别到达时也刷新当前已创建右键菜单的文字项，菜单由weak引用跟踪，不另持有图片/结果，close取消tracking并清引用。原菜单只在contextMenu创建时计算enabled；读取结束前创建的菜单此前会一直保留disabled状态。源码harness先保留同一份earlyMenu（全字项disabled），等待真实Vision交付后同一对象变enabled，未重建菜单；单击CmdC、跨字拖选等同时通过0warning。原生深色Pin控件样本后台perform曾32.138秒才返回30行，说明冷模型等待仍存在，不能声称全部首张数秒；长期卡住未复现，不将其当作无限队列堵死。


## 2026-10-22 钉图修复轮5：提交16（缩放百分比角标）

- 创建时记录实际钳制后的frame.width作为100%；NSWindow.didResizeNotification统一观察滚轮setFrame与原生拖角，无需修改两条尺寸路径。宽度变化时窗口内左上8pt显示“缩放：NNN%”，深黑70%圆角底/白字，hitTest=nil，作为独立NSView子层而非原图像素；仅移动窗口/改变高度不误报。
- 每次变化取消前一次delay及进行中的fade，重新显示，末次0.8秒后0.15秒系统淡出；Task弱引用窗口，close取消Task并移除resize observer。没有常驻计时器/轮询，复制保存仍只编码原CGImage。
- Zoom源码harness通过初始隐藏/100基准、滚轮110%、frame模拟拖角150%、连续变化重置0.8秒、淡出与鼠标穿透、复制PNG逐字节等于原图；原生CUA悬停滚一档，窗口截图1384→1522px，角标显示110%，取证native-zoom.png。自动化真实拖角此前已确认接口不可靠，本轮不冒称物理拖角通过，Notification尺寸路径已验证。
- 初次测试忘清剪贴板导致读到旧PNG断言失败，修测试先clear并等待新数据后通过；测试weak变量未改动警告补清引用消除。产品无对应问题，Zoom/UI/Selection最终构建日志0warning。仅钉图装饰层改动，截图/标注/设置不变；最终clean与signed App回归在提交17统一执行。


## 2026-10-22 钉图修复轮5：提交17（自签身份、最终OCR修正与验收）

- scripts/build-app.sh仅在原构建步骤之前查找keychain的R2-Tools Dev（用find-identity得到指纹），缺失明确报错退出；原末尾签名改该指纹/--timestamp=none，其余打包流程不动。没有ad-hoc回退，无新增依赖。最终两次正式打包均Authority=R2-Tools Dev、相同certificate leaf/指定要求，strict校验通过；缺身份stub在执行Swift前退出。身份第一次切换确实使录屏/AX预检false，用户自行授权后，两次重签/重启日志均preflight=true/accessibility=true，第二次实际SCK截图成功，无删除TCC项或再次授权。
- 后续真实多图压力测试推翻上面提交15记录中的“新CPU请求重试足够”以及中间“只用revision2足够”的结论：同一真实App里第一图成功，随后4图继续E5RT13（actual-five-oslog.txt）。以上尝试均已从产品移除；不能用合成图或单张成功代替真实App结论。提交15最终实现为每job单独Vision进程，父进程utility队列最多2并发，子进程20秒alarm期限、关窗立即终止；通过同一签名可执行文件早期内部worker入口，先于NSApplication/monitor创建，无额外可执行资源/依赖/用户入口。输入临时PNG走pipe、不落盘，结果只含字符串与归一化框；临时4096缩图在等worker之前释放。Pipe防SIGPIPE，输出读完再wait避免管道满死锁，失败/超时/交付始终记日志。
- macOS27每个全新worker从首请求统一用supported revision2，避开default3冷启动E5RT配置与14–32秒延迟；其他OS保留默认。accurate/中英简繁/无语言纠错、原逐字框和排序算法不变，仅移动到worker。框架内部E5RT确切故障原因无法从公开错误进一步确认，独立进程是连续真实样本验证的规避，不把它说成已证实Apple内部根因。没命中暗图0行(b)，所以不加反色。
- 最终真实R2签名App经原Controller剪贴板pin连续五张真实深色/白底文档/大UI图，32/22/6/130/31行，整批3.77秒内交付，无error；用户原始深色失败图为其中第一张。第二次重签后的实际SCK冻结真实深色聊天→原生框选/点钉图，source=capture job96CF1F05（1450×190px）0.294175秒/3行/交付；原生拖选CmdC精确“StatsBar”，原生滚轮1450→1596px显示110%且高亮贴合。证据isolation-actual-five-oslog.txt/isolation-capture-oslog.txt与isolation-real-capture-*.png/txt，不再只用合成图；临时诊断驱动源码已恢复，最终正常App strings没有任何--verify-*入口/菜单。
- 最终clean swift build 15.97秒、release28.86秒、正常scripts/build-app.sh release两次、codesign严格校验、git diff --check通过；最终OCR/Selection/Lifecycle/Zoom/Flow/Deadline源码harness构建0warning/0error，Package.swift/Package.resolved无diff。单击文字后CmdC原PNG字节相同、真正拖选仍文字；同一earlyMenu识别后变enabled、无字图禁用；5000→4096临时图与中英简繁/代码数字；归一化选择缩放、原PNG不含角标、两尺寸通知及0.8秒重置/淡出；保存目录/回退/同秒命名、标注合成pin、10上限/释放、双击复制均通过。
- 最终生命周期56完成+10排队/运行中取消，原像素CGDataProvider/结果/窗口弱引用全释放，每批store/NSApp.windows空，父RSS暖机后末三批286.31/286.31/286.33MiB稳定，无遗留OCR子进程。ignored worker副本故意sleep30，关闭取消无交付，未关闭job20.15秒被SIGALRM终止、父进程空交付且timeout=true日志，验证单job不会无限堵队列；生产无故障注入/常驻timer。
- 原生CUA实际拖角接口仍不可靠，setFrame覆盖同一resize通知链；实体拖角/跨屏/桌面及更广字体、小字准确率留用户。全局Carbon合成键未触发，因此新签名实际SCK流程使用临时启动驱动调用同一生产Controller，之后原生鼠标框选/钉图/拖选；不冒称已用实体快捷键重验。完整证据ignored build/verification/screenshot-round5/VERIFICATION.md。
- 同R2签名/同配置/同open -n方式CPU对比，首轮预热10秒main均值4.066%、分支6.498%，未把偏高样本删掉（idle-first-*.json）；取样主线程主要wait、既有GPU/采样线程，无OCR job/子进程。换序并两者都预热30秒/2×15秒复测，main 4.199/4.132%（均值4.166%），分支3.932/3.999%（均值3.966%），未复现持续回退；首次差异的具体环境原因未确认，不声称统计严格一致。隔离设置域清理，原用户StatsBar.Settings字节SHA不变，最终正常release App重启供测试。
- 15/16/17三追加提交停codex/screenshot-annotate，不推送不合并不改main；原agent.md五行未提交差异规范化patch逐字一致，仅本任务追加记录独立暂存。
