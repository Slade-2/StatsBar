# 价格、间距与动画修复

- 分支：codex/pricing-spacing-anim；从 origin/main f47125c 开始。
- [x] 价格：补全前缀表、事务迁移、独立验证与提交。
- [x] 间距：Tokens 长度统一为内容宽 + iconSpacing、独立提交。
- [x] 动画：数字/条形按值过渡、五个弹窗内容层弹出、减少动态效果门控。
- [x] clean debug/release、app 打包与签名检查。
- [x] 可执行的数据验证；记录人工 UI 与性能验证限制。
- [x] 三个主题提交后停在分支，不推送、不合并。

## 实现判断
当前 main 的 Tokens 创建 extraSpacing 实参为 0，与需求背景不同；按验收要求统一使用 iconSpacing，硬件项不改。

## 验证结果

- 冻结 149 份日志，53 条日聚合的全部 token 字段一致（1,275,696,745 tokens）；迁移/回滚/二次启动/重扫标记、13 个前缀及 19 个旧条目检查通过。
- 真实 Luna/Terra 与合成 Sol 费用手算吻合；新 app 实际启动重建完成。
- clean debug/release、打包、签名、diff 检查通过，0 warning。
- 统一 open .app 的 3×20 秒采样：main 平均 CPU 7.013%，分支 3.832%；未观察到增长，长期一致性未证明。
- [ ] 用户确认 12pt 间距与档位变化、全部动画观感、减少动态效果、每弹窗连开连关 10 次、真实 Sol 会话页面费用（本机暂无）。原生 UI 自动化在窗口关闭后 timeout，细节见 agent.md。
