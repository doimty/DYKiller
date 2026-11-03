//
//  DKChatBubbleGlass.xm
//  DYKiller
//
//  聊天消息液态气泡：消息内容背景（AWEIMChatCellContentBackgroundPresenter 管的那块底色）
//  改用液态玻璃材质。图片气泡（UIImageView 自带气泡图）与无底色内容不做玻璃，只保留原生样子，
//  避免玻璃盖住气泡图或给系统提示加一层多余材质。
//  底色、圆角与玻璃槽位由挂在气泡视图上的 DKChatGlassStore 管理，关闭功能或视图复用时逐项还原。
//  头文件证据（抖音 40.9.0 解密包，AwemeCore）：
//   - AWEIMChatCellContentBackgroundPresenter -updateView:withContext:（v32@0:8@16@24），
//     首参即内容背景视图；+chatBackgroundColorWithContext: 说明气泡底是纯色而非贴图。
//   - 圆角读自视图 layer.cornerRadius，读不到时退回 18pt；玻璃是非交互的（内容触摸不受影响），
//     且跟随气泡尺寸（autoresizing），presenter 不再调 updateView 时尺寸变化也不留旧框。
//

#import "DKChatGlassStore.h"
#import "DKDebugInspector.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>

static NSHashTable *gDKChatBubbleViews;

// 诊断状态：只记录、不改变同步逻辑；导出时随诊断包一起发出来。
static BOOL gDKChatBubbleDiagClassFound;
static NSUInteger gDKChatBubbleDiagFireCount;
static NSString *gDKChatBubbleDiagLastReason;
static NSString *gDKChatBubbleDiagLastViewClass;

static void DKChatBubbleSync(UIView *view) {
    if (@available(iOS 26.0, *)) {
        if (view) gDKChatBubbleDiagLastViewClass = NSStringFromClass(view.class);
        if (!view) { gDKChatBubbleDiagLastReason = @"nil-view"; return; }
        if (CGRectIsEmpty(view.bounds)) { gDKChatBubbleDiagLastReason = @"empty-bounds"; return; }
        if (!DKPrefBool(DKKeyChatBubbleGlass)) {
            [DKChatGlassStore removeStoreForOwner:view];
            gDKChatBubbleDiagLastReason = @"pref-off";
            return;
        }
        if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image) {
            [DKChatGlassStore removeStoreForOwner:view];
            gDKChatBubbleDiagLastReason = @"image-view";
            return;
        }
        UIColor *background = view.backgroundColor;
        if (!background || CGColorGetAlpha(background.CGColor) <= 0.01) {
            [DKChatGlassStore removeStoreForOwner:view];
            gDKChatBubbleDiagLastReason = @"clear-bg";
            return;
        }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:view create:YES];
        if (!store || store.syncing) { gDKChatBubbleDiagLastReason = @"no-store-or-syncing"; return; }
        [store beginWithClear:NO style:view.traitCollection.userInterfaceStyle];
        [store clearBackingOfView:view];
        [store clearShadowOfView:view];
        CGFloat radius = view.layer.cornerRadius > 0.0 ? view.layer.cornerRadius : 18.0;
        UIVisualEffectView *glass = [store placeGlassFor:view in:view frame:view.bounds
                                                   shape:DKChatGlassShapeRounded radius:radius
                                             interactive:NO tint:nil];
        if (glass) {
            glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            gDKChatBubbleDiagLastReason = @"ok";
        } else {
            gDKChatBubbleDiagLastReason = @"glass-nil";
        }
        [store end];
    } else {
        gDKChatBubbleDiagLastReason = @"not-ios26";
    }
}

static void DKChatBubbleRefresh(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DKChatBubbleRefresh(); }); return; }
    for (UIView *view in gDKChatBubbleViews.allObjects) DKChatBubbleSync(view);
}

