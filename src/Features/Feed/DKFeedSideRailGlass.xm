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
#import <objc/message.h>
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
// 0.7.12：按钮圆盘统一直径。原来按每张图的不透明框 + 留白算，换图（点赞/取消、自定义图标
// 两态图案大小不同）圆盘就忽大忽小，点赞图案大的话圆盘也比评论/收藏/分享大。
// 0.7.12 真机反馈 52pt 挡住计数，改 44pt，并按下方计数文字的位置封顶；圆心取图标视图中心，
// 不随图案内容漂移。
static const CGFloat kDKDiscDiameter = 44.0;
// 圆盘离下方计数文字至少留这么多；放不下时整行一起缩小（保持各按钮同大）。
static const CGFloat kDKDiscLabelGap = 2.0;
static const CGFloat kDKDiscMinDiameter = 30.0;
// 头像圆盘每侧留白：头像本身已是圆形，只留一圈窄边。
static const CGFloat kDKAvatarPadding = 4.0;
// 音乐/玩同款胶囊每侧留白。
static const CGFloat kDKMusicPadding = 6.0;

static NSHashTable<AWEElementStackView *> *gDKFeedSideRailStacks;
static NSHashTable<UIWindowScene *> *gDKFeedSideRailScenes;
static char kDKFeedSideRailRowStateKey;
static char kDKFeedSideRailButtonImageKey;

#pragma mark - 取值

// 0.7.12：先 respondsToSelector 再取值，不再靠抛异常兜底——ObjC 异常很贵，这里在滑动热路径上。
// 40.9.0 二进制已证实 buttonImageView / aweImageView / avatarPicView 都是 getter。
static id DKFeedSideRailValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    SEL getter = NSSelectorFromString(key);
    if (![object respondsToSelector:getter]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, getter);
}

// 类名 → Class 缓存（主线程使用）：原来每个节点都 NSClassFromString 一次。
static Class DKFeedSideRailClass(NSString *className) {
    static NSMutableDictionary<NSString *, id> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    id cls = cache[className];
    if (!cls) {
        Class found = NSClassFromString(className);
        cls = found ? (id)found : (id)NSNull.null;
        cache[className] = cls;
    }
    return cls == (id)NSNull.null ? Nil : (Class)cls;
}

