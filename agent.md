# StatsBar 开发记录（精简版，2026-10-07）

> 只保留对后续开发有用的架构、设计约束与经验教训；重复的构建验证日志与已被推翻的中间方案已删除。
> 构建验证统一：`swift build` / `swift build -c release`（0 warning）→ `scripts/build-app.sh release` → `codesign --verify --deep --strict` 通过。

## 1. 项目概览

- macOS 菜单栏常驻应用，Swift Package 可执行 target，最低 macOS 14。
- 四个独立 `NSStatusItem`：CPU（合并显示 `CPU%  GPU%`）、内存（压力%）、硬盘（使用率%）、网络（↑/↓ 两行速率）。
- 左键开对应详情 Popover，右键菜单进设置/退出；侧边栏设置窗口（通用/CPU/内存/硬盘/网络）。
- `LSUIElement=true`（无 Dock 图标），App Sandbox 关闭，ad-hoc 签名。

## 2. 构建与打包

- `scripts/build-app.sh release` 生成 `build/StatsBar.app` 并签名。
- 应用图标：替换 `Resources/icon001.png`（1024×1024 PNG）后重跑打包脚本（sips 生成多尺寸 + iconutil 生成 `AppIcon.icns`，`Info.plist` 中 `CFBundleIconFile=AppIcon`）。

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
- 启动 `quick_check`，损坏则删库重建；时间范围是全局设置（通用 → 10m/1h/6h/24h，默认 10m）。

### 3.4 设置与卡片

- `AppSettings` 版本化 Codable 快照存 UserDefaults，schema 当前 v4（v1→v2 radialLauncher →v3 hotkey →v4 卡片）。
- 每弹窗卡片独立开关 + 排序：`CardPreference(id+visible)`，设置各分区同一列表（卡片名 + ↑/↓ + Switch）；每弹窗至少保留一张可见卡片；不能关闭最后一个硬件图标。
- 采样 gating 跟随卡片可见性（隐藏 Top10 卡片就不采样对应进程/nettop）。

### 3.5 径向启动器

