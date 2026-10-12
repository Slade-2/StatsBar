# 弹窗背景与即时显隐

基线：main dd3f5777；分支：codex/popover-bg-noanim。仅本地提交，不合并、不推送。

- [x] 定位背景差异：Tokens 显式不透明底色，硬件无根背景。
- [x] 共享 Tokens 原有深浅色背景、圆角；背景独立提交。
- [ ] 删除开关动画及自定义关闭拦截，恢复 transient；独立提交。
- [ ] clean debug / release / app / 签名验证。
- [ ] 运行验证并记录实际覆盖与未验证项。
