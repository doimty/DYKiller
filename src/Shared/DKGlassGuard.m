//
//  DKGlassGuard.m
//

#import "DKGlassGuard.h"
#import "DKKeys.h"

static NSSet<NSString *> *DKGlassGatedKeySet(void) {
    static NSSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSSet setWithObjects:
               DKKeyCommentGlass,
               DKKeyCommentGlassClear,
               DKKeySharePanelGlass,
               DKKeySharePanelGlassClear,
               DKKeyFeedMenuGlass,
               DKKeyFeedMenuGlassClear,
               DKKeyInnerNotiGlass,
               DKKeyInnerNotiGlassClear,
               DKKeyInnerNotiCorner,
               DKKeyTipsGlass,
               DKKeyTipsGlassClear,
               DKKeyChatInputGlass,
               DKKeyChatInputGlassClear,
               DKKeyChatBubbleGlass,
               DKKeyChatStickerGlass,
               DKKeyChatTopCustomPage,
               DKKeyChatTopBlur,
               DKKeyChatTopCenter,
               DKKeyChatTopHideAvatar,
               DKKeyChatTopStreakPosition,
               DKKeyChatTopOnlinePosition,
               DKKeyNoteDetailGlass,
               DKKeyNoteDetailGlassClear,
               DKKeyListenFeedGlass,
               DKKeyListenFeedGlassClear,
               DKKeyTopBarGlass,
               DKKeyTopBarGlassClear,
               DKKeyFeedSideRailGlass,
               DKKeyFeedSideRailGlassClear,
               DKKeyTopBarGlassHeight,
               DKKeyTopBarGlassLength,
               DKKeyGlassTabBar,
               DKKeyGlassTabBarClear,
               DKKeyGlassTabBarPadPosition,
               DKKeyGlassTabBarCapsuleHeight,
               DKKeyGlassTabBarCapsuleLength,
               DKKeyGlassTabBarPlusSize,
               DKKeyGlassTabBarCollapse,
               DKKeyGlassTabBarCollapseHideDot,
               DKKeyAudioVizPosition,
               DKKeyAudioVizStyle,
               DKKeyMediaSaveGlass,
               DKKeyMediaSaveGlassClear,
               DKKeySettingsPageGlass,
               nil];
    });
    return set;
}

BOOL DKGlassOSAvailable(void) {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
#if defined(DK_TEST_LEGACY_GLASS)
        available = NO; // simulator regression harness exercises the iOS 15 policy on a current runtime
#else
        if (@available(iOS 26.0, *)) {
            available = NSClassFromString(@"UIGlassEffect") != Nil;
        } else {
            available = NO;
        }
#endif
    });
    return available;
}

BOOL DKGlassTabBarOSAvailable(void) {
    if (@available(iOS 15.0, *)) return YES;
    return NO;
}

BOOL DKGlassKeyAvailable(NSString *key) {
    if (!DKGlassIsGatedKey(key) || DKGlassOSAvailable()) return YES;
    if (!DKGlassTabBarOSAvailable()) return NO;
    // 只开放已经有模拟实现的底栏项，不能连带放开依赖 UIGlassEffect 的其他模块。
    return [@[
        DKKeyGlassTabBar, DKKeyGlassTabBarClear,
        DKKeyGlassTabBarCapsuleHeight, DKKeyGlassTabBarCapsuleLength, DKKeyGlassTabBarPlusSize,
        DKKeySettingsPageGlass,
    ] containsObject:key];
}

BOOL DKGlassIsGatedKey(NSString *key) {
    return key.length && [DKGlassGatedKeySet() containsObject:key];
}

// 不再删除低系统不支持的偏好；读取与设置锁统一降级，跨系统恢复备份不会损失原值。