- QuickRing（MIT）移植：用户 pinned 条目（应用走 security-scoped bookmark + 网页 URL），3000×3000 borderless nonactivating Panel。
- 全局热键 soffes/HotKey，默认 ⌘`，设置可录制自定义；硬校验必须含 ⌘/⌃（Sequoia+ 纯 ⌥/⇧ 全局热键在其他应用内无效）。
- 网页图标：favicon 自动抓取（`apple-touch-icon` → `rel=icon` → `/favicon.ico`，桌面 UA，跳过 SVG，缓存在 `icons/favicons/`）+ 自定义图标（`icons/custom/`）；优先级：自定义 > favicon > 默认。

## 4. 状态栏（硬性约束，勿违反）

- 用原生 `button.image` + `attributedTitle`，**禁止自定义 NSStackView**（曾致 ~40% CPU，AppKit replicant 高频重绘）。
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
- 曲线卡 Peakmon 风格（大数值 + 副指标 + 面积图）；% 类 Y 轴固定 0–100，速率类 nice-number 自适应；hover tooltip 经 `chartOverlay`；睡眠/关机造成的大间隔按采样间隔拆 segment，不断线。
- 内存 headline = 压力% = `(wire_count + compressor_page_count) / total_pages`，`kern.memorystatus_vm_pressure_level` 覆盖；绿<60 / 橙60–80 / 红>80，3pt 颜色迟滞；副指标为可用内存 GB。
- CPU 弹窗圆环卡：CPU/GPU 双 110pt 圆环，弧长 = 使用率（0.5s `easeInOut` 过渡动画，中心温度/频率文本不补间），环心三行 = 标签 / 温度 / 频率。
- 状态栏模板图预生成 bitmap（延迟 drawing handler 会在网络速率变化时每帧重 rasterize SF Symbol）。

## 6. 已知限制

- CPU 温度依赖私有 AppleSMC（`Tp*`/`Te*` key 约定），系统/芯片变更后可能显示 `--`；ad-hoc 签名无上架审核风险。
- 无 Apple Silicon 私有传感器：风扇不可读；GPU 温度经由 IOReport（非 SMC）。
- 进程列表：无结束进程、提权、按应用聚合；逐进程磁盘 I/O 用 `ri_diskio` 差分实现；逐进程网络用 nettop 子进程实现（无公开 API）。

## 7. 经验教训

- 测 idle CPU 必须统一启动方式：`open` 启动 .app vs 裸二进制直跑差几个百分点（LaunchServices 上下文差异）。
- `proc_pid_rusage` 时间字段用 `mach_timebase_info` 换算（曾误当纳秒，满载显示 2.4%）。
- SF 比例字体的小数点/空格与数字不等宽 → 定宽排版用 figure space 或 SF Mono，且运行时实测确认。
- `%.1f` 在 99.95 会舍入为 `"100.0"`（5 字符）→ 用 `< 99.95` 切整数分支。
- nettop `-P`/`-J` 在 `-L` CSV 模式下组合输出为空 → 用日志模式按空白分词、以 header 行分块解析。
- LSUIElement 应用做不了状态栏/Popover 的 UI 自动化点验，真机观感需人工确认。
- 临时探针与调试开关（`STATSBAR_DEBUG_*`、离屏渲染 harness）交付前必须删除，最终源码不含调试代码。

## 8. Git 工作流

- 私人仓库 `Slade-2/StatsBar`，HTTPS，GitHub noreply 邮箱。
- 功能分支 `codex/<name>`，本地测试 → PR → 合并；功能做完才合入 main。

## 9. 设置界面升级：仪表盘首页 + 径向菜单圆环预览编辑器（2026-10-08，codex/dashboard）

### 改了什么

- 设置侧边栏新增第一个分区"仪表盘"并默认选中；窗口改为可调大小，默认 920×640，最小 760×520，关闭时释放内容视图、重开恢复上次窗口尺寸；窗口本身延迟到第一次打开设置时才创建（避免启动时构建仪表盘 Charts）。
- 仪表盘页（`DashboardView`）自上而下：系统信息卡（设备型号/芯片/内存总量/macOS 版本/运行时长，运行时长每分钟刷新一次）、2–3 列自适应实时指标网格（CPU/GPU/内存/硬盘/网络，缺失项 `--`，内存压力色沿用 3pt 迟滞）、五张 `HistoryOverviewCard` 曲线卡 2 列排布。
- 径向菜单设置页改为 `RadialRingEditorView`：380×380 圆环预览复用 `RadialLauncherMath`（index 0 在 12 点、顺时针，扇形角度按 `条目数 + "+" 槽位` 的总槽数分配）、hover 高亮 + 圆心预览、点击选中、按住拖动插入式实时重排（松手经 `SettingsStore.update` 持久化）、末尾虚线 "+" 扇形点击弹出添加菜单（popover：添加应用 / 添加网页）、右上角 `n/12` 计数；0 条目时画单独的一圈虚线圆环并在圆心提示"点击 + 添加应用/网页"；下方编辑区保留改名/路径/网址编辑/自定图标/恢复自动/删除，删除后选中态清空。
- 曲线卡只在仪表盘分区可见时创建，切走或关窗即释放；未开启进程采样。

### 怎么实现的

- `MemoryPressureBand` 从 `HistoryOverviewCard` 私有实现提取为共享类型，仪表盘与曲线卡使用同一压力口径与颜色迟滞。
- 圆环拖动用 `RadialLauncherMath.activeIndex` 由指针位置换算目标 index，`remove + insert` 插入式重排并用 spring 动画让位；只有 1 个条目时不进入拖动态。
- favicon/自定义图标/图标 revision 状态全部封装在 `RadialRingEditorView`，网页添加 sheet 仍由 `SettingsView` 持有；新增条目（id 集合变化）时重新触发 favicon 抓取，网址输入框失焦即提交。仪表盘由 `SettingsView` 的 `switch` 分支门控，只有选中"仪表盘"分区时才构建。
- `PieSliceShape` 增加 `animatableData`，使拖动调序时扇形角度可随 `withAnimation` 平滑让位。

### 遇到的问题

- 首次实现圆环时扇形按"条目数"分配角度、`+` 也占一份，导致 4 条目时图标与 "+" 扇形重叠；改为按总槽位数统一计算所有扇形角度后与真实启动器一致。
- 工作区存在并行会话对 `SettingsView.swift` / `SettingsWindowController.swift` 的编辑，接线前先确认最新落盘状态再改，避免互相覆盖。
- 在已存在的 NSWindow 上赋值 `contentViewController` 会把窗口撑到 SwiftUI 视图的拟合高度且 `setContentSize` 会被约束顶回；改为首次 `present()` 里用 `NSWindow(contentViewController:)` + `setContentSize` 创建窗口，恢复尺寸则放到 `showWindow` 之后再 `setFrame`。

### 验证

- `swift build`、`swift build -c release` 通过，0 warning；`scripts/build-app.sh release` 与 `codesign --verify --deep --strict` 通过。
- 离屏渲染核对：仪表盘 920×640 与 546/706/1100 三种宽度布局正常无裁切；径向页 0/4/12 条目渲染确认 index 0 在顶部、顺时针、虚线 "+" 扇形与 `n/12` 计数正常，选中态、app 路径编辑区与 web 网址编辑区（自定图标/恢复自动）正常。
- 圆环数学探针：slice 0 中点 -90°、五个方向探头 index 与圆心空洞判定全部 PASS。
- 窗口生命周期探针：`present()` 前不创建窗口、默认内容 920×640、关闭释放内容视图、重开重建并恢复尺寸全部 PASS；设置窗口内容不引用 `setProcessSamplingEnabled` / `setNetworkProcessSamplingEnabled`（进程/nettop 采样仍只由 Popover 卡片可见性控制）。
- 残留风险：拖动调序、hover 高亮、1 秒刷新与内存释放为运行时行为，离屏渲染无法点验，需实机确认。

### 10. 仪表盘视觉升级：AlDente 规格卡风格（2026-10-08，codex/dashboard）

### 改了什么

- 五张指标卡改为自适应紧凑网格：默认窗口下一排 5 列（卡片最小宽 148pt、间距 12pt），窗口变窄自动折行（3+2 等），仍为 LazyVGrid 同一套布局约束（仪表盘设置窗口默认内容尺寸从 920×640 调整为 1160×760，最小尺寸仍 760×520）。
- 卡片统一排版：顶部 icon + 名称（icon 用该指标主题色）；中部 32pt bold 大数值 + 小字单位（网络大数值为下载，前面带 `↓`）；下方副指标两列行排布（label 左 secondary 11pt / value 右 semibold 11pt monospacedDigit）。副指标补齐：CPU 温度 / P 集群频率 / User / System，GPU 温度 / 频率，内存 可用 GB / 已用 GB，硬盘 可用容量 / 读速率 / 写速率（读写各一行），网络 上传 ↑ 一行。
- 每卡底部 32pt 高 sparkline：仅线 + 渐变填充、无坐标轴与 tooltip；数据走 `HistoryStore` 该指标序列，跟随全局时间范围，1 秒采样节拍实时追加。
- 主题色：CPU #0A84FF / GPU #BF5AF2 / 内存 #30D158 / 硬盘 #FF9F0A / 网络 #64D2FF，用于 icon、sparkline；内存大数值仍用压力色（绿/橙/红，沿用 3pt 迟滞）。
- 卡片质感：圆角 16pt、`white 0.07` 填充 + 0.5pt `white 0.09` 描边、顶部一道主题色 `0.10 → 透明`（64pt 高）渐变；系统信息卡五字段改为 5 等宽列（label 上 / value 下），去除原 adaptive 网格产生的空隙与换行。
- 历史曲线区与 Popover 卡片逻辑不动；未新增 AppSettings 字段，未开进程/nettop 采样。

### 怎么实现的

- 新建 `UI/HistoryChartData.swift`，把原先 `HistoryOverviewCard` 私有的取数/降采样管线提为共享：`HistoryValueFormatter`、`HistorySeriesDescriptor`、`HistoryChartSeries`、`HistoryChartPoint` 与 `HistorySeriesLoader`（`load` / `appendLiveSample` / `assignSegments` / `downsample` / `niceUpperBound` / `gapThreshold`）。`HistoryOverviewCard` 的 `loadHistory`、`appendLiveSample`、降采样与 y 轴上界改为委托调用，逻辑逐行照搬（行为不变）。
- `DashboardView` 的 `DashboardMetricCard` + `DashboardSparklineView`：sparkline 复用同一 loader 与同一套 `@State series + onReceive(historyStore.$revision)` 节拍（与曲线卡一致），单序列降采样到 160 点；百分比类 Y 轴固定 0–100，速率类用 `niceUpperBound(max*1.2, 1024)`。
- 卡片高度统一为 minHeight 204（容纳 CPU 四行副指标），sparkline 用 `Spacer` 顶到底部，避免一排内底边参差。
- 硬盘 sparkline 取 `diskRead`（库里没有 disk-usage 序列，只有 read/write；读速率与大数值同卡展示）、网络 sparkline 取 `networkDown`（下载，与卡面主指标一致）；内存 sparkline 用主题绿，压力色只作用于大数值（按需求原文）。

### 遇到的问题

- `DashboardSparklineView` 首次编译报 "cannot infer contextual base"，原因是 DashboardView 缺 `import Charts`。
- 系统信息卡改 5 等宽列后，最小窗口宽度下 "macOS 27.0.1" 被中段截断成 "mac…27.0.1"；给 value 加 `minimumScaleFactor(0.8)` 后按 13pt 轻微缩放即可完整显示。
- 离屏抓帧工具 `ImageRenderer` 渲染不了 `NavigationSplitView`（返回系统"不支持"占位图），改临时用真实 NSWindow + `cacheDisplay` 抓帧核对默认窗口布局（侧栏 163pt，5 卡一排、历史区两列）。
- SwiftPM 按内容哈希增量编译，`touch` 源文件不会触发重编；要拿到"全量 0 warning"结论需要用 `swift package clean` 后再构建（本次已 clean 后重建两档配置）。

### 验证

- `swift package clean` 后 `swift build`、`swift build -c release` 全量通过，0 warning；`scripts/build-app.sh release` 与 `codesign --verify --deep --strict` 通过。
- 临时离屏渲染（harness 已删除，最终源码不含调试钩子）内容宽 946 / 700 / 544 三档：946 → 5 卡一排、信息填满、sparkline 颜色与数据正常；700 / 544 → 3+2 折行，无错位、无截断；系统信息卡 5 等宽列在 544 下完整显示。
- 真实窗口抓帧（1160×760）：侧栏约 163pt，五张卡恰好一排，历史曲线区仍两列。
- 运行检查：新构建直跑 45s，`%CPU` ≈ 2.0–2.3（直跑口径）、无子进程、`pgrep -x nettop` 为 0；未开启任何进程/网络进程采样。
- 残留风险：sparkline 的 1 秒实时追加与 hover/history 卡观感属运行时行为，离屏渲染无法点验；设置窗口可见时比上一版多 5 个 32pt 高的小 Chart，常驻（窗口关闭）路径不新增定时器或采样，dashboard 打开时的开销未与上一版逐帧对比。

### 11. 仪表盘按用户反馈调整：去掉历史区 + 3+2 大卡 + sparkline hover（2026-10-09，codex/dashboard）

### 改了什么

- 仪表盘移除底部"历史曲线"五张大卡区（Popover 内的历史曲线卡不动）；`DashboardView` 不再需要 `SettingsStore`，`SettingsView` 里的调用同步改为 `DashboardView(monitor:)`。
- 指标卡由"一排 5 列紧凑卡"改为固定 3 列大卡：CPU/GPU/内存 一排、硬盘/网络 一排；大数值 32pt → 40pt（单位 15pt）、副指标 11pt → 12pt 且行距 4 → 8、sparkline 32pt → 90pt、卡片内边距 12 → 14、卡片最小高度 204 → 296。
- sparkline 固定显示最近 10 分钟，不再跟随全局时间范围设置；新增 hover：竖直虚线 + 点标记 + 浮动提示（该点时间 + 数值），复用弹窗曲线同款 `chartOverlay` + `onContinuousHover` 模式，提示位置按绘图区夹取，移开鼠标即消失（实时追加不受影响）。
- 网络卡改为"下载 ↓ / 上传 ↑"两列同级并列（同字号 40pt、同等突出），删除原"大数值 + 小副行"结构。

### 怎么实现的

- sparkline 仍复用 `HistorySeriesLoader`（取数 + 断段 + LTTB 降采样到 240 点 + nice 上界），时间范围固定 `.tenMinutes`，1 秒节拍仍由 `historyStore.$revision` 驱动，仅仪表盘可见时存在。
- 数值与单位合并为单个 `Text`（`Text + Text`，40pt/15pt 混排），窄卡片整体等比缩放而不是把数字截断成 "…"；网络卡两列各占一半宽度。
- 卡片主体抽成泛型 `DashboardMetricCard<Content>`（`@ViewBuilder` 内容），网络卡在内容里放双速率块，其余卡放"大数值 + 副指标行"。

### 遇到的问题

- `swift package clean` 后全量构建报 `unable to type-check this expression in reasonable time`（Chart 内容表达式过大），增量构建不报 → 把 Rule/Area/Line 三组 mark 拆成独立 `@ChartContentBuilder` 属性，并抽出 `seriesID(of:in:)`、`areaGradient(for:)` 辅助函数后通过。教训：类型检查结论必须以 clean build 为准。
- 临时 hover 探针把 `HistoryChartPoint` 赋给 `DashboardSparklineHover` 时编译器只给 "failed to produce diagnostic for expression"（不给有效信息），修正类型后通过。
- 窄窗口下网络卡两列速率被截断为 "·· B/s"（SwiftUI 对并列 Text 优先截断而非缩放），合并为单个 Text 后恢复正常。
- 之前"宽窗自动折行"的自适应网格与新的 3+2 需求冲突（宽窗会变成 4 列），故改为固定 3 列：宽窗保持 3+2，窄窗卡片等比压缩而不再折行。

### 验证

- `swift package clean` 后 `swift build`、`swift build -c release` 全量通过，0 warning；`scripts/build-app.sh release` 与 `codesign --verify --deep --strict` 通过。
- 临时离屏渲染（harness 已删除）：内容宽 990/946 → 无历史曲线区、3+2 大卡、网络双速率同级可见；597（≈最小窗口）与 544 不再出现截断；1250 宽窗仍保持 3 列。
- hover 探针（临时 `STATSBAR_DEBUG_HOVER`，已删除）：渲染确认竖直虚线 + 点 + 时间/数值提示，提示在左/中/右三个位置都被夹在绘图区内（探针输出 inside=true）。
- 运行检查：新构建直跑 40s，`%CPU` ≈ 1.8、无子进程、`pgrep -x nettop` 为 0；未开启进程/网络进程采样。
- 残留风险：hover 的真机手感（跟随、消失时机）需用户点验；sparkline 固定 10 分钟，切换全局时间范围时仪表盘不变化（按需求）；仪表盘比上一版多 4 个更大的 Chart 同时可见，窗口打开时的开销未逐帧对比。

### 12. 仪表盘指标卡改固定尺寸 + 自动换行（2026-10-09，codex/dashboard）

### 改了什么

- 五张指标卡改为固定尺寸 290×300pt（"约 300"）、间距 16pt：列数由可用宽度决定，放不下自动换行，行内左对齐、行尾留白；卡片本身不再随窗口拉伸或压缩。
- 卡宽取 290 而不是 300 的原因：内容宽 920 时要放下 3 列（3×290 + 2×16 = 902 ≤ 920），若取 300 在该宽度只能排 2 列，与验收预期（~700→2 列、~920→3 列、~1400→4–5 列）不符。
- 卡片内部布局、主题色、sparkline（固定 10 分钟 + hover 查看）、网络下载/上传同级、系统信息条实现均保持上一版不变。
- 实测列数：内容宽 700 → 2 列、920 → 3 列、1400 → 4 列；单卡尺寸在三种宽度下恒定。

### 怎么实现的

- 新增 fileprivate `DashboardLayout`（`cardWidth = 290`、`cardHeight = 300`、`spacing = 16`），指标网格列（`GridItem(.adaptive(minimum: 290, maximum: 290), spacing: 16)`）与卡片 `.frame(minWidth: 290, maxWidth: 290, minHeight: 300, alignment: .topLeading)` 共用同一组常量。
- 卡片去掉 `maxWidth: .infinity`（这是之前被拉伸的根因）；指标网格行距 12 → 16。

### 遇到的问题

- 先按"宽 300"实现时，内容宽 920 只能排 2 列，与验收预期冲突；改为 290 后同时满足"约 300"与三档列数预期。
- 顺手把系统信息条也改成 adaptive 折行后，宽窗（1400）下字段会挤在左半边、右侧出现大片留白；既然需求是"保持不变"，回退为原来的 5 等宽 flexible 列（窄窗仍是轻微等比缩放，不折行也不截断）。
- 用临时渲染 harness + 像素测量脚本核对（脚本与 harness 均已删除）：三种宽度下单卡实测 291×301pt 恒定，列数分别为 2 / 3 / 4，换行后左对齐。

### 验证

- `swift package clean` 后 `swift build`、`swift build -c release` 全量通过，0 warning；`scripts/build-app.sh release` 与 `codesign --verify --deep --strict` 通过。
- 离屏渲染三档（内容宽 700 / 920 / 1400）与像素测量：卡片固定 291×301pt、列数 2/3/4、行尾留白自然，主题色/sparkline/网络双速率均正常。
- 运行检查：新构建直跑 40s，`%CPU` ≈ 1.3、无子进程、`pgrep -x nettop` 为 0。
- 残留风险：hover 手感仍需实机点验；内容宽 < 620pt 时每行只放 1 张卡（卡片不压缩，属预期行为）。

### 13. 设置窗口通顶透明外观 + 打开时显示 Dock 图标（2026-10-09，codex/dashboard）

### 改了什么

- 设置窗口改系统设置 / AlDente 式统一外观：`styleMask` 增加 `.fullSizeContentView`、`titlebarAppearsTransparent = true`、`titleVisibility = .hidden`、`isMovableByWindowBackground = true`；不再有独立标题条与"StatsBar 设置"文字，侧边栏材质通到窗口顶部。
- 侧边栏顶部不额外加内边距：`fullSizeContentView` 下系统安全区本身给 32pt，加 List 自身内边距后首行距顶 42pt，满足"约 40pt"且交通灯（占 9–23pt）不遮挡条目。
- 右侧内容区顶部 padding 由 22 改为 12（详情内容从约 44pt 开始），与侧边栏 42pt 顶部留白对齐。
- 打开设置时 `NSApp.setActivationPolicy(.regular)` 并 activate + `makeKeyAndOrderFront`（Dock 出现图标、⌘Tab 可切回、被盖住可从 Dock 找回）；关窗后（下一轮 runloop）切回 `.accessory`，Dock 图标随之消失；窗口对象复用，重复点"设置…"不会新建窗口。

### 怎么实现的

- 改动集中在 `SettingsWindowController`：`present()` 切 `.regular` 并前置，`windowWillClose` 异步切回 `.accessory`，`makeWindow()` 设置新的 styleMask / 标题栏属性；`SettingsView` 只调整了详情列的内边距。
- 激活策略 API 返回 `Bool`，统一用 `_ = NSApp.setActivationPolicy(...)` 避免未使用结果告警。
- 切回 accessory 放在 `DispatchQueue.main.async` 且加 `window?.isVisible != true` 守卫：等窗口真正关闭后再切，且若期间又打开了设置窗口则不切（避免 Dock 图标闪烁/误切）。

### 遇到的问题

- 最初按需求在侧边栏加 40pt `safeAreaInset`，实测首行距顶变成 82pt（系统 32 + 自加 40 + List 10），比要求的"约 40pt"深一倍；去掉自加内边距后为 42pt。
- 详情列顶部仍用 22pt 内边距时会比侧边栏低 12pt；改成 12pt 后与侧边栏对齐。
- `windowWillClose` 回调早于窗口真正消失，直接切策略可能造成图标先消失；改为异步 + 可见性守卫。

### 验证

- `swift package clean` 后 `swift build`、`swift build -c release` 全量通过，0 warning；`scripts/build-app.sh release` 与 `codesign --verify --deep --strict` 通过。
- 临时探针（`DevWindowProbe`，已删除）用打包后的 .app 直跑：激活策略 `accessory → regular → accessory`；`styleMask` 含 `.fullSizeContentView`、`titlebarAppearsTransparent = true`、`titleVisibility = .hidden`、`movableByWindowBackground = true`；侧栏首行距顶 42pt、交通灯 9–23pt；连续 `present()` 两次得到同一窗口实例且 `NSApp.windows.count == 1`。
- 窗口视图结构：侧栏列无独立 titlebar 背板（背景通顶），详情列顶部 32pt 为 NSScrollPocket/Backdrop（工具区），内容文档从 32pt 起。
- 运行检查：新构建直跑两轮（25s / 45s），`%CPU` ≈ 0.7–1.3、无子进程、`pgrep -x nettop` 为 0；菜单栏图标与 Popover 相关代码未改动。
- 残留风险：Dock 图标进出、⌘Tab 切回与窗口拖动需真机肉眼确认（LSUIElement 应用无法脚本化验证 Dock/⌘Tab）；窗口材质模糊在离屏截图中不稳定，未做像素级核对。

## 合并回 main（2026-10-09）

- 用户确认后将 `codex/dashboard` 以 `--no-ff` 合并到 `main`，merge commit `af29216`，并推送到 `origin/main`。
- 代码文件全部自动合并；仅 `agent.md` 冲突，按分支版本解决（主分支的精简版内容 + 分支新增的第 9–13 节记录，纯追加，无内容丢失）。
- 分支 `codex/dashboard` 保留（本地与远端均存在），便于后续继续迭代。

### 14. 合并修复与优化：Favicon 限额、圆环口径、仪表盘卡片与设置页预览（2026-10-09，codex/polish）

### 改了什么

- Favicon 下载加三层限额：`fetchData` 改 `URLSession.bytes` 流式读取，先看 Content-Length（超 2MB 直接拒绝）再逐字节累计（同样超 2MB 中止并丢弃）；`pngData(from:)` 解码前用 ImageIO `CGImageSource` 校验像素尺寸（单边 ≤4096 且总像素 ≤16,777,216，属性读不到也丢弃）；所有超限与失败一样静默回退默认图标。
- 圆环编辑器扇形口径与真实启动器统一：`sliceView`、hover、拖动 index 一律按 `items.count` 计算（不再用 `min(条目数+1,12)`）；"+" 槽不再计入格数，改为独立的虚线圆形徽标，画在最后一个条目结束的边界角度 `-90 + (n-0.5)·360/n` 的扇环中线上，尺寸 26–40pt 随条目数自适应（避免遮挡图标）；0 条目空环状态不变。
- 仪表盘 CPU 卡副指标只保留"温度"（删除 P 集群频率 / User / System）；五张指标卡固定尺寸 290×300 → 290×200；卡内收紧：大数值 40→30pt、单位 15→13pt、副指标 12→11pt、副指标行距 8→4、内边距 14→12，sparkline 放进"填满剩余空间、上限 60pt、底部对齐"的容器（实测帧高 60pt、距卡底 11.5pt）；10 分钟窗口与 hover tooltip 保留。
- 设置侧边栏改分组结构：顶部独立"仪表盘"，"硬件"分组（CPU和GPU / 内存 / 硬盘 / 网络），"功能"分组（径向菜单 / 通用）；原"CPU"改名"CPU和GPU"（页内标题同步）；侧边栏抽成 `SettingsSidebarView`，分组常量在 `SettingsSection.hardwareSections/featureSections`。
- 四个硬件设置页改左右两区：左区卡片列表只留可见性开关（删除 ↑↓ 按钮），右区 420pt 宽的弹窗预览（复用真实卡片视图与实时指标；关掉的卡片同步消失；历史曲线卡跟随全局时间范围；进程类卡片只读缓存，不触发进程/nettop 采样）；预览内按住卡片上下拖动、越过相邻卡中线即实时换位，松手写入同一份 `CardPreferences`。设置窗口最小宽度 760→920 以容纳两区（默认 1160×760 不变）。

### 怎么实现的

- 弹窗卡片内容抽成 `MetricDetailCardContent`（按 metric + cardID 渲染真实卡片，历史曲线由 `showsHistoryCharts` 门控）与 `MetricDetailEmptyCard`；`MetricDetailView` 只保留卡片栈 + footer，设置页预览复用同一视图 → 弹窗与预览天然一致；`MetricDetailView` 不再需要单独注入 `historyStore`（用 `monitor.historyStore`）。
- 新增 `DetailCardPreviewPane<Card, Content>`：每张卡用 `GeometryReader` + `onChange` 把帧记录到命名坐标空间；`DetailCardOrdering.targetIndex`（纯函数）按"指针越过相邻卡中线"算目标 index，`withAnimation` 单次移动；松手 `CardPreferences.applyVisibleOrder(_:)` 只按序重填可见卡，隐藏卡保留原槽位。
- `CardPreferences.move(_:by:)` 随 ↑↓ 按钮一起删除（本次改动后不再有调用点）。

### 遇到的问题

- macOS 只有 127.0.0.1 可用（127.0.0.2 不可达），favicon 探针改为"同一 host 不同端口 + 每次先删缓存文件"区分用例。
- 泛型上下文里 `Card.ID` 不能与 `Set<String>` 互相推断（`map(\.id)` 编译失败），统一改用 `DetailCard.rawValue`（约束 `RawValue == String`）。
- 设置侧边栏（List + vibrancy）在 `cacheDisplay`、`CGWindowListCreateImage`、`ImageRenderer` 三条离屏路径下都拿不到文字（本机 `screencapture` 无录屏权限）；改为读真实窗口里 `SwiftUIOutlineListView` 的行结构：9 行 = 仪表盘(32pt) + 页眉(19pt) + 4×32pt + 页眉(19pt) + 2×32pt，配合 `SettingsSection` 元数据（仪表盘 / [CPU和GPU, 内存, 硬盘, 网络] / [径向菜单, 通用]）核对分组与改名。
- 离屏只能看静态帧，拖动/悬停手感无法点验；为了让换位规则可测，把"越过中线换位"抽成 `DetailCardOrdering` 纯函数单独验证。

### 验证

- `swift package clean` 后 `swift build`、`swift build -c release` 全量通过、0 warning；`nm` 确认 release 二进制含 `SettingsSidebarView`/`DetailCardPreviewPane`/`MetricDetailCardContent` 等新符号（非陈构建）；`scripts/build-app.sh release` + `codesign --verify --deep --strict` 通过。
- Favicon 探针（本地 Python HTTP 服务 + 临时 DevProbe，已删除）：32×32 正常图标 PASS；Content-Length 3MB PASS（拒绝且不写缓存）；chunked 3MB（无 Content-Length）PASS；5000×5000 像素炸弹 PASS；对照 chunked 小图标与 1024×1024 大图标 PASS（证明拒绝来自大小/像素上限，不是分块处理或解码失败）。
- 圆环探针（离屏渲染 + 像素测量）：3 / 4 / 11 条目下编辑器与真实启动器的图标角度逐项一致（4 条目为 -90/0/90/180，误差 ≤0.08°；图标 42×42pt、半径 127.5pt）；"+" 徽标实测角度 4 条目 225.1°、3 条目 210.0°、11 条目 254.3°，均等于"最后一个条目之后的边界"。
- 仪表盘探针：内容宽 700 / 946 / 1400 下卡片高度实测 201pt（200 + 描边）、列数 2/3/4、行内左对齐无错位；临时描边钩子测得五张卡 sparkline 帧高均 61pt（60 + 描边）、距卡底 11.5pt、贴底；CPU 卡只剩"温度"一行。
- 设置探针：7 个分区各抓一帧（浅色外观看结构：左右两区、左列表行数与开关、无 ↑↓）；预览面板与真实弹窗（深色 ImageRenderer）在"隐藏核心使用率"与"拖动 ring→第 2 位"两种状态下逐卡对比，顺序完全一致；拖动后 `entries` = [cpuHistory, ring, gpuHistory, cores(隐藏), topProcesses]，隐藏卡槽位不变。
- 运行检查：`open build/StatsBar.app` 40s，%CPU 1.8/0.9/0.8/0.4、RSS ≈61.0MB；同口径 main 基线（`git archive` 到 /tmp 打包后同法启动）1.6/1.5/0.9/0.8、RSS ≈60.5MB；两者均无子进程、`pgrep -x nettop` 为 0。
- 残留风险：预览拖动的真机手感（跟手度、让位动画、长列表需先滚动再拖）需实机点验；侧边栏文字在离屏截图里不可见（vibrancy），只能按行结构与元数据核对；favicon 未覆盖"Content-Length 谎报偏小"的对抗用例（流式上限已兜底）。

### 15. 两项修复：「+」移出圆环 + 文本框编辑快捷键（2026-10-09，codex/polish）

### 改了什么

- 径向菜单编辑器：圆环内彻底去掉 "+" 元素（删除上一版的虚线小圆徽标，0 条目空环上的 "+" 图标与整圈点击添加也一并移除，空环只剩虚线圆）；添加入口移到「固定条目」标题行右侧、`n/12` 计数旁，新增「+ 添加」按钮（`Label("添加", systemImage: "plus")` + `controlSize(.small)`），点击弹出原有菜单（添加应用 / 添加网页），条目满 12 时 `.disabled` 并显示"固定条目已满"提示；空环圆心提示改为"点上方「+ 添加」新建条目"。编辑器扇形、hover、拖动 index 口径（按条目数）沿用第 14 节实现，本次仅复测确认。
- 新增 `App/MainMenu.swift`：`applicationDidFinishLaunching` 里安装标准主菜单 = App 菜单（关于 / 隐藏 / 隐藏其他 / 全部显示 / 退出）+ 编辑菜单（撤销 ⌘Z、重做 ⇧⌘Z、剪切 ⌘X、拷贝 ⌘C、粘贴 ⌘V、全选 ⌘A，target 全为 nil 走 responder chain）+ 窗口菜单（最小化 ⌘M、缩放、关闭窗口 ⌘W，并设为 `NSApp.windowsMenu`）。菜单不随激活策略卸载（回到 `.accessory` 也要靠它派发快捷键），状态栏右键菜单与 Popover 逻辑未改。

### 怎么实现的

- 编辑项用 `Selector(("undo:"))`、`#selector(NSText.cut(_:))` 等标准 action 构造 `NSMenuItem(title:action:keyEquivalent:)`，`target` 保持默认 nil；重做项设 `keyEquivalentModifierMask = [.command, .shift]`。
- 菜单安装走 `NSApplication.shared`（而非 `NSApp`）：探针在 `NSApplication.shared` 创建前调用时，`NSApp.windowsMenu` 的隐式解包曾直接崩溃。
- `CardPreferences` / 圆环数学等数据层未改动；设置页文本框仍是 SwiftUI `TextField`，只是现在有主菜单可以派发编辑快捷键。

