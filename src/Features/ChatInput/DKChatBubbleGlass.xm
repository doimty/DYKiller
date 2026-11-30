//
//  DKChatBubbleGlass.xm
//  DYKiller
//
//  聊天消息液态气泡：消息内容背景（AWEIMChatCellContentBackgroundPresenter 管的那块底色）
//  改用液态玻璃材质。图片气泡（UIImageView 自带气泡图）与无底色内容不做玻璃，只保留原生样子，
//  避免玻璃盖住气泡图或给系统提示加一层多余材质。
//  不按类名猜：气泡容器里凡是带不透明底色、又不是图片/文字/视频载体的子视图（引用区内层、
//  卡片内层等不管叫什么类），一律清底色+阴影，让容器玻璃透出来；开关关掉或视图复用时仓库逐项还原。
//  独立卡片（分享评论卡及其类族）另有卡片同步：清卡片自身与内层底色、玻璃放父容器第 0 层，
//  只在聊天视图里生效（按所属控制器判定，找不到控制器时放行）；类在当前抖音版本里不存在时该组不生效。
//  玻璃材质档位跟随输入区玻璃的档位开关（DKKeyChatInputGlassClear）；同一容器里已有别路放的玻璃时不再叠一层。
//  底色、圆角与玻璃槽位由挂在气泡视图上的 DKChatGlassStore 管理，关闭功能或视图复用时逐项还原。
//  头文件证据（抖音 40.9.0 解密包，AwemeCore）：
//   - AWEIMChatCellContentBackgroundPresenter -updateView:withContext:（v32@0:8@16@24），
//     首参即内容背景视图；+chatBackgroundColorWithContext: 说明气泡底是纯色而非贴图。
//   - 圆角读自视图 layer.cornerRadius，读不到时退回 18pt；玻璃是非交互的（内容触摸不受影响），
//     且跟随气泡尺寸（autoresizing），presenter 不再调 updateView 时尺寸变化也不留旧框。
//

#import "DKChatGlassStore.h"
#import "DKGlassFlexView.h"
#import "DKColorHex.h"
#import "DKColorScheme.h"
#import "DKDebugInspector.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSHashTable *gDKChatBubbleViews;
static NSHashTable *gDKChatBubbleShareViews;
static NSHashTable *gDKChatBubbleCardViews;
static NSHashTable *gDKChatBubbleAudioViews;
static NSHashTable *gDKChatBubbleGiphyViews;

// 诊断状态：只记录、不改变同步逻辑；导出时随诊断包一起发出来。
static BOOL gDKChatBubbleDiagClassFound;
static NSUInteger gDKChatBubbleDiagFireCount;
static BOOL gDKChatBubbleDiagGradientClassFound;
static NSUInteger gDKChatBubbleDiagGradientFireCount;
static BOOL gDKChatBubbleDiagShareClassFound;
static NSUInteger gDKChatBubbleDiagShareFireCount;
static NSString *gDKChatBubbleDiagShareLastReason;
static NSUInteger gDKChatBubbleDiagCardFireCount;
static NSString *gDKChatBubbleDiagCardLastReason;
static NSUInteger gDKChatBubbleDiagAudioFireCount;
static NSString *gDKChatBubbleDiagAudioLastReason;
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

// 只在聊天视图里生效：按响应链找到所属控制器，是消息列表或消息基类控制器才算；
// 找不到控制器时放行（保持旧行为），找到的不是聊天控制器时跳过。
static BOOL DKChatBubbleIsChatView(UIView *view) {
    UIResponder *r = view;
    while (r) {
        if ([r isKindOfClass:UIViewController.class]) {
            Class listClass = NSClassFromString(@"AWEIMMessageListViewController");
            Class baseClass = NSClassFromString(@"AWEIMMessageBaseViewController");
            // 顶部悬浮提示容器也算：反诈提示条等就挂在这个容器里（树上已证实），它是聊天页内的悬浮层，不是别的页面。
            Class tipsClass = NSClassFromString(@"IESIMConversationSwiftImpl.IESIMMultiTopFloatingTipsContainerViewController");
            if ((listClass && [r isKindOfClass:listClass]) || (baseClass && [r isKindOfClass:baseClass]) ||
                (tipsClass && [r isKindOfClass:tipsClass])) return YES;
            return NO;
        }
        r = r.nextResponder;
    }
    return YES;
}

// 通用不透明底色清除：不按类名猜，凡是带不透明底色、又不是图片/文字/视频载体的子视图都清。
// 仓库的清底色只在首次记录原始值，重复清同一视图不会把已清掉的透明色记成恢复值；开关关掉或复用时逐项还原。
static void DKChatBubbleClearOpaqueBackings(DKChatGlassStore *store, UIView *root, NSInteger depth) {
    if (!store || !root || depth <= 0) return;
    Class textKitClass = NSClassFromString(@"IESIMTextKitLabel");
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:DKGlassFlexView.class]) continue;
        if ([sub isKindOfClass:UIImageView.class]) continue;
        if ([sub isKindOfClass:UILabel.class]) continue;
        if (textKitClass && [sub isKindOfClass:textKitClass]) continue;
        if (sub.layer.contents) continue;
        UIColor *bg = sub.backgroundColor;
        if (bg && CGColorGetAlpha(bg.CGColor) > 0.9) {
            [store clearBackingOfView:sub];
            [store clearShadowOfView:sub];
        }
        DKChatBubbleClearOpaqueBackings(store, sub, depth - 1);
    }
}

// 同一容器里已有玻璃时不再叠一层：是自己槽位的玻璃就走正常流程（进本轮保留集并刷新 frame），
// 是别路的玻璃、且与本轮要盖的区域基本重合（同一块地方两条路都盖），就复用它、只刷新 frame；
// 是别路的玻璃但区域不重合（同一容器里多行各有各的玻璃），不动它，另放一层；都没有才新放一层。
static UIVisualEffectView *DKChatBubblePlaceGlassOnce(DKChatGlassStore *store, UIView *source, UIView *carrier,
                                                     CGRect frame, CGFloat radius) {
    CGFloat area = CGRectGetWidth(frame) * CGRectGetHeight(frame);
    for (UIView *sub in carrier.subviews) {
        if ([sub isKindOfClass:DKGlassFlexView.class]) {
            DKGlassFlexView *flex = (DKGlassFlexView *)sub;
            if (flex.flexSourceView == source) break;
            CGRect inter = CGRectIntersection(sub.frame, frame);
            CGFloat interArea = CGRectGetWidth(inter) * CGRectGetHeight(inter);
            if (area > 0 && interArea > area * 0.5) {
                if (!CGRectEqualToRect(sub.frame, frame)) sub.frame = frame;
                return (UIVisualEffectView *)sub;
            }
        }
    }
    UIVisualEffectView *glass = [store placeGlassFor:source in:carrier frame:frame
                                               shape:DKChatGlassShapeRounded radius:radius
                                         interactive:NO tint:nil];
    if (glass) glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    return glass;
}

// 聊天文字改色要覆盖的标签：消息文字（IESIMTextKitLabel）+ 容器里的普通 UILabel（引用区文字等；时间戳在容器外，不受影响）。
// 只在渐变气泡分支用：渐变视图在场即是真消息气泡，非气泡分支保持只找消息文字，避免改到系统提示类标签。
// 语音条子树跳过：时长、图标、波纹由语音同步单独负责，避免两个仓库同时记同一视图。
static void DKChatBubbleCollectLabels(UIView *view, NSInteger depth, NSMutableArray *out) {
    if (!view || depth <= 0 || !out) return;
    Class audioClass = NSClassFromString(@"AWEIMAudioContentView");
    if (audioClass && [view isKindOfClass:audioClass]) return;
    Class textKitClass = NSClassFromString(@"IESIMTextKitLabel");
    Class yyClass = NSClassFromString(@"YYLabel");
    if ((textKitClass && [view isKindOfClass:textKitClass]) || [view isKindOfClass:UILabel.class] ||
        (yyClass && [view isKindOfClass:yyClass])) {
        [out addObject:view];
    } else {
        for (UIView *sub in view.subviews) DKChatBubbleCollectLabels(sub, depth - 1, out);
    }
}

