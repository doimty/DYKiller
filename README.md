# DYKiller

> 原 README 测试版本：抖音 41.2.0。本分支版本 0.7.16：修复 iOS 15–18 模拟玻璃底栏白底白字；本次修复在抖音 41.3.0 / iOS 15.1.1 与 iOS 26.7.3 真机验证待完成。

0.7.16 底栏按抖音当前页的文字色统一选择玻璃与图标明暗：白字视频页用深色玻璃，黑字亮色页用浅色玻璃；异步切页、系统外观与动态颜色变化时一起刷新。iOS 15–18 显式使用 Dark/Light 毛玻璃，深色模拟版加黑色 tint（清透 66%、常规 42%；清透材质本身更薄，需要更强染色衬托白字），减少透明度时使用对应的实色背景，保留高光描边。iOS 26 保持原生 `UIGlassEffect`（Regular 跟随页面 trait，Clear 深色档保留黑 30% tint）。CI 检查模拟底栏材质与对比度，并回归生产原生底栏与真实 UIKit platter；宿主为测试替身，不代表已在抖音真机复验。

## DTempleSu 合并与 iOS 15

基于 doimty/DYKiller main `5782da6` 开发，移植 [TempleLab/DTempleSu](https://github.com/TempleLab/DTempleSu)（[fork](https://github.com/doimty/DTempleSu)，`d550fe26`，MIT）的账号/团购/支付能力检测、自签兼容模块和礼盒彩蛋。入口在 **DYKiller → DTempleSu**；兼容开关默认关闭、需重启，能力检测不代表下单或支付成功。设置接入现有 DYKiller 框架，不重复 hook 设置页。

包与 deployment target 保持 **iOS 14.0+**，含 arm64/arm64e，继续提供 rootful、rootless、RootHide 三包及独立 dylib。实际最低系统还受抖音本体与注入环境限制；没有已证实的最低抖音版本。

**iOS 15–18 可启用模拟玻璃底栏**：系统毛玻璃 + 高光描边 + 圆角胶囊，沿用自定义底栏图标、文字、角标、拍摄键及尺寸设置。iOS 26 仍用 UIGlassEffect 系统液态玻璃；动态收缩与其他页面玻璃仍需 iOS 26。模拟版没有系统光学折射。

完整功能取舍、冲突、ABI 与兼容范围、机制证据和未验证项见 [合并审计](MERGE-DTEMPLE-SU.md)。CI 构建与模拟器验证不等于真实抖音或 iOS 15 真机验证。



## 致谢

### 作者

- @huami1314
- @pxx917144686
- @Wtrwx
- @嘉嘉
- @VexCove

### 参考项目

- [TempleLab/DTempleSu](https://github.com/TempleLab/DTempleSu)：状态检测、自签/团购兼容与彩蛋（Copyright (c) 2026 TempleLab；[完整 MIT 许可](legal/DTempleSu-MIT.txt)）。

- [github.com/Wtrwx/DYYY](https://github.com/Wtrwx/DYYY)
- [github.com/huami1314/DYYY](https://github.com/huami1314/DYYY)
- [github.com/VexCove/DYYY](https://github.com/VexCove/DYYY)
- pxx917144686 的 DYYY++ 项目
- pxx917144686 的 FLEX++ 项目
- DY图层
- DY优化

## 免责声明

本项目仅供学习、研究与测试使用，严禁用于任何商业用途或违法活动。使用者应自行遵守所在地法律法规及相关平台规则，并自行承担因使用、修改或分发本项目所产生的一切风险与责任，包括但不限于账户异常、数据丢失、设备损坏及其他直接或间接损失。项目作者及贡献者不对上述后果承担任何责任。下载或使用本项目即表示您已阅读并同意本声明。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。

Copyright (c) 2026 Hierarch


> 发布频道 https://t.me/DYKiller


感谢赞助：[赞助入口](https://github.com/HierarchThurs/DYKiller/wiki/donate)
