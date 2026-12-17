#import "DKLegacyGlassView.h"

@implementation DKLegacyGlassView {
    UIUserInterfaceStyle _materialStyle;
    BOOL _materialApplied;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
        self.layer.borderWidth = 0.75;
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

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds)) / 2.0;
    UIUserInterfaceStyle style = self.traitCollection.userInterfaceStyle;
    if (_materialApplied && style == _materialStyle) return;
    _materialApplied = YES;
    _materialStyle = style;
    BOOL dark = style == UIUserInterfaceStyleDark;
    BOOL reduced = UIAccessibilityIsReduceTransparencyEnabled();
    self.effect = reduced ? nil : [UIBlurEffect effectWithStyle:_clearMaterial ? UIBlurEffectStyleSystemUltraThinMaterial : UIBlurEffectStyleSystemMaterial];
    self.contentView.backgroundColor = reduced
        ? (dark ? [UIColor colorWithWhite:0.12 alpha:1.0] : [UIColor colorWithWhite:0.94 alpha:1.0])
        : [UIColor colorWithWhite:dark ? 0.0 : 1.0 alpha:_clearMaterial ? 0.06 : 0.14];
    self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:dark ? 0.30 : 0.60].CGColor;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    _materialApplied = NO;
    [self setNeedsLayout];
}
@end
