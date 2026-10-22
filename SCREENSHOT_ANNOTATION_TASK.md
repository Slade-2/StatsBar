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
- [x] 提交 4：复用原 AnnotationCanvas/Renderer/Document，选区相对像素坐标、随框移动与合成裁剪、标准 field editor；删除独立窗口。
- [x] clean debug/release、App打包签名、依赖/钉图/设置不变审计。
- [x] 冻结帧重裁内容/像素、调整与工具栏翻转、双击/取消/释放、标注回归、同启动方式CPU对比；记录真实交互边界。

继续 codex/screenshot-annotate，仅追加上述两个提交，不推送、不合并。原有agent.md未提交差异保留，记录采用单独暂存追加内容的方式。


修复轮验证：

- clean debug/release、scripts/build-app.sh release、codesign严格校验、git diff --check通过，产品及3套最终源码harness均0 warning/0 error。Package.swift/Package.resolved、PinnedWindow和ScreenshotSettingsView相对39a862d无差异。
- 200×100pt→400×200px；移动输出首像素随冻结帧裁切位置改变；八手柄、负坐标屏幕转换、1/10pt微调、工具栏下/上/内与屏幕钳制通过。标注相对坐标不变，选区变小原生导出裁掉越界部分。
- 四工具、三档真马赛克、10步快照及窗口CmdZ/ShiftCmdZ、选中移动/Delete、工具切换/六色三档、标准共享field editor与中文marked text提交、文字双击重编/背景双击完成、外部重选清空对象及历史通过。
- ✓复制/保存/钉图的PNG与原生预期合成逐字节一致；取消不改原图/剪贴板/已有钉图；异步编码中取消不写剪贴板；第11张钉图被拦且保留会话。会话结束即清源，即使保留旧view/canvas和输出，源对象也释放，独立输出不保留整屏数据。
- 3600×2200图60帧变化马赛克预览：中位3.57ms、p95 3.64ms（离屏同渲染路径）。同open -n .app、预热10秒、2×15秒累计CPU，main b4362dc均值4.37%，本分支4.10%；短时样本未见回退，不代表长期严格一致。main归档73个源码/构建文件逐blob与main一致。
- 原生合成UI验证App的截图确认单行工具栏、色块/三档和完整八手柄可见。鼠标自动化超时，未完成真实操作验收；不把注入NSEvent或field editor marked text模拟当作物理鼠标/真实输入法通过。
- 证据位于ignored build/verification/screenshot-inplace/VERIFICATION.md；待用户真机：真实热键→冻结、实际中文输入法与拖拽/双击、真实副屏对位、接近全屏Retina流畅性以及外部粘贴/查看保存图。继续本分支，不推送、不合并。


## 一体化交互修复轮 2（基线4972fde）

- [x] 提交5：透明文字field editor，一级瘦身、逐工具二级菜单、pt滚轮统一控件、自定义色、会话独立参数与选中联动、连续滚轮合并撤销。
- [x] 提交6：打码马赛克/高斯模糊双模式、pt强度及区域内边缘钳制。
- [x] 提交7：二次贝塞尔箭头、三点编辑和切线箭头头部；矩形/打码区域缩放回归。
- [x] clean debug/release、打包签名、旧档位/依赖审计，透明组合输入截图、原生像素/交互/出口/CPU验证。

继续codex/screenshot-annotate，不新建分支、不推送、不合并。原agent.md差异原样保留且不暂存。


修复轮2验证：