### 遇到的问题

- 想端到端按 ⌘V 验证失败：本机没有可激活的 GUI 会话（应用 `NSApp.isActive` 恒为 false，窗口 `isKeyWindow`/`isMainWindow` 恒为 false，`screencapture` 也取不到屏），`sendEvent` 与 `menu.performKeyEquivalent` 只能匹配到菜单项，action 无法送到没有 key window 的 responder chain。改为三段证据：菜单结构（keyEquivalent + target=nil）、responder chain 解析（剪切/拷贝/粘贴/全选解析到 NSTextView，撤销/重做解析到 NSWindow）、按解析结果派发 action 的实际行为（粘贴/拷贝/剪切/全选/撤销全部生效）。
- 内存对比一度出现 RSS 84–162MB 的读数；交替 A/B 复测后确认是 RSS 噪声（共享页记账），physical footprint 才是有效指标。

### 验证

- `swift package clean` 后 `swift build`、`swift build -c release` 全量通过，0 warning；release 二进制含 `MainMenu` 符号；`scripts/build-app.sh release` + `codesign --verify --deep --strict` 通过。
- 圆环离屏测量（临时 DevProbe，已删除）：0 / 4 / 12 条目三种渲染；4 条目编辑器图标角度 -90/0/90/180，与真实启动器逐项一致（误差 0.00°）；12 条目为 -90 + i×30°；三种状态下扇环内"中性亮像素"计数均为 0（确认圆环内无 "+" 元素）；12/12 时「+ 添加」按钮渲染为禁用态，0/4 时为可用态，`n/12` 计数正常。
- 添加菜单：临时钩子自动呈现「+ 添加」的 popover，真实窗口列表出现 `_NSPopoverWindow visible=true`，缓存截图内容为"添加应用 / 添加网页"（原菜单未变）。
- 菜单探针：顶层 [StatsBar, 编辑, 窗口]；编辑项 keyEquivalent/action 为 z/z+shift/x/c/v/a → undo:/redo:/cut:/copy:/paste:/selectAll:，target 全为 nil；chain 解析与行为派发 PASS；`mainMenu.performKeyEquivalent(⌘V)` 返回 true（按键能匹配到菜单项）。
- 运行：与 main 基线交替 A/B 三轮，idle CPU 基线 0.9/1.4/1.0% vs 本次 1.1/0.9/1.4%，physical footprint 基线 21.7/60.8/21.9MB vs 本次 23.2/23.1/23.1MB，持平；无子进程、`pgrep -x nettop` 为 0。
- 残留风险：⌘V/⌘C/⌘X/⌘A/⌘Z 的真机按键派发需在真实桌面会话确认（本机无法激活应用）；设置窗口打开期间菜单栏出现属预期行为。

