# StatsBar 开发记录（精简版，2026-10-22）

> 只保留对后续开发有用的架构、设计约束与经验教训；逐轮交付日志已删除（查历史看 git log 与各 PR）。
> 构建验证统一：`swift package clean` 后 `swift build` / `swift build -c release`（0 warning）→ `scripts/build-app.sh release` → `codesign --verify --deep --strict` 通过。类型检查结论必须以 clean build 为准，增量构建会漏报。

## 1. 项目概览

- macOS 菜单栏常驻应用，Swift Package 可执行 target，最低 macOS 14。
- 五个独立 `NSStatusItem`：CPU/GPU（两行）、内存（压力%）、硬盘（使用率%）、网络（↑/↓ 两行速率）、Tokens（Σ + 今日总量）。
- 左键开对应详情 Popover，右键菜单进设置/退出。
- 设置窗口 11 页、侧边栏四组：仪表盘 / 硬件（硬件监控、CPU和GPU、内存、硬盘、网络）/ 功能（径向菜单、截图、Tokens 用量、鼠标）/ 其他（通用）。
- `LSUIElement=true`，App Sandbox 关闭；设置窗口打开期间临时切 `.regular` 显示 Dock 图标（见 3.7）。
- 签名：自签名证书「R2-Tools Dev」（钥匙串，2027 年 10 月到期）；`scripts/build-app.sh` 找不到该身份时报错退出，禁止 ad-hoc 回退。固定身份使录屏/辅助功能授权在重新构建后保持（见 §7）。

## 2. 构建与打包

- `scripts/build-app.sh release` 生成 `build/StatsBar.app`：以「R2-Tools Dev」指纹签名、`--timestamp=none`，其余打包流程与原脚本一致。
- 应用图标：替换 `Resources/icon001.png`（1024×1024 PNG）后重跑打包脚本（sips 生成多尺寸 + iconutil 生成 `AppIcon.icns`，`Info.plist` 中 `CFBundleIconFile=AppIcon`）。现行图标为四色渐变曲线图（蓝→紫→绿→橙，对应四指标主题色）。

## 3. 核心架构

### 3.1 采样

- `SystemMonitor`：1 秒 utility 队列采样 CPU（`host_processor_info`，含 user/system 拆分）、内存（`host_statistics64` + `sysctlbyname`）、硬盘（IOKit 容量 + 读写速率）、网络（`getifaddrs`）。
- `GPUSampler`：5 秒独立私有队列（`goodolclint/swift-soc-metrics` 0.4.0，MIT）：GPU 使用率 = active residency，另取 GPU die 温度、GPU 频率、CPU P 集群频率；`sample()` 只读锁保护的快照、不阻塞 1 秒队列；任一项读不到显示 `--`；整轮全 nil 时保留上一轮（温度/频率/使用率来自不同子系统）。
- CPU 温度：5 秒，独立 CSMC target 枚举 AppleSMC `Tp*`/`Te*`（`flt`/`sp78`），过滤 0–150℃ 后取最高值（swift-soc-metrics 公开 API 返回 P/E 均值，不满足要求，故独立实现）。

### 3.2 进程 Top10

- `ProcessSampler`：`proc_listallpids` / `proc_pid_rusage` / `proc_name`；CPU 用相邻采样用户态+系统态差分（`mach_timebase_info` 换算，单核 100% 口径）；内存按 `ri_phys_footprint`；磁盘 Top10 按 `ri_diskio` 读写差分。
- 仅在对应 Top10 卡片可见时采样，关闭即停；打开先显示上次缓存。采样 gating 跟随卡片可见性，设置预览不触发进程/nettop 采样。
- 网络 Top10：`/usr/bin/nettop -P -x -n -l 0 -s 1 -J bytes_in,bytes_out` 子进程（固定参数数组，不走 shell），Pipe + readabilityHandler 按行解析、按 header 行分块、累计值差分除以实际 elapsed 得速率；仅网络弹窗打开时运行，关闭 → SIGTERM → 500ms 后 SIGKILL 兜底；打开先显示 UserDefaults 缓存（Top20）+「更新中…」。

### 3.3 历史存储

- `HistoryStore`：`~/Library/Application Support/StatsBar/history.db`（WAL），CSQLite systemLibrary 桥接系统 `libsqlite3`（无第三方依赖）。
- `samples` 秒级（保留 24h）+ `samples_minute` 分钟级（保留 30d）；内存缓冲每 30 条单事务批量写；每小时维护（补分钟聚合、删过期、截断 WAL）。启动 `quick_check`，损坏则删库重建。
- 现行用途：仪表盘卡片 sparkline（固定最近 10 分钟），取数/降采样走共享 `HistorySeriesLoader`（load / appendLiveSample / 断段 / nice 上界，LTTB 降采样到约 500 点）。**弹窗已不再放历史曲线**（改为实时指标卡 + 详情卡，见 §5）；旧的全局时间范围设置不再驱动弹窗。

### 3.4 设置与卡片