- 最终clean debug/release、scripts/build-app.sh release、codesign严格校验、git diff --check通过，产品与Options/Redaction/Arrow/Flow/Performance及UI harness均0warning/0error。源码旧AnnotationWeight/chooseWeight/mosaicBlock/三档映射检索为空；Package.swift/Package.resolved、引擎、controller、钉图本体及设置相对4972fde未改。
- 每工具颜色/pt独立、六色/自定义色、选中联动、连续滚轮合成一次undo、停滚前立刻undo再滚的新分组、细碎delta累计/单事件最多一步及clamp通过。5pt线宽=10px，12pt马赛克=24px；默认双模式打码示例文字不可辨认，模糊区域四边不引入框外颜色、原生尺寸不变。
- 箭头端点/中点编辑（偏心抓柄无跳变）、二次贝塞尔中点公式/曲线命中/末端切线箭头、一次拖动一次undo、曲线整体移动、矩形/打码八柄缩放、10步撤销重做、改变显示缩放后导出PNG逐字节相同均通过。选区移动和缩小裁剪、三个取消路径、异步复制取消、四工具合成后复制/保存/钉图PNG逐字节一致、10张上限及释放回归通过。
- 原生验证App显示真实生产控件：transparent-marked-text.png/transparent-live-color.png取证透明输入及组合态模拟，运行时key=true/fieldResponder=true/marked=true/background=false；three-point-arrow.png确认箭头仅三点无包围框。原生点击改色/撤销及✗关闭成功。自定义取色器发现super.activate会重置level到3，已改为激活后设置1001；验证可见且高于截图层1000，结束关闭并恢复原level。
- 3600×2200图60帧变化打码+曲线预览：马赛克中位3.40ms/p95 3.63ms，模糊中位6.15ms/p95 7.30ms；首次12.8/23.7ms。离屏同Renderer，不代表真实交互帧率。
- 相同open -n .app、预热10秒、2×15秒累计CPU：main 4.465/4.265%（均值4.365%），分支4.000/4.665%（均值4.332%）。main归档73个源码/构建文件逐blob匹配b4362dc；顺序完整测量，未见短时回退，不代表长期严格相等。

- 待用户：真实中文输入法组合/候选窗，实体滚轮/触控板与三柄拖拽手感，副屏/大Retina和实际截图出口。自动化滚轮接口返回AXError.notImplemented，原生拖拽尝试也未观察到变化，因此只将对应NSEvent注入验证记为程序通过。截图来自生产控件+已知合成冻结帧，不声称真实输入法或SCK端到端实测。
- 详细代码、日志、图像和边界在ignored build/verification/screenshot-options/VERIFICATION.md。最终按5/6/7三提交停本分支，不推送、不合并，原agent.md差异原样未提交。


## 一体化修复轮3（基线632e14c）

- [x] 提交8：画布滚轮复用统一调值、文字四角字号缩放、文字T、双击完成优先级补齐并单独验收。
- [x] 提交9：钉图全局热键/剪贴板/HUD、三方冲突、保存目录/schema8迁移及回退反馈。
- [x] 提交10：窗口/AX元素候选、异步节流过期丢弃、层级切换/单击确认、权限状态。
- [x] 提交11：冻结帧放大镜/色值快捷键、真实键位提示卡/避让、最终构建/回归/CPU。

继续codex/screenshot-annotate，不推送、不合并。原agent.md未提交差异保持原样不暂存。当前源码实际已有clickCount分支，但缺无工具/拖动防冲突；本轮按新规则补齐，交付独立报告。


修复轮3最终验证：clean debug/release、打包/严格签名、依赖审计及10套事件/设置/出口/AX/像素/回归harness通过，0warning。原生C复制反馈、提示卡避让、无工具双击生成740×440px PNG与剪贴板逐字节一致；完整证据在ignored build/verification/screenshot-round3/VERIFICATION.md。相同open -n启动/10秒预热/2×15秒CPU：main均值4.133%，本分支3.733%，短测未见回退。真实滚轮/角标拖动/纯Shift、IME、副屏与权限/SCK端到端留用户验证；本进程普通窗仅窗口级，外部应用AX层级取决暴露信息，实际已测1/11/5级。不推送、不合并，测试App保持运行。


## 钉图修复轮4（基线766be91）

- [x] 提交12：复用滚轮累积器，中心锚点等比缩放、当前显示器尺寸/位置钳制。
- [x] 提交13：异步本地Vision OCR、逐字归一化框、临时4096缩图、关闭取消/释放、拷贝全部文字菜单。
- [x] 提交14：按字跨行拖选/高亮、I-beam、CmdC/CmdA、缩放贴合与最终构建/生命周期/空闲CPU验证。

