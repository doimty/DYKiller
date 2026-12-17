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
#import "DKiOS26Compat.h"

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
static char kDKFeedSideRailButtonImageKey;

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

// 图标可见内容（0.7.9）：圆盘按 imageView 的 frame 算，但图标图本身常带透明边——
// 自定义图标尤其如此——可见图案只占 frame 的一部分，圆盘按 frame 算就显大，图案在
// 大圆盘里发空。按图片的不透明内容框算圆盘，圆盘才贴着可见图案。
static NSCache<UIImage *, NSValue *> *DKFeedSideRailAlphaCache(void) {
    static NSCache<UIImage *, NSValue *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 64; });
    return cache;
}

// 图片不透明内容的归一化框（0~1 坐标），alpha > 25/255 视为可见。
// 扫描按 64px 降采样做，结果按图缓存；失败时回退到整张图（即 frame 行为）。
static CGRect DKFeedSideRailOpaqueBox(UIImage *image) {
    if (!image) return CGRectNull;
    NSCache<UIImage *, NSValue *> *cache = DKFeedSideRailAlphaCache();
    NSValue *cached = [cache objectForKey:image];
    if (cached) return cached.CGRectValue;
    CGRect result = CGRectMake(0, 0, 1, 1);  // 失败回退：整张图
    CGSize size = image.size;
    if (size.width > 0 && size.height > 0) {
        const CGFloat maxSide = 64;
        CGFloat scale = MIN(1.0, maxSide / MAX(size.width, size.height));
        size_t sw = MAX(1, (size_t)round(size.width * scale));
        size_t sh = MAX(1, (size_t)round(size.height * scale));
        // 用 UIGraphics 画一遍，方向自动摆正；再读 alpha 通道扫。
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(sw, sh), NO, 1.0);
        [image drawInRect:CGRectMake(0, 0, sw, sh)];
        UIImage *rendered = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        CGImageRef cg = rendered.CGImage;
        if (cg && CGImageGetBitsPerComponent(cg) == 8 && CGImageGetBitsPerPixel(cg) == 32) {
            CGBitmapInfo info = CGImageGetBitmapInfo(cg);
            CGImageAlphaInfo alphaInfo = (CGImageAlphaInfo)(info & kCGBitmapAlphaInfoMask);
            // 只认带 alpha 的位图；无 alpha 即整图不透明，回退整图。
            NSInteger alphaOffset = -1;
            if (alphaInfo == kCGImageAlphaPremultipliedLast || alphaInfo == kCGImageAlphaLast) alphaOffset = 3;
            else if (alphaInfo == kCGImageAlphaPremultipliedFirst || alphaInfo == kCGImageAlphaFirst) alphaOffset = 0;
            if (alphaOffset >= 0) {
                CGDataProviderRef provider = CGImageGetDataProvider(cg);
                CFDataRef data = provider ? CGDataProviderCopyData(provider) : NULL;
                if (data) {
                    const unsigned char *bytes = CFDataGetBytePtr(data);
                    size_t bpr = CGImageGetBytesPerRow(cg);
                    size_t minX = sw, minY = sh, maxX = 0, maxY = 0;
                    for (size_t y = 0; y < sh; y++) {
                        const unsigned char *row = bytes + y * bpr;
                        for (size_t x = 0; x < sw; x++) {
                            if (row[x * 4 + alphaOffset] > 25) {
                                if (x < minX) minX = x;
                                if (x > maxX) maxX = x;
                                if (y < minY) minY = y;
                                if (y > maxY) maxY = y;
                            }
                        }
                    }
                    if (maxX >= minX && maxY >= minY) {
                        result = CGRectMake((CGFloat)minX / sw, (CGFloat)minY / sh,
                                            (CGFloat)(maxX - minX + 1) / sw, (CGFloat)(maxY - minY + 1) / sh);
                    }
                    CFRelease(data);
                }
            }
        }
    }
    [cache setObject:[NSValue valueWithCGRect:result] forKey:image];
    return result;
}