// 语音条内部元素：时长与转写是 UILabel，播放图标是 UIImageView，波纹是 AWEIMShapeView（CAShapeLayer）。
static void DKChatBubbleCollectVoiceElements(UIView *view, NSInteger depth, NSMutableArray *labels,
                                             NSMutableArray *images, NSMutableArray *shapes) {
    if (!view || depth <= 0) return;
    Class textKitClass = NSClassFromString(@"IESIMTextKitLabel");
    Class yyClass = NSClassFromString(@"YYLabel");
    if ([view isKindOfClass:UILabel.class] ||
        (textKitClass && [view isKindOfClass:textKitClass]) ||
        (yyClass && [view isKindOfClass:yyClass])) {
        if (labels) [labels addObject:view];
    } else if ([view isKindOfClass:UIImageView.class]) {
        if (images) [images addObject:view];
    } else {
        Class shapeClass = NSClassFromString(@"AWEIMShapeView");
        if (shapeClass && [view isKindOfClass:shapeClass] && shapes) [shapes addObject:view];
    }
    for (UIView *sub in view.subviews) DKChatBubbleCollectVoiceElements(sub, depth - 1, labels, images, shapes);
}

// 语音条同步：播放图标与波纹不是文字，文字改色动不到它们；这里把它们也接进文字色跟随，
// 图标转模板图着色、波纹填充与描边都按该侧文字色。纯语音条、带文字语音条、引用里的语音条都走这里，
// 不依赖气泡容器结构；开关关掉或复用时仓库逐项还原。
static void DKChatBubbleAudioSync(UIView *audioView) {
    if (@available(iOS 26.0, *)) {
        if (!audioView) { gDKChatBubbleDiagAudioLastReason = @"nil-view"; return; }
        if (CGRectIsEmpty(audioView.bounds)) { gDKChatBubbleDiagAudioLastReason = @"empty-bounds"; return; }
        if (!DKChatBubbleIsChatView(audioView)) { gDKChatBubbleDiagAudioLastReason = @"not-chat-view"; return; }
        UIColor *textColor = DKChatBubbleTextColorForSide(audioView);
        if (!textColor) {
            [DKChatGlassStore removeStoreForOwner:audioView];
            gDKChatBubbleDiagAudioLastReason = @"text-off";
            return;
        }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:audioView create:YES];
        if (!store || store.syncing) { gDKChatBubbleDiagAudioLastReason = @"no-store-or-syncing"; return; }
        [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:audioView.traitCollection.userInterfaceStyle];
        NSMutableArray *labels = [NSMutableArray array];
        NSMutableArray *images = [NSMutableArray array];
        NSMutableArray *shapes = [NSMutableArray array];
        DKChatBubbleCollectVoiceElements(audioView, 4, labels, images, shapes);
        for (id label in labels) [store setTextColor:textColor forLabel:label];
        for (UIImageView *imageView in images) [store setIconTemplateTint:textColor forImageView:imageView];
        for (UIView *shapeView in shapes) {
            if ([shapeView.layer isKindOfClass:CAShapeLayer.class]) {
                [store setShapeColor:textColor forShapeLayer:(CAShapeLayer *)shapeView.layer];
            }
        }
        [store end];
        gDKChatBubbleDiagAudioLastReason = @"audio-ok";
    } else {
        gDKChatBubbleDiagAudioLastReason = @"not-ios26";
    }
}

// 内联引用行（0.7.9）：引用文字是气泡容器外的独立行——普通 AWEIMGestureView + UILabel，
// 挂在气泡容器的兄弟位置，不属于 10 个引用卡片类，气泡同步的标签收集（只搜容器内）
// 与卡片 pill 分支（只认卡片类）都够不着它；0.7.8 漏了它，引用一直留白字。
// 真机树已证实：41.3.0 的 "i阿离：我的视频呢" 就是这样的行（圆角 8 的 gesture 行 +
// UILabel，文字是带白色前景色的 attributed string——label.textColor 本身是深色 60%，
// 只改 textColor 没用，必须重建 attributed string，setTextColor 已做这件事）。
// 内联引用行的结构签名（0.7.10）：纯 AWEIMGestureView + UILabel 的兄弟行，不走任何
// LSIM/AWEIM 引用卡类。0.7.8 device tree 证明：引用行 AWEIMGestureView {{56,56},{167,32}}、
// 背景 rgba(0.0863,0.0941,0.1373,0.5)、cornerRadius 8、子 UILabel {{12,6},{145,20}}，
// 是气泡容器的兄弟行。特征：圆角或半透明底色、比 Cell 窄、含文字标签（或语音视图）、
// 兄弟里含渐变（即与气泡容器同级）、不是头像、不是裸时间戳。
static BOOL DKChatBubbleIsInlineQuoteRow(UIView *view) {
    if (!view || CGRectIsEmpty(view.bounds)) return NO;
    // 0.7.12：AWEIMGestureView 也是每个 Cell 的整行手势容器，setFrame: 在滑动时很频繁。
    // 先做最便宜的判断（显隐、圆角/底色），整行容器（无圆角、透明底）第一步就返回，
    // 走响应链的 IsChatView 与向上找 Cell 放到后面。
    if (view.hidden || view.alpha <= 0.01) return NO;
    // 圆角或底色：pill 特征。
    BOOL pillLike = view.layer.cornerRadius > 0.0;
    if (!pillLike) {
        UIColor *bg = view.backgroundColor;
        pillLike = bg && CGColorGetAlpha(bg.CGColor) > 0.1;
    }
    if (!pillLike) return NO;
    static Class gestureClass;
    static dispatch_once_t gestureOnce;
    dispatch_once(&gestureOnce, ^{ gestureClass = NSClassFromString(@"AWEIMGestureView"); });
    if (!gestureClass || ![view isKindOfClass:gestureClass]) return NO;
    if (!DKChatBubbleIsChatView(view)) return NO;
    // 比 Cell 窄（排除 440 宽的整行手势容器）。
    Class cellClass = NSClassFromString(@"AWEIMReusableCommonCell");
    UIView *cell = view;
    for (NSInteger i = 0; i < 8 && cell && !(cellClass && [cell isKindOfClass:cellClass]); i++) cell = cell.superview;
    CGFloat cellWidth = cell ? CGRectGetWidth(cell.bounds) : 0;
    if (cellWidth > 0 && CGRectGetWidth(view.bounds) >= cellWidth * 0.9) return NO;
    // 含文字标签或语音视图（否则不是引用行，可能是别的 pill）。
    NSMutableArray *rowLabels = [NSMutableArray array];
    DKChatBubbleCollectLabels(view, 3, rowLabels);
    if (rowLabels.count == 0) {
        Class audioClass = NSClassFromString(@"AWEIMAudioContentView");
        if (!audioClass || !DKChatBubbleFindViewOfClass(view, audioClass, 4)) return NO;
    }
    // 兄弟里必须有气泡容器（含渐变）——引用行与气泡容器同级。
    UIView *parent = view.superview;
    if (!parent) return NO;
    for (UIView *sibling in parent.subviews) {
        if (sibling == view) continue;
        if (DKChatBubbleFindGradient(sibling, 3)) return YES;
    }
    return NO;
}