继续codex/screenshot-annotate，按12/13/14追加，不推送、不合并。原agent.md未提交差异原样保留，仅本任务记录独立入提交。OCR不扩展到截图/标注会话，无网络和识别提示UI。


修复轮4最终验证：clean debug/release、打包与严格签名、依赖审计通过0warning。Wheel/OCR/Selection/Lifecycle/Flow源码harness通过；原生拖词CmdC、CmdA/CmdC、1.1倍滚轮高亮、无选择复制原图、无文字菜单禁用均通过。56完成+10取消的原生像素回调/窗口与文字弱引用全部释放，RSS暖机后约351MiB稳定。相同启动、隔离同设置main基线均值3.833%，本分支3.999%，短测同量级；用户设置原始字节哈希未变，隔离偏好域已清理。大图OCR首轮未匹配、复测和连续三轮通过，准确率边界保留记录；真实移窗/拖角/触控板/非激活悬停/跨屏留用户确认。详情ignored build/verification/screenshot-round4/VERIFICATION.md；不推送/合并，分支App运行供测试。


## 钉图修复轮5（基线dc647db）

- [x] 提交15：PinOCR常驻日志、真实App取证(a/e5rt)；CPU重试与同进程revision2在真实多图复现失败，最终每job独立Vision进程/并发2/20秒期限；单击清选区、交付刷新菜单、真实五图及截图直钉通过。
- [x] 提交16：初始显示宽度基准的缩放角标，滚轮/拖角共同更新，0.8秒淡出。
- [x] 提交17：R2-Tools Dev稳定签名、缺身份失败、两次正式打包/strict校验；用户首次授权后重签包两次重启保持录屏/AX=true，真实SCK截图成功。
- [x] clean debug/release/打包0warning、真实深浅/五图、选字/角标/出口/生命周期与CPU对比；实体拖角/跨屏和更广字体准确率留用户。

继续codex/screenshot-annotate，不推送/合并。原agent.md未提交差异原样保留，仅本任务追加记录独立入提交。


修复轮5最终结论：实际perform错误是TextRecognition.CRImageReaderError/code1，E5RT precompiled operation失败/13（真实capture job8FC4BA81）；不是暗图0行，不加反色。单图/synthetic通过不足以证明修复，实际五图发现CPU恢复及单纯revision2方案均不足，最终独立worker进程隔离系统运行时，限定2并发/20秒终止/关窗取消，PNG管道不落盘。macOS27一开始用支持的revision2，其他版本保留默认；逐字模型、排序、语言及无纠错不变。最终真实五图32/22/6/130/31行，整批约3.77秒；新签名真实SCK深色聊天1450×190px直钉0.294秒/3行，原生拖选⌘C精确StatsBar，滚轮110%角标和高亮贴合。

clean debug/release、两次正式打包、codesign严格验证、最终OCR/Selection/Lifecycle/Flow/Zoom/Deadline源码harness均0warning。56完成+10取消，图片/结果/窗口弱引用释放，暖机后父进程RSS约286.3MiB稳定；故意挂起worker20.15秒终止且失败交付，无常驻轮询。用户手动完成身份切换后的首次录屏/辅助功能授权，授权后重新签名/重启日志两次均true且实际SCK成功；最终正式App已删除全部临时验证入口。详细日志/原生图片/边界在ignored build/verification/screenshot-round5/VERIFICATION.md。全局实体快捷键、真实拖角/跨屏及更多字体留用户体验，不声称自动化注入等价实体。分支不推送不合并，原agent.md五行未提交差异逐字保留。

CPU首轮短预热4.066/6.498%保留；换序/双方统一30秒预热复测main4.166%、本分支3.966%，未复现持续回退，首轮环境差异未确认。隔离设置域清理、用户设置字节SHA未变。