## 合并回 main（2026-10-09，codex/polish）

- 用户确认后把 `codex/polish` 以 `--no-ff` 合并到 `main`，merge commit `def73a1`（合并 6 项优化 + 两项修复），并推送到 `origin/main`。
- 本次 `agent.md` 自动合并成功（main 侧与分支侧均为追加，无冲突，第 1–13 节 + 第 14–15 节完整保留）。
- 合并后在 main 上重新 `swift package clean` + `swift build` / `swift build -c release`（均 0 warning）、`scripts/build-app.sh release` + `codesign --verify --deep --strict` 全部通过。

### 17. Tokens 用量监控：Codex 日志增量解析 + 仪表盘卡 + 「功能 · Tokens 用量」页（2026-10-10，codex/token-usage）

#### 改了什么

- 新增 Tokens 用量监控（默认开启；`AppSettings` schema v4 → v5，新增 `tokenUsageEnabled`，旧数据解码默认 true 并按既有模式回写 v5）。只读解析 `~/.codex/sessions/**/*.jsonl` 与 `~/.codex/archived_sessions/**/*.jsonl`，按会话提供方/模型统计 token；不联网、不调任何 API、不新增状态栏项。
- 数据层（`Sources/StatsBar/TokenUsage/`）：
  - `CodexLogParser`：行级解析三类记录（`session_meta.model_provider`、`turn_context.model`、`event_msg.token_count` 的 `info.total_token_usage` 与 `rate_limits`），独立类型便于以后加其他来源；`JSONLLineFramer` 流式分帧：坏行跳过、尾部半行不消费（下次续读）、超 1MB 单行整行丢弃且不占内存、空文件无操作。
  - `TokenUsageScanner`：只在私有 utility 串行队列运行；稳态仅 stat（size+mtime 相同直接跳过），变化文件从 `token_scan_state.offset` 续读；相邻 `token_count` 累计值差分按事件 timestamp 的**本地日期**归属到天并入 `token_usage_daily`（主键 day+provider+model，增量 upsert）；累计回退视为文件重置、按当前累计计入；session 文件被 Codex 从 sessions/ 移到 archived_sessions/（同名）时按文件名重挂接状态避免整文件重计；文件被删除只清理 scan state，已聚合数据长期保留。单次扫描的“聚合 + 状态”写在同一事务。
  - `TokenPricing`：按模型前缀匹配的价格表（USD/1M tokens）：DeepSeek 官方价（输入 0.28 / 缓存命中 0.028 / 输出 0.42，chat 与 reasoner 同价）、OpenAI 官方 API 价（gpt-5、gpt-5-mini/nano、gpt-4.1 系列、gpt-4o 系列、o1/o3/o4-mini）；未知模型只统计 tokens、费用显示 `—`。
  - `TokenUsageStore`（MainActor）：启动后台首扫不阻塞、60 秒节奏、打开仪表盘/Tokens 页补扫、开关关闭即停扫；结果回主线程发布快照；GPT 额度快照（最新一条 rate_limits + 捕获时间）存 UserDefaults 小 JSON（`StatsBar.TokenRateLimitSnapshot`）。「重新扫描」= 清空三张 token 表后全量重读。
  - `HistoryStore` 同文件扩展：新增 `token_usage_daily` / `token_scan_state` / `token_meta` 三张表，复用现有连接、WAL 与损坏恢复逻辑。
