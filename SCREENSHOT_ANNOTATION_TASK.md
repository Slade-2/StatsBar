# 截图 v2：基础标注（2026-10-21）

- [x] v1 用户真机通过，推送并通过 PR #8 merge commit 合并；main b4362dc 包含 v1 三提交。
- [x] 从合并后的 main 建立 codex/screenshot-annotate；原有 agent.md 未提交差异原样保留，不进入提交。
- [x] 提交 1：裁剪 Shotnix 对象模型/渲染路径，四工具编辑器、六色/三档、快照撤销重做、选择移动删除、文字重编、原生像素合成。
- [ ] 提交 2：悬浮条标注入口、完成/取消回流、单编辑器门控、第三方声明更新。
- [ ] clean debug/release、打包签名、依赖审计。
- [ ] 像素/马赛克/撤销重做/交互状态/回流与性能验证；记录真机验证边界。

移植源沿用 v1 固定的 Shotnix 1658678f545115e80038ded63742458f3ae8ffda；仅 AnnotationObject/AnnotationRenderer 的四工具子集。Canvas/Toolbar/Window/TextEditor 只参考交互，重新实现小型 AppKit 编辑器。原图不可变，坐标统一为左上角像素空间。完成前不修改底图，取消回传同一个原图对象。

最终两个提交停在 codex/screenshot-annotate，不推送、不合并 v2，等待用户实测。
