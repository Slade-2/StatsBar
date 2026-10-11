# Tokens 用量设置页卡片化改版

## 进度

- [x] 在 `codex/token-popover-ui` 上继续，保留工作区原有 `Resources/icon001.png` 修改。
- [x] 将设置页、仪表盘及 provider 显示名统一为 ChatGPT。
- [x] 重做开关、汇总、额度、模型明细和数据来源卡片；复用 30 天堆叠图并补齐图例与 hover。
- [x] 增加按日只读聚合、近一年活动热力图、99 分位分档、连续活跃天数和月份标注。
- [x] 完成 clean debug / release 构建、app release 打包、签名和 diff 检查。
- [ ] 等用户抽查真实数据、hover 和深浅色窗口观感。

## 交付约束

- 留在当前分支，不创建 PR、不推送、不合并。
- 用户确认手动测试通过后再决定是否合并。
