# StatsBar 开发记录

## 当前任务

将 StatsBar 接入个人 GitHub 私人仓库，完成本地 Git 初始化、初始提交、远程推送和全新克隆验证。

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
  - 电池百分比、充电状态、健康度、剩余时间与功耗估算（IOKit Power Sources）。
- 预留温度与风扇采样器，当前返回不可用状态，避免接入第一版中的私有接口。
- 增加 `.app` 打包脚本，启用 `LSUIElement` 并保持 App Sandbox 关闭。

## 已知限制

- 未接入 Apple Silicon 私有 IOReport/SPU 传感器接口。
- 电池健康度、电流和电压字段是否可读取决于 macOS 与硬件是否通过公开 IOPS 字典提供。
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
