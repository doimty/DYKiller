//
//  DKChatGlassStore.m
//  DYKiller
//

#import "DKChatGlassStore.h"
#import "DKiOS26Compat.h"
#import "DKGlassFlexView.h"
#import "DKUtils.h"
#import <math.h>
#import <objc/runtime.h>

static char kDKChatGlassStoreKey;

// 接管过的原生外观：底色、模糊材质与不透明标记。
@interface DKChatGlassBacking : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, strong) UIVisualEffect *effect;
@property (nonatomic) BOOL opaque;
@end
@implementation DKChatGlassBacking
@end

@interface DKChatGlassLayerBacking : NSObject
@property (nonatomic, weak) CAShapeLayer *layer;
@property (nonatomic, strong) UIColor *color;
@end
@implementation DKChatGlassLayerBacking
@end

@interface DKChatGlassShapeColorBacking : NSObject
@property (nonatomic, weak) CAShapeLayer *layer;
@property (nonatomic, strong) UIColor *fillColor;
@property (nonatomic, strong) UIColor *strokeColor;
@property (nonatomic, strong) UIColor *setColor;
@end
@implementation DKChatGlassShapeColorBacking
@end

@interface DKChatGlassImageBacking : NSObject
@property (nonatomic, weak) UIImageView *imageView;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) UIColor *tintColor;
@end
@implementation DKChatGlassImageBacking
@end

@interface DKChatGlassShadowBacking : NSObject
@property (nonatomic, weak) CALayer *layer;
@property (nonatomic) float opacity;
@end
@implementation DKChatGlassShadowBacking
@end

// 仓库建的玻璃，材质只经 applyEffect: 写入。
// 抖音在输入区主题重载与 didAddSubview: 时会对子树里的 effect view 调 setEffect: 重设材质，这类写入不生效。
@interface DKChatGlassView : DKGlassFlexView
- (void)applyEffect:(UIVisualEffect *)effect;
@end
@implementation DKChatGlassView
- (void)setEffect:(UIVisualEffect *)effect {}
- (void)applyEffect:(UIVisualEffect *)effect {
    [super setEffect:effect];
}
@end

// 一块玻璃：业务视图、玻璃本体与当前的形状、材质，未变化时不重写。
@interface DKChatGlassSlot : NSObject
@property (nonatomic, weak) UIView *source;
@property (nonatomic, strong) DKChatGlassView *glass;
@property (nonatomic) DKChatGlassShape shape;
@property (nonatomic) CGFloat radius;
@property (nonatomic) BOOL interactive;
@property (nonatomic, strong) UIColor *tint;
@property (nonatomic) BOOL clear;
@property (nonatomic) UIUserInterfaceStyle style;
@property (nonatomic) BOOL configured;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *pins;
@property (nonatomic, strong) NSObject *retirement;
@end
@implementation DKChatGlassSlot
@end

// 本模块挂上的 mask。
@interface DKChatGlassMask : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic, strong) CAShapeLayer *layer;
@end
@implementation DKChatGlassMask
@end

// 本模块藏起的视图（气泡渐变的上色子视图），记下藏起前的 hidden 值以便还原。
@interface DKChatGlassHiddenBacking : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic) BOOL wasHidden;
@end
@implementation DKChatGlassHiddenBacking
@end

// 本模块换过色的文字视图，记下换色前的富文本与纯文本（纯文本用于判断视图是否已复用给新消息）。
@interface DKChatGlassTextBacking : NSObject
@property (nonatomic, weak) id label;
@property (nonatomic, strong) NSAttributedString *originalText;
@property (nonatomic, strong) NSString *originalString;
@end
@implementation DKChatGlassTextBacking
@end

