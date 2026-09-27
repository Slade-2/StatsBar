# StatsBar

StatsBar 是一个 macOS 菜单栏系统监控工具，用于查看 CPU、内存、磁盘、网络和电池状态。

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