// 把图片的不透明框映射到 imageView 的坐标里（按 contentMode 算图的实际显示矩形）。
// 图为空或框为空时返回 CGRectNull，调用方直接跳过该目标（不做空盘）。
static CGRect DKFeedSideRailVisibleIconRect(UIImageView *icon) {
    if (!icon || !icon.image) return CGRectNull;
    CGRect bounds = icon.bounds;
    if (CGRectIsEmpty(bounds)) return CGRectNull;
    CGRect box = DKFeedSideRailOpaqueBox(icon.image);
    if (CGRectIsNull(box) || CGRectIsEmpty(box)) return CGRectNull;
    CGSize imageSize = icon.image.size;
    if (imageSize.width <= 0 || imageSize.height <= 0) return CGRectNull;
    CGRect display = bounds;
    switch (icon.contentMode) {
        case UIViewContentModeScaleAspectFit: {
            CGFloat s = MIN(CGRectGetWidth(bounds) / imageSize.width, CGRectGetHeight(bounds) / imageSize.height);
            CGSize d = CGSizeMake(imageSize.width * s, imageSize.height * s);
            display = CGRectMake(CGRectGetMidX(bounds) - d.width / 2, CGRectGetMidY(bounds) - d.height / 2, d.width, d.height);
            break;
        }
        case UIViewContentModeScaleAspectFill: {
            CGFloat s = MAX(CGRectGetWidth(bounds) / imageSize.width, CGRectGetHeight(bounds) / imageSize.height);
            CGSize d = CGSizeMake(imageSize.width * s, imageSize.height * s);
            display = CGRectMake(CGRectGetMidX(bounds) - d.width / 2, CGRectGetMidY(bounds) - d.height / 2, d.width, d.height);
            break;
        }
        case UIViewContentModeCenter:
            display = CGRectMake(CGRectGetMidX(bounds) - imageSize.width / 2, CGRectGetMidY(bounds) - imageSize.height / 2,
                                 imageSize.width, imageSize.height);
            break;
        case UIViewContentModeScaleToFill:
        case UIViewContentModeRedraw:
        default:
            display = bounds;
            break;
    }
    CGRect visible = CGRectMake(display.origin.x + box.origin.x * display.size.width,
                                display.origin.y + box.origin.y * display.size.height,
                                box.size.width * display.size.width,
                                box.size.height * display.size.height);
    return CGRectIntersection(visible, bounds);
}

// 组件里是否有一张真实图片：音乐封面没加载时不做胶囊，否则就是屏幕上那个空圈。
static BOOL DKFeedSideRailHasImage(UIView *view) {
    if (!view) return NO;
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image) return YES;
    for (UIView *sub in view.subviews) if (DKFeedSideRailHasImage(sub)) return YES;
    return NO;
}