// 引用行的唯一宿主（0.7.10）：以行本身为仓库宿主，玻璃 + 文字变色同属一个仓库，
// 避免渐变分支仓库与行仓库双重管理同一标签导致恢复值错乱。玻璃放进行父视图第 0 层
// （行背后），半径取行的圆角（8）；文字跟主消息同侧同色，未设色默认黑字（玻璃亮底上
// 白字看不清）。语音行里的语音视图（AWEIMAudioContentView）由已有的 AudioSync 管，
// 这里只贴玻璃 + 改文字，不碰语音元素，避免双仓库。
static void DKChatBubbleQuoteRowSync(UIView *row) {
    if (!row) return;
    if (!DKChatBubbleIsInlineQuoteRow(row)) return;
    BOOL glassOn = DKPrefBool(DKKeyChatBubbleGlass);
    UIColor *textColor = DKChatBubbleTextColorForSide(row);
    UIColor *color = textColor ?: (glassOn ? UIColor.blackColor : nil);
    if (!glassOn && !color) {  // 玻璃关且无指定色：拆掉旧仓库（恢复原生深 pill + 白字）
        [DKChatGlassStore removeStoreForOwner:row];
        return;
    }
    DKChatGlassStore *store = [DKChatGlassStore storeForOwner:row create:YES];
    if (!store || store.syncing) return;
    [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:row.traitCollection.userInterfaceStyle];
    if (glassOn) {
        [store clearBackingOfView:row];
        [store clearShadowOfView:row];
        DKChatBubbleClearOpaqueBackings(store, row, 3);
        CGFloat radius = row.layer.cornerRadius > 0 ? row.layer.cornerRadius : 8.0;
        if (row.superview) {
            DKChatBubblePlaceGlassOnce(store, row, row.superview, row.frame, radius);
        }
    }
    if (color) {
        NSMutableArray *rowLabels = [NSMutableArray array];
        DKChatBubbleCollectLabels(row, 3, rowLabels);
        for (id rowLabel in rowLabels) [store setTextColor:color forLabel:rowLabel];
    }
    [store end];
}

// 从气泡容器出发，把兄弟行里的内联引用行交给 DKChatBubbleQuoteRowSync（行自有仓库）。
static void DKChatBubbleSyncSiblingQuoteRows(UIView *container) {
    if (!container) return;
    UIView *parent = container.superview;
    if (!parent) return;
    for (UIView *sibling in parent.subviews) {
        if (sibling == container) continue;
        if (DKChatBubbleIsInlineQuoteRow(sibling)) DKChatBubbleQuoteRowSync(sibling);
    }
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
            // 渐变气泡必是真消息气泡：除消息文字外，容器里的普通 UILabel（引用区文字等）也一起换色；语音条内部由语音同步负责。
            NSMutableArray *labels = [NSMutableArray array];
            DKChatBubbleCollectLabels(container, 4, labels);
            UIColor *textColor = labels.count ? DKChatBubbleTextColorForSide(container) : nil;
            // 表情包判定：是图片气泡、且容器里没有文字标签（纯表情包、贴纸消息）；带文字的图片气泡仍是自定义图片底，不走这条。
            BOOL stickerGlass = imageBubble && labels.count == 0 && DKPrefBool(DKKeyChatStickerGlass);
            if (!glassOn && !textColor) {
                [DKChatGlassStore removeStoreForOwner:gradientView];
                gDKChatBubbleDiagLastReason = @"pref-off";
                return;
            }
            if (imageBubble && !stickerGlass && !textColor) {
                [DKChatGlassStore removeStoreForOwner:gradientView];
                gDKChatBubbleDiagLastReason = @"image-view";
                return;
            }
            DKChatGlassStore *store = [DKChatGlassStore storeForOwner:gradientView create:YES];
            if (!store || store.syncing) { gDKChatBubbleDiagLastReason = @"no-store-or-syncing"; return; }
            [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:view.traitCollection.userInterfaceStyle];
            if (glassOn && (!imageBubble || stickerGlass)) {
                [store clearBackingOfView:view];
                [store clearShadowOfView:view];
                // 渐变视图与容器的底色、阴影也一起清掉：它们若留着，会在玻璃旁边留一圈残影。
                [store clearBackingOfView:gradientView];
                [store clearShadowOfView:gradientView];
                [store clearBackingOfView:container];
                [store clearShadowOfView:container];
                // 容器里其余不透明内层（引用区、卡片内层等）不管叫什么类，一并清掉，玻璃才能整块透出来。
                DKChatBubbleClearOpaqueBackings(store, container, 4);
                UIView *painting = nil;
                if ([bubble respondsToSelector:@selector(gradientView)]) painting = bubble.gradientView;
                if (painting) [store hideView:painting];
                CGFloat radius = gradientView.layer.cornerRadius > 0.0 ? gradientView.layer.cornerRadius
                                 : (view.layer.cornerRadius > 0.0 ? view.layer.cornerRadius : 18.0);
                UIVisualEffectView *glass = DKChatBubblePlaceGlassOnce(store, gradientView, container, gradientView.frame, radius);
                gDKChatBubbleDiagLastReason = glass ? @"gradient-ok" : @"glass-nil";
            }
            if (textColor) {
                for (id label in labels) [store setTextColor:textColor forLabel:label];
                if (!glassOn || imageBubble) gDKChatBubbleDiagLastReason = @"text-only";
            }
            // 内联引用行（0.7.9）：与气泡同条消息的引用行文字也跟随该侧色。
            DKChatBubbleSyncSiblingQuoteRows(container);
            [store end];
            return;
        }
        BOOL glassOn = DKPrefBool(DKKeyChatBubbleGlass);
        BOOL imageBubble = [view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image;
        UIColor *background = view.backgroundColor;
        BOOL clearBg = !background || CGColorGetAlpha(background.CGColor) <= 0.01;
        id label = DKChatBubbleFindTextLabel(view, 5);
        // 表情包判定同渐变分支：是图片、且没有文字标签；贴纸图本身没有底色，玻璃直接垫在图后，不受 clearBg 门限制。
        BOOL stickerGlass = imageBubble && !label && DKPrefBool(DKKeyChatStickerGlass);
        BOOL glassAllowed = glassOn && (!imageBubble || stickerGlass) && (!clearBg || stickerGlass);
        UIColor *textColor = label ? DKChatBubbleTextColorForSide(view) : nil;
        if (!glassAllowed && !textColor) {
            [DKChatGlassStore removeStoreForOwner:view];
            gDKChatBubbleDiagLastReason = !glassOn ? @"pref-off" : (imageBubble ? @"image-view" : @"clear-bg");
            return;
        }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:view create:YES];
        if (!store || store.syncing) { gDKChatBubbleDiagLastReason = @"no-store-or-syncing"; return; }
        [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:view.traitCollection.userInterfaceStyle];
        if (glassAllowed) {
            [store clearBackingOfView:view];
            [store clearShadowOfView:view];
            // presenter 视图子树里的不透明内层（卡片内层等）不管叫什么类，一并清掉。
            DKChatBubbleClearOpaqueBackings(store, view, 4);
            CGFloat radius = view.layer.cornerRadius > 0.0 ? view.layer.cornerRadius : 18.0;
            UIVisualEffectView *glass = DKChatBubblePlaceGlassOnce(store, view, view, view.bounds, radius);
            gDKChatBubbleDiagLastReason = glass ? @"ok" : @"glass-nil";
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
        if (!DKChatBubbleIsChatView(bubbleView)) { gDKChatBubbleDiagShareLastReason = @"not-chat-view"; return; }
        AWEIMCommentShareCommentBubleView *bubble = (AWEIMCommentShareCommentBubleView *)bubbleView;
        UIView *bgView = nil;
        if ([bubble respondsToSelector:@selector(bubleBgView)]) bgView = bubble.bubleBgView;
        if (!bgView) { gDKChatBubbleDiagShareLastReason = @"share-no-bgview"; return; }
        if (!bgView.superview) { gDKChatBubbleDiagShareLastReason = @"share-no-container"; return; }
        // 不再以 hasBackground 设门：该标记未必表示卡片有没有底色，真机上分享卡即使标记为无背景也照样是白卡；
        // 只要液态开关开着，卡片就该玻璃化，关掉时仓库逐项还原。
        if (!DKPrefBool(DKKeyChatBubbleGlass)) {
            [DKChatGlassStore removeStoreForOwner:bgView];
            gDKChatBubbleDiagShareLastReason = @"pref-off";
            return;
        }
        if (CGRectIsEmpty(bgView.frame)) { gDKChatBubbleDiagShareLastReason = @"share-empty-bgframe"; return; }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:bgView create:YES];
        if (!store || store.syncing) { gDKChatBubbleDiagShareLastReason = @"no-store-or-syncing"; return; }
        [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:bubbleView.traitCollection.userInterfaceStyle];
        // 卡片本身的底色也要清：只清内层底色视图时，玻璃盖在卡片的白底上，透出来的还是白。
        [store clearBackingOfView:bubbleView];
        [store clearShadowOfView:bubbleView];
        [store clearBackingOfView:bgView];
        [store clearShadowOfView:bgView];
        DKChatBubbleClearOpaqueBackings(store, bubbleView, 3);
        CGFloat radius = bgView.layer.cornerRadius > 0.0 ? bgView.layer.cornerRadius
                         : (bubbleView.layer.cornerRadius > 0.0 ? bubbleView.layer.cornerRadius : 16.0);
        UIVisualEffectView *glass = DKChatBubblePlaceGlassOnce(store, bgView, bgView.superview, bgView.frame, radius);
        gDKChatBubbleDiagShareLastReason = glass ? @"share-ok" : @"glass-nil";
        // 分享卡文字跟随该侧文字色：卡片原生是深底白字，玻璃化后底变亮，白字看不清；
        // 跟随该侧文字色，未设时默认黑字。标题（UILabel）与副标题（YYLabel）都在标签容器里。
        // 之前这里只做玻璃不换色，分享图文卡的白字直接留在亮玻璃上——0.7.7 的 bug。
        UIColor *shareColor = DKChatBubbleTextColorForSide(bubbleView);
        if (!shareColor) shareColor = UIColor.blackColor;
        NSMutableArray *shareLabels = [NSMutableArray array];
        DKChatBubbleCollectLabels(bubbleView, 5, shareLabels);
        for (id shareLabel in shareLabels) [store setTextColor:shareColor forLabel:shareLabel];
        [store end];
    } else {
        gDKChatBubbleDiagShareLastReason = @"not-ios26";
    }
}

