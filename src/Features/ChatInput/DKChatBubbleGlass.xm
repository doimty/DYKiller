//
//  DKChatBubbleGlass.xm
//  DYKiller
//
//  聊天消息液态气泡：消息内容背景（AWEIMChatCellContentBackgroundPresenter 管的那块底色）
//  改用液态玻璃材质。图片气泡（UIImageView 自带气泡图）与无底色内容不做玻璃，只保留原生样子，
//  避免玻璃盖住气泡图或给系统提示加一层多余材质。
//  引用卡片（分享评论，AWEIMCommentShareCommentBubleView）不走上面两条路，单独挂它的
//  bubleBgView：清底色、玻璃放父容器第 0 层，文字与视频缩略图不动；无底卡片跳过。
//  底色、圆角与玻璃槽位由挂在气泡视图上的 DKChatGlassStore 管理，关闭功能或视图复用时逐项还原。
//  头文件证据（抖音 40.9.0 解密包，AwemeCore）：
//   - AWEIMChatCellContentBackgroundPresenter -updateView:withContext:（v32@0:8@16@24），
//     首参即内容背景视图；+chatBackgroundColorWithContext: 说明气泡底是纯色而非贴图。
//   - 圆角读自视图 layer.cornerRadius，读不到时退回 18pt；玻璃是非交互的（内容触摸不受影响），
//     且跟随气泡尺寸（autoresizing），presenter 不再调 updateView 时尺寸变化也不留旧框。
//

#import "DKChatGlassStore.h"
#import "DKColorHex.h"
#import "DKColorScheme.h"
#import "DKDebugInspector.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <UIKit/UIKit.h>

static NSHashTable *gDKChatBubbleViews;
static NSHashTable *gDKChatBubbleShareViews;

// 诊断状态：只记录、不改变同步逻辑；导出时随诊断包一起发出来。
static BOOL gDKChatBubbleDiagClassFound;
static NSUInteger gDKChatBubbleDiagFireCount;
static BOOL gDKChatBubbleDiagGradientClassFound;
static NSUInteger gDKChatBubbleDiagGradientFireCount;
static BOOL gDKChatBubbleDiagShareClassFound;
static NSUInteger gDKChatBubbleDiagShareFireCount;
static NSString *gDKChatBubbleDiagShareLastReason;
static NSString *gDKChatBubbleDiagLastReason;
static NSString *gDKChatBubbleDiagLastViewClass;

