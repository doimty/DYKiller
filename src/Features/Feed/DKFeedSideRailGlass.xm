//
//  DKFeedSideRailGlass.xm
//  视频右侧互动栏液态玻璃 —— 头像、点赞、评论、分享、玩同款按钮后面垫一块玻璃。
//
//  实现约束（与 DKGlassTabBar / DKTopBarGlass / DKPlaybackOverlayGlass 同源）：
//
//  · 宿主是右侧互动栈（AWEElementStackView）的行（AWEBaseElementView）：玻璃是行的子视图，
//    挂在 index 0，userInteractionEnabled = NO；行的 hidden / alpha 沿视图树继承，
//    行被隐藏或移除时玻璃跟着走。玻璃绝不放进 UIButton——AWEFeedVideoButton 本身就是
//    UIButton，AWEMusicCoverButton 也是；按钮的图标与数字始终在玻璃之上、保持原生触摸路径。
//
//  · 驱动点是元素栈的统一布局入口（DKElementStackHooks.xm）：栈 layoutSubviews 后按行的
//    最终几何同步。行内换内容时抖音不重排栈，行自身的 didAddSubview 会触发栈重排，
//    入口随即按新内容重新同步；设置改变时由 DKFeedSideRailGlassRefresh 重排已知栈。
//
//  · 圆盘只盖图标，不盖数字：点赞/评论/分享的数字标签在图标下方、圆盘之外；头像本身不透明，
//    圆盘垫在照片之后，照片缺失时才显形；玩同款/音乐组件整块做胶囊。
//
//  · 材质跟其它区域一样是单选：总开关 + 清透档两个 BOOL，清透档关即系统 Regular；
//    Clear 在深色下用 DKGlassTintForStyle 的黑色 30% 染色。interactive 恒为 YES，
//    触摸源重定向到对应按钮/组件（flexSourceView），玻璃本身不参与 hit-test。
//

#import "DouyinHeaders.h"
#import "DKFeedSideRailGlass.h"
#import "DKGlassFlexView.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>
#import <math.h>

// 依赖的抖音类名集中在此，抖音改名时只改这里。
static NSString *const kDKStackClass = @"AWEElementStackView";
static NSString *const kDKButtonClass = @"AWEFeedVideoButton";
static NSString *const kDKAvatarContainerClass = @"AWEPlayInteractionUserProfileContainerView";
static NSString *const kDKMusicCoverClass = @"AWEMusicCoverButton";
static NSString *const kDKListenFeedClass = @"AWEPlayInteractionListenFeedView";
static NSString *const kDKLeftAnchorClass = @"AWEFeedAnchorContainerView";

// 图标圆盘每侧留白。0.7.8：62pt 圆键里画 40pt 图标的 11pt 惯例搬到互动栏太大了——
// 右栏各行是抖音定好的紧凑行距（图标 + 下方计数 + 行间距），62pt 圆盘占满行高、上下
// 只剩一点空隙，计数被挤在两盘之间；改 6pt（52pt 圆盘，与音乐/玩同款胶囊同宽），
// 圆盘与计数之间留出呼吸空间，图标仍是视觉中心。
static const CGFloat kDKDiscPadding = 6.0;
// 头像圆盘每侧留白：头像本身已是圆形，只留一圈窄边。
static const CGFloat kDKAvatarPadding = 4.0;
// 音乐/玩同款胶囊每侧留白。
static const CGFloat kDKMusicPadding = 6.0;

static NSHashTable<AWEElementStackView *> *gDKFeedSideRailStacks;
static NSHashTable<UIWindowScene *> *gDKFeedSideRailScenes;
static char kDKFeedSideRailRowStateKey;

#pragma mark - 取值

static id DKFeedSideRailValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL DKFeedSideRailIsClass(UIView *view, NSString *className) {
    Class cls = NSClassFromString(className);
    return cls && [view isKindOfClass:cls];
}

