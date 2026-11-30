// 屏蔽抖音更新弹窗，默认生效，无设置项。
// 0.7.12：按 40.9.0 二进制核对类型编码，对不上的组不挂；被拦的 show 方法按签名安全地回调；
// 隐藏开关 DYKillerForceUpdateBlockDisabled；连续 3 次早退自动对当前构建号停用。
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

#pragma mark - 安全调用宿主回调（0.7.12）

// 被拦的 show 方法不再 no-op 吞掉回调：MessageReach / 弹窗调度器通常要等 close callback
// 才出队下一个弹窗，回调永远不来时后续弹窗（隐私、账号安全等）会一起消失。
// 只调用签名能确认的 block：无参数（v8@?0），或单个 BOOL/char 参数（传 NO）；
// 没有签名或签名对不上就不调，宁可不调也不按错的参数调。
struct DKFUBlockDescriptor {
    unsigned long reserved;
    unsigned long size;
    // 后面按 flags 依次是 copy/dispose（BLOCK_HAS_COPY_DISPOSE）与 signature（BLOCK_HAS_SIGNATURE）
};
struct DKFUBlockLayout {
    void *isa;
    int flags;
    int reserved;
    void *invoke;
    struct DKFUBlockDescriptor *descriptor;
};
enum { DKFUBlockHasCopyDispose = (1 << 25), DKFUBlockHasSignature = (1 << 30) };

static const char *DKFUBlockSignature(id block) {
    if (!block) return NULL;
    struct DKFUBlockLayout *layout = (__bridge struct DKFUBlockLayout *)block;
    if (!(layout->flags & DKFUBlockHasSignature) || !layout->descriptor) return NULL;
    uint8_t *cursor = (uint8_t *)layout->descriptor + sizeof(struct DKFUBlockDescriptor);
    if (layout->flags & DKFUBlockHasCopyDispose) cursor += 2 * sizeof(void *);
    return *(const char **)cursor;
}

static void DKFUCallBlockSafely(id block) {
    if (!block) return;
    const char *signature = DKFUBlockSignature(block);
    if (!signature) return;
    NSMethodSignature *sig = nil;
    @try { sig = [NSMethodSignature signatureWithObjCTypes:signature]; } @catch (__unused NSException *e) { return; }
    if (!sig || strcmp(sig.methodReturnType, "v") != 0) return;
    NSUInteger args = sig.numberOfArguments;  // 第 0 个是 block 自身
    if (args == 1) {
        void (^callback)(void) = (void (^)(void))block;
        dispatch_async(dispatch_get_main_queue(), ^{ callback(); });
    } else if (args == 2) {
        const char *type = [sig getArgumentTypeAtIndex:1];
        if (strcmp(type, "B") != 0 && strcmp(type, "c") != 0) return;
        void (^callback)(BOOL) = (void (^)(BOOL))block;
        dispatch_async(dispatch_get_main_queue(), ^{ callback(NO); });
    }
}

#pragma mark - 签名校验（0.7.12）

// 40.9.0 AwemeCore 二进制里读出的类型编码。Logos 不检查签名：抖音改了返回类型时，
// no-op 会把 x0（self）当返回值交出去，轻则逻辑反转重则崩溃。实际编码对不上的组整组不挂，
// 方法不存在不算对不上（挂不存在的方法只是多加一个永远不被调用的实现）。
static NSMutableArray<NSString *> *gDKFUSkippedGroups;

static BOOL DKFUMethodsMatch(Class cls, NSString *group, NSArray<NSString *> *specs) {
    if (!cls) return NO;
    for (NSString *spec in specs) {
        // spec 形如 "-showDialog=v16@0:8" 或 "+execute=v16@0:8"
        NSRange eq = [spec rangeOfString:@"="];
        if (eq.location == NSNotFound || spec.length < 3) continue;
        BOOL isClass = [spec hasPrefix:@"+"];
        SEL sel = NSSelectorFromString([spec substringWithRange:NSMakeRange(1, eq.location - 1)]);
        NSString *expected = [spec substringFromIndex:eq.location + 1];
        Method method = isClass ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel);
        if (!method) continue;
        const char *actual = method_getTypeEncoding(method);
        if (!actual || ![expected isEqualToString:@(actual)]) {
            if (!gDKFUSkippedGroups) gDKFUSkippedGroups = [NSMutableArray array];
            [gDKFUSkippedGroups addObject:[NSString stringWithFormat:@"%@ %@ (%s)", group, spec, actual ?: "nil"]];
            NSLog(@"[DYKiller] ForceUpdate: skip %@, %@ actual=%s", group, spec, actual ?: "nil");
            return NO;
        }
    }
    return YES;
}