- 口径（以 token-monitor 的 tokscale 语义为参照，真实字段有出入处做了扩展）：
  - 存储的 `input` 与 `cached` 互斥、`reasoning` 是 `output` 的子集不重复计入，恒有 `input + cached + output == total`，且 `total` 等于日志 `total_tokens`（对齐“尾值与日志核对”）。
  - 真实日志同时存在两种约定：OpenAI 系 `total = input + output`（input 含缓存），自定义提供方（DeepSeek/MiMo 等）`total = input + cache + output`（input 不含缓存）。差分时用该恒等式在 delta 级自动判别（全量 10.5k 个 delta 零例外、无混合文件）；判别失败时按 `cached <= input ? input-cached : input` 兜底。
  - 分组：`model_provider` 优先（含 "deepseek" → DeepSeek，含 "openai" → GPT），否则模型前缀兜底（deepseek* → DeepSeek；gpt*/o*/codex* → GPT），都对不上归「其他」组。真实数据里 MiMo 会话落「其他」，按规格计入总量、在汇总与模型表中单独列行；仪表盘大数值取全组总量（三组之和），并只在「其他」非零时多显示一行。
- UI：
  - 仪表盘新增 Tokens 卡（290×200、主题色 #FFD60A，排网络卡之后，`tokenUsageEnabled` 关闭时不显示）：大数值=今日总 tokens（1.23M 缩放）、DeepSeek/GPT（+其他）今日量、GPT 行尾「额度剩 x%」（有额度快照时）、费用估算一行（`≈ $x`）；底部近 14 天每日总量堆叠柱图（DeepSeek 黄 / GPT 青 / 其他灰），hover 显示日期 + 各组量与总量。
  - 「功能」组新增「Tokens 用量」页：顶部滑动开关；今日/近 7 天/近 30 天汇总表（DeepSeek/GPT/其他/合计 × 总量/输入/输出/缓存/估算费用）；GPT 额度块（primary/secondary 已用百分比 + 自绘分色进度条 + 本地时区重置时间 + 快照捕获时间，无快照整块隐藏）；按模型明细表（近 30 天）；近 30 天每日堆叠柱图（带图例与坐标轴）；数据来源状态块（日志目录 / 会话文件数 / 含 token 数据会话数 / 已解析事件数 / 上次扫描 + 重新扫描按钮）；页面小字注明费用为估算、GPT 走订阅时是 API 等值非实际支出。