- `AppSettings` 版本化 Codable 快照存 UserDefaults，schema 现行 **v10**，同时保存鼠标设置与 Tokens 预警配置。读取旧快照时，缺键使用默认值，预警阈值由 `normalized()` 限制在 5–50。
- 每弹窗卡片独立开关 + 排序（`CardPreference(id+visible)`）；每弹窗至少保留一张可见卡片；不能关闭最后一个硬件状态项。
- 硬件四页为左右两区：左 = 卡片列表（仅可见性开关），右 = `DetailCardPreviewPane` 预览（与弹窗共用 `MetricDetailCardContent` 渲染真实卡片 + 实时指标；隐藏卡同步消失；进程卡只读缓存）；预览内拖动排序：被拖卡片跟随指针、其余卡片以 0.25s spring 让位，松手单次写回 `CardPreferences`（隐藏卡保留原槽位）。
- 全设置页开关统一 `.toggleStyle(.switch)` 滑动样式，不用复选框。
- 硬件监控设置页（硬件组第一位）：状态栏显示项目开关、图标间距、恢复默认值。
- 详情卡目录含网络「IP 信息」卡：本地行走 SCDynamicStore/getifaddrs 即时计算；公网 IP 仅在卡片可见时经 ipify 获取（3s 超时、5 分钟内存缓存、在途去重、手动刷新、失败显示「获取失败」）；只出现在网络弹窗与网络设置页，不上仪表盘。

### 3.5 径向启动器

