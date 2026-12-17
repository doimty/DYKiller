# DTempleSu 合并与 iOS 15 兼容审计（2026-12-17）

## 基线与范围

- 先 fetch doimty/DYKiller；远端 main 为 `5782da69bfc612b71901e16361a0b62fdc830ada`，control 版本 **0.7.11**，不是 0.7.14。
- 0.7.14 在 `fix/glass-progress-hide` 的 `47816d9`，不在 main。这次以 main 新建 `feat/merge-dtemplesu`，不引入该分支，也不合 HierarchThurs/DYKiller 0.7.7 或旧的 merge/upstream-0.7.6。
- control 是版本唯一来源，沿用 0.7.x 递增至 **0.7.15**，避开已经发出过的 0.7.12–0.7.14 编号。
- 来源：TempleLab/DTempleSu 与 fork doimty/DTempleSu 的 main 均为 `d550fe26c7b8ebc7f24f610793160afe105aa7fb`，版本 1.0.3。本地完整克隆在 `~/workspace/DTempleSu`。

## 已通读范围与实际功能

通读 Tweak.m、全部 Sources 的有效实现及遗留声明、Makefile、control、README、LICENSE、构建/注入/自检脚本；图标头是未使用的内嵌 JPEG 数据。以当前实现为准，README 部分内容已过时。

| 来源能力 | 合并结果 | 原因/限制 |
| --- | --- | --- |
| 账号 UID/登录状态读取 | 新增 DYKiller → DTempleSu → 账号登录状态 | 动态寻找用户服务；方法签名核对，无匹配安全返回；未读到 UID 不等于未登录 |
| 团购/支付能力类扫描 | 新增两个检测动作 | 仅证明代码存在，不能认定可下单/可支付；改掉原来的“已生效”误导描述 |
| NSBundle 身份/渠道、provision 查询、receipt 路径、HTTP 包标识头兼容 | 移植，独立开关，默认关闭，重启生效 | 保留真实版本；不覆盖签名团队/App Store ID；仅改值等于当前原始包名的请求头；非主 bundle 透传；不是有效收据生成器 |
| cryptid 0→1 内存标记 | 移植，独立实验开关，默认关闭 | 主界面出现后尝试；不可读/不可写/可执行页跳过；未验证登录效果 |
| 团购环境准备 | 移植，实验开关，默认关闭 | 最新代码改写 dyld imageFilePath，不删除条目、不改数量；不是 README 所说的移除镜像；仍有兼容风险 |
| 连点礼盒 20 次的动画 | 保留，按需打开 | 7 秒收尾；减少动态效果时跳过；改掉“激活其它功能”的虚假提示 |
| 第二套设置页/设置入口 | 用 DYKiller 已有设置框架承载 | 统一入口、页面生命周期、锁与备份管理，无重复 UI hook |
| LC_LOAD_DYLIB 隐藏、HMD 布尔 sweep | 不引入 | 已在 d550fe26 删除，README 尚有旧说明 |
| AI/自动续火花/防撤回/广告奖励等 DAIConfig.h 声明 | 不引入 | 当前只有声明，DAIConfig.m 已删除；不能当成实际功能 |
| IPA 注入脚本 | 不引入 | 不是运行期功能；原脚本对加载命令的字节插入会移动后续文件位置，不能直接视作安全注入器 |
| 旧 selfcheck.py | 不沿用 | 固定旧机器绝对路径，fishhook 检查与当前模块无关，不能当成当前验证 |

## 重叠与冲突处理

