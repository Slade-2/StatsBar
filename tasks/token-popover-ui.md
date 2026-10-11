# Tokens 弹窗修复轮

## 已完成

- [x] 从最新 main 建立 `codex/token-popover-ui`。
- [x] 会话标题三级来源、注入块过滤、UUID 映射与存量标题后台迁移。
- [x] 按 `window_minutes` 标额度窗口并格式化重置倒计时。
- [x] 重排 330pt 弹窗密度、统计 tile、会话列表及模型 Top 4；运行态改为 5 分钟。
- [x] 核对本机最新 GPT rate_limits 原始 payload：`gpt-6-luna` primary `used_percent=8.0`、`window_minutes=43200`、`resets_at=1794287210`，无 secondary。719 小时对应近 30 天月窗，故修复的是标签和显示单位，不是 payload 映射。
- [x] `swift package clean && swift build`、`swift build -c release`、`scripts/build-app.sh release`、`codesign --verify --deep --strict build/StatsBar.app`、`git diff --check` 通过，无编译警告。

## 等待用户本地测试

- [ ] 抽查 GPT 与 DeepSeek 会话标题和旧标题自动修复。
- [ ] 验证额度行数、窗口标签及 m / h+m / d+h 倒计时。
- [ ] 验证 5 分钟运行态、紧凑布局及背景不透出。
- [ ] 回归开关联动、状态栏/设置页今日总量一致和 idle CPU。
- [ ] 测试确认后再讨论 PR 与合并；本轮不推送、不创建 PR、不合并。