// 从 hooked 视图出发找渐变气泡视图：自身就是，或限定深度内有子视图是。
static UIView *DKChatBubbleFindGradient(UIView *view, NSInteger depth) {
    Class gradientClass = NSClassFromString(@"AWEIMMessageBubbleGradientView");
    if (!gradientClass || !view || depth <= 0) return nil;
    if ([view isKindOfClass:gradientClass]) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = DKChatBubbleFindGradient(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

// 从根视图出发找指定类：自身就是，或限定深度内有子视图是（类名比对，不依赖头文件声明）。
static UIView *DKChatBubbleFindViewOfClass(UIView *view, Class cls, NSInteger depth) {
    if (!cls || !view || depth <= 0) return nil;
    if ([view isKindOfClass:cls]) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = DKChatBubbleFindViewOfClass(sub, cls, depth - 1);
        if (found) return found;
    }
    return nil;
}

// 消息文字：IESIMTextKitLabel 是 UIView 子类，文字色在 attributedText 的前景色属性里。
static id DKChatBubbleFindTextLabel(UIView *view, NSInteger depth) {
    return DKChatBubbleFindViewOfClass(view, NSClassFromString(@"IESIMTextKitLabel"), depth);
}

// 两侧：1 对方 / 2 自己 / 0 分不清（本轮不换色）。头像在左为对方，在右为自己；
// 连续消息可能没有头像，退回按气泡中心判断（气泡贴边，中心不过中线即对方）。
static NSInteger DKChatBubbleSide(UIView *bubbleView) {
    if (!bubbleView) return 0;
    Class cellClass = NSClassFromString(@"AWEIMReusableCommonCell");
    if (!cellClass) return 0;
    UIView *cell = bubbleView;
    for (NSInteger i = 0; i < 8 && cell && ![cell isKindOfClass:cellClass]; i++) cell = cell.superview;
    if (!cell || ![cell isKindOfClass:cellClass]) return 0;
    CGFloat cellWidth = CGRectGetWidth(cell.bounds);
    if (cellWidth <= 0) return 0;
    Class avatarClass = NSClassFromString(@"AWEIMMessageAvatarView");
    UIView *avatar = avatarClass ? DKChatBubbleFindViewOfClass(cell, avatarClass, 5) : nil;
    if (avatar) {
        CGRect inCell = [cell convertRect:avatar.bounds fromView:avatar];
        return CGRectGetMidX(inCell) < cellWidth * 0.5 ? 1 : 2;
    }
    CGRect inCell = [cell convertRect:bubbleView.bounds fromView:bubbleView];
    if (CGRectIsNull(inCell) || CGRectIsEmpty(inCell)) return 0;
    return CGRectGetMidX(inCell) < cellWidth * 0.5 ? 1 : 2;
}

// 存值读色：原始存值为空表示未选色，保持原生。不取颜色方案的默认白，那会把浅色气泡的文字染白。
static UIColor *DKChatBubbleStoredTextColor(NSString *key) {
    id raw = [NSUserDefaults.standardUserDefaults objectForKey:key];
    if (![raw isKindOfClass:NSString.class]) return nil;
    NSString *rgb = DKColorHexNormalize(raw);
    return rgb ? DKColorSchemeRGB(rgb) : nil;
}

// 本轮该侧的文字色：总开关关、分不清两侧、该侧未选色时都返回 nil（不换色）。
static UIColor *DKChatBubbleTextColorForSide(UIView *bubbleView) {
    if (!DKPrefBool(DKKeyChatBubbleTextColorEnabled)) return nil;
    NSInteger side = DKChatBubbleSide(bubbleView);
    if (side == 0) return nil;
    return DKChatBubbleStoredTextColor(side == 1 ? DKKeyChatBubbleTextColorIncoming
                                                 : DKKeyChatBubbleTextColorOutgoing);
}

static void DKChatBubbleSync(UIView *view) {
    if (@available(iOS 26.0, *)) {
        if (view) gDKChatBubbleDiagLastViewClass = NSStringFromClass(view.class);
        if (!view) { gDKChatBubbleDiagLastReason = @"nil-view"; return; }
        if (CGRectIsEmpty(view.bounds)) { gDKChatBubbleDiagLastReason = @"empty-bounds"; return; }
        // 渐变气泡分支：气泡颜色由渐变子视图画，渐变视图自身底色透明，走底色分支会直接跳过。
        // 玻璃放进渐变视图的父容器第 0 层，并藏起上色子视图（恢复值记在仓库里，关功能或复用时还原），
        // 这样玻璃才能露出来；仓库以渐变视图为宿主，presenter hook 与渐变视图 hook 共用同一槽位，不会重复放。
        UIView *gradientView = DKChatBubbleFindGradient(view, 4);
        if (gradientView) {
            UIView *container = gradientView.superview;
            if (!container) { gDKChatBubbleDiagLastReason = @"no-container"; return; }
            AWEIMMessageBubbleGradientView *bubble = (AWEIMMessageBubbleGradientView *)gradientView;
            UIImageView *userBubble = nil;
            if ([bubble respondsToSelector:@selector(userBubbleView)]) userBubble = bubble.userBubbleView;
            BOOL imageBubble = [userBubble isKindOfClass:UIImageView.class] && !userBubble.hidden && userBubble.image;
            BOOL glassOn = DKPrefBool(DKKeyChatBubbleGlass);
            // 文字色与玻璃开关无关，独立生效；同一会话里做，关玻璃时文字色不被连带清掉。
            id label = DKChatBubbleFindTextLabel(container, 3);
            UIColor *textColor = label ? DKChatBubbleTextColorForSide(container) : nil;
            if (!glassOn && !textColor) {
                [DKChatGlassStore removeStoreForOwner:gradientView];
                gDKChatBubbleDiagLastReason = @"pref-off";
                return;
            }
            if (imageBubble && !textColor) {
                [DKChatGlassStore removeStoreForOwner:gradientView];
                gDKChatBubbleDiagLastReason = @"image-view";
                return;
            }
            DKChatGlassStore *store = [DKChatGlassStore storeForOwner:gradientView create:YES];
            if (!store || store.syncing) { gDKChatBubbleDiagLastReason = @"no-store-or-syncing"; return; }
            [store beginWithClear:NO style:view.traitCollection.userInterfaceStyle];
            if (glassOn && !imageBubble) {
                [store clearBackingOfView:view];
                [store clearShadowOfView:view];
                // 渐变视图与容器的底色、阴影也一起清掉：它们若留着，会在玻璃旁边留一圈残影。
                [store clearBackingOfView:gradientView];
                [store clearShadowOfView:gradientView];
                [store clearBackingOfView:container];
                [store clearShadowOfView:container];
                UIView *painting = nil;
                if ([bubble respondsToSelector:@selector(gradientView)]) painting = bubble.gradientView;
                if (painting) [store hideView:painting];
                CGFloat radius = gradientView.layer.cornerRadius > 0.0 ? gradientView.layer.cornerRadius
                                 : (view.layer.cornerRadius > 0.0 ? view.layer.cornerRadius : 18.0);
                UIVisualEffectView *glass = [store placeGlassFor:gradientView in:container frame:gradientView.frame
                                                           shape:DKChatGlassShapeRounded radius:radius
                                                     interactive:NO tint:nil];
                if (glass) {
                    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                    gDKChatBubbleDiagLastReason = @"gradient-ok";
                } else {
                    gDKChatBubbleDiagLastReason = @"glass-nil";
                }
            }
            if (label && textColor) {
                [store setTextColor:textColor forLabel:label];
                if (!glassOn || imageBubble) gDKChatBubbleDiagLastReason = @"text-only";
            }
            [store end];
            return;
        }
        BOOL glassOn = DKPrefBool(DKKeyChatBubbleGlass);
        BOOL imageBubble = [view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image;
        UIColor *background = view.backgroundColor;
        BOOL clearBg = !background || CGColorGetAlpha(background.CGColor) <= 0.01;
        BOOL glassAllowed = glassOn && !imageBubble && !clearBg;
        id label = DKChatBubbleFindTextLabel(view, 5);
        UIColor *textColor = label ? DKChatBubbleTextColorForSide(view) : nil;
        if (!glassAllowed && !textColor) {
            [DKChatGlassStore removeStoreForOwner:view];
            gDKChatBubbleDiagLastReason = !glassOn ? @"pref-off" : (imageBubble ? @"image-view" : @"clear-bg");
            return;
        }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:view create:YES];
        if (!store || store.syncing) { gDKChatBubbleDiagLastReason = @"no-store-or-syncing"; return; }
        [store beginWithClear:NO style:view.traitCollection.userInterfaceStyle];
        if (glassAllowed) {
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
        }
        if (label && textColor) {
            [store setTextColor:textColor forLabel:label];
            if (!glassAllowed) gDKChatBubbleDiagLastReason = @"text-only";
        }
        [store end];
    } else {
        gDKChatBubbleDiagLastReason = @"not-ios26";
    }
}

// 引用卡片（分享评论）不走普通气泡路：它的底色在 bubleBgView 上，玻璃放进底色视图的父容器第 0 层，
// 文字与视频缩略图都在上层，不动。仓库以 bubleBgView 为宿主，开关关掉或复用时逐项还原。
static void DKChatBubbleShareSync(UIView *bubbleView) {
    if (@available(iOS 26.0, *)) {
        if (!bubbleView) { gDKChatBubbleDiagShareLastReason = @"nil-view"; return; }
        if (CGRectIsEmpty(bubbleView.bounds)) { gDKChatBubbleDiagShareLastReason = @"empty-bounds"; return; }
        AWEIMCommentShareCommentBubleView *bubble = (AWEIMCommentShareCommentBubleView *)bubbleView;
        UIView *bgView = nil;
        if ([bubble respondsToSelector:@selector(bubleBgView)]) bgView = bubble.bubleBgView;
        if (!bgView) { gDKChatBubbleDiagShareLastReason = @"share-no-bgview"; return; }
        if (!bgView.superview) { gDKChatBubbleDiagShareLastReason = @"share-no-container"; return; }
        BOOL hasBackground = YES;
        if ([bubble respondsToSelector:@selector(hasBackground)]) hasBackground = bubble.hasBackground;
        if (!DKPrefBool(DKKeyChatBubbleGlass) || !hasBackground) {
            [DKChatGlassStore removeStoreForOwner:bgView];
            gDKChatBubbleDiagShareLastReason = !DKPrefBool(DKKeyChatBubbleGlass) ? @"pref-off" : @"share-no-background";
            return;
        }
        if (CGRectIsEmpty(bgView.frame)) { gDKChatBubbleDiagShareLastReason = @"share-empty-bgframe"; return; }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:bgView create:YES];
        if (!store || store.syncing) { gDKChatBubbleDiagShareLastReason = @"no-store-or-syncing"; return; }
        [store beginWithClear:NO style:bubbleView.traitCollection.userInterfaceStyle];
        [store clearBackingOfView:bgView];
        [store clearShadowOfView:bgView];
        CGFloat radius = bgView.layer.cornerRadius > 0.0 ? bgView.layer.cornerRadius
                         : (bubbleView.layer.cornerRadius > 0.0 ? bubbleView.layer.cornerRadius : 16.0);
        UIVisualEffectView *glass = [store placeGlassFor:bgView in:bgView.superview frame:bgView.frame
                                                   shape:DKChatGlassShapeRounded radius:radius
                                             interactive:NO tint:nil];
        if (glass) {
            glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            gDKChatBubbleDiagShareLastReason = @"share-ok";
        } else {
            gDKChatBubbleDiagShareLastReason = @"glass-nil";
        }
        [store end];
    } else {
        gDKChatBubbleDiagShareLastReason = @"not-ios26";
    }
}