- QuickRing（MIT）移植：用户 pinned 条目（应用走 security-scoped bookmark + 网页 URL），3000×3000 borderless nonactivating Panel，上限 12 条。
- 全局热键 soffes/HotKey，默认 ⌘`，设置可录制自定义；硬校验必须含 ⌘/⌃（Sequoia+ 纯 ⌥/⇧ 全局热键在其他应用内无效）。与截图/钉图热键三方互斥校验。
- 网页图标：favicon 自动抓取（`apple-touch-icon` → `rel=icon` → `/favicon.ico`，桌面 UA，跳过 SVG，缓存在 `icons/favicons/`）+ 自定义图标（`icons/custom/`）；优先级：自定义 > favicon > 默认。抓取有三层限额：Content-Length 预检 + 流式累计 2MB 中止（`URLSession.bytes`）、解码前用 ImageIO 只读元数据校验像素（单边 ≤4096、总像素 ≤16.7M）；超限/失败一律静默回退默认图标。
- 设置页为圆环预览编辑器（`RadialRingEditorView`）：扇形角度严格按条目数计算，与真实启动器共用 `RadialLauncherMath`（index 0 在 12 点、顺时针）；hover 高亮 + 圆心预览、点击选中、下方编辑区（改名/路径/网址编辑/自定图标/恢复自动/删除）；按住拖动插入式重排（`activeIndex` 换算 + spring 让位动画），松手经 `SettingsStore.update` 持久化。圆环内无 "+" 元素，添加走「固定条目」标题行右侧的「+ 添加」按钮（菜单：添加应用 / 添加网页，满 12 禁用）。

### 3.6 仪表盘

- 设置窗口默认落地页（`DashboardView`），仅选中仪表盘分区时构建，切走或关窗即释放；不开启进程/nettop 采样。
- 顶部系统信息条：设备型号（`hw.model`）/ 芯片（`machdep.cpu.brand_string`）/ 内存总量 / macOS 版本 / 运行时长，5 等宽列排布（value 带 `minimumScaleFactor` 防截断），运行时长每分钟刷新。
- 实时指标卡固定 290×200pt、间距 16、左对齐自动换行（列数随可用宽度变，卡片不拉伸）。大数值 30pt；副指标：CPU 仅温度，GPU 温度/频率，内存 可用/已用 GB，硬盘 可用容量/读速率/写速率，网络 下载↓/上传↑ 双列同级同字号。
- 每卡 sparkline 固定最近 10 分钟（见 3.3），带 hover 查看（竖线 + 点 + 时间/数值浮动提示，`chartOverlay` + `onContinuousHover`，提示位置按绘图区夹取）。
- 主题色：CPU #0A84FF / GPU #BF5AF2 / 内存 #30D158 / 硬盘 #FF9F0A / 网络 #64D2FF / Tokens #FFD60A；卡片圆角 16pt、`white 0.07` 填充 + 0.5pt `white 0.09` 描边 + 顶部主题色渐变。内存大数值仍用压力色（见 §5）。

### 3.7 设置窗口与主菜单

- 窗口延迟到第一次打开设置时才创建（`NSWindow(contentViewController:)` + `setContentSize`），默认 1160×760、最小宽 920；关窗释放内容视图（`contentViewController = nil`），重开恢复上次 frame（显示后再 `setFrame`）。
- 通顶透明外观：`styleMask` 含 `.fullSizeContentView`、`titlebarAppearsTransparent = true`、`titleVisibility =.hidden`、`isMovableByWindowBackground = true`；侧边栏不加额外顶部内边距（系统安全区已给约 32pt，自加会过深）。
- Dock 图标：`present()` 切 `.regular` 并 activate + 前置；`windowWillClose` 在下一轮 runloop 切回 `.accessory`，且加 `window?.isVisible!= true` 守卫（防关后立刻重开误切、图标闪烁）；窗口对象复用（`isReleasedWhenClosed = false`），重复点「设置…」只前置不新建。
- 主菜单：`applicationDidFinishLaunching` 安装标准主菜单（`App/MainMenu.swift`：App + 编辑 + 窗口），编辑项（⌘Z/⇧⌘Z/⌘X/⌘C/⌘V/⌘A）target 全为 nil 走 responder chain——没有它，LSUIElement 应用的文本框编辑快捷键全部失效。菜单常驻不随激活策略卸载；安装必须在 `NSApplication.shared` 就绪后，过早访问 `NSApp.windowsMenu` 会崩溃。

### 3.8 通用页（其他组，全软件级设置）

- 版本号：只读，读 Info.plist `CFBundleShortVersionString`（有 `CFBundleVersion` 时显示为 `1.0.0 (1)` 形式）。
- 开机自启（`App/LaunchAtLogin.swift`）：`SMAppService.mainApp` register/unregister，状态只读系统 `status`、不落 AppSettings；`.requiresApproval` 单独建模并提示去系统设置允许；非.app 运行（裸二进制）时开关禁用并小字说明。
- 检查更新（`App/UpdateChecker.swift`）：点击触发，请求 `api.github.com/repos/Slade-2/StatsBar/releases/latest`（硬编码 https、无令牌、10s 超时、防重入），`VersionNumber` 逐段数字比较（支持 `v` 前缀与预发布后缀）；四态：已是最新 / 发现新版本（打开下载页）/ 暂时无法检查更新（404 → 打开仓库）/ 检查失败（中文原因）。仓库为私有，免登录请求必然 404，属预期降级不是 bug。

### 3.9 Tokens 用量（Codex 日志解析 + 增量扫描 + 费用估算）

- 数据源：只读解析 `~/.codex/sessions/**/*.jsonl` 与 `~/.codex/archived_sessions/**/*.jsonl`，不联网、不调 API；`TokenUsage/CodexLogParser` 行级取 `session_meta.model_provider`、`turn_context.model`、`event_msg.token_count` 的 `info.total_token_usage` 与 `rate_limits`；`JSONLLineFramer` 流式分帧：坏行跳过、尾部半行不消费（下次续读）、单行 >1MB 整行丢弃、空文件无操作。
- 归属与口径：相邻 `token_count` 累计值做差分，按事件 timestamp 的本地日期入 `token_usage_daily`（主键 day+provider+model，前缀 upsert 增量累加）；累计回退视为文件重置、按当前累计计入。存储口径以 token-monitor 的 tokscale 语义为准：`input` 与 `cached` 互斥、`reasoning` 是 `output` 子集不重复计，恒有 `input+cached+output==total` 且 `total` 等于日志 `total_tokens`。真实日志存在两种约定（OpenAI 系 `total=input+output` 且 input 含缓存；自定义提供方 `total=input+cache+output` 且 input 不含缓存），只能在 **delta 级**用该恒等式判别（全量 10.5k delta 零例外），事件级绝对值判别会误判；判不出时按 `cached<=input? input-cached: input` 兜底。
- 分组：`model_provider` 优先（含 deepseek → DeepSeek，含 openai → ChatGPT 显示名），否则模型前缀兜底（deepseek*/gpt*/o*/codex*），都对不上归「其他」（计入总量、汇总与模型表单独列行；本机 MiMo 会话即落此组）。
- 增量状态：`token_scan_state` 每文件存 offset + size/mtime + 累计快照 + provider/model + 事件数/是否有用量；稳态仅 `stat` 比对，变化文件从 offset 续读（读到文件尾，写回时重取 size/mtime 防止漏尾）；单次扫描的「日聚合 + 状态」在同一事务。文件被删除只剪枝状态、已聚合数据长期保留；Codex 把会话从 `sessions/` 移到 `archived_sessions/`（同名不同目录）时按文件名对账重挂状态，避免整文件重计。
- 费用：`TokenUsage/TokenPricing` 前缀匹配价表（USD/1M tokens；DeepSeek 官方价 + OpenAI 官方 API 价），**扫描时按每个 delta 的事件时间戳计价**并累加进 `token_usage_daily.cost_usd`，因此 DeepSeek 现行峰谷价（峰值窗口 UTC 周一至周五 01:00-04:00 与 06:00-10:00，谷值半价）按实际时段计入；未知模型只统计 tokens、费用显示 `—`。价格表属人工维护，调价需改 `TokenPricing`（中国法定节假日未建模，假期按峰值价估算）。`pricing_v2` 一次性迁移已完成（历史按新价重算）。
- GPT-5.6 标准价：促销于 2026-11-30 结束，标准价于 2026-12-01 经官方页核验：Sol 5.00/0.50/30.00、Terra 2.00/0.20/12.00、Luna 0.20/0.02/1.20（输入/缓存输入/输出，USD/1M tokens）；此前“标准价 = 2 倍促销价”的说法已被证伪，勿用。
- `pricing_v3` 是一次性原地重算，只更新 GPT-5.6 daily 行的 `cost_usd`，不删表。清表重建方案已弃用：扫描器忽略 200 个 `.jsonl.zst` 日志，只能重建约 225,310,109 / 2,604,991,706 tokens。
- 已知限制：扫描器只读普通 `.jsonl`，`.zst` 压缩日志不在扫描范围；手动重扫（`rescanAll`）只重建普通日志覆盖部分，勿在真实库上手动重扫。
- 节奏与存储：`Store/TokenUsageStore`（MainActor）负责开关门控（关闭即停扫）、启动后台首扫不阻塞、60 秒定时、打开仪表盘/Tokens 页补扫；解析在私有 utility 串行队列、结果回主线程发布快照；GPT 额度快照（最新一条 `rate_limits` + 捕获时间）JSON 存 UserDefaults `StatsBar.TokenRateLimitSnapshot`，窗口按 `windowMinutes` 标注（300=Session、10080=Weekly、43200=Monthly；本机主窗口为 Monthly）。三张 token 表在历史库 `history.db` 内（`HistoryStore` 同文件扩展：`token_usage_daily` / `token_scan_state` / `token_meta`），复用现有连接、WAL 与损坏恢复；旧库缺 `cost_usd` 列时一次性清空 token 聚合与状态、下次扫描按新口径重建（迁移已完成）。
- UI：仪表盘 Tokens 卡（290×200、#FFD60A，排网络卡之后，功能关闭不显示；大数值=今日总量、DeepSeek/ChatGPT/其他行 + GPT 行尾「额度剩 x%」、费用估算行、近 14 天堆叠柱图 + hover）；「功能」组「Tokens 用量」页（开关、今日/7 天/30 天汇总表、GPT 额度块（有快照才显示，自绘分色进度条）、按模型明细、近 30 天柱状图、数据来源状态 + 重新扫描）；费用一律标注估算，GPT 订阅场景注明是 API 等值。
- 状态栏用量预警（schema v10 含鼠标配置，预警默认开启）：`UsageAlertEvaluator` 判定任一条件触发时，Σ 与数字固定为 `#FF453A`。GPT 额度与仪表盘共用同一主窗口剩余百分比，低于阈值触发，达到阈值 + 2 个百分点解除，无主窗口快照时不触发。阈值默认 20%，可在 Tokens 用量页按整数调至 5–50%。今日全 provider 总量严格超过前 7 个自然日的有记录日均值的 2 倍时触发，至少需 3 个有记录日，无迟滞。关闭预警清除报警和额度迟滞状态。`TokenUsageStore` 在扫描快照和预警设置变化时用已有聚合重判，预警只改变 Tokens 状态栏颜色。
- Tokens 常态颜色从 `NSWorkspace.desktopImageURL` 读取主显示器壁纸，后台用 ImageIO 缩略图采样顶部约 24pt 对应的横条，转 sRGB 后逐像素计算并平均 WCAG 相对亮度。亮底用 `#8A6D00`，暗底用仪表盘主题黄 `#FFD60A`，按较高对比度选择。两色交点亮度约 0.3484，亮转暗阈值约 0.3434，暗转亮阈值约 0.3534。读不到时按 `NSApp.effectiveAppearance` 回退，浅色用深金，深色用亮黄。系统 tint 和壁纸缩放后的实际屏幕像素需用截图验收，日志里的亮度和对比度来自壁纸横条。
- 外观变化、壁纸目录变更、Space 或屏幕变化用当前 Tokens 快照刷新，不等下一次扫描。每秒核对壁纸 URL 和修改时间，在事件漏发或早于 URL 更新时补查，仅在样本来源变化时重新解码。Tokens 位图缓存键含用量、报警状态、外观和底色档位。切换壁纸后新颜色约 4 秒才记入 `TokensContrast` 日志（从下发换壁纸命令到日志条目，包含 macOS 自身换壁纸耗时）；壁纸切换属低频操作，外观变化时的短暂颜色滞后可接受。