// 正文色取覆盖最长的前景色；只改正文色区间与无前景色区间，@、链接等异色不动。
// 枚举只收集区间，收集完再写，避免边枚举边改写。
static NSAttributedString *DKChatRecoloredText(NSAttributedString *original, UIColor *color) {
    NSMutableAttributedString *recolored = [original mutableCopy];
    NSRange full = NSMakeRange(0, recolored.length);
    __block UIColor *bodyColor = nil;
    __block NSUInteger bodyLength = 0;
    [original enumerateAttribute:NSForegroundColorAttributeName inRange:full options:0
                      usingBlock:^(id value, NSRange range, BOOL *stop) {
        if (value && range.length > bodyLength) { bodyLength = range.length; bodyColor = value; }
    }];
    if (!bodyColor) {
        [recolored addAttribute:NSForegroundColorAttributeName value:color range:full];
        return recolored;
    }
    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    [original enumerateAttribute:NSForegroundColorAttributeName inRange:full options:0
                      usingBlock:^(id value, NSRange range, BOOL *stop) {
        if (!value || [value isEqual:bodyColor]) [ranges addObject:[NSValue valueWithRange:range]];
    }];
    for (NSValue *wrapped in ranges) {
        [recolored addAttribute:NSForegroundColorAttributeName value:color range:wrapped.rangeValue];
    }
    return recolored;
}

// 四角各自半径的圆角矩形。
static UIBezierPath *DKChatRoundedPath(CGRect rect, CGFloat topLeft, CGFloat topRight,
                                       CGFloat bottomRight, CGFloat bottomLeft) {
    CGFloat limit = MIN(CGRectGetWidth(rect), CGRectGetHeight(rect)) * 0.5;
    topLeft = MIN(topLeft, limit);
    topRight = MIN(topRight, limit);
    bottomRight = MIN(bottomRight, limit);
    bottomLeft = MIN(bottomLeft, limit);
    CGFloat minX = CGRectGetMinX(rect), maxX = CGRectGetMaxX(rect);
    CGFloat minY = CGRectGetMinY(rect), maxY = CGRectGetMaxY(rect);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(minX + topLeft, minY)];
    [path addArcWithCenter:CGPointMake(maxX - topRight, minY + topRight) radius:topRight
                startAngle:-M_PI_2 endAngle:0.0 clockwise:YES];
    [path addArcWithCenter:CGPointMake(maxX - bottomRight, maxY - bottomRight) radius:bottomRight
                startAngle:0.0 endAngle:M_PI_2 clockwise:YES];
    [path addArcWithCenter:CGPointMake(minX + bottomLeft, maxY - bottomLeft) radius:bottomLeft
                startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [path addArcWithCenter:CGPointMake(minX + topLeft, minY + topLeft) radius:topLeft
                startAngle:M_PI endAngle:M_PI * 1.5 clockwise:YES];
    [path closePath];
    return path;
}

static BOOL DKChatRectIsFinite(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y)
        && isfinite(rect.size.width) && isfinite(rect.size.height);
}

// 玻璃是否已在 carrier 的所有非玻璃子视图之下；同一 carrier 上多块玻璃之间不重排。
static BOOL DKChatGlassSitsAtBack(UIView *glass, UIView *carrier) {
    if (glass.superview != carrier) return NO;
    for (UIView *child in carrier.subviews) {
        if (child == glass) return YES;
        if (![child isKindOfClass:DKGlassFlexView.class]) return NO;
    }
    return NO;
}

@implementation DKChatGlassStore {
    NSMutableArray<DKChatGlassBacking *> *_backings;
    NSMutableArray<DKChatGlassLayerBacking *> *_layerBackings;
    NSMutableArray<DKChatGlassShadowBacking *> *_shadowBackings;
    NSMutableArray<DKChatGlassSlot *> *_slots;
    NSMutableArray<DKChatGlassMask *> *_masks;
    NSMutableArray<DKChatGlassHiddenBacking *> *_hiddenBackings;
    NSMutableArray<DKChatGlassTextBacking *> *_textBackings;
    NSMutableArray<DKChatGlassShapeColorBacking *> *_shapeColorBackings;
    NSMutableArray<DKChatGlassImageBacking *> *_imageBackings;
    NSMutableSet *_wanted;
    BOOL _clear;
    BOOL _animateSlotChanges;
    UIUserInterfaceStyle _style;
}

