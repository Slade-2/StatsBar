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