static BOOL DKFeedSideRailContainsClass(UIView *view, NSString *className) {
    if (!view) return NO;
    if (DKFeedSideRailIsClass(view, className)) return YES;
    for (UIView *subview in view.subviews) {
        if (DKFeedSideRailContainsClass(subview, className)) return YES;
    }
    return NO;
}

static NSUInteger DKFeedSideRailCountClass(UIView *view, NSString *className) {
    if (!view) return 0;
    NSUInteger count = DKFeedSideRailIsClass(view, className) ? 1 : 0;
    for (UIView *subview in view.subviews) count += DKFeedSideRailCountClass(subview, className);
    return count;
}

static void DKFeedSideRailCollectViews(UIView *root, NSString *className, NSMutableArray<UIView *> *result) {
    if (!root) return;
    if (DKFeedSideRailIsClass(root, className)) [result addObject:root];
    for (UIView *subview in root.subviews) DKFeedSideRailCollectViews(subview, className, result);
}

// 与 DKInteractionAppearance 的右侧栈判据一致：只有右侧互动栈才垫玻璃，左侧昵称文案栈绝不碰。
static BOOL DKFeedSideRailIsRightStack(AWEElementStackView *stack) {
    if (!stack || !DKPlayInteractionControllerForView(stack)) return NO;
    if ([stack.accessibilityLabel isEqualToString:@"right"]) return YES;
    if (DKFeedSideRailContainsClass(stack, kDKAvatarContainerClass)) return YES;
    if (DKFeedSideRailContainsClass(stack, kDKListenFeedClass)) return YES;
    NSUInteger buttons = DKFeedSideRailCountClass(stack, kDKButtonClass);
    BOOL hasLeftAnchor = DKFeedSideRailContainsClass(stack, kDKLeftAnchorClass);
    return buttons >= 2 && !hasLeftAnchor;
}

#pragma mark - 目标

@interface DKFeedSideRailTarget : NSObject
@property (nonatomic, weak) UIView *source;  // 触摸源：按钮 / 头像容器 / 音乐组件
@property (nonatomic) CGRect frame;          // 圆盘/胶囊在行坐标里的 frame
@end
@implementation DKFeedSideRailTarget
@end

// 按钮图标：优先 KVC 取 buttonImageView / aweImageView，取不到时用第一个 UIImageView。
static UIImageView *DKFeedSideRailButtonImage(AWEFeedVideoButton *button) {
    id image = DKFeedSideRailValue(button, @"buttonImageView");
    if ([image isKindOfClass:UIImageView.class]) return image;
    image = DKFeedSideRailValue(button, @"aweImageView");
    if ([image isKindOfClass:UIImageView.class]) return image;
    NSMutableArray<UIView *> *images = [NSMutableArray array];
    DKFeedSideRailCollectViews((UIView *)button, @"UIImageView", images);
    return (UIImageView *)images.firstObject;
}

// 以内容为中心取正方形：图标不是正方形时按长边取圆盘直径。
static CGRect DKFeedSideRailDiscFrame(CGRect content, CGFloat padding) {
    CGFloat side = MAX(CGRectGetWidth(content), CGRectGetHeight(content)) + padding * 2.0;
    CGPoint center = CGPointMake(CGRectGetMidX(content), CGRectGetMidY(content));
    return CGRectMake(center.x - side / 2.0, center.y - side / 2.0, side, side);
}