// 视频/图文分享卡（0.7.9）：41.3.0 的分享卡是 AWEIMShareFeedCardView，不是
// AWEIMCommentShareCommentBubleView——0.7.8 的 ShareSync 从没跑到它身上。
// 真机树已证实：卡片有 _titleLabel（标题）与 _nickLabel（作者名，白色，
// 坐在底部渐变上，本来就是对的）；只有标题在玻璃亮底上发白看不清。
// 只换标题色（跟随该侧文字色，未设默认黑字），不动作者名、不动底色、不放玻璃。
// 玻璃关时不动：标题原生可读，只有玻璃亮底才需要换色。
static void DKChatBubbleFeedCardSync(UIView *cardView) {
    if (@available(iOS 26.0, *)) {
        if (!cardView) return;
        if (CGRectIsEmpty(cardView.bounds)) return;
        if (!DKChatBubbleIsChatView(cardView)) return;
        if (!DKPrefBool(DKKeyChatBubbleGlass)) {
            [DKChatGlassStore removeStoreForOwner:cardView];
            return;
        }
        id titleLabel = nil;
        @try { titleLabel = [cardView valueForKey:@"titleLabel"]; } @catch (__unused NSException *exception) { titleLabel = nil; }
        if (!titleLabel) return;
        UIColor *titleColor = DKChatBubbleTextColorForSide(cardView);
        if (!titleColor) titleColor = UIColor.blackColor;
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:cardView create:YES];
        if (!store || store.syncing) return;
        [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:cardView.traitCollection.userInterfaceStyle];
        [store setTextColor:titleColor forLabel:titleLabel];
        [store end];
    }
}

// 独立卡片通用同步：卡片类族（回复引用、引用媒体、底部引用等）不依赖各自的业务方法，
// 只清卡片自身与内层不透明底色、玻璃放父容器第 0 层；类不存在时对应 hook 组不生效，调用不到这里。
// 视频分享卡已由 presenter 路覆盖，不在类族里，避免同一容器叠两层玻璃。
// 消息时间隐藏：时间戳是 Cell 内容视图下的直属 UILabel（时:分:秒），不在气泡容器里，气泡同步碰不到它；
// 在 Cell 布局时按开关藏/放，只动时间格式的标签，日期类与卡片内文字不在此列。被藏过的标签记在 Cell 身上，
// 开关关掉时只恢复这些，避免把宿主自己藏起来的时间又翻出来。
static char kDKChatTimeHideKey;
static BOOL DKChatTimeHideIsTimeText(NSString *text) {
    if (!text || text.length == 0) return NO;
    NSArray *parts = [text componentsSeparatedByString:@":"];
    if (parts.count != 2 && parts.count != 3) return NO;
    for (NSInteger i = 0; i < parts.count; i++) {
        NSString *p = parts[i];
        if (p.length == 0) return NO;
        if (i == 0 && p.length > 2) return NO;
        if (i > 0 && p.length != 2) return NO;
        for (NSUInteger j = 0; j < p.length; j++) {
            unichar c = [p characterAtIndex:j];
            if (c < '0' || c > '9') return NO;
        }
    }
    return YES;
}
static void DKChatTimeHideApply(UIView *cellView) {
    if (!cellView || ![cellView isKindOfClass:UITableViewCell.class]) return;
    UIView *contentView = ((UITableViewCell *)cellView).contentView;
    if (!contentView) return;
    NSHashTable *hidden = objc_getAssociatedObject(cellView, &kDKChatTimeHideKey);
    if (!hidden) {
        hidden = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(cellView, &kDKChatTimeHideKey, hidden, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (DKPrefBool(DKKeyChatHideMessageTime)) {
        for (UIView *sub in contentView.subviews) {
            if (![sub isKindOfClass:UILabel.class]) continue;
            NSString *text = ((UILabel *)sub).text;
            if (text && DKChatTimeHideIsTimeText(text)) {
                sub.hidden = YES;
                [hidden addObject:sub];
            }
        }
    } else {
        for (UIView *sub in hidden.allObjects) sub.hidden = NO;
        [hidden removeAllObjects];
    }
}
// 语音转写是后到的：转写文本出现时气泡变高、Cell 重新布局，但渐变视图本身尺寸未必变，
// 渐变钩子不触发，转写标签就还是白色；Cell 布局时把本 Cell 里的语音气泡再同步一次即可盖住。
// 只认带语音条的 Cell；同步本身幂等，重复跑不叠玻璃、不改尺寸，不会反触发布局。
static void DKChatBubbleResyncVoiceInCell(UIView *cellView) {
    if (!cellView) return;
    Class audioClass = NSClassFromString(@"AWEIMAudioContentView");
    Class gradientClass = NSClassFromString(@"AWEIMMessageBubbleGradientView");
    if (!audioClass || !gradientClass) return;
    NSMutableArray *gradientViews = [NSMutableArray array];
    BOOL hasAudio = NO;
    NSMutableArray *stack = [NSMutableArray arrayWithObject:cellView];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if ([v isKindOfClass:audioClass]) hasAudio = YES;
        else if ([v isKindOfClass:gradientClass]) [gradientViews addObject:v];
        for (UIView *s in v.subviews) [stack addObject:s];
    }
    if (!hasAudio) return;
    for (UIView *g in gradientViews) DKChatBubbleSync(g);
}

// 引用重同步（0.7.10）：接收到的消息内容（引用文字、分享标题）可能在布局钩子跑完之后才
// 由宿主填进视图——发送方本地生成内容先于布局，所以 0.7.9 的发送侧正常、接收侧失效。
// Cell 每次布局时把 Cell 内的引用行、分享卡、LSIM 引用卡全部重跑一遍，与已有的
// 迟到语音转写重同步（ResyncVoiceInCell）同一模式。各同步函数均幂等。
static BOOL DKChatBubbleIsQuoteCardView(UIView *view);
static void DKChatBubbleCardSync(UIView *cardView);
static void DKChatBubbleResyncQuotesInCell(UIView *cellView) {
    if (!cellView) return;
    Class gestureClass = NSClassFromString(@"AWEIMGestureView");
    Class feedCardClass = NSClassFromString(@"AWEIMShareFeedCardView");
    NSMutableArray *stack = [NSMutableArray arrayWithObject:cellView];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if (gestureClass && [v isKindOfClass:gestureClass]) {
            if (DKChatBubbleIsInlineQuoteRow(v)) DKChatBubbleQuoteRowSync(v);
        } else if (feedCardClass && [v isKindOfClass:feedCardClass]) {
            DKChatBubbleFeedCardSync(v);
        } else if (DKChatBubbleIsQuoteCardView(v)) {
            DKChatBubbleCardSync(v);
        }
        for (UIView *s in v.subviews) [stack addObject:s];
    }
}