### 3.10 截图与钉图（`Sources/StatsBar/Screenshot/`）

- 引擎：触发时以 ScreenCaptureKit 截取鼠标所在显示器整帧并冻结（排除自家覆盖窗），静态会话（框选、候选、标注、放大镜）只用这一张冻结帧；几何 pt↔px 按 backing scale 换算（有专用几何 harness 验证）。
- 选区：8 个手柄，可移动/缩放，方向键微调（1pt / ⇧10pt）；标注用选区相对坐标，选区移动/缩放时从冻结帧重裁剪跟随；双击选区内部 = 完成并复制。
- 窗口/元素候选：CGWindowList 窗口级候选（不需新权限）；AX 元素级需辅助功能权限，无权限时静默降级为仅窗口级且截图设置页显示权限状态行；Tab/⇧Tab 与悬停滚轮切换候选层级，指针移动 <4pt 视为点击确认候选；AX 查询节流 + 异步执行。
- 工具条贴附选区：箭头/矩形/文字/消隐四工具 + 逐工具二级菜单（6 预设色 + NSColorWell 取色；统一「粗细」语义）+ 撤销/重做 + 长截图/钉图/保存/关闭/完成并复制。画布滚轮调当前工具或选中对象的尺寸（delta 累积、与二级菜单双向同步；范围：线宽 1–20 默认 3、字号 8–96 默认 16、马赛克块 2–60 默认 12、模糊半径 1–60 默认 12；一次连调只记一步撤销）。静态工具条与长截图菜单共用 tracking area 圆角悬浮高亮（按下加深），控件区域使用箭头光标，撤除冻结窗时清除旧光标区。逐工具属性为会话内状态；选中已有标注后可再改其属性。
- 标注模型：对象模型与合成渲染分离，非破坏性编辑，完成时以**原始像素分辨率**合成输出。箭头 = 三点二次贝塞尔（起/终方手柄、弯曲圆手柄位于曲线中点、经贝塞尔中点公式换算控制点；箭头头跟随终点切线；无包围盒）；矩形/消隐用包围盒手柄；文字为点击定位、角手柄拖动缩放字号、透明编辑（无白底，含 IME marked text）；消隐双模式：真像素化马赛克 / 区域钳制高斯模糊（旧对象默认马赛克）。
- 放大镜：读冻结帧像素，显示 HEX/RGB 色值（⇧ 切换格式、C 复制当前显示值）；文字编辑中禁用、选区拖拽时隐藏。左下角快捷键提示卡只列真实绑定，与光标或选区重叠时淡出。
- 热键（与径向热键三方互斥校验）：截图默认 ⌥⌘A；钉图默认 ⌥⌘P（会话中 = 钉当前选区；无会话 = 钉剪贴板图片；无图/超上限以非模态 HUD 提示）。
- 钉图窗口：nonactivating panel，上限 10 张，关闭即释放图像。滚轮以窗口中心为锚点缩放（每档 ×1.1，与滚轮调尺寸共用 `ScreenshotScrollSteps` 累积逻辑；最小宽 100pt、钳制保持在屏幕内）；缩放角标「缩放：NNN%」在窗口内左上角（基准 = 创建时钳制后的 frame 宽度；滚轮与原生拖角共用 `didResizeNotification` 观察；末次变化 0.8s 后淡出；不入复制/保存图）。
- 钉图 OCR：Vision `VNRecognizeTextRequest`（`.accurate`、zh-Hans/zh-Hant/en-US、`usesLanguageCorrection=false` 保真）；逐字框由 `boundingBox(for:)` 取、失败按比例兜底；长边 >4096px 用临时缩图做输入；阅读顺序先按行分组再排序。**进程隔离**：每个 job 在同一签名可执行文件的早期内部 worker 入口子进程中执行（先于 NSApplication 创建；父进程 utility 队列最多 2 并发、每 job 20s alarm 期限、关窗立即终止；输入 PNG 走 pipe 不落盘，只回字符串 + 归一化框）；macOS 27 的 worker 统一用 supported revision 2（默认 revision 3 在 macOS 27 会触发 E5RT 计算错误，见 §6），其他系统保留默认 revision。每次尝试（入队/耗时/行数/错误全文/交付）必记 `os_log`（subsystem `com.example.StatsBar`、category `PinOCR`，不记识别文字内容），UI 保持静默。文字选择：I-beam 光标、逐字拖选、高亮按归一化坐标随当前 bounds 重算（缩放不错位）；`⌘C` 有选区拷文字、无选区拷图（拖选未拉开的单字残留选区在 mouseUp 时清除，避免误拷单字）；`⌘A` 全选；右键菜单：复制图片 / 拷所选文字 / 拷贝全部文字（识别完成时同步刷新已打开菜单的可用状态）。识别结果随窗口释放。
- 长截图入口与界面：选区工具条动作区「长截图」（钉图之前），仅有效选区且无标注/文字编辑时可用；进入前按选区中心解析最上层非 StatsBar 应用窗口（排除 Dock 等系统覆盖窗），保存 windowID / pid / frame 并撤除冻结覆盖层，沿用选区 pt 几何与显示器 backing scale。选区边框鼠标穿透；独立 **160pt 宽成长式预览**优先右外侧、其次左外侧、再放内右侧；整画布先按宽等比缩放，以首帧画布位置为锚向下/上生长，超出 visibleFrame 边距时整图 fit 并 clamp。2pt 醒目绿色框按同一变换标出当前帧，范围内往复仅移动绿框；一级菜单贴选区下方/上方，无空间则屏幕角落，包含实时「宽 × 高 px」、保存到本地 / 钉图 / 完成并复制 / 取消，不常驻显示状态文案。三窗口均 nonactivating、screenSaver 层级，边框与预览栏 ignoresMouseEvents；SCK 捕获排除 StatsBar 全部窗口（含已有钉图），任何出口一起关闭三窗口。
- 长截图会话：utility 串行队列约 **150ms 持续捕获与匹配**，自动向下滚轮仍走 `CGEventPostToPid`（NSEvent 携带目标 windowNumber、pid 定向 hover 预热、原生 px 经 backing scale 转 Quartz 量，单次约选区高 75%）。**不判断到底、不自动结束**：无位移等待响应并重试一次，仍不动只停止自动驱动；200 次上限只限制自动发滚次数。识别到用户上滚的负位移，本会话永久暂停自动驱动，继续接受手动双向滚动；手动下滚不暂停自动驱动。未知位置不驱动，持续无匹配不提示，滚回已截内容附近可恢复拼接。自动停转与达上限分别仅一次瞬时 HUD 提示。仅用户菜单动作 / 取消 / Esc 结束；目标关闭、移动、改尺寸/离屏或捕获失败中止丢弃并 HUD 提示。
- 长截图双向画布：灰度横向降采样保留原生像素行；向下用底部横带、向上用顶部横带作有符号 SAD 搜索，跨方向统一要求最佳误差 <8/255 且 <0.7×全局次佳，相同帧位移 0，歧义不猜、不推进锚点。首帧顶边 Y=0，CGImage 条带保存显式内容坐标（可负），维护 minY/maxY；超出顶/底才裁新行，在已截范围往复仅移动锚点，不重复追加。稀疏灰度关键帧支持远跳后滚回覆盖范围恢复；原生图仅存紧凑 strips，预览最高 320×2048px，完成一次性 mmap 合成并释放。总高 **30000px**，双向都按剩余容量截断；达上限只停自动驱动，保留会话等用户结束。保存复用现有截图目录并 HUD 告知文件名；钉图复用 PinnedWindow，满 10 张改为保存并说明；完成并复制复用 PNG 剪贴板路径；取消/中止无文件、无钉图。验证脚本与任务工件仅存忽略目录 `build/verification/scroll/`（`verify-scroll.sh`、`REPORT.md`），不入 git。
- 保存：默认 `~/Pictures`；自定义目录（schema v8）在截图设置页选择/恢复默认，目录失效时回退 `~/Pictures` 并提示；同秒重名不覆盖。