static NSArray<DKFeedSideRailTarget *> *DKFeedSideRailCollectTargets(UIView *row) {
    NSMutableArray<DKFeedSideRailTarget *> *targets = [NSMutableArray array];

    // 点赞 / 评论 / 分享：圆盘只盖图标，数字标签在圆盘之外。
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKFeedSideRailCollectViews(row, kDKButtonClass, buttons);
    for (UIView *button in buttons) {
        if (button.hidden || button.alpha <= 0.01) continue;
        UIImageView *icon = DKFeedSideRailButtonImage((AWEFeedVideoButton *)button);
        if (!icon || CGRectIsEmpty(icon.bounds)) continue;
        CGRect iconFrame = [row convertRect:icon.bounds fromView:icon];
        if (CGRectIsEmpty(iconFrame) || !isfinite(iconFrame.origin.x) || !isfinite(iconFrame.origin.y)) continue;
        DKFeedSideRailTarget *target = [DKFeedSideRailTarget new];
        target.source = button;
        target.frame = DKFeedSideRailDiscFrame(iconFrame, kDKDiscPadding);
        [targets addObject:target];
    }

    // 头像：圆盘垫在照片之后，照片不透明时看不见，缺失时才显形。
    NSMutableArray<UIView *> *avatars = [NSMutableArray array];
    DKFeedSideRailCollectViews(row, kDKAvatarContainerClass, avatars);
    for (UIView *avatar in avatars) {
        if (avatar.hidden || avatar.alpha <= 0.01) continue;
        UIView *pic = DKFeedSideRailValue(avatar, @"avatarPicView");
        if (![pic isKindOfClass:UIView.class] || CGRectIsEmpty(pic.bounds)) pic = avatar;
        CGRect picFrame = [row convertRect:pic.bounds fromView:pic];
        if (CGRectIsEmpty(picFrame) || !isfinite(picFrame.origin.x) || !isfinite(picFrame.origin.y)) continue;
        DKFeedSideRailTarget *target = [DKFeedSideRailTarget new];
        target.source = avatar;
        target.frame = DKFeedSideRailDiscFrame(picFrame, kDKAvatarPadding);
        [targets addObject:target];
    }

    // 玩同款 / 音乐组件：整块做胶囊，不强制正方形。
    NSMutableArray<UIView *> *covers = [NSMutableArray array];
    DKFeedSideRailCollectViews(row, kDKMusicCoverClass, covers);
    for (UIView *cover in covers) {
        UIView *music = cover.superview;
        if (!music || music == row || music.hidden || music.alpha <= 0.01 || CGRectIsEmpty(music.bounds)) continue;
        CGRect musicFrame = [row convertRect:music.bounds fromView:music];
        if (CGRectIsEmpty(musicFrame) || !isfinite(musicFrame.origin.x) || !isfinite(musicFrame.origin.y)) continue;
        DKFeedSideRailTarget *target = [DKFeedSideRailTarget new];
        target.source = music;
        target.frame = CGRectInset(musicFrame, -kDKMusicPadding, -kDKMusicPadding);
        [targets addObject:target];
    }

    return targets;
}

#pragma mark - 同步

@interface DKFeedSideRailRowState : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSValue *, DKGlassFlexView *> *discs;
@property (nonatomic) BOOL originalClips;
@property (nonatomic) BOOL clear;
@property (nonatomic) UIUserInterfaceStyle style;
@end
@implementation DKFeedSideRailRowState
@end