// 诊断报告：点「导出诊断日志」那一刻现算，不读缓存，导出的包里 probe/bubble-diagnostics.txt 就是它。
static NSString *DKChatBubbleDiagReport(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *appVersion = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
    NSString *buildVersion = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"?";
    Class titleClass = NSClassFromString(@"AWEIMMessageListNaviBarTitleView");
    NSMutableString *report = [NSMutableString string];
    [report appendString:@"DYKiller 气泡诊断\n"];
    [report appendFormat:@"抖音版本：%@（build %@）\n", appVersion, buildVersion];
    [report appendFormat:@"iOS 版本：%@；液态玻璃可用：%@\n", UIDevice.currentDevice.systemVersion ?: @"?",
     DKGlassOSAvailable() ? @"是" : @"否"];
    [report appendFormat:@"液态气泡开关：%@；聊天页液态玻璃主开关：%@\n",
     DKPrefBool(DKKeyChatBubbleGlass) ? @"开" : @"关",
     DKPrefBool(DKKeyChatInputGlass) ? @"开" : @"关"];
    [report appendFormat:@"气泡 presenter 类存在：%@\n", gDKChatBubbleDiagClassFound ? @"是" : @"否"];
    [report appendFormat:@"updateView 触发次数：%lu\n", (unsigned long)gDKChatBubbleDiagFireCount];
    [report appendFormat:@"已跟踪气泡视图：%lu 个\n", (unsigned long)gDKChatBubbleViews.allObjects.count];
    [report appendFormat:@"上次同步结果：%@\n", gDKChatBubbleDiagLastReason ?: @"（尚未同步）"];
    [report appendFormat:@"上次同步视图类型：%@\n", gDKChatBubbleDiagLastViewClass ?: @"（无）"];
    [report appendFormat:@"顶栏标题视图类存在：%@；隐藏头像：%@；居中值：%ld\n",
     titleClass ? @"是" : @"否",
     DKPrefBool(DKKeyChatTopHideAvatar) ? @"开" : @"关",
     (long)DKPrefInteger(DKKeyChatTopCenter)];
    return report;
}

%group DKChatBubbleHooks
%hook DKChatBubbleBackgroundPresenter
- (void)updateView:(UIView *)view withContext:(id)context {
    %orig;
    gDKChatBubbleDiagFireCount++;
    if (!gDKChatBubbleViews) gDKChatBubbleViews = [NSHashTable weakObjectsHashTable];
    if (view) [gDKChatBubbleViews addObject:view];
    DKChatBubbleSync(view);
    // updateView 可能在布局前触发（此时 bounds 还是空的，同步会直接跳过且不再重试），
    // 下一个主循环再补一次，布局完成后的尺寸就能玻璃化。
    if (view && CGRectIsEmpty(view.bounds)) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKChatBubbleSync(view); });
    }
}
%end
%end

%ctor {
    gDKChatBubbleViews = [NSHashTable weakObjectsHashTable];
    DKSettingsRegister(DKKeyChatBubbleGlass, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyChatBubbleGlass, @"液态气泡",
            @"消息文字气泡改用液态玻璃材质；图片气泡与无底色内容保持原生。需 iOS 26。");
        DKSettingsOnChange(item, ^{ DKChatBubbleRefresh(); });
        return item;
    });
    DKSettingsRegister(DKKeyDiagExport, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAction(DKKeyDiagExport, @"导出诊断日志",
            @"应用版本、气泡 hook 状态与当前页面快照，打包成 zip 分享。",
            ^(__unused AWESettingItemModel *item, UIViewController *presenter) {
                DKDebugExportPageWithDiagnostics(presenter, DKChatBubbleDiagReport());
            });
        return DKSettingsWithoutBackup(item);
    });
    gDKChatBubbleDiagClassFound = (NSClassFromString(@"AWEIMChatCellContentBackgroundPresenter") != nil);
    if (DKGlassOSAvailable()) {
        %init(DKChatBubbleHooks,
            DKChatBubbleBackgroundPresenter = NSClassFromString(@"AWEIMChatCellContentBackgroundPresenter"));
    }
}
