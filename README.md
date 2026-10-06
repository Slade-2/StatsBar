# StatsBar

StatsBar 是一个 macOS 菜单栏系统监控工具，用于查看 CPU、内存、磁盘和网络状态。

## 功能

- CPU、内存、磁盘、网络分别使用独立的状态栏图标，图标显示简洁实时数值。
- 点击任意图标打开对应硬件的详情，右键可进入设置或退出应用。
- 设置窗口可启用或关闭各状态栏项目、调整图标间距，并配置每个详情弹窗显示的区块。
- CPU、内存、硬盘、网络详情提供全局统一时间范围的历史曲线、实时总览与悬停读数。
- 通用设置可选择 10 分钟 / 1 小时 / 6 小时 / 24 小时，默认 10 分钟，重启后保持。
- CPU 卡片显示当前使用率、User/System 占比和 AppleSMC CPU 集群最高温度。
- CPU 详情支持逐核心使用率和 Top10 CPU 进程。
- 内存详情支持内存分类和 Top10 内存进程。
- 历史数据使用系统 SQLite 保存，秒级数据保留 24 小时，分钟级数据保留 30 天；内存趋势显示社区标准近似的内存压力。
- 所有设置立即生效并保存在系统 UserDefaults 中。
- 内置径向启动器：按住自定义全局快捷键（默认 ⌘`）在鼠标处弹出圆环菜单，悬停高亮并在中央预览，松开后启动对应应用或网页。
- 启动快捷键可在设置页录制，需包含 ⌘ 或 ⌃；Esc 取消录制，非法组合会被拒绝。
- 径向启动器最多固定 12 个条目；应用通过 security-scoped bookmark 保存，移动或改名后仍可启动；网页仅保存名称与 URL。

## 环境要求

- macOS 14 或更高版本
- Swift 5.9 或更高版本

## 构建

```bash
swift build
swift build -c release
```

## 打包应用

```bash
bash scripts/build-app.sh
bash scripts/build-app.sh release
```

默认生成 Release 版本，应用产物位于 `build/StatsBar.app`。

历史数据库位于 `~/Library/Application Support/StatsBar/history.db`。