1. **精确 UI hook 冲突**：两边都有 `AWESettingBaseViewController -viewWillAppear:`。不编译 DTempleSu 设置注入器、动态设置子类、cell 补丁；所有新项用 DKSettingsRegister 和 DKSettingsLayout，只有 DYKiller 原生命周期 hook。
2. DTempleSu 当前不 hook 底栏、玻璃、播放器、聊天气泡或图标；这些全部保留 DYKiller。没有引入第二套底栏 hook。
3. DTempleSu 的 10 个 Foundation hook（NSBundle 7 个、NSMutableURLRequest 2 个、NSURLSessionConfiguration 1 个）与 DYKiller main 原有 hook 没有相同目标；安装幂等、校验参数/返回类型，继承方法用 class_addMethod，保存并调用原 IMP。
4. 新类/导出函数均改成 DKTemple 前缀；新设置键均为 DYKillerTemple*。不自动迁移旧 `dai_pass_groupon_enabled`，防止已有偏好在新 dylib 内自动开启内存改写。三个实验兼容开关排除备份导入，避免跨设备自动启用。
5. DTempleSu 自身无 Substrate 依赖。DYKiller 本来就使用 Logos 的 **internal** generator（ObjC Runtime）；合并不引入 MSHookMessageEx/CydiaSubstrate 动态库依赖。deb 的既有 `mobilesubstrate` 虚拟依赖保留，供越狱注入器调度，不代表 dylib 链接 Substrate。
6. DTempleSu 历史 `694224b` 尝试修 41.6 启动 watchdog，`0e2f5da` 随后撤回，d550fe26 改为可选环境处理。不能推导 41.3.0 已验证。本次将原默认常开的身份/cryptid 也改为默认关闭并延后主界面就绪，明确记录功能行为改变。
7. 内存工具补齐 vm_region 地址范围/长度检查、Mach port 释放、Mach-O load command 边界检查、类表容量变化处理、写保护恢复；不修改可执行页。dyld 路径改写仍非公开业务 API，不能承诺跨系统稳定。

## iOS / 抖音 / 打包兼容结论

| 项目 | 合并前 | 合并后 |
| --- | --- | --- |
| DYKiller deployment target | iOS 14.0 | 保留 iOS 14.0 |
| control Depends | firmware >= 14.0, mobilesubstrate | 保留；不是抖音/越狱自身最低系统的替代 |
| 二进制架构 | arm64 + arm64e | 保留；CI 检查实际 slices |
| arm64e ABI | Xcode 26 使用 iOS 14+ 新 ABI | 保留并检查 CPU subtype 高位；iOS 15.1.1 使用新 ABI，不需要 iOS 12/13 的旧 ABI |
| iOS 14 玻璃 | 禁用 | 保持禁用，其他既有功能按宿主类存在情况执行 |
| iOS 15–18 玻璃底栏 | 全部禁用 | 系统 UIBlurEffect + UIVisualEffectView + 高光描边 + 连续圆角胶囊，默认不开 |
| iOS 26 玻璃 | UIGlassEffect / UICornerConfiguration + 私有 platter | 保留原实现；不替换成毛玻璃 |
| 其他区域玻璃 | iOS 26+ | 继续 iOS 26+，设置灰显且保留存值 |
| DTempleSu 声称支持范围 | iOS 14+ arm64；未给抖音最低版本 | 新模块保留动态检测，不提高整体 deployment target；不把其宣传范围当成验证范围 |
| DYKiller 抖音范围 | README 测试版本 41.2.0，无最低版本 gate | 无新的版本 gate；主力目标 41.3.0；无法给出已证实的最低抖音版本 |
| Rootful | iphoneos-arm，/Library/MobileSubstrate/DynamicLibraries | 保留 |
| Rootless | iphoneos-arm64，/var/jb/Library/MobileSubstrate/DynamicLibraries | 保留；常见 rootless 越狱实际从 iOS 15 起，受注入器约束 |
| RootHide | iphoneos-arm64e，重定位包方案 | 保留独立包；不是 rootless 包改名；设备/越狱版本以 RootHide 本身支持范围为准 |
| 自签/TrollStore | 导出 DYKiller.dylib 供外部注入 | 保留；DTempleSu 不会自动让 DYKiller 全功能适配任意 Lite/多开版本 |

**兼容范围按功能分流，不能简单取并集或交集。** 可加载的理论范围仍是 iOS 14+ 与相应注入环境的交集；iOS 15+ 新增模拟底栏；原生液态仍需 iOS 26+。抖音功能范围取各 hook/类在具体版本中是否存在；不宣称“两边支持版本的并集”已经真机兼容。

### 模拟版已实现