// 复用残留的正确清法：只摘“源头已不在本 Cell 里”的玻璃。上一条消息的视图被宿主拆掉后，
// 它的玻璃就成了无主的空框；活着的玻璃源头还在 Cell 里，绝不能碰——复用配置时表情包
// 那路同步不一定再跑（纯色分支只靠 presenter updateView，复用配置不一定调它），
// 清掉活玻璃就再也回不来了，开关开有关都一样。
static void DKChatBubbleStripOrphanGlass(UIView *cellView) {
    if (!cellView) return;
    NSMutableArray *stack = [NSMutableArray arrayWithObject:cellView];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if ([v isKindOfClass:DKGlassFlexView.class]) {
            UIView *source = [(DKGlassFlexView *)v flexSourceView];
            if (!source || ![source isDescendantOfView:cellView]) [v removeFromSuperview];
            continue;
        }
        for (UIView *s in v.subviews) [stack addObject:s];
    }
}

// 表情包（Giphy 贴纸）走独立内容视图，不经过气泡 presenter/渐变路径：
// 树上已证实，贴纸 Cell 里只有 AWEIMGiphyContentView + BDImageView，没有渐变视图，
// presenter 视图也不是 UIImageView，所以原来那套“图片气泡”判定永远走不到贴纸；
// 贴纸玻璃必须直接挂在 Giphy 视图上，只认表情包开关，跟随聊天页 Clear/Regular。
static void DKChatBubbleSyncGiphy(UIView *giphyView) {
    if (!giphyView || CGRectIsEmpty(giphyView.bounds)) return;
    if (!DKChatBubbleIsChatView(giphyView)) return;
    if (!DKPrefBool(DKKeyChatStickerGlass)) {
        [DKChatGlassStore removeStoreForOwner:giphyView];
        return;
    }
    UIView *carrier = giphyView.superview;
    if (!carrier) return;
    DKChatGlassStore *store = [DKChatGlassStore storeForOwner:giphyView create:YES];
    if (!store || store.syncing) return;
    [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:giphyView.traitCollection.userInterfaceStyle];
    CGFloat radius = giphyView.layer.cornerRadius > 0.0 ? giphyView.layer.cornerRadius : 18.0;
    DKChatBubblePlaceGlassOnce(store, giphyView, carrier, giphyView.frame, radius);
    [store end];
}

static void DKChatTimeHideRefreshVisible(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKChatTimeHideRefreshVisible(); });
        return;
    }
    NSMutableArray *stack = [NSMutableArray array];
    for (UIWindow *w in UIApplication.sharedApplication.windows) [stack addObject:w];
    Class cellClass = NSClassFromString(@"AWEIMReusableCommonCell");
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if (cellClass && [v isKindOfClass:cellClass]) { [v setNeedsLayout]; [v layoutIfNeeded]; }
        for (UIView *s in v.subviews) [stack addObject:s];
    }
}

// 引用类族判定：走卡片同步的引用视图（回复引用、引用媒体、底部引用、Feed 引用等），
// 文字都要跟随该侧文字色。顶部提示条 / 共用 Cell 也走卡片同步，但它们不是引用，文字不动，
// 所以这里只认引用类，不按“进了卡片同步”一刀切。类名解析是 nil 安全的：
// 当前抖音版本里不存在的类返回 nil，不影响其它类的判定。
static BOOL DKChatBubbleIsQuoteCardView(UIView *view) {
    if (!view) return NO;
    static NSArray<NSString *> *quoteClasses = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        quoteClasses = @[
            @"LSIMMessageReplyReferenceAudioContentView",
            @"LSIMMessageReplyReferenceTextContentView",
            @"LSIMMessageReplyReferenceMediaContentView",
            @"AWEIMMessageQuoteMediaView",
            @"AWEIMQuoteReplyStyleContentView",
            @"AWEIMBottomQuoteCommonView",
            @"AWEIMFeedReplyQuoteMediaView",
            @"AWEIMFeedExternalRefQuoteMediaView",
            @"AWEIMQuoteImageContentView",
            @"_TtC13AWEFormatImpl16MessageQuoteView",
        ];
    });
    for (NSString *name in quoteClasses) {
        Class cls = NSClassFromString(name);
        if (cls && [view isKindOfClass:cls]) return YES;
    }
    return NO;
}