static void DKChatBubbleRefresh(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DKChatBubbleRefresh(); }); return; }
    for (UIView *view in gDKChatBubbleViews.allObjects) DKChatBubbleSync(view);
    for (UIView *view in gDKChatBubbleShareViews.allObjects) DKChatBubbleShareSync(view);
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
    [report appendFormat:@"聊天文字改色：%@；对方色：%@；自己色：%@\n",
     DKPrefBool(DKKeyChatBubbleTextColorEnabled) ? @"开" : @"关",
     DKChatBubbleStoredTextColor(DKKeyChatBubbleTextColorIncoming) ? @"已选" : @"未选",
     DKChatBubbleStoredTextColor(DKKeyChatBubbleTextColorOutgoing) ? @"已选" : @"未选"];
    [report appendFormat:@"气泡 presenter 类存在：%@\n", gDKChatBubbleDiagClassFound ? @"是" : @"否"];
    [report appendFormat:@"updateView 触发次数：%lu\n", (unsigned long)gDKChatBubbleDiagFireCount];
    [report appendFormat:@"渐变视图类存在：%@；渐变视图触发次数：%lu\n",
     gDKChatBubbleDiagGradientClassFound ? @"是" : @"否",
     (unsigned long)gDKChatBubbleDiagGradientFireCount];
    [report appendFormat:@"引用卡片类存在：%@；引用卡片触发次数：%lu；上次引用同步：%@\n",
     gDKChatBubbleDiagShareClassFound ? @"是" : @"否",
     (unsigned long)gDKChatBubbleDiagShareFireCount,
     gDKChatBubbleDiagShareLastReason ?: @"（尚未同步）"];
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