### 3.11 鼠标（`Sources/StatsBar/Mouse/`）

- 上游为 `jaycenguyendev/JayceMouse`（MIT），固定使用 `a594cecdeafe1071ccc6a61edf1c633baff02643`。`Sources/JayceMouseCore/` 移植 `Models.swift`、`ButtonEngine.swift`、`ScrollMath.swift`，核心 target 仅依赖 Foundation。应用层移植 `InputEngine.swift`、`Synth.swift`、`EffectCatalog.swift`。原始许可位于 `Sources/StatsBar/Mouse/LICENSE-JayceMouse`，由 `scripts/build-app.sh` 一并复制到 `.app/Contents/Resources/LICENSE-JayceMouse`。
- 鼠标总开关默认关闭。`MouseSettings.swift` 将 AppSettings 配置翻译为上游模型。滚动处理默认开启、平滑默认高、速度固定中档，默认沿用系统提供的滚轮方向。「反转滚动方向」存于 AppSettings v9，缺键默认为关。切换开关时同时翻转在途滑行的速度和待输出增量，沿用上游动量阶段，合成空闲时停表。连续滚动事件透传，原生修饰键随合成事件传递。滚动有独立暂停开关。侧键使用正向「启用侧键」，默认开；v9 旧暂停键仅在解码时取反，保存使用新键。
- 系统级 tap 对全部鼠标使用同一组映射。映射依据按钮号、手势与修饰键。Quartz 3/4 取自上游 `DefaultRemaps.fiveButtons`，依次为后退和前进，两键单击默认发送对应的后退/前进快捷键，单独按住默认无动作，两键拖拽均默认触发 Spaces 与 Mission Control。上拖为 Mission Control、下拖为 App Exposé，水平拖保持上游滑动约定（右拖切到左侧 Space、左拖切到右侧 Space）。两次按键竞争时只跟踪一个拖拽。自定义快捷键由 `MouseSettingsView` 本地录制。330pt 鼠标页位于「功能」组。
- 默认侧键拖拽由 `DragSynth.swift` 接到 `DockSwipeBridge`。7pt 启动时以主导方向锁轴，撤掉原 70pt 阈值。进度按起始显示器对应轴的逻辑尺寸归一化，纵轴向上为正。使用 SkyLight 私有 SPI `SLEventSetIOHIDEvent` 装入由 IOHIDEvent API 合成的 DockSwipe HID 载荷，经 Session tap 发送；changed 在 tap 线程每约 13ms 合并移动，停住无空帧。松开时余下位移可放入唯一一条终止帧，最后位移与进度同号为 ended，异号为 cancelled，最后一帧归一化位移乘 100 为离手速度。停用或重置时强制取消。macOS 27.2.1 已通过按钮 4 按住时的切换、弹回和 Mission Control 探针。App Exposé 取决于系统手势开关 `showAppExposeGestureEnabled`，关闭时下拖不响应。SkyLight 载荷桥不可用时结束合成请求。
- 「拖动时固定光标」默认开，存于 v9。事件 tap 记下被接管侧键的按下坐标，越过 7pt 才回移并断开指针联动。Session tap 收到绝对坐标事件时，光标可能已更新；冻结期间若偏移就移回按下点，移动 delta 继续进入 dock-swipe，原指针事件被拦截。松手、侧键停用、tap 重置或停止时恢复指针联动；关闭固定光标会立即解除当前冻结。
- `Synth.postKey` 在 keyUp 恢复发送前的 HID 修饰状态，防止合成 Control 等标志残留并影响下一次侧键匹配。`Synth.swift` 的 symbolic hotkey 读取、临时重绑定和启停使用私有 CGS API（`CGSGet/SetSymbolicHotKeyValue`、`CGSIs/SetSymbolicHotKeyEnabled`），继续服务于显式绑定的系统动作。
- `MouseController` 在总开关打开时提供辅助功能授权入口，并每 2 秒复查权限。已授权才启动 tap，撤销授权、关闭或退出时停止。tap 被系统禁用会重新启用，唤醒时检测失效并重建，创建失败在设置页提示并可重试。`InputEngine` 把停用、销毁与清理事件状态都放在 tap 线程，再等待线程退出。停用和销毁须连续执行，避免关停发出的通知误把 tap 重开。`Synth.marker` 标记合成事件，`Mouse` 日志类别记录 tap 状态。

