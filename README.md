# StatsBar

StatsBar 是一个 macOS 菜单栏系统监控工具，用于查看 CPU、内存、磁盘和网络状态。

## 功能

- CPU、内存、磁盘、网络分别使用独立的状态栏图标，图标显示简洁实时数值。
- 点击任意图标打开对应硬件的详情，右键可进入设置或退出应用。
- 设置窗口可启用或关闭各状态栏项目、调整图标间距，并配置每个详情弹窗显示的区块。
- CPU 详情支持总览、逐核心使用率和 Top10 CPU 进程。
- 内存详情支持使用总览、内存分类和 Top10 内存进程。
- 所有设置立即生效并保存在系统 UserDefaults 中。

## 环境要求

- macOS 13 或更高版本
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
