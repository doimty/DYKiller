#import "DKLegacyGlassView.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static CAShapeLayer *DKLegacyGlassStrokeMask(CGFloat lineWidth) {
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.fillColor = UIColor.clearColor.CGColor;
    mask.strokeColor = UIColor.blackColor.CGColor;
    mask.lineWidth = lineWidth;
    return mask;
}

static void DKLegacyGlassLayoutMask(CAShapeLayer *mask, CGRect bounds) {
    mask.frame = bounds;
    CGFloat inset = mask.lineWidth / 2.0;
    CGRect pathBounds = CGRectInset(mask.bounds, inset, inset);
    if (CGRectIsEmpty(pathBounds)) {
        mask.path = NULL;
        return;
    }
    CGFloat radius = MIN(CGRectGetWidth(pathBounds), CGRectGetHeight(pathBounds)) / 2.0;
    mask.path = [UIBezierPath bezierPathWithRoundedRect:pathBounds cornerRadius:radius].CGPath;
}

@implementation DKLegacyGlassView {
    UIUserInterfaceStyle _materialStyle;
    BOOL _materialApplied;
    BOOL _reduceTransparencyApplied;
    CAGradientLayer *_washLayer;
    CAGradientLayer *_rimLayer;
    CAGradientLayer *_shadeLayer;
    CAShapeLayer *_rimMaskLayer;
    CAShapeLayer *_shadeMaskLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
        self.accessibilityIdentifier = @"DYKiller.LegacyGlass";
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dk_accessibilityChanged:)
                                                   name:UIAccessibilityReduceTransparencyStatusDidChangeNotification object:nil];
    }
    return self;
}

- (void)dk_accessibilityChanged:(NSNotification *)notification {
    _materialApplied = NO;
    [self setNeedsLayout];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)setClearMaterial:(BOOL)clearMaterial {
    if (_materialApplied && _clearMaterial == clearMaterial) return;
    _clearMaterial = clearMaterial;
    _materialApplied = NO;
    [self setNeedsLayout];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    _materialApplied = NO;
    [self setNeedsLayout];
}

// Separate the accessibility query from drawing so material rendering can be
// exercised with both accessibility states without changing device settings.
- (BOOL)dk_reduceTransparencyEnabled { return UIAccessibilityIsReduceTransparencyEnabled(); }

- (void)dk_createLayersIfNeeded {
    if (_washLayer != nil) return;

    _washLayer = [CAGradientLayer layer];
    _washLayer.startPoint = CGPointMake(0.5, 0.0);
    _washLayer.endPoint = CGPointMake(0.5, 1.0);
    _washLayer.locations = @[@0.0, @0.45, @1.0];
    [self.contentView.layer insertSublayer:_washLayer atIndex:0];

    _shadeLayer = [CAGradientLayer layer];
    _shadeLayer.startPoint = CGPointMake(0.5, 0.0);
    _shadeLayer.endPoint = CGPointMake(0.5, 1.0);
    _shadeLayer.locations = @[@0.0, @0.56, @1.0];
    _shadeLayer.zPosition = 1.0;
    _shadeMaskLayer = DKLegacyGlassStrokeMask(1.3);
    _shadeLayer.mask = _shadeMaskLayer;
    [self.layer addSublayer:_shadeLayer];

    _rimLayer = [CAGradientLayer layer];
    _rimLayer.type = kCAGradientLayerAxial;
    CGFloat highlightAngle = 50.0 * M_PI / 180.0;
    CGPoint direction = CGPointMake(cos(highlightAngle), sin(highlightAngle));
    _rimLayer.startPoint = CGPointMake(0.5 - direction.x * 0.5, 0.5 - direction.y * 0.5);
    _rimLayer.endPoint = CGPointMake(0.5 + direction.x * 0.5, 0.5 + direction.y * 0.5);
    _rimLayer.locations = @[@0.0, @0.18, @0.40, @0.62, @0.84, @1.0];
    _rimLayer.zPosition = 2.0;
    _rimMaskLayer = DKLegacyGlassStrokeMask(1.0);
    _rimLayer.mask = _rimMaskLayer;
    [self.layer addSublayer:_rimLayer];
}

- (void)dk_updateAppearanceForStyle:(UIUserInterfaceStyle)style reduced:(BOOL)reduced {
    BOOL dark = style == UIUserInterfaceStyleDark;
    // Fixed variants are available since iOS 13. A white video frame or the
    // light host window must not turn a white-ink capsule into white frosting.
    UIBlurEffectStyle blur = dark
        ? (_clearMaterial ? UIBlurEffectStyleSystemUltraThinMaterialDark : UIBlurEffectStyleSystemMaterialDark)
        : (_clearMaterial ? UIBlurEffectStyleSystemUltraThinMaterialLight : UIBlurEffectStyleSystemMaterialLight);
    self.effect = reduced ? nil : [UIBlurEffect effectWithStyle:blur];

    CGFloat tintAlpha = dark ? (_clearMaterial ? 0.45 : 0.42) : (_clearMaterial ? 0.06 : 0.14);
    self.contentView.backgroundColor = reduced
        ? [UIColor colorWithWhite:dark ? 0.12 : 0.94 alpha:1.0]
        : [UIColor colorWithWhite:dark ? 0.0 : 1.0 alpha:tintAlpha];

    _washLayer.colors = @[
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.035 : 0.065].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.005].CGColor,
        (__bridge id)[UIColor colorWithWhite:0.0 alpha:dark ? 0.12 : 0.045].CGColor
    ];

    _rimLayer.colors = @[
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.62 : 0.86].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.22 : 0.30].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.02 : 0.03].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.05 : 0.06].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.30 : 0.40].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:dark ? 0.50 : 0.68].CGColor
    ];

    _shadeLayer.colors = @[
        (__bridge id)UIColor.clearColor.CGColor,
        (__bridge id)[UIColor colorWithWhite:0.0 alpha:dark ? 0.27 : 0.18].CGColor,
        (__bridge id)UIColor.clearColor.CGColor
    ];

    _washLayer.hidden = reduced;
    _rimLayer.hidden = reduced;
    _shadeLayer.hidden = reduced;
    self.layer.borderWidth = reduced ? 0.75 : 0.0;
    self.layer.borderColor = reduced
        ? [UIColor colorWithWhite:1.0 alpha:dark ? 0.30 : 0.60].CGColor
        : NULL;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // The host pins its window light. Respect the page style explicitly set by
    // the tab-bar mirror, even before UIKit propagates its resolved traits.
    UIUserInterfaceStyle style = self.overrideUserInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified) style = self.traitCollection.userInterfaceStyle;
    BOOL reduced = [self dk_reduceTransparencyEnabled];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self dk_createLayersIfNeeded];

    if (!_materialApplied || style != _materialStyle || reduced != _reduceTransparencyApplied) {
        _materialApplied = YES;
        _materialStyle = style;
        _reduceTransparencyApplied = reduced;
        [self dk_updateAppearanceForStyle:style reduced:reduced];
    }

    CGRect bounds = self.bounds;
    self.layer.cornerRadius = MIN(CGRectGetWidth(bounds), CGRectGetHeight(bounds)) / 2.0;
    _washLayer.frame = self.contentView.bounds;
    _rimLayer.frame = bounds;
    _shadeLayer.frame = bounds;
    DKLegacyGlassLayoutMask(_rimMaskLayer, _rimLayer.bounds);
    DKLegacyGlassLayoutMask(_shadeMaskLayer, _shadeLayer.bounds);
    [CATransaction commit];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    _materialApplied = NO;
    [self setNeedsLayout];
}
@end