#pragma mark - 开关与启动保护（0.7.12）

// 隐藏开关：defaults write com.ss.iphone.ugc.Aweme DYKillerForceUpdateBlockDisabled -bool YES
static NSString *const kDKFUDisabledKey = @"DYKillerForceUpdateBlockDisabled";
// 启动保护：本组 hook 默认生效、无设置项，抖音换版本后若因此启动即崩，用户只能卸载整个插件。
// 连续 3 次启动都没活过 8 秒，就对当前抖音构建号停用本组 hook；抖音升级后自动恢复。
static NSString *const kDKFULaunchCountKey = @"DYKillerForceUpdateLaunchCount";
static NSString *const kDKFUSafeModeBuildKey = @"DYKillerForceUpdateSafeModeBuild";
static const NSInteger kDKFULaunchCrashLimit = 3;

static BOOL DKFUShouldInstall(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults boolForKey:kDKFUDisabledKey]) return NO;
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
    NSString *safeBuild = [defaults stringForKey:kDKFUSafeModeBuildKey];
    if (safeBuild.length) {
        if ([safeBuild isEqualToString:build]) return NO;
        [defaults removeObjectForKey:kDKFUSafeModeBuildKey];  // 抖音已换版本，重新启用
    }
    NSInteger count = [defaults integerForKey:kDKFULaunchCountKey] + 1;
    if (count >= kDKFULaunchCrashLimit) {
        [defaults setObject:build forKey:kDKFUSafeModeBuildKey];
        [defaults removeObjectForKey:kDKFULaunchCountKey];
        NSLog(@"[DYKiller] ForceUpdate: %ld consecutive early exits, safe mode for build %@", (long)count, build);
        return NO;
    }
    [defaults setInteger:count forKey:kDKFULaunchCountKey];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kDKFULaunchCountKey];
    });
    return YES;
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
    // 当作用户点了「取消」：调用方据此收尾（不调 confirm，避免跳 App Store）。
    DKFUCallBlockSafely(cancelAction);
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
    DKFUCallBlockSafely(callback);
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
    DKFUCallBlockSafely(completion);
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
    DKFUCallBlockSafely(callback);
}
%end
%end

%group DKVersionUpdateWorkflowHooks
%hook DKVersionUpdateManager
- (void)startVersionUpdateWorkflow:(id)info completion:(id)completion {
    DKFUCallBlockSafely(completion);
}
%end
%end

%group DKVersionUpdateWorkflow2Hooks
%hook DKVersionUpdateWorkflow
- (void)startVersionUpdateWorkflow:(id)info completion:(id)completion {
    DKFUCallBlockSafely(completion);
}
%end
%end