static NSArray<DKFeedSideRailTarget *> *DKFeedSideRailCollectTargets(UIView *row) {
    NSMutableArray<DKFeedSideRailTarget *> *targets = [NSMutableArray array];

    // 点赞 / 评论 / 分享：圆盘只盖图标，数字标签在圆盘之外。
    // 圆盘按图标的可见图案算（不是 imageView 的 frame），无图的按钮不做盘。
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKFeedSideRailCollectViews(row, kDKButtonClass, buttons);
    for (UIView *button in buttons) {
        if (button.hidden || button.alpha <= 0.01) continue;
        UIImageView *icon = DKFeedSideRailButtonImage((AWEFeedVideoButton *)button);
        if (!icon || !icon.image || CGRectIsEmpty(icon.bounds)) continue;
        CGRect visibleIcon = DKFeedSideRailVisibleIconRect(icon);
        if (CGRectIsNull(visibleIcon) || CGRectIsEmpty(visibleIcon)) continue;
        CGRect iconFrame = [row convertRect:visibleIcon fromView:icon];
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
    // 音乐封面没图时不做胶囊：封面未加载的空胶囊就是屏幕上那个空圈。
    NSMutableArray<UIView *> *covers = [NSMutableArray array];
    DKFeedSideRailCollectViews(row, kDKMusicCoverClass, covers);
    for (UIView *cover in covers) {
        UIView *music = cover.superview;
        if (!music || music == row || music.hidden || music.alpha <= 0.01 || CGRectIsEmpty(music.bounds)) continue;
        if (!DKFeedSideRailHasImage(music)) continue;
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
    // 功能关掉时撤掉全部玻璃并恢复（原有行为）。功能开着时目标为空不等于行里没东西：
    // 点赞时的爆裂动画会让按钮短暂地藏起来 / 图片置空 / 尺寸归零，本轮收集不到目标，
    // 但按钮还在行里；圆盘若跟着撤掉，动画结束、图片回来后又没有新的栈布局触发，
    // 圆盘就永远丢了——0.7.10 点赞后概率性丢玻璃就是这么来的（布局恰好落在爆裂
    // 窗口里才丢，所以是概率性的）。所以只撤「源已经不在这一行里」的孤儿圆盘：
    // 源被释放（弱引用归 nil）或已移出行子树；源还在行里的短暂失联，圆盘留在上次
    // 的 frame 上等目标回来，下一轮同步再对准。
    BOOL enabled = DKFeedSideRailGlassEnabled();
    DKFeedSideRailRowState *state = objc_getAssociatedObject(row, &kDKFeedSideRailRowStateKey);
    if (!enabled) {
        if (state) {
            for (DKGlassFlexView *glass in state.discs.allValues) [glass removeFromSuperview];
            if (!row.clipsToBounds) row.clipsToBounds = state.originalClips;
            objc_setAssociatedObject(row, &kDKFeedSideRailRowStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    NSArray<DKFeedSideRailTarget *> *targets = DKFeedSideRailCollectTargets(row);
    if (!state) {
        if (targets.count == 0) return;
        state = [DKFeedSideRailRowState new];
        state.originalClips = row.clipsToBounds;
        state.discs = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(row, &kDKFeedSideRailRowStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 孤儿清理：只看源还在不在这一行，不看本轮有没有收集到目标。
    // 行内换件（旧内容被移走）时旧源不在行里，圆盘照常撤掉；点赞爆裂动画这种源还
    // 在行里的短暂失联，圆盘留着。
    for (NSValue *key in [state.discs.allKeys copy]) {
        DKGlassFlexView *glass = state.discs[key];
        UIView *source = glass.flexSourceView;
        if (!source || ![source isDescendantOfView:row]) {
            [glass removeFromSuperview];
            [state.discs removeObjectForKey:key];
        }
    }
    // 目标为空且一个圆盘也没剩下（例如取消静音的瞬态行被回收），才恢复并清掉状态。
    if (targets.count == 0 && state.discs.count == 0) {
        if (!row.clipsToBounds) row.clipsToBounds = state.originalClips;
        objc_setAssociatedObject(row, &kDKFeedSideRailRowStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    UIWindowScene *scene = row.window.windowScene;
    if (scene && ![gDKFeedSideRailScenes containsObject:scene]) {
        [gDKFeedSideRailScenes addObject:scene];
        [scene registerForTraitChanges:@[ DKTraitUserInterfaceStyleClass() ]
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
            glass.cornerConfiguration = [DKCornerConfigurationClass() capsuleConfiguration];
            state.discs[key] = glass;
        }
        if (!CGRectEqualToRect(glass.frame, target.frame)) glass.frame = target.frame;
        if (glass.flexSourceView != target.source) glass.flexSourceView = target.source;
    }
    // 所有活着的圆盘（本轮目标 + 短暂失联后留下的）都挂回行内最底层并刷新材质；
    // 宿主重建子视图时可能连同玻璃一起移除，留下的圆盘也要能挂回来。
    for (DKGlassFlexView *glass in state.discs.allValues) {
        if (glass.superview != row) [row insertSubview:glass atIndex:0];
        if (state.clear != clear || state.style != style || glass.effect == nil) {
            glass.overrideUserInterfaceStyle = style;
            UIGlassEffect *effect = [DKGlassEffectClass() effectWithStyle:
                clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
            if (clear) effect.tintColor = DKGlassTintForStyle(style);
            effect.interactive = YES;
            glass.effect = effect;
        }
    }
    state.clear = clear;
    state.style = style;
}

// 按钮换图后重同步所在行（0.7.11）：点赞态切换只触发按钮自身布局，不一定触发栈布局，
// 所以只靠栈 layoutSubviews 同步时，爆裂动画期间丢掉的圆盘、或按钮先回行、图片后
// 才填进的情况就再也回不来了。由已有的 AWEFeedVideoButton layoutSubviews 钩子调用
// （同一方法已在 DKInteractionIconHooks.xm 里 hook，Logos 同名 hook 会撞符号，
// 故不另开一组 hook，复用那一处调用点）。
// 图片没变时直接返回：按钮布局在滚动时每帧都跑，这一关把重同步的开销压到只在换图时。
void DKFeedSideRailGlassResyncButtonRow(AWEFeedVideoButton *button) {
    if (!button || !DKFeedSideRailGlassEnabled()) return;
    UIImageView *icon = button.buttonImageView ?: button.aweImageView;
    UIImage *current = icon.image;
    id last = objc_getAssociatedObject(button, &kDKFeedSideRailButtonImageKey);
    if (last == (id)current) return;
    objc_setAssociatedObject(button, &kDKFeedSideRailButtonImageKey, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *view = (UIView *)button;
    UIView *row = nil;
    for (NSInteger i = 0; i < 6 && view; i++) {
        if ([view isKindOfClass:%c(AWEBaseElementView)]) { row = view; break; }
        view = view.superview;
    }
    if (!row) return;
    AWEElementStackView *stack = nil;
    view = row.superview;
    for (NSInteger i = 0; i < 4 && view; i++) {
        if ([view isKindOfClass:%c(AWEElementStackView)]) { stack = (AWEElementStackView *)view; break; }
        view = view.superview;
    }
    if (!stack || !DKFeedSideRailIsRightStack(stack)) return;
    if (@available(iOS 26.0, *)) DKFeedSideRailSyncRow(row);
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