- 和 Hark 的毛玻璃底栏同类思路：UIVisualEffectView/系统 material，圆角胶囊，高光描边、轻微染色、选中底板；减少透明度时降级实色。
- 复用现有 DYKiller 的 tab 顺序/标题/自定义图片/图标配色/未读角标/拍摄按钮/点击转发，切页仍走抖音按钮回调。
- 胶囊高度/长度、拍摄键大小设置；没有点击回调时保留原生底栏；关闭/切换实例时恢复原生内容。
- 不再在低系统启动时删除全部玻璃偏好；逐项读取守卫与设置锁统一处理。
- 修复 DKGlassFlexView 对低系统缺失 `_flexInteractionGestureView` 的无条件 super 调用。

### 本次未下放的功能

- 系统液态折射/interactive flex：iOS 15 没有 UIGlassEffect，模拟材质不具备真实光学折射。
- 动态收缩圆键：依赖 iOS 26 UITabBarMinimizeBehavior 与私有 platter/provider；低系统保持展开。
- 顶栏/互动栏、聊天气泡/贴纸/输入框、评论、分享、通知、图文详情、听抖音等玻璃和依附其几何的音频可视化：继续原 iOS 26 守卫。它们分别依赖 UIGlassEffect、UICornerConfiguration、宿主布局/恢复机制，不仅换一个 effect 即可安全下放。
- iPad 玻璃组左右位置/两侧按钮玻璃：依赖 iOS 26 现有布局，低系统只提供基本模拟胶囊，不开放该设置。
- 所有新增低系统路径只调用 iOS 15 及以前 API。原有 iOS 17 trait 注册、Symbols 过渡、iOS 26 glass/corner/minimize 调用保留 availability/动态查找；CI 输出 availability 诊断并校验新 UIKit class 为弱引用。全工程编译警告如有剩余需以构建日志和最终交付说明为准，不能据此声称真机零崩溃。

## 机制证据与验证界限

- 本地抖音导出：`dykiller-diag/20261103*/manifest.json` 是 40.7.0/iOS 26.7.2；`dykiller-debug/20261113-input/manifest.json` 是 41.1.0/iOS 26.7.2。旧导出证明设置 viewWillAppear:/viewModel/tableView 与底栏相关类存在；**不是 41.3.0 的证明**。
- 仓库 DouyinHeaders.h 有既有设置与底栏声明，但无可核验的 41.3.0 全量导出/IPA；AWEUserService 等候选服务及团购/支付类在 41.3.0 上均列为未验证。
- “运行机制核对”设置动作可在目标宿主显示类存在/方法编码/实际安装 hook 数及内存改写计数；只报告过程，不推断业务成功。
- 本地：新 ObjC 模块、低系统玻璃和测试 harness 用 iPhoneOS16.5 SDK/target 14.0 语法检查；全部 Logos 文件预处理；底栏 ObjC++ 用旧 SDK + 仅声明的新 UIKit shim 做语法检查，后者不替代真实 iOS26 SDK 构建。
- CI：macos-26、真实 iOS26 SDK、三包编译；当前 iOS 模拟器运行 fallback 材质/守卫、模拟宿主用户服务、Foundation 身份 hook/请求头与内存工具检查。模拟器使用 DK_TEST_LEGACY_GLASS 关闭原生能力，以验证低系统策略；**不是 iOS 15 模拟器，也未运行真实抖音**。
- CI 的包检查实际解出 control/data，核对包名/版本/架构/路径/MIT 声明/Mach-O 最低系统、新 arm64e ABI、新 UIKit 类弱引用、无 Substrate 动态库。
- 下载后须再用 Linux dpkg-deb --info 核对三包并计算 SHA-256/大小，最终 run/commit/产物数据附在交付报告。
- 真机 **iOS 15.1.1、iOS 26.7.3、抖音 41.3.0**：本次没有设备访问，未完成加载、布局、聊天、下单、付款、实验内存开关或续航验证；构建通过不等于可以直接安装使用。

## 版权

保留 DYKiller MIT；DTempleSu MIT 原文在 `legal/DTempleSu-MIT.txt`，移植文件逐个注明 TempleLab 版权与源 commit，deb 的 `usr/share/doc/com.hierarch.dykiller/copyright` 含两方完整许可。来源代码注释提及 DDAllInOne v19，但来源仓库未提供额外 NOTICE；不编造额外授权结论。