+ (instancetype)storeForOwner:(id)owner create:(BOOL)create {
    if (!owner) return nil;
    DKChatGlassStore *store = objc_getAssociatedObject(owner, &kDKChatGlassStoreKey);
    if (!store && create) {
        store = [DKChatGlassStore new];
        objc_setAssociatedObject(owner, &kDKChatGlassStoreKey, store, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return store;
}

+ (void)removeStoreForOwner:(id)owner {
    DKChatGlassStore *store = [self storeForOwner:owner create:NO];
    if (!store || store.syncing) return;
    for (DKChatGlassSlot *slot in store->_slots) slot.retirement = nil;
    [store beginWithClear:NO style:UIUserInterfaceStyleUnspecified];
    [store end];
    objc_setAssociatedObject(owner, &kDKChatGlassStoreKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (instancetype)init {
    if ((self = [super init])) {
        _backings = [NSMutableArray array];
        _layerBackings = [NSMutableArray array];
        _shadowBackings = [NSMutableArray array];
        _slots = [NSMutableArray array];
        _masks = [NSMutableArray array];
        _hiddenBackings = [NSMutableArray array];
        _textBackings = [NSMutableArray array];
        _shapeColorBackings = [NSMutableArray array];
        _imageBackings = [NSMutableArray array];
        _wanted = [NSMutableSet set];
    }
    return self;
}

- (void)beginWithClear:(BOOL)clear style:(UIUserInterfaceStyle)style {
    [self beginWithClear:clear style:style animateSlotChanges:NO];
}

- (void)beginWithClear:(BOOL)clear style:(UIUserInterfaceStyle)style animateSlotChanges:(BOOL)animate {
    _syncing = YES;
    _clear = clear;
    _style = style;
    _animateSlotChanges = animate;
    [_wanted removeAllObjects];
    [CATransaction begin];
    if (!animate) [CATransaction setDisableActions:YES];
}

- (void)end {
    for (DKChatGlassLayerBacking *backing in _layerBackings.copy) {
        if ([_wanted containsObject:backing]) continue;
        if (backing.layer && (!backing.layer.fillColor || CGColorGetAlpha(backing.layer.fillColor) == 0.0)) {
            backing.layer.fillColor = backing.color.CGColor;
        }
        [_layerBackings removeObject:backing];
    }
    for (DKChatGlassShadowBacking *backing in _shadowBackings.copy) {
        if ([_wanted containsObject:backing]) continue;
        if (backing.layer.shadowOpacity == 0.0f) backing.layer.shadowOpacity = backing.opacity;
        [_shadowBackings removeObject:backing];
    }
    for (DKChatGlassSlot *slot in _slots.copy) {
        if ([_wanted containsObject:slot] || slot.retirement) continue;
        if (_animateSlotChanges) {
            [self retireSlot:slot toFrame:slot.glass.frame];
        } else {
            [slot.glass removeFromSuperview];
            [_slots removeObject:slot];
        }
    }
    for (DKChatGlassMask *mask in _masks.copy) {
        if ([_wanted containsObject:mask]) continue;
        if (mask.view.layer.mask == mask.layer) mask.view.layer.mask = nil;
        [_masks removeObject:mask];
    }
    for (DKChatGlassHiddenBacking *backing in _hiddenBackings.copy) {
        if ([_wanted containsObject:backing]) continue;
        if (backing.view) backing.view.hidden = backing.wasHidden;
        [_hiddenBackings removeObject:backing];
    }
    for (DKChatGlassTextBacking *backing in _textBackings.copy) {
        if ([_wanted containsObject:backing]) continue;
        id label = backing.label;
        if (label && [label respondsToSelector:@selector(attributedText)] &&
            [label respondsToSelector:@selector(setAttributedText:)]) {
            NSAttributedString *current = [label attributedText];
            // 视图复用给了新消息时不写回旧文本，只丢掉记录。
            if (current && [current.string isEqualToString:backing.originalString]) {
                [label setAttributedText:backing.originalText];
            }
        }
        [_textBackings removeObject:backing];
    }
    for (DKChatGlassBacking *backing in _backings.copy) {
        if ([_wanted containsObject:backing]) continue;
        [self restoreBacking:backing];
        [_backings removeObject:backing];
    }
    for (DKChatGlassShapeColorBacking *backing in _shapeColorBackings.copy) {
        if ([_wanted containsObject:backing]) continue;
        CAShapeLayer *layer = backing.layer;
        if (layer) {
            // 只有当前色仍是我们换上的色时才写回原文；宿主中途改了色则不动宿主的值。
            if (!backing.setColor || (layer.fillColor && CGColorEqualToColor(layer.fillColor, backing.setColor.CGColor))) {
                layer.fillColor = backing.fillColor ? backing.fillColor.CGColor : NULL;
            }
            if (!backing.setColor || (layer.strokeColor && CGColorEqualToColor(layer.strokeColor, backing.setColor.CGColor))) {
                layer.strokeColor = backing.strokeColor ? backing.strokeColor.CGColor : NULL;
            }
        }
        [_shapeColorBackings removeObject:backing];
    }
    for (DKChatGlassImageBacking *backing in _imageBackings.copy) {
        if ([_wanted containsObject:backing]) continue;
        UIImageView *imageView = backing.imageView;
        if (imageView) {
            // 只有当前图仍是我们转的模板图时才写回原图；宿主中途换了图（播放/暂停切换）则只恢复 tint。
            if (!imageView.image || imageView.image.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                imageView.image = backing.image;
            }
            imageView.tintColor = backing.tintColor;
        }
        [_imageBackings removeObject:backing];
    }
    [_wanted removeAllObjects];
    [CATransaction commit];
    _syncing = NO;
}

#pragma mark 底色

- (void)clearFillOfShapeLayer:(CAShapeLayer *)layer {
    if (!layer) return;
    DKChatGlassLayerBacking *backing = nil;
    for (DKChatGlassLayerBacking *item in _layerBackings) if (item.layer == layer) { backing = item; break; }
    if (!backing) {
        backing = [DKChatGlassLayerBacking new];
        backing.layer = layer;
        backing.color = layer.fillColor ? [UIColor colorWithCGColor:layer.fillColor] : nil;
        [_layerBackings addObject:backing];
    }
    if (layer.fillColor && CGColorGetAlpha(layer.fillColor) > 0.0) {
        backing.color = [UIColor colorWithCGColor:layer.fillColor];
    }
    [_wanted addObject:backing];
    layer.fillColor = UIColor.clearColor.CGColor;
}

- (void)clearShadowOfView:(UIView *)view {
    CALayer *layer = view.layer;
    if (!layer) return;
    DKChatGlassShadowBacking *backing = nil;
    for (DKChatGlassShadowBacking *item in _shadowBackings) if (item.layer == layer) { backing = item; break; }
    if (!backing) {
        backing = [DKChatGlassShadowBacking new];
        backing.layer = layer;
        [_shadowBackings addObject:backing];
    }
    // 宿主重设的阴影成为关闭功能后的恢复值。
    if (layer.shadowOpacity > 0.0f) backing.opacity = layer.shadowOpacity;
    [_wanted addObject:backing];
    if (layer.shadowOpacity != 0.0f) layer.shadowOpacity = 0.0f;
}

- (void)hideView:(UIView *)view {
    if (!view) return;
    DKChatGlassHiddenBacking *backing = nil;
    for (DKChatGlassHiddenBacking *item in _hiddenBackings) if (item.view == view) { backing = item; break; }
    if (!backing) {
        backing = [DKChatGlassHiddenBacking new];
        backing.view = view;
        backing.wasHidden = view.hidden;
        [_hiddenBackings addObject:backing];
    }
    [_wanted addObject:backing];
    view.hidden = YES;
}

- (void)setTextColor:(UIColor *)color forLabel:(id)label {
    if (!label || !color) return;
    if (![label respondsToSelector:@selector(attributedText)] ||
        ![label respondsToSelector:@selector(setAttributedText:)]) return;
    NSAttributedString *current = [label attributedText];
    if (!current || current.length == 0) return;
    DKChatGlassTextBacking *backing = nil;
    for (DKChatGlassTextBacking *item in _textBackings) if (item.label == label) { backing = item; break; }
    if (!backing) {
        backing = [DKChatGlassTextBacking new];
        backing.label = label;
        backing.originalText = current;
        backing.originalString = current.string;
        [_textBackings addObject:backing];
    }
    [_wanted addObject:backing];
    NSAttributedString *recolored = DKChatRecoloredText(current, color);
    if (recolored && ![current isEqualToAttributedString:recolored]) {
        [label setAttributedText:recolored];
    }
}

- (void)setIconTemplateTint:(UIColor *)color forImageView:(UIImageView *)imageView {
    if (!imageView || !color) return;
    DKChatGlassImageBacking *backing = nil;
    for (DKChatGlassImageBacking *item in _imageBackings) if (item.imageView == imageView) { backing = item; break; }
    if (!backing) {
        backing = [DKChatGlassImageBacking new];
        backing.imageView = imageView;
        backing.image = imageView.image;
        backing.tintColor = imageView.tintColor;
        [_imageBackings addObject:backing];
    }
    [_wanted addObject:backing];
    UIImage *image = imageView.image;
    if (image && image.renderingMode != UIImageRenderingModeAlwaysTemplate) {
        imageView.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    imageView.tintColor = color;
}

- (void)setShapeColor:(UIColor *)color forShapeLayer:(CAShapeLayer *)layer {
    if (!layer || !color) return;
    DKChatGlassShapeColorBacking *backing = nil;
    for (DKChatGlassShapeColorBacking *item in _shapeColorBackings) if (item.layer == layer) { backing = item; break; }
    if (!backing) {
        backing = [DKChatGlassShapeColorBacking new];
        backing.layer = layer;
        backing.fillColor = layer.fillColor ? [UIColor colorWithCGColor:layer.fillColor] : nil;
        backing.strokeColor = layer.strokeColor ? [UIColor colorWithCGColor:layer.strokeColor] : nil;
        [_shapeColorBackings addObject:backing];
    }
    backing.setColor = color;
    [_wanted addObject:backing];
    layer.fillColor = color.CGColor;
    layer.strokeColor = color.CGColor;
}

- (DKChatGlassBacking *)backingOfView:(UIView *)view {
    for (DKChatGlassBacking *backing in _backings) if (backing.view == view) return backing;
    return nil;
}

- (BOOL)tracksBackingOfView:(UIView *)view {
    return view && [self backingOfView:view] != nil;
}

- (UIColor *)clearBackingOfView:(UIView *)view {
    if (!view) return nil;
    DKChatGlassBacking *backing = [self backingOfView:view];
    if (!backing) {
        backing = [DKChatGlassBacking new];
        backing.view = view;
        backing.color = view.backgroundColor;
        backing.opaque = view.opaque;
        [_backings addObject:backing];
    }
    [_wanted addObject:backing];
    // 宿主重写的底色与材质成为关闭功能后的恢复值。
    if (view.backgroundColor && ![view.backgroundColor isEqual:UIColor.clearColor]) backing.color = view.backgroundColor;
    if (view.opaque) backing.opaque = YES;
    if ([view isKindOfClass:UIVisualEffectView.class]) {
        UIVisualEffectView *blur = (id)view;
        if (blur.effect) {
            backing.effect = blur.effect;
            blur.effect = nil;
        }
    }
    if (![view.backgroundColor isEqual:UIColor.clearColor]) view.backgroundColor = UIColor.clearColor;
    if (view.opaque) view.opaque = NO;
    return backing.color;
}

- (void)restoreBacking:(DKChatGlassBacking *)backing {
    UIView *view = backing.view;
    if (!view) return;
    if ([view.backgroundColor isEqual:UIColor.clearColor]) view.backgroundColor = backing.color;
    if (backing.opaque && !view.opaque) view.opaque = YES;
    if ([view isKindOfClass:UIVisualEffectView.class] && !((UIVisualEffectView *)view).effect && backing.effect) {
        ((UIVisualEffectView *)view).effect = backing.effect;
    }
}

#pragma mark 玻璃

- (void)retireSlot:(DKChatGlassSlot *)slot toFrame:(CGRect)frame {
    NSObject *retirement = [NSObject new];
    slot.retirement = retirement;
    slot.configured = NO;
    __weak DKChatGlassStore *store = self;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        // 动画完成前被重新声明的槽位继续使用同一块玻璃。
        if (slot.retirement != retirement) return;
        [slot.glass removeFromSuperview];
        [store removeSlot:slot];
    }];
    if (!CGRectEqualToRect(slot.glass.frame, frame)) slot.glass.frame = frame;
    [slot.glass applyEffect:nil];
    [CATransaction commit];
}

- (void)removeSlot:(DKChatGlassSlot *)slot {
    [_slots removeObject:slot];
}

- (DKChatGlassSlot *)existingSlotForSource:(UIView *)source {
    if (!source) return nil;
    for (DKChatGlassSlot *slot in _slots) if (slot.source == source) return slot;
    return nil;
}

- (BOOL)moveSlotFromSource:(UIView *)source toSource:(UIView *)destination {
    DKChatGlassSlot *slot = [self existingSlotForSource:source];
    if (!destination || !slot || slot.retirement) return NO;
    if (source == destination) return YES;
    DKChatGlassSlot *previous = [self existingSlotForSource:destination];
    if (previous && !previous.retirement) return NO;
    previous.source = nil;
    previous.glass.flexSourceView = nil;
    slot.source = destination;
    slot.glass.flexSourceView = destination;
    return YES;
}

- (void)prepareGlassFor:(UIView *)source in:(UIView *)carrier fromFrame:(CGRect)frame {
    if (!_animateSlotChanges || !source || !carrier || CGRectIsEmpty(frame) || !DKChatRectIsFinite(frame)) return;
    if (![self existingSlotForSource:source]) [self slotForSource:source in:carrier initialFrame:frame];
}

- (void)retireGlassFor:(UIView *)source toFrame:(CGRect)frame {
    if (!_animateSlotChanges || CGRectIsEmpty(frame) || !DKChatRectIsFinite(frame)) return;
    DKChatGlassSlot *slot = [self existingSlotForSource:source];
    if (slot && !slot.retirement) [self retireSlot:slot toFrame:frame];
}

- (UIVisualEffectView *)placeGlassFor:(UIView *)source
                                   in:(UIView *)carrier
                                frame:(CGRect)frame
                                shape:(DKChatGlassShape)shape
                               radius:(CGFloat)radius
                          interactive:(BOOL)interactive
                                 tint:(UIColor *)tint {
    if (!source || !carrier || CGRectIsEmpty(frame) || !DKChatRectIsFinite(frame)) return nil;
    DKChatGlassSlot *slot = [self slotForSource:source in:carrier initialFrame:_animateSlotChanges ? frame : CGRectZero];
    if (!CGRectEqualToRect(slot.glass.frame, frame)) slot.glass.frame = frame;
    [self configureSlot:slot shape:shape radius:radius interactive:interactive tint:tint];
    return slot.glass;
}

- (UIVisualEffectView *)pinGlassFor:(UIView *)source
                                 in:(UIView *)carrier
                              shape:(DKChatGlassShape)shape
                             radius:(CGFloat)radius
                        interactive:(BOOL)interactive
                        constraints:(NSArray<NSLayoutConstraint *> *(^)(UIView *glass))constraints {
    if (!source || !carrier) return nil;
    DKChatGlassSlot *slot = [self slotForSource:source in:carrier initialFrame:CGRectZero];
    // 约束另一端的视图被宿主移出层级时约束随之失效，下一轮重新贴上。
    BOOL pinned = slot.pins.count > 0;
    for (NSLayoutConstraint *pin in slot.pins) pinned = pinned && pin.active;
    if (!pinned) {
        [NSLayoutConstraint deactivateConstraints:slot.pins ?: @[]];
        slot.glass.translatesAutoresizingMaskIntoConstraints = NO;
        slot.pins = constraints(slot.glass);
        [NSLayoutConstraint activateConstraints:slot.pins];
    }
    [self configureSlot:slot shape:shape radius:radius interactive:interactive tint:nil];
    return slot.glass;
}

- (DKChatGlassSlot *)slotForSource:(UIView *)source in:(UIView *)carrier initialFrame:(CGRect)frame {
    DKChatGlassSlot *slot = [self existingSlotForSource:source];
    BOOL created = !slot;
    if (!slot) {
        slot = [DKChatGlassSlot new];
        slot.source = source;
        slot.glass = [[DKChatGlassView alloc] initWithFrame:CGRectZero];
        slot.glass.userInteractionEnabled = NO;
        slot.glass.flexSourceView = source;
        [_slots addObject:slot];
    }
    slot.retirement = nil;
    [_wanted addObject:slot];
    if (created && _animateSlotChanges) {
        [UIView performWithoutAnimation:^{
            slot.glass.frame = frame;
            [carrier insertSubview:slot.glass atIndex:0];
        }];
    } else if (!DKChatGlassSitsAtBack(slot.glass, carrier)) {
        [carrier insertSubview:slot.glass atIndex:0];
    }
    return slot;
}

- (void)configureSlot:(DKChatGlassSlot *)slot
                shape:(DKChatGlassShape)shape
               radius:(CGFloat)radius
          interactive:(BOOL)interactive
                 tint:(UIColor *)tint {
    DKChatGlassView *glass = slot.glass;
    if (!slot.configured || slot.shape != shape || slot.radius != radius) {
        slot.shape = shape;
        slot.radius = radius;
        UICornerRadius *fixed = [DKCornerRadiusClass() fixedRadius:radius];
        glass.cornerConfiguration = shape == DKChatGlassShapeCard
            ? [DKCornerConfigurationClass() configurationWithUniformTopRadius:fixed
                                                          uniformBottomRadius:[DKCornerRadiusClass() containerConcentricRadiusWithMinimum:radius]]
            : [DKCornerConfigurationClass() configurationWithUniformRadius:fixed];
    }
    BOOL tintChanged = slot.tint != tint && ![slot.tint isEqual:tint];
    if (!slot.configured || slot.clear != _clear || slot.style != _style || slot.interactive != interactive || tintChanged) {
        slot.clear = _clear;
        slot.style = _style;
        slot.interactive = interactive;
        slot.tint = tint;
        glass.overrideUserInterfaceStyle = _clear ? UIUserInterfaceStyleUnspecified : _style;
        UIGlassEffect *effect = [DKGlassEffectClass() effectWithStyle:_clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
        effect.interactive = interactive;
        effect.tintColor = tint ?: (_clear ? DKGlassTintForStyle(_style) : nil);
        if (_animateSlotChanges && !slot.configured) {
            [glass applyEffect:effect];
        } else {
            [UIView performWithoutAnimation:^{ [glass applyEffect:effect]; }];
        }
    }
    slot.configured = YES;
}

#pragma mark mask

- (void)maskView:(UIView *)view toGlass:(UIVisualEffectView *)glass {
    if (!view || !glass.superview) return;
    DKChatGlassMask *mask = nil;
    for (DKChatGlassMask *item in _masks) if (item.view == view) { mask = item; break; }
    if (view.layer.mask && view.layer.mask != mask.layer) return;
    if (!mask) {
        mask = [DKChatGlassMask new];
        mask.view = view;
        mask.layer = [CAShapeLayer layer];
        [_masks addObject:mask];
    }
    [_wanted addObject:mask];
    // mask 的坐标系是 view 的可见区域（bounds），滚动视图的 bounds 原点随滚动变化，路径按它换算。
    CGRect rect = [glass.superview convertRect:glass.frame toView:view];
    rect.origin.x -= CGRectGetMinX(view.bounds);
    rect.origin.y -= CGRectGetMinY(view.bounds);
    UIBezierPath *path = DKChatRoundedPath(rect,
        [glass effectiveRadiusForCorner:UIRectCornerTopLeft], [glass effectiveRadiusForCorner:UIRectCornerTopRight],
        [glass effectiveRadiusForCorner:UIRectCornerBottomRight], [glass effectiveRadiusForCorner:UIRectCornerBottomLeft]);
    mask.layer.frame = view.bounds;
    mask.layer.path = path.CGPath;
    if (view.layer.mask != mask.layer) view.layer.mask = mask.layer;
}

- (void)followBoundsOfMaskedView:(UIView *)view {
    for (DKChatGlassMask *mask in _masks) {
        if (mask.view != view || view.layer.mask != mask.layer || CGRectEqualToRect(mask.layer.frame, view.bounds)) continue;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        mask.layer.frame = view.bounds;
        [CATransaction commit];
    }
}

@end
