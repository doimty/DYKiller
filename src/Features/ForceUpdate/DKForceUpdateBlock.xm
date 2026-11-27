// 屏蔽抖音启动强制更新弹窗，默认生效，无开关。
//
// Hook 点（40.9.0 AwemeCore 反汇编验证）：
//   +[AWEMRLaunchForceUpdateManager judgeResultWithNeedBlock:reason:]
//   是整个强制更新判断的唯一漏斗：配置、crash guard、版本/时间/频率比较的
//   每条返回路径都经过它。强制返回 needBlock=NO 后，启动不再被拦截，弹窗
//   也不会出现。备用：-[AWEMRForceUpdateViewController showForceUpdateDialog]
//   直接 no-op，即使判断逻辑在新版本变化，弹窗也弹不出来。
// 触发原因是当前版本 <= 服务端下发的 maxAppVersion，与侧载无关
// （“经非官方渠道下载”只是弹窗文案）。
// 类名用运行时查名 + nil 保护：如果抖音版本里类名变了，静默不生效，不会崩。
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

%group DKForceUpdateJudgeHooks
%hook DKForceUpdateManager
+ (id)judgeResultWithNeedBlock:(BOOL)needBlock reason:(NSString *)reason {
    return %orig(NO, reason);
}
%end
%end

%group DKForceUpdateDialogHooks
%hook DKForceUpdateViewController
- (void)showForceUpdateDialog {
}
%end
%end

%ctor {
    Class managerClass = NSClassFromString(@"AWEMRLaunchForceUpdateManager");
    if (managerClass) {
        %init(DKForceUpdateJudgeHooks, DKForceUpdateManager = managerClass);
    }
    Class dialogClass = NSClassFromString(@"AWEMRForceUpdateViewController");
    if (dialogClass) {
        %init(DKForceUpdateDialogHooks, DKForceUpdateViewController = dialogClass);
    }
}