static void DKFeedSideRailSyncRow(UIView *row) API_AVAILABLE(ios(26.0)) {
    // 取消静音按钮是冷启动的瞬态行：它没有对应的圆盘目标，目标收集自然为空，
    // 下面走 targets 为空的分支把旧玻璃撤掉；不要在这里提前返回，否则旧玻璃留得住。
    BOOL enabled = DKFeedSideRailGlassEnabled();
    DKFeedSideRailRowState *state = objc_getAssociatedObject(row, &kDKFeedSideRailRowStateKey);
    NSArray<DKFeedSideRailTarget *> *targets = enabled ? DKFeedSideRailCollectTargets(row) : @[];
    if (targets.count == 0) {
        if (state) {
            for (DKGlassFlexView *glass in state.discs.allValues) [glass removeFromSuperview];
            if (!row.clipsToBounds) row.clipsToBounds = state.originalClips;
            objc_setAssociatedObject(row, &kDKFeedSideRailRowStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!state) {
        state = [DKFeedSideRailRowState new];
        state.originalClips = row.clipsToBounds;
        state.discs = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(row, &kDKFeedSideRailRowStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 目标换了内容（行内换件）时，旧圆盘随旧目标一起撤掉。
    NSMutableSet<NSValue *> *alive = [NSMutableSet set];
    for (DKFeedSideRailTarget *target in targets) {
        [alive addObject:[NSValue valueWithNonretainedObject:target.source]];
    }
    for (NSValue *key in state.discs.allKeys) {
        if (![alive containsObject:key]) {
            [state.discs[key] removeFromSuperview];
            [state.discs removeObjectForKey:key];
        }
    }
    UIWindowScene *scene = row.window.windowScene;
    if (scene && ![gDKFeedSideRailScenes containsObject:scene]) {
        [gDKFeedSideRailScenes addObject:scene];
        [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                          withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
            DKFeedSideRailGlassRefresh();
        }];
    }
    UIUserInterfaceStyle style = scene ? scene.traitCollection.userInterfaceStyle : UIUserInterfaceStyleDark;
    BOOL clear = DKPrefBool(DKKeyFeedSideRailGlassClear);
    row.clipsToBounds = NO;
    for (DKFeedSideRailTarget *target in targets) {
        NSValue *key = [NSValue valueWithNonretainedObject:target.source];
        DKGlassFlexView *glass = state.discs[key];
        if (!glass) {
            glass = [[DKGlassFlexView alloc] initWithFrame:target.frame];
            glass.userInteractionEnabled = NO;
            glass.flexSourceView = target.source;
            glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            state.discs[key] = glass;
        }
        // 宿主重建子视图时可能连同玻璃一起移除，玻璃始终挂回行内最底层。
        if (glass.superview != row) [row insertSubview:glass atIndex:0];
        if (!CGRectEqualToRect(glass.frame, target.frame)) glass.frame = target.frame;
        if (glass.flexSourceView != target.source) glass.flexSourceView = target.source;
        if (state.clear != clear || state.style != style || glass.effect == nil) {
            glass.overrideUserInterfaceStyle = style;
            UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
                clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
            if (clear) effect.tintColor = DKGlassTintForStyle(style);
            effect.interactive = YES;
            glass.effect = effect;
        }
    }
    state.clear = clear;
    state.style = style;
}

#pragma mark - 入口

BOOL DKFeedSideRailGlassEnabled(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyFeedSideRailGlass);
}

void DKFeedSideRailGlassApplyStack(AWEElementStackView *stack) {
    if (!DKFeedSideRailIsRightStack(stack)) return;
    if (!gDKFeedSideRailStacks) gDKFeedSideRailStacks = [NSHashTable weakObjectsHashTable];
    [gDKFeedSideRailStacks addObject:stack];
    if (@available(iOS 26.0, *)) {
        for (UIView *row in stack.arrangedSubviews) {
            DKFeedSideRailSyncRow(row);
        }
    }
}

void DKFeedSideRailGlassRefresh(void) {
    if (!DKGlassOSAvailable()) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKFeedSideRailGlassRefresh(); });
        return;
    }
    for (AWEElementStackView *stack in gDKFeedSideRailStacks.allObjects) {
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
    }
}

#pragma mark - 设置项注册

%ctor {
    gDKFeedSideRailScenes = [NSHashTable weakObjectsHashTable];
    DKSettingsRegister(DKKeyFeedSideRailGlass, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeGlassChoice(DKKeyFeedSideRailGlass, DKKeyFeedSideRailGlassClear, @"右侧互动栏液态玻璃", ^{
            DKFeedSideRailGlassRefresh();
        });
        return DKSettingsWithInfo(item,
            @"视频右侧的点赞、评论、分享、头像与玩同款按钮后面垫一块液态玻璃：图标按钮为圆形，玩同款为胶囊；"
            @"数字仍在圆盘之外。模糊玻璃使用系统 Regular；清透玻璃显示更多背后视频细节。");
    });
}