## 4. 状态栏（硬性约束，勿违反）

- 用原生 `button.image` + `attributedTitle`，**禁止自定义 NSStackView**（曾致 ~40% CPU，AppKit replicant 高频重绘）。现实现把文字预渲染进 bitmap 作为 `button.image`（延迟 drawing handler 会在数值变化时每帧重 rasterize SF Symbol，故预生成）。
- 状态栏按钮会等比缩小超宽图片 → **项宽必须 = 内容宽 + 用户间距**，做到 1:1 渲染。
- 字体与布局（现行）：CPU/GPU 两行（图标在左，上 CPU% 下 GPU%，数字域补齐三字符宽防抖动）与网络两行（↑/↓）均为 **9pt** `monospacedDigitSystemFont(.medium)`；内存、硬盘、Tokens 为单行 **11pt**。
- 数值定宽防抖动：百分比补 figure space（U+2007，运行时实测与数字等宽才用）；网络数字域 4 字符右对齐自适应精度（`< 99.95` 用 `%.1f`，`≥ 99.95` 用 `%.0f`）+ 单字符单位 K/M/G/T/P。
- 图标用 SF Symbols（cpu / memorychip / internaldrive），11pt 配置，13×13pt，template；图标与数值间距 3pt。
- 间距滑块 0–24pt：只更新 `NSStatusItem.length`，不重建图标。

