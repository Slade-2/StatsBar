# 价格、间距与动画修复

- 分支：codex/pricing-spacing-anim；从 origin/main f47125c 开始。
- [x] 价格：补全前缀表、事务迁移、独立验证与提交。
- [ ] 间距：Tokens 长度统一为内容宽 + iconSpacing、独立提交。
- [ ] 动画：数字/条形按值过渡、五个弹窗内容层弹出、减少动态效果门控。
- [ ] clean debug/release、app 打包与签名检查。
- [ ] 可执行的数据验证；记录人工 UI 与性能验证限制。
- [ ] 三个主题提交后停在分支，不推送、不合并。

## 实现判断
当前 main 的 Tokens 创建 extraSpacing 实参为 0，与需求背景不同；按验收要求统一使用 iconSpacing，硬件项不改。