static void DKChatBubbleCardSync(UIView *cardView) {
    if (@available(iOS 26.0, *)) {
        if (!cardView) { gDKChatBubbleDiagCardLastReason = @"nil-view"; return; }
        if (CGRectIsEmpty(cardView.bounds)) { gDKChatBubbleDiagCardLastReason = @"empty-bounds"; return; }
        if (!DKChatBubbleIsChatView(cardView)) { gDKChatBubbleDiagCardLastReason = @"not-chat-view"; return; }
        if (!DKPrefBool(DKKeyChatBubbleGlass)) {
            [DKChatGlassStore removeStoreForOwner:cardView];
            gDKChatBubbleDiagCardLastReason = @"pref-off";
            return;
        }
        UIView *container = cardView.superview;
        if (!container) { gDKChatBubbleDiagCardLastReason = @"no-container"; return; }
        if (CGRectIsEmpty(cardView.frame)) { gDKChatBubbleDiagCardLastReason = @"empty-frame"; return; }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:cardView create:YES];
        if (!store || store.syncing) { gDKChatBubbleDiagCardLastReason = @"no-store-or-syncing"; return; }
        [store beginWithClear:DKPrefBool(DKKeyChatInputGlassClear) style:cardView.traitCollection.userInterfaceStyle];
        [store clearBackingOfView:cardView];
        [store clearShadowOfView:cardView];
        DKChatBubbleClearOpaqueBackings(store, cardView, 3);
        CGFloat radius = cardView.layer.cornerRadius > 0.0 ? cardView.layer.cornerRadius : 16.0;
        UIVisualEffectView *glass = DKChatBubblePlaceGlassOnce(store, cardView, container, cardView.frame, radius);
        gDKChatBubbleDiagCardLastReason = glass ? @"card-ok" : @"glass-nil";
        // 引用行合并：引用视图若挂在气泡容器外的独立行里（气泡容器的兄弟行），光给引用视图盖玻璃不够，
        // 那一行本身还是一块；把这一行也清底色+盖玻璃，引用才算并进液态气泡。
        // 只认同时满足两点的父容器：子树里没有渐变视图（不是气泡容器），宽度明显小于 Cell（不是 Cell 级容器）。
        // 容器是 UICollectionView 时不做行合并：行玻璃会盖住整个悬浮条区域（440×72），而不是提示条本身（424×48）。
        if (container.superview && ![container isKindOfClass:UICollectionView.class] &&
            !DKChatBubbleFindGradient(container, 4)) {
            Class cellClass = NSClassFromString(@"AWEIMReusableCommonCell");
            UIView *cell = container;
            for (NSInteger i = 0; i < 8 && cell && !(cellClass && [cell isKindOfClass:cellClass]); i++) cell = cell.superview;
            CGFloat cellWidth = cell ? CGRectGetWidth(cell.bounds) : 0;
            if (cellWidth <= 0 || CGRectGetWidth(container.bounds) < cellWidth * 0.9) {
                [store clearBackingOfView:container];
                [store clearShadowOfView:container];
                CGFloat rowRadius = container.layer.cornerRadius > 0.0 ? container.layer.cornerRadius : 12.0;
                DKChatBubblePlaceGlassOnce(store, container, container.superview, container.frame, rowRadius);
            }
        }
        // 引用文字跟随该侧文字色：引用视图的文字（发送者名 + 引用内容）与主消息同侧同色；
        // 未设色时默认黑字（引用原生是白字，玻璃化后底变亮，白字看不清）。
        // 只认引用类族：顶部提示条 / 共用 Cell 也走卡片同步，但它们不是引用，文字不动。
        // 深度 5：底部引用是容器，文字标签嵌在内层容器里，3 层够不着。
        // 之前只认 3 个 LSIM 类，AWEIM 的引用样式（QuoteReplyStyle 等）走卡片同步却不换色，
        // 引用行一直留白字——这就是 0.7.7 的 bug。
        if (DKChatBubbleIsQuoteCardView(cardView)) {
            UIColor *quoteColor = DKChatBubbleTextColorForSide(cardView);
            if (!quoteColor) quoteColor = UIColor.blackColor;
            NSMutableArray *quoteLabels = [NSMutableArray array];
            DKChatBubbleCollectLabels(cardView, 5, quoteLabels);
            for (id quoteLabel in quoteLabels) [store setTextColor:quoteColor forLabel:quoteLabel];
            // 引用语音（LSIMMessageReplyReferenceAudioContentView，40.9.0 二进制已证实
            // 有 _audioIconImageView）：播放图标不是文字，CollectLabels 够不着；玻璃亮底
            // 上白图标看不清，跟文字同色 tint。无此 ivar 的卡类 valueForKey 返回 nil，跳过。
            // 0.7.12：先确认有 getter 再取（40.9.0 二进制已证实 -audioIconImageView），
            // 不再对每张没有该属性的卡片抛一次 NSUndefinedKeyException。
            id audioIcon = nil;
            SEL audioIconSel = NSSelectorFromString(@"audioIconImageView");
            if ([cardView respondsToSelector:audioIconSel]) {
                audioIcon = ((id (*)(id, SEL))objc_msgSend)(cardView, audioIconSel);
            }
            if ([audioIcon isKindOfClass:UIImageView.class]) {
                [store setIconTemplateTint:quoteColor forImageView:audioIcon];
            }
        }
        [store end];
    } else {
        gDKChatBubbleDiagCardLastReason = @"not-ios26";
    }
}

static void DKChatBubbleRefresh(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DKChatBubbleRefresh(); }); return; }
    for (UIView *view in gDKChatBubbleViews.allObjects) DKChatBubbleSync(view);
    for (UIView *view in gDKChatBubbleShareViews.allObjects) DKChatBubbleShareSync(view);
    for (UIView *view in gDKChatBubbleCardViews.allObjects) DKChatBubbleCardSync(view);
    for (UIView *view in gDKChatBubbleAudioViews.allObjects) DKChatBubbleAudioSync(view);
    for (UIView *view in gDKChatBubbleGiphyViews.allObjects) DKChatBubbleSyncGiphy(view);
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
    [report appendFormat:@"卡片类族触发次数：%lu；上次卡片同步：%@；已跟踪卡片视图：%lu 个\n",
     (unsigned long)gDKChatBubbleDiagCardFireCount,
     gDKChatBubbleDiagCardLastReason ?: @"（尚未同步）",
     (unsigned long)gDKChatBubbleCardViews.allObjects.count];
    [report appendFormat:@"语音条触发次数：%lu；上次语音同步：%@；已跟踪语音条：%lu 个\n",
     (unsigned long)gDKChatBubbleDiagAudioFireCount,
     gDKChatBubbleDiagAudioLastReason ?: @"（尚未同步）",
     (unsigned long)gDKChatBubbleAudioViews.allObjects.count];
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

// 分享卡直挂（0.7.9）：AWEIMShareFeedCardView 只换标题色，不动卡片本身。
// 方法只用 UIView 自带的 didMoveToSuperview/setFrame:/layoutSubviews，
// 宿主在 configWithViewModel: 里改标题后会触发布局，同步随即重跑。
// 0.7.10：接收侧标题在布局钩子跑完后才由 configWithViewModel: 填进（发送侧本地
// 内容先于布局，所以发送侧正常、接收侧失效），故直接挂 configWithViewModel: 与
// configTitleLabel:（41.3.0 真机头文件已证实两方法存在），%orig 之后重跑同步。
%group DKChatBubbleFeedCardHooks
%hook DKChatBubbleFeedCardView
- (void)configWithViewModel:(id)viewModel {
    %orig;
    DKChatBubbleFeedCardSync((UIView *)self);
}
- (void)configTitleLabel:(id)title {
    %orig;
    DKChatBubbleFeedCardSync((UIView *)self);
}
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    DKChatBubbleFeedCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    DKChatBubbleFeedCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleFeedCardSync((UIView *)self);
}
%end
%end