## 5. 弹窗

- 五个 Popover 统一宽 **330pt**；背景为共享 `UI/PopoverBackground.swift`（不透明：深色 RGB 26/27/30、浅色 RGB 245/245/247，14pt 圆角裁剪）。
- **无打开/关闭动画**（2026-10-12 用户裁定，效果平庸）；**数字动画保留**（`UI/ValueAnimations.swift`，含圆环中心数字滚动、卡片数值补间）。
- 内容 = 共享实时指标卡组件 `UI/MetricCards.swift`（与仪表盘同一批卡）+ 详情卡（逐核心、内存分类、Top10、IP 信息等，目录见 `DetailCards`）。Popover 按需创建/释放，图表只在弹窗打开时创建（四个 Charts 常驻曾致 170MB）。
- 锚点：按钮底边内侧 1pt（`NSStatusBarButton` flipped 坐标系，`.minY` 是视觉顶边）。
- 菜单型 Picker 会破坏 transient 的外部点击关闭 → Popover 展示期间加应用内鼠标监听 + 应用失活兜底关闭。
- 第二次点同一状态栏项应直接关闭弹窗。transient 自动关闭可能早于按钮 action，用 `popoverShouldClose` 和全局监听排除锚点按下触发的提前关闭，若全屏失活已关窗则用鼠标按下计数识别同一次点击并跳过重开（2026-12-02 修复）。
- 监控与 Tokens 弹窗的 window 设 `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`，否则全屏 Space 下弹窗会开在桌面 Space、看不见（2026-12-02 修复）。
- 内存 headline = 压力% = `(wire_count + compressor_page_count) / total_pages`，`kern.memorystatus_vm_pressure_level` 覆盖；绿<60 / 橙60–80 / 红>80，3pt 颜色迟滞（`MemoryPressureBand` 为弹窗与仪表盘共享口径）；副指标为可用内存 GB。
- CPU/GPU 圆环卡：双 110pt 圆环，弧长 = 使用率（0.5s `easeInOut` 过渡，环心文本不补间），环心三行 = 标签 / 温度 / 频率。

## 6. 已知限制

