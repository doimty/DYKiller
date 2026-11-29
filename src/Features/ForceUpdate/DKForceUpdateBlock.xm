// 屏蔽抖音更新弹窗，默认生效，无开关。
//
// 8 条路径都要拦（只拦一条，另一条的弹窗还会出来；SJJ 的做法只拦版本检查
// 那条，所以很多人还看到弹窗）。40.9.0 AwemeCore 反汇编验证：
// 1. 启动强制更新：+[AWEMRLaunchForceUpdateManager judgeResultWithNeedBlock:reason:]
//    是整个强制更新判断的唯一漏斗，强制返回 needBlock=NO 后启动不再被拦截，
//    弹窗也不会出现。备用：-[AWEMRForceUpdateViewController showForceUpdateDialog]
//    直接 no-op。触发原因是当前版本 <= 服务端下发的 maxAppVersion，与侧载无关
//    （“经非官方渠道下载”只是弹窗文案）。
// 2. 版本检查提示（借鉴 SJJ“屏蔽抖音检测更新”的 hook 点）：
//    AWENewVersionAlertManager 的 check* 方法是“有新版本”提示的入口，
//    全部 no-op 后这条流程的提示不会再出现；备用：
//    -showAlertViewWithInfo:confirmAction:cancelAction: 直接 no-op，
//    即使检查从别的路径触发，提示也弹不出来；
//    上游 AWECheckVersionTask / AWEDYVersionManagerModuleService 也拦。
// 3. MessageReach 更新提示（AWEVersionUpdateAlert）：canShow → NO +
//    showDialog no-op + 延迟触发 no-op；备用 AWEVersionUpdatePopup 也拦。
// 4. MR 通用强制弹窗（AWEVersionUpdateForcePopup）：只在 eventID 匹配时拦，
//    不匹配时放行（fail open），避免误拦账号/合规类强制弹窗。
// 5. 账号升级面板（AWEAccountForceUpgradeManager）：gate → NO。
// 6. 青少年模式更新提示（AWETeenVersionUpdateManager）：canShow → NO。
// 7. App Store 打开（AWEVersionUpdateManager / AWEVersionUpdateWorkflow）：
//    工作流 no-op（仅当弹窗被拦不住时的兜底）。
// 8. KMP 强制更新：没有 ObjC 方法可 hook；若它走原生路径，上面已覆盖。
// 类名用运行时查名 + nil 保护：如果抖音版本里类名变了，静默不生效，不会崩。
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// Path 4 用：只拦版本更新强制弹窗，其他强制弹窗放行；任何环节缺失都放行。
static BOOL DKForceUpdateShouldBlockForcePopup(id context) {
    if (!context || ![context respondsToSelector:@selector(eventID)]) {
        return NO;
    }
    NSString *eventID = ((id (*)(id, SEL))objc_msgSend)(context, @selector(eventID));
    if (!eventID) {
        return NO;
    }
    Class eventClass = NSClassFromString(@"AWEVersionUpdateForcePopupEvent");
    if (!eventClass || ![eventClass respondsToSelector:@selector(eventID)]) {
        return NO;
    }
    NSString *targetID = ((id (*)(id, SEL))objc_msgSend)(eventClass, @selector(eventID));
    return targetID && [eventID isEqualToString:targetID];
}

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

%group DKCheckVersionTaskHooks
%hook DKCheckVersionTask
+ (void)execute {
}
%end
%end

%group DKVersionManagerServiceHooks
%hook DKVersionManagerModuleService
+ (void)checkAppNewVersion {
}
%end
%end

%group DKVersionUpdateAlertHooks
%hook DKVersionUpdateAlert
- (BOOL)canShow {
    return NO;
}
- (void)showDialog {
}
+ (BOOL)delayTriggerVersionUpdateIfNeeded {
    return NO;
}
- (void)_showUpgradeModal {
}
- (void)showWithCloseCallback:(id)callback {
}
%end
%end

%group DKVersionUpdatePopupHooks
%hook DKVersionUpdatePopup
- (void)showDialog {
}
- (void)showInfoPanel {
}
%end
%end