%ctor {
    if (!DKFUShouldInstall()) return;
    Class managerClass = NSClassFromString(@"AWEMRLaunchForceUpdateManager");
    if (DKFUMethodsMatch(managerClass, @"judge", @[ @"+judgeResultWithNeedBlock:reason:=@28@0:8B16@20" ])) {
        %init(DKForceUpdateJudgeHooks, DKForceUpdateManager = managerClass);
    }
    Class dialogClass = NSClassFromString(@"AWEMRForceUpdateViewController");
    if (DKFUMethodsMatch(dialogClass, @"dialog", @[ @"-showForceUpdateDialog=v16@0:8" ])) {
        %init(DKForceUpdateDialogHooks, DKForceUpdateViewController = dialogClass);
    }
    Class alertManagerClass = NSClassFromString(@"AWENewVersionAlertManager");
    if (DKFUMethodsMatch(alertManagerClass, @"newVersionAlert", @[
            @"-checkAppNewVersion=v16@0:8", @"-checkAppNewVersionInhouse=v16@0:8",
            @"-checkAppNewVersionInhouseWithDelay=v16@0:8", @"-checkAppNewVersionTestFlight=v16@0:8",
            @"-checkInhouseNewVersion=v16@0:8", @"-checkInhouseNewVersionWithDelay=v16@0:8",
            @"-showAlertViewWithInfo:confirmAction:cancelAction:=v40@0:8@16@?24@?32" ])) {
        %init(DKNewVersionAlertHooks, DKNewVersionAlertManager = alertManagerClass);
    }
    Class checkVersionTaskClass = NSClassFromString(@"AWECheckVersionTask");
    if (DKFUMethodsMatch(checkVersionTaskClass, @"checkVersionTask", @[ @"+execute=v16@0:8" ])) {
        %init(DKCheckVersionTaskHooks, DKCheckVersionTask = checkVersionTaskClass);
    }
    Class versionManagerServiceClass = NSClassFromString(@"AWEDYVersionManagerModuleService");
    if (DKFUMethodsMatch(versionManagerServiceClass, @"versionService", @[ @"+checkAppNewVersion=v16@0:8" ])) {
        %init(DKVersionManagerServiceHooks, DKVersionManagerModuleService = versionManagerServiceClass);
    }
    Class versionUpdateAlertClass = NSClassFromString(@"AWEVersionUpdateAlert");
    if (DKFUMethodsMatch(versionUpdateAlertClass, @"updateAlert", @[
            @"-canShow=B16@0:8", @"-showDialog=v16@0:8", @"+delayTriggerVersionUpdateIfNeeded=B16@0:8",
            @"-_showUpgradeModal=v16@0:8", @"-showWithCloseCallback:=v24@0:8@?16" ])) {
        %init(DKVersionUpdateAlertHooks, DKVersionUpdateAlert = versionUpdateAlertClass);
    }
    Class versionUpdatePopupClass = NSClassFromString(@"AWEVersionUpdatePopup");
    if (DKFUMethodsMatch(versionUpdatePopupClass, @"updatePopup", @[ @"-showDialog=v16@0:8", @"-showInfoPanel=v16@0:8" ])) {
        %init(DKVersionUpdatePopupHooks, DKVersionUpdatePopup = versionUpdatePopupClass);
    }
    Class forceNativeDialogClass = NSClassFromString(@"AWEMRForceNativeDialogHandler");
    if (DKFUMethodsMatch(forceNativeDialogClass, @"forceNative", @[ @"-forceShowWithContext:callbackWrapper:=v32@0:8@16@24" ])) {
        %init(DKForceNativeDialogHooks, DKForceNativeDialogHandler = forceNativeDialogClass);
    }
    Class forceLynxDialogClass = NSClassFromString(@"AWEMRForceLynxDialogHandler");
    if (DKFUMethodsMatch(forceLynxDialogClass, @"forceLynx", @[ @"-forceShowWithContext:callbackWrapper:=v32@0:8@16@24" ])) {
        %init(DKForceLynxDialogHooks, DKForceLynxDialogHandler = forceLynxDialogClass);
    }
    Class accountForceUpgradeClass = NSClassFromString(@"AWEAccountForceUpgradeManager");
    if (DKFUMethodsMatch(accountForceUpgradeClass, @"accountUpgrade", @[
            @"+shouldShowUpgradeAPPPanel=B16@0:8", @"-showUpgradeAPPPanelWithMessage:completion:=v32@0:8@16@?24" ])) {
        %init(DKAccountForceUpgradeHooks, DKAccountForceUpgradeManager = accountForceUpgradeClass);
    }
    Class teenVersionUpdateClass = NSClassFromString(@"AWETeenVersionUpdateManager");
    if (DKFUMethodsMatch(teenVersionUpdateClass, @"teenUpdate", @[
            @"-canShow=B16@0:8", @"-p_showUpgradeAlert=v16@0:8", @"-showWithCloseCallback:=v24@0:8@?16" ])) {
        %init(DKTeenVersionUpdateHooks, DKTeenVersionUpdateManager = teenVersionUpdateClass);
    }
    Class versionUpdateManagerClass = NSClassFromString(@"AWEVersionUpdateManager");
    if (DKFUMethodsMatch(versionUpdateManagerClass, @"updateManager", @[ @"-startVersionUpdateWorkflow:completion:=v32@0:8@16@?24" ])) {
        %init(DKVersionUpdateWorkflowHooks, DKVersionUpdateManager = versionUpdateManagerClass);
    }
    Class versionUpdateWorkflowClass = NSClassFromString(@"AWEVersionUpdateWorkflow");
    if (DKFUMethodsMatch(versionUpdateWorkflowClass, @"updateWorkflow", @[ @"-startVersionUpdateWorkflow:completion:=v32@0:8@16@?24" ])) {
        %init(DKVersionUpdateWorkflow2Hooks, DKVersionUpdateWorkflow = versionUpdateWorkflowClass);
    }
}