// 内联引用行直挂（0.7.10）：纯 AWEIMGestureView + UILabel 的引用行不走任何卡类，
// 只能在行本身上挂。只挂 didMoveToSuperview 与 setFrame:（不挂 layoutSubviews，
// 避免高频触发），行是否引用行由 DKChatBubbleIsInlineQuoteRow 的结构签名判定，
// 非引用手势视图立即返回。接收侧内容迟到时由 Cell 布局重同步兜底。
%group DKChatBubbleQuoteRowHooks
%hook DKChatBubbleQuoteRowView
- (void)didMoveToSuperview {
    %orig;
    UIView *rowSelf = (UIView *)self;
    if (!rowSelf.superview) return;
    DKChatBubbleQuoteRowSync(rowSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    DKChatBubbleQuoteRowSync((UIView *)self);
}
%end
%end

// 卡片类族直挂：七个候选类各一组，方法只用 UIView 自带的 didMoveToSuperview/setFrame:/layoutSubviews，
// 不依赖各类的业务方法；运行时绑定的类在当前版本不存在时对应组不生效。各组共用卡片同步，幂等。
%group DKChatBubbleCardQuoteMediaHooks
%hook DKChatBubbleCardQuoteMedia
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end
%group DKChatBubbleCardQuoteReplyHooks
%hook DKChatBubbleCardQuoteReply
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end
%group DKChatBubbleCardBottomQuoteHooks
%hook DKChatBubbleCardBottomQuote
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end
%group DKChatBubbleCardFeedReplyHooks
%hook DKChatBubbleCardFeedReply
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end
%group DKChatBubbleCardFeedRefHooks
%hook DKChatBubbleCardFeedRef
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end
%group DKChatBubbleCardQuoteImageHooks
%hook DKChatBubbleCardQuoteImage
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end
%group DKChatBubbleCardSwiftQuoteHooks
%hook DKChatBubbleCardSwiftQuote
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

%group DKChatBubbleCardVoiceQuoteHooks
%hook DKChatBubbleCardVoiceQuote
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)didMoveToWindow {
    %orig;
    if (!((UIView *)self).window) return;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

// 文字引用 pill 与媒体引用 pill：与语音引用 pill 同族，之前只接了语音一种；白字问题与语音 pill 相同，见卡片同步里的 pill 文字色分支。
%group DKChatBubbleCardTextQuoteHooks
%hook DKChatBubbleCardTextQuote
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)didMoveToWindow {
    %orig;
    if (!((UIView *)self).window) return;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

%group DKChatBubbleCardMediaQuoteHooks
%hook DKChatBubbleCardMediaQuote
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)didMoveToWindow {
    %orig;
    if (!((UIView *)self).window) return;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

// 引用文字后到：宿主在 updateWithModel:/updateWithProps: 里重建引用文字的 attributedText，
// 那次重建若发生在布局钩子之后、又没触发新的布局，刚换过的色会被白字盖回来；
// 更新方法跑完立刻再同步一次，正好盖住这次重建。同步本身幂等（不叠玻璃、不改尺寸），
// 空 bounds 或同步进行中时按原有保护直接返回，不碰业务逻辑。
%group DKChatBubbleQuoteTextUpdateHooks
%hook DKChatBubbleQuoteTextUpdate
- (void)updateWithModel:(id)model {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

%group DKChatBubbleQuoteReplyTextUpdateHooks
%hook DKChatBubbleQuoteReplyTextUpdate
- (void)updateWithProps:(id)props {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

%group DKChatBubbleCardTopTipHooks
%hook DKChatBubbleCardTopTip
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    // 提示条被点 ✕ 关掉时从父视图摘除：此时不再同步，仓库要清掉玻璃与底色还原，否则一块空玻璃留在聊天顶部。
    if (!cardSelf.superview) {
        [DKChatGlassStore removeStoreForOwner:cardSelf];
        return;
    }
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)didMoveToWindow {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.window) {
        [DKChatGlassStore removeStoreForOwner:cardSelf];
        return;
    }
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

// 提示条主题重载：宿主在 cell 出现后还可能重刷一次底色（主题应用），那次重刷不触发布局钩子，
// 白底会在同步之后盖回来；主题重载后立刻再同步一次，把重刷的白底清掉。
%group DKChatBubbleCardTopTipThemeHooks
%hook DKChatBubbleCardTopTipTheme
- (void)iesim_themeReload {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

// 提示条将要显示：悬浮容器在 cell 显示前一刻才做最后的配置（白底就是这时刷上去的），
// 布局/进窗钩子都跑在它前面，所以白底总在同步之后盖回来；显示前一刻再同步一次，正好盖住这次配置。
%group DKChatBubbleTopTipDisplayHooks
%hook DKChatBubbleTopTipDisplay
- (void)collectionView:(id)collectionView willDisplayCell:(id)cell forItemAtIndexPath:(id)indexPath {
    %orig;
    UIView *cellView = (UIView *)cell;
    if (!cellView) return;
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cellView];
    DKChatBubbleCardSync(cellView);
}
%end
%end

// 悬浮提示数据下发：提示内容到达后由组件发布给悬浮服务，服务随后把 cell 刷成白底，
// 那次刷也不触发布局钩子；发布完成后把全部已追踪视图重同步一次，让提示条的白底被清掉。
%group DKChatBubbleCommunalPublishHooks
%hook DKChatBubbleCommunalPublish
- (void)p_publishCommunalTipWithModel:(id)model cid:(id)cid interveneLogID:(id)logID {
    %orig;
    DKChatBubbleRefresh();
}
%end
%end

// 悬浮共用 Cell：与 GeneralCell 同族但类名不同，之前只接了 GeneralCell；共用 Cell 在显示后还会按内容再展宽，
// 展宽不经过已接的钩子，玻璃就停在旧宽度上（300pt 对 424pt）。按提示条同款接上，尺寸变化时玻璃跟着走。
%group DKChatBubbleCardCommunalHooks
%hook DKChatBubbleCardCommunal
- (void)didMoveToSuperview {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.superview) {
        [DKChatGlassStore removeStoreForOwner:cardSelf];
        return;
    }
    gDKChatBubbleDiagCardFireCount++;
    if (!gDKChatBubbleCardViews) gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleCardViews addObject:cardSelf];
    DKChatBubbleCardSync(cardSelf);
}
- (void)didMoveToWindow {
    %orig;
    UIView *cardSelf = (UIView *)self;
    if (!cardSelf.window) {
        [DKChatGlassStore removeStoreForOwner:cardSelf];
        return;
    }
    DKChatBubbleCardSync(cardSelf);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    gDKChatBubbleDiagCardFireCount++;
    DKChatBubbleCardSync((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

%group DKChatBubbleCardCommunalThemeHooks
%hook DKChatBubbleCardCommunalTheme
- (void)iesim_themeReload {
    %orig;
    DKChatBubbleCardSync((UIView *)self);
}
%end
%end

// 消息时间隐藏：Cell 布局时按开关藏/放时间标签。
%group DKChatTimeHideHooks
%hook DKChatTimeHideCell
- (void)layoutSubviews {
    %orig;
    DKChatTimeHideApply((UIView *)self);
    DKChatBubbleResyncVoiceInCell((UIView *)self);
    DKChatBubbleResyncQuotesInCell((UIView *)self);
    DKChatBubbleStripOrphanGlass((UIView *)self);
}
%end
%end

// 语音条直挂：图标与波纹不是文字，文字改色动不到它们；在此单独把语音条内部接进文字色跟随。
%group DKChatBubbleAudioHooks
%hook DKChatBubbleAudioView
- (void)didMoveToSuperview {
    %orig;
    UIView *audioSelf = (UIView *)self;
    if (!audioSelf.superview) return;
    gDKChatBubbleDiagAudioFireCount++;
    if (!gDKChatBubbleAudioViews) gDKChatBubbleAudioViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleAudioViews addObject:audioSelf];
    DKChatBubbleAudioSync(audioSelf);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleAudioSync((UIView *)self);
}
%end
%end

%group DKChatBubbleGiphyHooks
%hook DKChatBubbleGiphyView
- (void)didMoveToSuperview {
    %orig;
    UIView *giphySelf = (UIView *)self;
    if (!giphySelf.superview) return;
    if (!gDKChatBubbleGiphyViews) gDKChatBubbleGiphyViews = [NSHashTable weakObjectsHashTable];
    [gDKChatBubbleGiphyViews addObject:giphySelf];
    DKChatBubbleSyncGiphy(giphySelf);
}
- (void)layoutSubviews {
    %orig;
    DKChatBubbleSyncGiphy((UIView *)self);
}
%end
%end

%ctor {
    gDKChatBubbleViews = [NSHashTable weakObjectsHashTable];
    gDKChatBubbleCardViews = [NSHashTable weakObjectsHashTable];
    gDKChatBubbleAudioViews = [NSHashTable weakObjectsHashTable];
    gDKChatBubbleGiphyViews = [NSHashTable weakObjectsHashTable];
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
    // 消息时间隐藏：独立开关，不依赖液态玻璃；切换时把当前可见的 Cell 重新布局一次，立即生效。
    DKSettingsRegister(DKKeyChatHideMessageTime, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyChatHideMessageTime, @"隐藏消息时间",
            @"隐藏每条消息旁边的原生时间（如 20:19:59），只影响消息 Cell 内容视图下的时间标签，日期与卡片内文字不动。关闭后恢复显示。");
        DKSettingsOnChange(item, ^{ DKChatTimeHideRefreshVisible(); });
        return item;
    });
    // 表情包液态：独立开关；只对没有文字的表情包、贴纸消息生效，带文字的图片气泡仍保持原生。
    DKSettingsRegister(DKKeyChatStickerGlass, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyChatStickerGlass, @"表情包液态",
            @"只给没有文字的表情包、贴纸消息垫液态玻璃；带文字的图片气泡（自定义图片底）不受影响，仍保持原生。关闭后表情包恢复原生。");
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
    gDKChatBubbleDiagGradientClassFound = (NSClassFromString(@"AWEIMMessageBubbleGradientView") != nil);
    gDKChatBubbleDiagShareClassFound = (NSClassFromString(@"AWEIMCommentShareCommentBubleView") != nil);
    if (DKGlassOSAvailable()) {
        %init(DKChatBubbleHooks,
            DKChatBubbleBackgroundPresenter = NSClassFromString(@"AWEIMChatCellContentBackgroundPresenter"));
        %init(DKChatBubbleGradientHooks,
            DKChatBubbleGradientView = NSClassFromString(@"AWEIMMessageBubbleGradientView"));
        %init(DKChatBubbleShareHooks,
            DKChatBubbleShareView = NSClassFromString(@"AWEIMCommentShareCommentBubleView"));
        %init(DKChatBubbleFeedCardHooks,
            DKChatBubbleFeedCardView = NSClassFromString(@"AWEIMShareFeedCardView"));
        %init(DKChatBubbleQuoteRowHooks,
            DKChatBubbleQuoteRowView = NSClassFromString(@"AWEIMGestureView"));
        %init(DKChatBubbleCardQuoteMediaHooks,
            DKChatBubbleCardQuoteMedia = NSClassFromString(@"AWEIMMessageQuoteMediaView"));
        %init(DKChatBubbleCardQuoteReplyHooks,
            DKChatBubbleCardQuoteReply = NSClassFromString(@"AWEIMQuoteReplyStyleContentView"));
        %init(DKChatBubbleCardBottomQuoteHooks,
            DKChatBubbleCardBottomQuote = NSClassFromString(@"AWEIMBottomQuoteCommonView"));
        %init(DKChatBubbleCardFeedReplyHooks,
            DKChatBubbleCardFeedReply = NSClassFromString(@"AWEIMFeedReplyQuoteMediaView"));
        %init(DKChatBubbleCardFeedRefHooks,
            DKChatBubbleCardFeedRef = NSClassFromString(@"AWEIMFeedExternalRefQuoteMediaView"));
        %init(DKChatBubbleCardQuoteImageHooks,
            DKChatBubbleCardQuoteImage = NSClassFromString(@"AWEIMQuoteImageContentView"));
        %init(DKChatBubbleCardSwiftQuoteHooks,
            DKChatBubbleCardSwiftQuote = NSClassFromString(@"_TtC13AWEFormatImpl16MessageQuoteView"));
        %init(DKChatBubbleCardVoiceQuoteHooks,
            DKChatBubbleCardVoiceQuote = NSClassFromString(@"LSIMMessageReplyReferenceAudioContentView"));
        %init(DKChatBubbleCardTextQuoteHooks,
            DKChatBubbleCardTextQuote = NSClassFromString(@"LSIMMessageReplyReferenceTextContentView"));
        %init(DKChatBubbleCardMediaQuoteHooks,
            DKChatBubbleCardMediaQuote = NSClassFromString(@"LSIMMessageReplyReferenceMediaContentView"));
        %init(DKChatBubbleQuoteTextUpdateHooks,
            DKChatBubbleQuoteTextUpdate = NSClassFromString(@"LSIMMessageReplyReferenceTextContentView"));
        %init(DKChatBubbleQuoteReplyTextUpdateHooks,
            DKChatBubbleQuoteReplyTextUpdate = NSClassFromString(@"AWEIMQuoteReplyStyleContentView"));
        %init(DKChatBubbleCardTopTipHooks,
            DKChatBubbleCardTopTip = NSClassFromString(@"IESIMConversationSwiftImpl.IESIMMultiTopFloatingTipsCollectionViewGeneralCell"));
        %init(DKChatBubbleCardCommunalHooks,
            DKChatBubbleCardCommunal = NSClassFromString(@"IESIMConversationSwiftImpl.IESIMMultiTopFloatingTipsCollectionViewCommunalCell"));
        %init(DKChatTimeHideHooks,
            DKChatTimeHideCell = NSClassFromString(@"AWEIMReusableCommonCell"));
        // 主题重载与数据下发这两组只在方法确实存在时挂：40.7.0 与 40.9.0 的方法集未必一致，
        // 对不存在的方法挂钩子没有意义；方法不存在时整组静默不生效，不影响已有的布局钩子。
        Class topTipClass = NSClassFromString(@"IESIMConversationSwiftImpl.IESIMMultiTopFloatingTipsCollectionViewGeneralCell");
        if (topTipClass && class_getInstanceMethod(topTipClass, @selector(iesim_themeReload))) {
            %init(DKChatBubbleCardTopTipThemeHooks,
                DKChatBubbleCardTopTipTheme = topTipClass);
        }
        Class topTipDisplayClass = NSClassFromString(@"IESIMConversationSwiftImpl.IESIMMultiTopFloatingTipsContainerViewController");
        if (topTipDisplayClass && class_getInstanceMethod(topTipDisplayClass, @selector(collectionView:willDisplayCell:forItemAtIndexPath:))) {
            %init(DKChatBubbleTopTipDisplayHooks,
                DKChatBubbleTopTipDisplay = topTipDisplayClass);
        }
        Class communalCellClass = NSClassFromString(@"IESIMConversationSwiftImpl.IESIMMultiTopFloatingTipsCollectionViewCommunalCell");
        if (communalCellClass && class_getInstanceMethod(communalCellClass, @selector(iesim_themeReload))) {
            %init(DKChatBubbleCardCommunalThemeHooks,
                DKChatBubbleCardCommunalTheme = communalCellClass);
        }
        Class communalClass = NSClassFromString(@"AWEIMAntiFraudRiskTopNoticeTipComponent");
        if (communalClass && class_getInstanceMethod(communalClass, @selector(p_publishCommunalTipWithModel:cid:interveneLogID:))) {
            %init(DKChatBubbleCommunalPublishHooks,
                DKChatBubbleCommunalPublish = communalClass);
        }
        %init(DKChatBubbleAudioHooks,
            DKChatBubbleAudioView = NSClassFromString(@"AWEIMAudioContentView"));
        %init(DKChatBubbleGiphyHooks,
            DKChatBubbleGiphyView = NSClassFromString(@"AWEIMGiphyContentView"));
    }
}