%group DKForceNativeDialogHooks
%hook DKForceNativeDialogHandler
- (void)forceShowWithContext:(id)context callbackWrapper:(id)callbackWrapper {
    if (DKForceUpdateShouldBlockForcePopup(context)) {
        return;
    }
    %orig;
}
%end
%end

%group DKForceLynxDialogHooks
%hook DKForceLynxDialogHandler
- (void)forceShowWithContext:(id)context callbackWrapper:(id)callbackWrapper {
    if (DKForceUpdateShouldBlockForcePopup(context)) {
        return;
    }
    %orig;
}
%end
%end

%group DKAccountForceUpgradeHooks
%hook DKAccountForceUpgradeManager
+ (BOOL)shouldShowUpgradeAPPPanel {
    return NO;
}
- (void)showUpgradeAPPPanelWithMessage:(id)message completion:(id)completion {
}
%end
%end

%group DKTeenVersionUpdateHooks
%hook DKTeenVersionUpdateManager
- (BOOL)canShow {
    return NO;
}
- (void)p_showUpgradeAlert {
}
- (void)showWithCloseCallback:(id)callback {
}
%end
%end

%group DKVersionUpdateWorkflowHooks
%hook DKVersionUpdateManager
- (void)startVersionUpdateWorkflow:(id)info completion:(id)completion {
}
%end
%end

%group DKVersionUpdateWorkflow2Hooks
%hook DKVersionUpdateWorkflow
- (void)startVersionUpdateWorkflow:(id)info completion:(id)completion {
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
    Class checkVersionTaskClass = NSClassFromString(@"AWECheckVersionTask");
    if (checkVersionTaskClass) {
        %init(DKCheckVersionTaskHooks, DKCheckVersionTask = checkVersionTaskClass);
    }
    Class versionManagerServiceClass = NSClassFromString(@"AWEDYVersionManagerModuleService");
    if (versionManagerServiceClass) {
        %init(DKVersionManagerServiceHooks, DKVersionManagerModuleService = versionManagerServiceClass);
    }
    Class versionUpdateAlertClass = NSClassFromString(@"AWEVersionUpdateAlert");
    if (versionUpdateAlertClass) {
        %init(DKVersionUpdateAlertHooks, DKVersionUpdateAlert = versionUpdateAlertClass);
    }
    Class versionUpdatePopupClass = NSClassFromString(@"AWEVersionUpdatePopup");
    if (versionUpdatePopupClass) {
        %init(DKVersionUpdatePopupHooks, DKVersionUpdatePopup = versionUpdatePopupClass);
    }
    Class forceNativeDialogClass = NSClassFromString(@"AWEMRForceNativeDialogHandler");
    if (forceNativeDialogClass) {
        %init(DKForceNativeDialogHooks, DKForceNativeDialogHandler = forceNativeDialogClass);
    }
    Class forceLynxDialogClass = NSClassFromString(@"AWEMRForceLynxDialogHandler");
    if (forceLynxDialogClass) {
        %init(DKForceLynxDialogHooks, DKForceLynxDialogHandler = forceLynxDialogClass);
    }
    Class accountForceUpgradeClass = NSClassFromString(@"AWEAccountForceUpgradeManager");
    if (accountForceUpgradeClass) {
        %init(DKAccountForceUpgradeHooks, DKAccountForceUpgradeManager = accountForceUpgradeClass);
    }
    Class teenVersionUpdateClass = NSClassFromString(@"AWETeenVersionUpdateManager");
    if (teenVersionUpdateClass) {
        %init(DKTeenVersionUpdateHooks, DKTeenVersionUpdateManager = teenVersionUpdateClass);
    }
    Class versionUpdateManagerClass = NSClassFromString(@"AWEVersionUpdateManager");
    if (versionUpdateManagerClass) {
        %init(DKVersionUpdateWorkflowHooks, DKVersionUpdateManager = versionUpdateManagerClass);
    }
    Class versionUpdateWorkflowClass = NSClassFromString(@"AWEVersionUpdateWorkflow");
    if (versionUpdateWorkflowClass) {
        %init(DKVersionUpdateWorkflow2Hooks, DKVersionUpdateWorkflow = versionUpdateWorkflowClass);
    }
}