- 未做（按规格）：无状态栏项、无 DeepSeek 余额查询、无逐会话明细、不联网校验价格。

#### 怎么实现的（关键点）

- `HistoryStore` 的 private 成员只在同文件可见，token 存储方法写成 `HistoryStore.swift` 末尾的同文件扩展，避免把连接/队列暴露成 internal。
- 保持“解析在后台、发布在主线程”：scanner 完成回调切回主队列；快照刷新沿用项目既有做法（视图同款同步小查询），未引入跨线程持有 HistoryStore 的 Sendable 警告。
- 仪表盘卡把 `DashboardMetricCard` 泛化为 `Content + Footer` 两个泛型（原有 sparkline 初始化器保留），Tokens 卡复用同一卡壳；卡面抽成 internal 的 `DashboardTokensCard(snapshot:)`，便于离屏注入数据两态核对。设置页的额度进度条自绘（Capsule）以保证分色在任意样式下生效。

#### 遇到的问题

- 真实日志两种字段约定（见上），且部分自定义提供方会话在同一文件内 `input` 增量追不上 `cached` 增量——只能在 delta 级判别约定，事件级绝对值判别会误判。
- tokscale 的 Codex 读取用 `last_token_usage` 每轮求和，对自定义提供方会因 `input-cached` 夹到 0 而少算；本实现用累计差分 + 双约定判别，保证与日志 `total_tokens` 尾值一致。
- `ImageRenderer` 渲染 `GroupBox` 会把内容压成 0 高度（页面只剩分组标题），离屏核对改为 `NSHostingView` + 真实 `NSWindow`（屏幕外摆位）+ `cacheDisplay` 抓帧；页面 `onAppear` 会触发补扫，抓帧前先等 `isScanning == false` 再截图。
- 会话文件按路径存状态时，「归档移动」（同名换目录）会被当成新文件整文件重计；扫描前先按文件名对账并重挂接状态（强制一次 stat 失配 pass 以落新路径，offset 未变所以不读内容）。
- 首次交付验证时真实 history.db 已带有探针跑出的状态（另一个 UserDefaults 域），为保证“首扫即捕获额度快照”的产品行为，一次性清空三张 token 表让 .app 全量重建（等同用户首次启用）；仅重建聚合，不影响源日志。