// 渐变气泡直挂：presenter hook 不覆盖的表格消息也由此覆盖；与 presenter hook 共用同一仓库槽位，重复触发不重复放。
%group DKChatBubbleGradientHooks
%hook DKChatBubbleGradientView
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagGradientFireCount++;
    DKChatBubbleSync(self);
}
- (void)didMoveToSuperview {
    %orig;
    // 运行时绑定的 hook 类在编译期没有类型，self 是无类型 id，不能直接点属性，先转成 UIView *。
    UIView *gradientSelf = (UIView *)self;
    if (!gradientSelf.superview) return;
    gDKChatBubbleDiagGradientFireCount++;
    DKChatBubbleSync(gradientSelf);
}
// 宿主重配渐变时也会重新同步：发出气泡在发送、换渐变图、开关渐变显隐、更新内容区域时，
// 只改渐变内容不改 frame、不改父视图，原来的 setFrame/didMoveToSuperview 抓不到，
// 藏起的上色层就被宿主翻出来盖住玻璃；这些点上重断言一次藏起，幂等，不重复放玻璃。
- (void)didAddSubview:(UIView *)subview {
    %orig;
    gDKChatBubbleDiagGradientFireCount++;
    DKChatBubbleSync(self);
}
- (void)setGradientImage:(id)image {
    %orig;
    gDKChatBubbleDiagGradientFireCount++;
    DKChatBubbleSync(self);
}
- (void)setGradientHide:(BOOL)hide checkDiff:(BOOL)diff {
    %orig;
    gDKChatBubbleDiagGradientFireCount++;
    DKChatBubbleSync(self);
}
- (void)updateContentRect:(CGRect)rect checkDiff:(BOOL)diff {
    %orig;
    gDKChatBubbleDiagGradientFireCount++;
    DKChatBubbleSync(self);
}
%end
%end