- CPU 温度依赖私有 AppleSMC（`Tp*`/`Te*` key 约定），系统/芯片变更后可能显示 `--`；无风扇读数（无公开 API）；GPU 温度经由 IOReport（非 SMC）。
- 进程列表：无结束进程、提权、按应用聚合；逐进程磁盘 I/O 用 `ri_diskio` 差分实现；逐进程网络用 nettop 子进程实现（无公开 API）。
- 检查更新对私有仓库只能走到"无法检查"降级态；要有真实新版本提示，需先把仓库/Release 改为公开或另设公开版本文件。
- Tokens 费用为**估算**：价格表人工录入的官方价，未联网校验；GPT 若走 ChatGPT 订阅，费用是 API 等值、非实际支出。DeepSeek 峰谷规则未建模中国法定节假日（假期按峰值估算）。
- Tokens 口径依赖 Codex 日志字段（`total_token_usage`/`rate_limits`）与两种既有约定；若上游改字段名或引入第三种约定，需要同步更新 `CodexLogParser`/`TokenUsageCounts` 的判别与兜底。
- 钉图 OCR：macOS 27 上 Vision 默认 revision 的 E5RT 计算错误（error 13）确切内部原因无法从公开错误进一步确认，现行进程隔离 + revision 2 为经连续真实样本验证的规避方案（见 3.10）；首次识别的冷模型编译可达数十秒，后续 job 数秒内，不要误判为队列卡死；逐字框在超大且密集的钉图上可能耗时数秒。
- 截图功能明确不做：录屏（下一轮，已定方案：区域录制、带系统声、不带麦克风、从选区工具条进入、无新热键）、截图历史库。

## 7. 经验教训

- 测 idle CPU 必须统一启动方式：`open` 启动.app vs 裸二进制直跑差几个百分点（LaunchServices 上下文差异）；对比时双方同等预热时长，首轮偏高样本不要删、复测后再下结论。
- 验证新构建前先 kill 旧实例：已在运行的旧 StatsBar 会让 `open build/StatsBar.app` 只激活旧进程，新代码根本没被测到。
- TCC 授权按 bundle ID + 代码签名指定要求（designated requirement）校验：ad-hoc 签名每次构建 cdhash 都变，系统视为新应用 → 录屏授权每构建必失效，且系统设置里对旧条目关开无效，只能删条目重加（或 `tccutil reset ScreenCapture <bundle-id>` 后重新授权）。改用自签固定身份后，一次授权、后续构建长期有效；辅助功能授权同理。签名身份第一次切换时仍需重新授权一次。
- 内存对比用 physical footprint；RSS 读数噪声大（共享页记账），不可作结论依据。
- `proc_pid_rusage` 时间字段用 `mach_timebase_info` 换算（曾误当纳秒，满载显示 2.4%）。
- SF 比例字体的小数点/空格与数字不等宽 → 定宽排版用 figure space 或 SF Mono，且运行时实测确认。
- `%.1f` 在 99.95 会舍入为 `"100.0"`（5 字符）→ 用 `< 99.95` 切整数分支。
- nettop `-P`/`-J` 在 `-L` CSV 模式下组合输出为空 → 用日志模式按空白分词、以 header 行分块解析。
- LSUIElement 应用做不了状态栏/Popover/Dock 的 UI 自动化点验，真机观感需人工确认；离屏渲染另有限制：`ImageRenderer` 渲染不了 `NavigationSplitView`，侧边栏 List 的 vibrancy 文字在 `cacheDisplay` 等抓帧下不可见，设置窗口布局核对需真实窗口 + 图层渲染或视图行结构读取。
- `ImageRenderer` 渲染 `GroupBox` 会把内容压成 0 高度（只剩分组标题）→ 设置类页面离屏核对改用 `NSHostingView` + 屏幕外 `NSWindow` + `cacheDisplay`，并在抓帧前等页面 `onAppear` 的异步工作结束再截图。
- 在已存在的 NSWindow 上赋值 `contentViewController` 会把窗口撑到视图拟合高度且 `setContentSize` 被约束顶回 → 创建窗口时即带 contentViewController 并设尺寸。
- 临时探针与调试开关（`STATSBAR_DEBUG_*`、离屏渲染 harness）交付前必须删除，最终源码不含调试代码；验证工件统一放 `build/verification/`（不入 git），定期清理。
- 增量扫描的"每文件状态"若按路径存，文件被移动/归档就会当成新文件整文件重计 → 先按文件名对账重挂接状态（强制一次 stat 失配 pass 落新路径，offset 未变所以不读内容）。

## 8. Git 工作流（硬性规则）

- 私人仓库 `Slade-2/StatsBar`，HTTPS，GitHub noreply 邮箱。
- **开发在 `codex/<name>` 分支上进行；做完停下汇报，由用户先测试；只有用户明确发话后才提交待合并/合并。Codex 不得自行创建或合并 PR、不得直推 main。**（此规源于曾有 PR 未等用户测试即被合并。）每份开发任务说明都必须显式写明本条。
- 后续修复默认留在原分支上继续；全新功能才开新分支。合并走 PR + merge commit。

## 9. 未决事项

- GPT-5.6 标准价与 `pricing_v3` 原地重算已完成验证和记录（见 §3.9）。
- 想法池（未排期，不要主动推进）：GPT 额度经 codex app-server 主动查询、每周汇总、CSV/JSON 导出、DeepSeek 余额查询（需 API key + 联网，与本地原则冲突，已搁置）。
