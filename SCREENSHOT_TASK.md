# 截图 + 钉图 v1（2026-10-21）

基线：origin/main ccab71fd；分支：codex/screenshot-pin。只做三个提交，不推送、不合并。

- [x] 提交 1：裁剪 Shotnix 选区 overlay；按需 ScreenCaptureKit 截图、像素坐标与权限引导；MIT 声明。
- [ ] 提交 2：四动作悬浮条、PNG 输出、最多 10 张钉图，关闭释放图像。
- [ ] 提交 3：截图设置、独立 HotKey 注册、冲突拒绝、v6 → v7 迁移。
- [ ] clean debug / release / App 打包 / 签名 / 依赖审计；可自动化的坐标、迁移、生命周期验证。
- [ ] 记录真实桌面权限、多屏、交互、内存及 CPU 的验证边界。

原工作区 agent.md 未提交记录已单独 stash，三个提交后恢复，不纳入本轮提交。
Shotnix 源码固定在 1658678f545115e80038ded63742458f3ae8ffda；仅裁剪选区、钉图与四动作条。