// 引用卡片直挂：分享评论卡片不走 presenter 与渐变路，在此单独接玻璃；与普通气泡共用同一开关，幂等。
%group DKChatBubbleShareHooks
%hook DKChatBubbleShareView
- (void)updateWithModel:(id)model hasBackground:(BOOL)hasBackground {
    %orig;
    gDKChatBubbleDiagShareFireCount++;
    UIView *shareSelf = (UIView *)self;
    if (!gDKChatBubbleShareViews) gDKChatBubbleShareViews = [NSHashTable weakObjectsHashTable];
    if (shareSelf) [gDKChatBubbleShareViews addObject:shareSelf];
    DKChatBubbleShareSync(shareSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagShareFireCount++;
    DKChatBubbleShareSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleShareSync((UIView *)self);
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
    // 聊天文字改色：总开关 + 两侧颜色。颜色行不进备份（未选色时存值为空即原生，备份写回默认白会把浅色气泡的文字染白）。
    DKSettingsRegister(DKKeyChatBubbleTextColorEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyChatBubbleTextColorEnabled, @"聊天文字改色",
            @"对方和自己的消息文字各用一个自定义颜色；只对已选过颜色的一侧生效，未选的一侧保持原生。关闭后两边都恢复原生。");
        DKSettingsOnChange(item, ^{ DKChatBubbleRefresh(); });
        return item;
    });
    DKSettingsRegister(DKKeyChatBubbleTextColorIncoming, ^AWESettingItemModel *{
        DKColorSample *sample = [DKColorSample new];
        sample.text = @"对方发来的消息";
        AWESettingItemModel *item = DKMakeColorPicker(DKKeyChatBubbleTextColorIncoming, @"对方文字颜色", sample);
        DKSettingsOnChange(DKSettingsWithoutBackup(item), ^{ DKChatBubbleRefresh(); });
        return item;
    });
    DKSettingsRegister(DKKeyChatBubbleTextColorOutgoing, ^AWESettingItemModel *{
        DKColorSample *sample = [DKColorSample new];
        sample.text = @"自己发出的消息";
        AWESettingItemModel *item = DKMakeColorPicker(DKKeyChatBubbleTextColorOutgoing, @"自己文字颜色", sample);
        DKSettingsOnChange(DKSettingsWithoutBackup(item), ^{ DKChatBubbleRefresh(); });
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
    gDKChatBubbleDiagGradientClassFound = (NSClassFromString(@"AWEIMMessageBubbleGradientView") != nil);
    gDKChatBubbleDiagShareClassFound = (NSClassFromString(@"AWEIMCommentShareCommentBubleView") != nil);
    if (DKGlassOSAvailable()) {
        %init(DKChatBubbleHooks,
            DKChatBubbleBackgroundPresenter = NSClassFromString(@"AWEIMChatCellContentBackgroundPresenter"));
        %init(DKChatBubbleGradientHooks,
            DKChatBubbleGradientView = NSClassFromString(@"AWEIMMessageBubbleGradientView"));
        %init(DKChatBubbleShareHooks,
            DKChatBubbleShareView = NSClassFromString(@"AWEIMCommentShareCommentBubleView"));
    }
}