static BOOL DKFeedSideRailIsClass(UIView *view, NSString *className) {
    Class cls = DKFeedSideRailClass(className);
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
static char kDKFeedSideRailRightStackKey;
static BOOL DKFeedSideRailIsRightStack(AWEElementStackView *stack) {
    if (!stack) return NO;
    // 0.7.12：左右栈不会互换，判定为右侧后缓存在栈上；只缓存「是」，否则栈还没填满时会被误判成「否」锁死。
    if (objc_getAssociatedObject(stack, &kDKFeedSideRailRightStackKey)) return YES;
    if (!DKPlayInteractionControllerForView(stack)) return NO;
    BOOL right = NO;
    if ([stack.accessibilityLabel isEqualToString:@"right"]) right = YES;
    else if (DKFeedSideRailContainsClass(stack, kDKAvatarContainerClass)) right = YES;
    else if (DKFeedSideRailContainsClass(stack, kDKListenFeedClass)) right = YES;
    else {
        NSUInteger buttons = DKFeedSideRailCountClass(stack, kDKButtonClass);
        right = buttons >= 2 && !DKFeedSideRailContainsClass(stack, kDKLeftAnchorClass);
    }
    if (right) objc_setAssociatedObject(stack, &kDKFeedSideRailRightStackKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return right;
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
        // 0.7.12：自建 RGBA premultipliedLast 位图直接读内存——格式确定，不用再猜 alphaInfo，
        // 也省掉 UIGraphicsBeginImageContext（已废弃）与 CGDataProviderCopyData 的整图拷贝。
        size_t bpr = sw * 4;
        unsigned char *bytes = (unsigned char *)calloc(sh, bpr);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = bytes && space ? CGBitmapContextCreate(bytes, sw, sh, 8, bpr, space,
                                                                  kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
        if (ctx) {
            // UIKit 画法自动摆正方向：翻转到 UIKit 坐标系再 drawInRect。
            UIGraphicsPushContext(ctx);
            CGContextTranslateCTM(ctx, 0, sh);
            CGContextScaleCTM(ctx, 1, -1);
            [image drawInRect:CGRectMake(0, 0, sw, sh)];
            UIGraphicsPopContext();
            size_t minX = sw, minY = sh, maxX = 0, maxY = 0;
            BOOL any = NO;
            for (size_t y = 0; y < sh; y++) {
                const unsigned char *row = bytes + y * bpr;
                for (size_t x = 0; x < sw; x++) {
                    if (row[x * 4 + 3] > 25) {
                        any = YES;
                        if (x < minX) minX = x;
                        if (x > maxX) maxX = x;
                        if (y < minY) minY = y;
                        if (y > maxY) maxY = y;
                    }
                }
            }
            // 翻转后第 0 行是图片顶部（UIKit 坐标），归一化框可直接用。
            if (any) {
                result = CGRectMake((CGFloat)minX / sw, (CGFloat)minY / sh,
                                    (CGFloat)(maxX - minX + 1) / sw, (CGFloat)(maxY - minY + 1) / sh);
            }
            CGContextRelease(ctx);
        }
        if (space) CGColorSpaceRelease(space);
        free(bytes);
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

// 0.7.12：一次遍历同时分拣按钮 / 头像 / 音乐封面（原来对同一行遍历三遍）。
static void DKFeedSideRailSortViews(UIView *root, NSMutableArray<UIView *> *buttons,
                                    NSMutableArray<UIView *> *avatars, NSMutableArray<UIView *> *covers) {
    if (!root) return;
    if (DKFeedSideRailIsClass(root, kDKButtonClass)) [buttons addObject:root];
    else if (DKFeedSideRailIsClass(root, kDKAvatarContainerClass)) [avatars addObject:root];
    else if (DKFeedSideRailIsClass(root, kDKMusicCoverClass)) [covers addObject:root];
    for (UIView *subview in root.subviews) DKFeedSideRailSortViews(subview, buttons, avatars, covers);
}

// 按钮下方计数文字的顶边（row 坐标）；找不到返回 INFINITY。只看图标中心以下、有字的可见 UILabel。
static CGFloat DKFeedSideRailCountLabelTop(UIView *button, UIView *row, CGFloat iconCenterY) {
    CGFloat top = INFINITY;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:button];
    NSUInteger guard = 0;
    while (stack.count && guard++ < 64) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if (v.hidden || v.alpha <= 0.01) continue;
        if ([v isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)v;
            if (label.text.length && !CGRectIsEmpty(label.bounds)) {
                CGRect f = [row convertRect:label.bounds fromView:label];
                if (isfinite(f.origin.y) && CGRectGetMinY(f) > iconCenterY && CGRectGetMinY(f) < top) top = CGRectGetMinY(f);
            }
            continue;
        }
        [stack addObjectsFromArray:v.subviews];
    }
    return top;
}

static NSArray<DKFeedSideRailTarget *> *DKFeedSideRailCollectTargets(UIView *row) {
    NSMutableArray<DKFeedSideRailTarget *> *targets = [NSMutableArray array];
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    NSMutableArray<UIView *> *avatars = [NSMutableArray array];
    NSMutableArray<UIView *> *covers = [NSMutableArray array];
    DKFeedSideRailSortViews(row, buttons, avatars, covers);

    // 点赞 / 评论 / 收藏 / 分享：圆盘只盖图标，数字标签在圆盘之外。
    // 0.7.12：所有按钮同一直径、圆心取图标视图中心（含爆裂动画的缩放：中心点不受缩放影响），
    // 不再按图案的不透明框——那会让圆盘随换图忽大忽小、各按钮大小不一。无图的按钮仍不做盘。
    NSMutableArray<UIView *> *discButtons = [NSMutableArray array];
    NSMutableArray<NSValue *> *discCenters = [NSMutableArray array];
    CGFloat diameter = kDKDiscDiameter;
    for (UIView *button in buttons) {
        if (button.hidden || button.alpha <= 0.01) continue;
        UIImageView *icon = DKFeedSideRailButtonImage((AWEFeedVideoButton *)button);
        if (!icon || !icon.image || CGRectIsEmpty(icon.bounds)) continue;
        CGPoint center = [row convertPoint:CGPointMake(CGRectGetMidX(icon.bounds), CGRectGetMidY(icon.bounds)) fromView:icon];
        if (!isfinite(center.x) || !isfinite(center.y)) continue;
        CGFloat labelTop = DKFeedSideRailCountLabelTop(button, row, center.y);
        if (isfinite(labelTop)) {
            CGFloat allowed = (labelTop - kDKDiscLabelGap - center.y) * 2.0;
            if (allowed < diameter) diameter = allowed;
        }
        [discButtons addObject:button];
        [discCenters addObject:[NSValue valueWithCGPoint:center]];
    }
    diameter = MAX(kDKDiscMinDiameter, round(diameter));
    for (NSUInteger i = 0; i < discButtons.count; i++) {
        CGPoint center = discCenters[i].CGPointValue;
        DKFeedSideRailTarget *target = [DKFeedSideRailTarget new];
        target.source = discButtons[i];
        target.frame = CGRectMake(round(center.x - diameter / 2.0), round(center.y - diameter / 2.0), diameter, diameter);
        [targets addObject:target];
    }

    // 头像：圆盘垫在照片之后，照片不透明时看不见，缺失时才显形。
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

static void DKFeedSideRailSyncRow(UIView *row) API_AVAILABLE(ios(26.0));
static char kDKFeedSideRailResyncPendingKey;

// 有圆盘暂时没对上目标时，0.4s 后再同步一次该行（每行同时只排一次）。
// 爆裂动画、按钮先回行图片后到这类「宿主不再触发任何布局」的情况由它兜底。
static char kDKFeedSideRailResyncTriesKey;
// 按钮被真正隐藏时目标一直缺着，最多连补 3 次（约 1.2s，覆盖爆裂动画），之后等宿主布局。
static const NSInteger kDKFeedSideRailResyncMaxTries = 3;

static void DKFeedSideRailResetResyncTries(UIView *row) {
    if (objc_getAssociatedObject(row, &kDKFeedSideRailResyncTriesKey)) {
        objc_setAssociatedObject(row, &kDKFeedSideRailResyncTriesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKFeedSideRailScheduleResync(UIView *row) {
    if (objc_getAssociatedObject(row, &kDKFeedSideRailResyncPendingKey)) return;
    NSInteger tries = [objc_getAssociatedObject(row, &kDKFeedSideRailResyncTriesKey) integerValue];
    if (tries >= kDKFeedSideRailResyncMaxTries) return;
    objc_setAssociatedObject(row, &kDKFeedSideRailResyncTriesKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(row, &kDKFeedSideRailResyncPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakRow = row;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongRow = weakRow;
        if (!strongRow) return;
        objc_setAssociatedObject(strongRow, &kDKFeedSideRailResyncPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!strongRow.window) return;  // 已滑出屏幕：等下次上屏的栈布局
        if (@available(iOS 26.0, *)) DKFeedSideRailSyncRow(strongRow);
    });
}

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
    // 0.7.12：源还在行里但已被藏起（关闭评论的视频、被藏起的分享按钮）的圆盘改为隐藏，
    // 不再留一块空玻璃；对象保留，目标回来时重新显示。没对上目标时补延迟同步，不依赖宿主再触发布局。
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
        [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                          withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
            DKFeedSideRailGlassRefresh();
        }];
    }
    UIUserInterfaceStyle style = scene ? scene.traitCollection.userInterfaceStyle : UIUserInterfaceStyleDark;
    BOOL clear = DKPrefBool(DKKeyFeedSideRailGlassClear);
    row.clipsToBounds = NO;
    NSMutableSet<NSValue *> *hit = [NSMutableSet setWithCapacity:targets.count];
    for (DKFeedSideRailTarget *target in targets) {
        NSValue *key = [NSValue valueWithNonretainedObject:target.source];
        [hit addObject:key];
        DKGlassFlexView *glass = state.discs[key];
        if (!glass) {
            glass = [[DKGlassFlexView alloc] initWithFrame:target.frame];
            glass.userInteractionEnabled = NO;
            glass.flexSourceView = target.source;
            glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            state.discs[key] = glass;
        }
        if (!CGRectEqualToRect(glass.frame, target.frame)) glass.frame = target.frame;
        if (glass.flexSourceView != target.source) glass.flexSourceView = target.source;
    }
    // 所有活着的圆盘（本轮目标 + 短暂失联后留下的）都挂回行内最底层并刷新材质；
    // 宿主重建子视图时可能连同玻璃一起移除，留下的圆盘也要能挂回来。
    BOOL missing = NO;
    for (NSValue *key in state.discs) {
        DKGlassFlexView *glass = state.discs[key];
        BOOL present = [hit containsObject:key];
        if (!present) missing = YES;
        // 没对上目标时：源本身被藏起（hidden / 透明）就跟着藏；源还看得见、只是图片置空或
        // 尺寸归零的短暂失联，圆盘留在原位，避免爆裂动画期间圆盘闪一下。
        UIView *source = glass.flexSourceView;
        BOOL sourceVisible = source && !source.hidden && source.alpha > 0.01;
        BOOL show = present || sourceVisible;
        if (glass.hidden == show) glass.hidden = !show;
    }
    if (missing) DKFeedSideRailScheduleResync(row);
    else DKFeedSideRailResetResyncTries(row);
    for (DKGlassFlexView *glass in state.discs.allValues) {
        if (glass.superview != row) [row insertSubview:glass atIndex:0];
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

// 按钮换图后重同步所在行（0.7.11）：点赞态切换只触发按钮自身布局，不一定触发栈布局，
// 所以只靠栈 layoutSubviews 同步时，爆裂动画期间丢掉的圆盘、或按钮先回行、图片后
// 才填进的情况就再也回不来了。由已有的 AWEFeedVideoButton layoutSubviews 钩子调用
// （同一方法已在 DKInteractionIconHooks.xm 里 hook，Logos 同名 hook 会撞符号，
// 故不另开一组 hook，复用那一处调用点）。
// 图片没变时直接返回：按钮布局在滚动时每帧都跑，这一关把重同步的开销压到只在换图时。
// 0.7.12：过滤键从「图片指针」改成「图片指针 + 图标尺寸」，并且只有本轮确实对准了圆盘才记下。
// 原来换图那一帧 icon 往往还没尺寸（尺寸要等容器布局排出），收集被跳过、键却已记下，
// 之后尺寸到位而图片不变，这里直接返回，圆盘就一直没有。取图标也改用和收集同一个 helper。
@interface DKFeedSideRailButtonMark : NSObject
@property (nonatomic, weak) UIImage *image;
@property (nonatomic) CGSize size;
@end
@implementation DKFeedSideRailButtonMark
@end

void DKFeedSideRailGlassResyncButtonRow(AWEFeedVideoButton *button) {
    if (!button || !NSThread.isMainThread || !DKFeedSideRailGlassEnabled()) return;
    UIImageView *icon = DKFeedSideRailButtonImage(button);
    UIImage *current = icon.image;
    CGSize size = icon.bounds.size;
    DKFeedSideRailButtonMark *mark = objc_getAssociatedObject(button, &kDKFeedSideRailButtonImageKey);
    if (mark && mark.image == current && CGSizeEqualToSize(mark.size, size)) return;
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
    // 只有图和尺寸都齐了才记下，否则下次布局再试。
    if (current && size.width > 0 && size.height > 0) {
        if (!mark) {
            mark = [DKFeedSideRailButtonMark new];
            objc_setAssociatedObject(button, &kDKFeedSideRailButtonImageKey, mark, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        mark.image = current;
        mark.size = size;
    }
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
