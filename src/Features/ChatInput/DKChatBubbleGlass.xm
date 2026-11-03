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
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>

static NSHashTable *gDKChatBubbleViews;

static void DKChatBubbleSync(UIView *view) {
    if (@available(iOS 26.0, *)) {
        if (!view || CGRectIsEmpty(view.bounds)) return;
        if (!DKPrefBool(DKKeyChatBubbleGlass)) {
            [DKChatGlassStore removeStoreForOwner:view];
            return;
        }
        if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image) {
            [DKChatGlassStore removeStoreForOwner:view];
            return;
        }
        UIColor *background = view.backgroundColor;
        if (!background || CGColorGetAlpha(background.CGColor) <= 0.01) {
            [DKChatGlassStore removeStoreForOwner:view];
            return;
        }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:view create:YES];
        if (!store || store.syncing) return;
        [store beginWithClear:NO style:view.traitCollection.userInterfaceStyle];
        [store clearBackingOfView:view];
        [store clearShadowOfView:view];
        CGFloat radius = view.layer.cornerRadius > 0.0 ? view.layer.cornerRadius : 18.0;
        UIVisualEffectView *glass = [store placeGlassFor:view in:view frame:view.bounds
                                                   shape:DKChatGlassShapeRounded radius:radius
                                             interactive:NO tint:nil];
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [store end];
    }
}

static void DKChatBubbleRefresh(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DKChatBubbleRefresh(); }); return; }
    for (UIView *view in gDKChatBubbleViews.allObjects) DKChatBubbleSync(view);
}

%group DKChatBubbleHooks
%hook DKChatBubbleBackgroundPresenter
- (void)updateView:(UIView *)view withContext:(id)context {
    %orig;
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
    if (DKGlassOSAvailable()) {
        %init(DKChatBubbleHooks,
            DKChatBubbleBackgroundPresenter = NSClassFromString(@"AWEIMChatCellContentBackgroundPresenter"));
    }
}
