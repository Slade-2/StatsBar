# 截图 v2：基础标注（2026-10-21）

- [x] v1 用户真机通过，推送并通过 PR #8 merge commit 合并；main b4362dc 包含 v1 三提交。
- [x] 从合并后的 main 建立 codex/screenshot-annotate；原有 agent.md 未提交差异原样保留，不进入提交。
- [x] 提交 1：裁剪 Shotnix 对象模型/渲染路径，四工具编辑器、六色/三档、快照撤销重做、选择移动删除、文字重编、原生像素合成。
- [x] 提交 2：悬浮条标注入口、完成/取消回流、单编辑器门控、第三方声明更新。
- [x] clean debug/release、打包签名、依赖审计。
- [x] 像素/马赛克/撤销重做/交互状态/回流与性能验证；记录真机验证边界。

移植源沿用 v1 固定的 Shotnix 1658678f545115e80038ded63742458f3ae8ffda；仅 AnnotationObject/AnnotationRenderer 的四工具子集。Canvas/Toolbar/Window/TextEditor 只参考交互，重新实现小型 AppKit 编辑器。原图不可变，坐标统一为左上角像素空间。完成前不修改底图，取消回传同一个原图对象。

最终两个提交停在 codex/screenshot-annotate，不推送、不合并 v2，等待用户实测。

## 验证结果

- clean debug / release / scripts/build-app.sh release / codesign严格校验通过，产品和两套最终harness均0 warning / 0 error；依赖未新增，MIT声明已随App打包。
- 1200×800px原生导出，改变显示尺寸后PNG字节相同；四工具、三档真像素化、10步撤销重做、文字重编、移动/Delete、取消原图字节不变、完成回条钉图/保存均通过程序验证。
- 3600×2200图连续60次马赛克预览绘制，中位3.94ms/p95 4.38ms（离屏同渲染管线，不是物理交互验收）。
- 相同open .app方式、预热10秒、2×15秒CPU，最终复测main均值4.13%，v2均值4.17%；首轮4.00/4.33%，有波动，复测未见持续回退。
- 独立验证代码、原生输出样例、计时与边界记录位于ignored build/verification/screenshot-annotate/VERIFICATION.md。editor-preview.png控件cacheDisplay不完整，不作完整UI视觉通过依据；native-all-tools.png为真实原生导出，可100%查看。

## 待用户真机测试

- [ ] 四工具实际鼠标操作、中文输入/多行与双击重编、六色三档观感。
- [ ] 实际⌘Z/⌘⇧Z、选中拖动/Delete、取消后外部粘贴、完成后钉图与保存文件打开。
- [ ] 接近全屏Retina截图绘制流畅性、真实副屏绘制位置与输出对位。

原生工具读取StatsBar超时，以上真实桌面项目未完成；不将注入NSEvent和离屏渲染当作物理鼠标验收。最终停在codex/screenshot-annotate，两个提交，不推送、不合并v2，等待用户测试。原有agent.md未提交差异保持不动，不进入提交。

## 一体化交互修复轮（基线 39a862d）

- [x] 提交 3：先冻结鼠标屏幕，再原地框选；八手柄/边框与内部移动、方向键、重选；一行停靠工具栏；复制/保存/钉图直接完成，替换 QuickAccessOverlay。
- [ ] 提交 4：复用原 AnnotationCanvas/Renderer/Document，选区相对像素坐标、随框移动与合成裁剪、标准 field editor；删除独立窗口。
- [ ] clean debug/release、App打包签名、依赖/钉图/设置不变审计。
- [ ] 冻结帧重裁内容/像素、调整与工具栏翻转、双击/取消/释放、标注回归、同启动方式CPU对比；记录真实交互边界。

继续 codex/screenshot-annotate，仅追加上述两个提交，不推送、不合并。原有agent.md未提交差异保留，记录采用单独暂存追加内容的方式。
