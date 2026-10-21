# 截图 + 钉图 v1（2026-10-21）

基线：origin/main ccab71fd；分支：codex/screenshot-pin。只做三个提交，不推送、不合并。

- [x] 提交 1：裁剪 Shotnix 选区 overlay；按需 ScreenCaptureKit 截图、像素坐标与权限引导；MIT 声明。
- [x] 提交 2：四动作悬浮条、PNG 输出、最多 10 张钉图，关闭释放图像。
- [x] 提交 3：截图设置、独立 HotKey 注册、冲突拒绝、v6 → v7 迁移。
- [x] clean debug / release / App 打包 / 签名 / 依赖审计；可自动化的坐标、迁移、生命周期验证。
- [x] 记录真实桌面权限、多屏、交互、内存及 CPU 的验证边界。

原工作区 agent.md 未提交记录已单独 stash，三个提交后恢复，不纳入本轮提交。
Shotnix 源码固定在 1658678f545115e80038ded63742458f3ae8ffda；仅裁剪选区、钉图与四动作条。

## 验证结论

- clean debug、release、App 打包、严格签名通过，产品 0 warning / 0 error；Package.swift / Package.resolved 与基线完全一致。MIT 声明随 App 打包。
- 实际源码 harness 通过：屏幕坐标/Retina输出尺寸、选区取消/完成、10张上限与图像弱引用释放、四动作按钮/反馈/超时、PNG文件及剪贴板、v6迁移旧字段逐项不变、双方冲突拒绝、Carbon改键注销/关开/录制暂停。
- 同 .app 启动方式、预热10秒、2×15秒：main CPU均值4.297%，分支4.031%，短时未观察到回退。
- 原生 UI 工具读取正式 App 超时；离屏设置页抓图不完整，不作为视觉验收。完整本地日志与harness在忽略目录 build/verification/screenshot-pin/，见 VERIFICATION.md。

## 待用户测试（不合并）

- [ ] 撤权触发引导、单次请求、授权重启、权限状态与系统一致。
- [ ] 其他 app 前台热键；真实副屏内容对位；Retina 200×100pt输出400×200px、无偏移黑边及overlay。
- [ ] 外部app粘贴PNG、保存文件打开；真实Esc/超时/右键交互。
- [ ] 钉图鼠标移动与拖角等比缩放、跨桌面、盖住普通窗口；第11张提示；大图逐张关闭RSS回落。

最终停在 codex/screenshot-pin，三提交；未推送、未合并。原有 agent.md 未提交记录在提交后恢复并保持未提交。