#### 验证

- `swift package clean` 后 `swift build` / `swift build -c release` 全量 0 warning；`scripts/build-app.sh release` + `codesign --verify --deep --strict` 通过；release 二进制无 `DevTokenProbe`/`STATSBAR_TOKEN_PROBE` 残留。
- 临时探针（已删除）fixture 断言全 PASS：首扫分组/字段正确（含 OpenAI 约定、自定义约定、provider 优先于模型名、codex 前缀、未知模型归其他）；二次扫描 0.8ms 级零变化（幂等）；append 只加差值；文件截断/重写按“当前累计计入”且不产生负数；尾部半行补全后才计入；坏行/1.2MB 超长行/1.3MB 无换行半行/空文件均不中断；同文件“聚合+状态”一致；重新扫描重建与增量结果一致（被截断文件的历史除外，符合语义）；额度快照取最新一条（primary 75% / secondary 20% / 捕获时间正确）；AppSettings v4→v5 迁移默认开启并回写 v5。
- 冻结真实日志副本（145 文件、372MB）：首扫 3.35–3.61s（后台），二次扫描 8ms（仅 stat）；与独立 Python 参照实现逐项相等（DeepSeek/GPT/Other 各组总量、逐日、逐模型；GPT `16,867,481`、Other `351,465,983` 完全一致）。“会话尾值 vs 数据库”定点抽查：单日单文件行的 DB 值与文件尾值完全相等（4/4），跨日/跨模型会话的每日行等于当日增量（如 06-16 deepseek-v4-pro = 7,699,809）。
- 真实应用（debug 直跑 + release .app）：首扫后 `history.db` 三表就位（145 文件 / 132 含用量 / 事件数），全部 offset==size；重启后未变文件 offset 不动、总量只增加当前活跃会话的增量、事件数只加活跃文件的新事件；`com.example.StatsBar` 域写入的额度快照与日志最后一条 GPT rate_limits 一致（primary 100%、window 43200、resets_at 2026-07-21T20:04:07Z、capturedAt 2026-06-22T01:43:00Z）。
- 会话归档移动探针：移动前后总量不变（无双计），状态行重挂到新路径且 caught-up，后续扫描仍为 stat-only。
- UI 离屏核对（探针已删除）：卡三类（有数据+额度 / 有数据无额度 / 无数据）与页面两态（有数据含额度块、无数据隐藏额度块）在 706/946 宽度抓帧正常；汇总表、模型表、堆叠柱图、额度进度条分色（75% 橙 / 20% 绿）、重新扫描按钮态正常。
- 性能与常驻：与 main 基线交替 A/B（同 `open` 口径）：本分支 idle CPU 1.8/0.8/0.8/0.7/0.5 与 1.2/0.8/0.7/0.3/0.7，基线 1.6/0.6/0.8/8.3/5.2 与 1.9/0.9/0.8/0.7/0.4（基线出现一次 8.3% 瞬时）；RSS 82.4MB vs 81.7MB；稳态每 60s 仅一次 stat 扫描（~8ms）。
- 残留风险：卡片/页面的 hover 与开关停扫是运行时行为，离屏无法点验；价格表为人工录入的官方价（未联网核验，DeepSeek 与 OpenAI 未来调价需更新 `TokenPricing`）；“同名唯一候选”重挂接在极端场景（复制同名会话文件到另一目录）可能误挂，属低概率边缘。

## 合并回 main（2026-10-11，codex/token-usage）

- 用户确认后把 `codex/token-usage` 以 `--no-ff` 合并到 `main`，merge commit `a150cd7`，并推送到 `origin/main`。
- 合并前在同一分支追加上一版之后的改动（提交 `1748d7b`）：`token_usage_daily` 新增 `cost_usd`，扫描时按每个 delta 的**事件时间戳**计价并累加，使 DeepSeek 现行峰谷价（峰值窗口 UTC 周一至周五 01:00-04:00 与 06:00-10:00，谷值半价）按实际发生时段计入；旧库缺列时一次性清空 token 聚合与扫描状态、下次扫描按新口径重建（源日志不受影响）。价格表补充 DeepSeek V4 系列（v4-pro / flash / v4-flash）与退役名称（chat / reasoner 保留 V3.2 平价），GPT 价格不变；汇总与模型明细的费用改为读取累计 `cost_usd`，不再按聚合 token 重算。
- 本次 `agent.md` 自动合并成功（main 侧无新提交，第 1–17 节与合并记录完整保留）。
- 合并后在 main 上重新 `swift package clean` + `swift build` / `swift build -c release`（均 0 warning）、`scripts/build-app.sh release` + `codesign --verify --deep --strict` 全部通过。
- 迁移与费用核对：新 .app 启动即完成旧库迁移并全量重建（50 个日聚合行、总估算 $12.40）；用独立脚本按“逐事件差分 + 峰谷窗口”复算 31 个历史 (day, provider, model) 行，与库中 `cost_usd` 0 差异（仅当日活跃会话因持续写入有毫秒级滞后）；磁盘会话文件已由 145 减为 143，扫描状态同步为 143（缺失文件剪枝行为符合设计）。
- 分支 `codex/token-usage` 在本地删除（从未推送，远端不存在）。
- `Resources/icon001.png` 的用户未提交改动保持原样，未纳入本次提交与合并。
- 分支 `codex/polish` 保留（本地与远端均存在），便于后续继续迭代。

### 16. 设置结构调整：硬件监控设置 / 「其他·通用」/ 全页滑动开关（2026-10-09，codex/settings-regroup）

### 改了什么

