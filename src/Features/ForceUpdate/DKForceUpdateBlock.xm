// 屏蔽抖音更新弹窗，默认生效，无开关。
//
// 两条流程都要拦（只拦一条，另一条的弹窗还会出来）：
// 1. 启动强制更新（40.9.0 AwemeCore 反汇编验证）：
//    +[AWEMRLaunchForceUpdateManager judgeResultWithNeedBlock:reason:]
//    是整个强制更新判断的唯一漏斗，强制返回 needBlock=NO 后启动不再被拦截，
//    弹窗也不会出现。备用：-[AWEMRForceUpdateViewController showForceUpdateDialog]
//    直接 no-op。触发原因是当前版本 <= 服务端下发的 maxAppVersion，与侧载无关
//    （“经非官方渠道下载”只是弹窗文案）。
// 2. 版本检查提示（借鉴 SJJ“屏蔽抖音检测更新”的 hook 点）：
//    AWENewVersionAlertManager 的 check* 方法是“有新版本”提示的入口，
//    全部 no-op 后这条流程的提示不会再出现；备用：
//    -showAlertViewWithInfo:confirmAction:cancelAction: 直接 no-op，
//    即使检查从别的路径触发，提示也弹不出来。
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

%group DKNewVersionAlertHooks
%hook DKNewVersionAlertManager
- (void)checkAppNewVersion {
}
- (void)checkAppNewVersionInhouse {
}
- (void)checkAppNewVersionInhouseWithDelay {
}
- (void)checkAppNewVersionTestFlight {
}
- (void)checkInhouseNewVersion {
}
- (void)checkInhouseNewVersionWithDelay {
}
- (void)showAlertViewWithInfo:(id)info confirmAction:(id)confirmAction cancelAction:(id)cancelAction {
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
    Class alertManagerClass = NSClassFromString(@"AWENewVersionAlertManager");
    if (alertManagerClass) {
        %init(DKNewVersionAlertHooks, DKNewVersionAlertManager = alertManagerClass);
    }
}
