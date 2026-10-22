# 长截图开发

基线 main `66e2747f`；分支 `codex/screenshot-scroll`。停在本地分支，不推送、不合并、不建 PR，等待用户测试。

- [x] 无标注工具条入口、冻结会话转换、目标窗口校验与 pid 定向滚动
- [x] 条带 SAD 匹配与歧义拒绝、稳定探针、strip 存储、预览、30000px 上限与钉图交付
- [x] 合成 harness：逐像素一致、粘性顶栏、空白歧义、到底、上限、窗口消失、200 轮、在途取消与释放
- [x] 真实 Chrome 页面：3388×11667px，到底完成并打开钉图；留有图像和连续性证据
- [x] 工具条禁用、实际控制器无标注进入/退出、Esc 应用事件回路与取消按钮
- [x] clean Debug/Release 0 warning、R2-Tools Dev 签名与启动、近上限内存及两轮 main 空闲 CPU 对比
- [x] agent.md 仅更新 §3.10 / §6 的本轮最终状态

验证报告：`build/verification/scroll/REPORT.md`。源码测试入口：`scripts/verify-scroll.sh`。

留用户实测：聊天应用、普通窗口/多显示器、真实粘性顶栏、其他应用焦点下物理 Esc、10 张钉图已满时自动落盘。合成与实机结果在报告中分别列明。