- 原「功能」组下的「通用」页整页移入「硬件」组并排第一，改名「硬件监控设置」（页面内容与逻辑不变：显示项目 / 图标间距 / 历史曲线时间范围 / 恢复默认值）；侧边栏分组常量改为「硬件 = [硬件监控设置, CPU和GPU, 内存, 硬盘, 网络]」「功能 = [径向菜单]」。`SettingsSection` 旧 `.general` 改名 `.hardwareMonitor`（icon `slider.horizontal.3`），新 `.general`（icon `gearshape`）留给全软件级通用页。
- 新增「其他」组与真正的「通用」页（`UI/GeneralSettingsView.swift`）：版本号只读文本（Info.plist `CFBundleShortVersionString`，有 `CFBundleVersion` 时显示 `1.0.0 (1)`）；开机自启滑动开关，走 `SMAppService.mainApp.register()/unregister()`，状态只读 `SMAppService.mainApp.status`（AppSettings 未新增字段），非 .app 场景（裸二进制）开关禁用并显示小字提示；检查更新按钮请求 `api.github.com/repos/Slade-2/StatsBar/releases/latest`（10s 超时、无令牌、无弹窗），就地显示四态：已是最新 / 发现新版本 vX.Y.Z（打开下载页）/ 暂时无法检查更新（404，打开仓库）/ 检查失败：原因。
- 全设置页开关统一滑动样式：硬件监控设置的显示项目、径向菜单的启用开关改为「文字左 + 右侧 `.toggleStyle(.switch)`」，硬件卡片行与新的开机自启开关同样式，代码中不再存在复选框式 Toggle。

### 怎么实现的

- 新增 `App/LaunchAtLogin.swift`（`LaunchAtLoginModel`：`bundleURL.pathExtension == "app"` 判定可注册场景；`.enabled/.requiresApproval` 视为开，`.notRegistered/.notFound` 视为关；register/unregister 失败回读 status 并用小字显示原因）与 `App/UpdateChecker.swift`（`AppVersion` 版本文本；`VersionNumber` 逐段数字比较，支持 `v` 前缀与 `1.2.0-beta` 形式；`UpdateChecker.checkLatestRelease` 只凭状态码分流 404/200/其他，URLRequest timeout 10s，逐类 URLError 给中文原因）。
- `UI/GeneralSettingsView.swift` 内含 `UpdateCheckModel`（idle/checking/upToDate/updateAvailable/unavailable/failed），状态文案与「打开下载页 / 打开仓库」按钮由状态推导；下载页 URL 缺失时回退 `releases` 页，404 回退仓库首页。
- 侧边栏新增 `otherSections` 与 `Section("其他")`；`SettingsView` 的 switch 分支接新页面，旧 `generalSettings` 改名为 `hardwareMonitorSettings` 并只改标题。

### 遇到的问题

- SwiftUI 设置窗口 (`NavigationSplitView` + `List` vibrancy) 的离屏抓帧：`cacheDisplay` 只剩空白（与第 14 节一致）；`CALayer.render(in:)` 能抓到，但需要先把 `NSApp.appearance` 固定为 `aqua` 并给上下文填白底（否则深色外观下白字渲染在透明底上看似空白），且要自行翻转 Y 轴。
- 侧边栏行文字在视图层级里取不到（行是 `CellHostingView`，无 NSTextField、无 a11y label）；改为渲染 `SwiftUIOutlineListView` 的 layer 抓帧核对（11 行 = 1 仪表盘 + 3 组页眉 + 7 条目，文字与分组目视确认）。
- 本机有一个 14:24 起在跑的旧 StatsBar 实例，`open build/StatsBar.app` 只会激活它、不会启动新构建（探针一直没有输出）；先 `kill` 旧实例后验证才生效。验证结束用最终 release 构建重新 `open` 恢复菜单栏。
- 更新检查的三态验证用临时 `URLProtocol` mock（200/404/500/坏 JSON/不响应），其中「不响应」真实走 10s 请求超时（实测 10.0s）；因为仓库私有，未 mock 时的真实请求会 404。

### 验证

- `swift package clean` 后 `swift build`、`swift build -c release` 全量通过 0 warning；`scripts/build-app.sh release` + `codesign --verify --deep --strict` 通过；release 二进制含「硬件监控设置 / 暂时无法检查更新 / 登录时自动启动 StatsBar」等新字符串且不含任何 DevProbe 残留。
- 离屏抓帧（临时探针已删除）：8 个分区的窗口抓帧 + 侧边栏抓帧；侧边栏结构 = 仪表盘 / 硬件[硬件监控设置, CPU和GPU, 内存, 硬盘, 网络] / 功能[径向菜单] / 其他[通用]，两页标题分别为「硬件监控设置」「通用」；每页开关数（硬件监控 4 / CPU 5 / 内存 3 / 硬盘 2 / 网络 2 / 径向 1 / 通用 1）全部为 NSSwitch（54×24），无复选框式开关。
- 通用页四态抓帧：`1.0.0 (1)`；「已是最新版本」；「发现新版本 v9.9.9」+「打开下载页」；「暂时无法检查更新」+「打开仓库」。裸二进制（`.build/debug/StatsBar`）运行时开机自启开关禁用 + 「当前未以 .app 形式运行」提示。
- 更新检查逻辑 mock 用例全部 PASS：同版本/旧版本 → 已是最新；v9.9.9 → 新版本；404 → 无法检查 + 打开仓库；500 / 坏 JSON / 缺 tag → 检查失败原因；10s 超时 → 请求超时（elapsed 10.0s）；版本比较 8 组（v9.9.9>1.0.0、1.0.10>1.0.9、1.2.0=1.2、1.2.0-beta.1=1.2.0 等）全对。
- 开机自启（`open` 启动 .app）：register 后 `SMAppService.mainApp.status == .enabled`，`sfltool dumpbtm` 该条目 `Disposition: [enabled, allowed, notified]`（Generation 1，Identifier `2.com.example.StatsBar`）；unregister 后 status 回 `.notRegistered`、BTM 条目变 `[disabled, ...]`（Generation 2）；注册后退出应用、重启进程读到初始 `enabled=true`，与系统状态一致。验证过程最后已 unregister，未留登录项。
- 常驻开销 A/B（`open` 启动、每轮 5 次采样）：新构建 CPU 2.7–5.9%、footprint 23.6–24.0MB；main 基线 CPU 3.0–15.1%、footprint 24–127MB（两轮波动大，为环境噪声）；两者均无子进程、`pgrep -x nettop` 为 0，未开进程/nettop 采样。
- 残留风险：设置窗口打开时「开机自启开关在系统设置登录项中的可见/消失」与 Dock/⌘Tab 一样属 GUI 行为，本机无法脚本化截图系统设置，只能以 SMAppService.status + BTM 记录 flags 佐证，建议实机点验一次；「打开下载页 / 打开仓库」按钮只验证了 URL 与状态推导，未真实点击；CPU 对比受本机后台负载影响（main 基线自身波动到 15%），未做逐帧对比。

## 合并回 main（2026-10-09，codex/settings-regroup）

- 用户确认后把 `codex/settings-regroup` 以 `--no-ff` 合并到 `main`，merge commit `17bc01d`，并推送到 `origin/main`。
- 合并后按惯例删除分支：`codex/settings-regroup` 本地删除（该分支从未推送，远端不存在，无需删远端）。
- 合并后在 main 上重新 `swift package clean` + `swift build` / `swift build -c release`（均 0 warning）、`scripts/build-app.sh release` + `codesign --verify --deep --strict` 全部通过。
