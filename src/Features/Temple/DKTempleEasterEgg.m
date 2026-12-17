// Adapted from TempleLab/DTempleSu d550fe26 (MIT). Copyright (c) 2026 TempleLab.
// Full license: legal/DTempleSu-MIT.txt. Integration changes: doimty, 2026-12-17.
#import "DKTempleEasterEgg.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const NSInteger kDKTempleEggTarget = 20;
static const NSInteger kDKTempleEggClownCount = 80;

static UIWindow *gDKTempleEggWindow = nil;
static NSInteger gDKTempleEggTaps = 0;

#pragma mark - panel

@interface DKTempleEggViewController : UIViewController
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UILabel *giftLabel;
@property (nonatomic, strong) UILabel *progressLabel;
@property (nonatomic, strong) UIImpactFeedbackGenerator *haptics;
+ (void)tearDown;
@end

@implementation DKTempleEggViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.0];

    UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onBackgroundTap:)];
    bgTap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:bgTap];

    [self buildCard];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.card.center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
}

- (void)buildCard {
    CGFloat w = 280.0;
    CGFloat h = 262.0;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.autoresizingMask = UIViewAutoresizingNone;
    [self.view addSubview:card];
    self.card = card;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, w, 24)];
    title.text = @"DTempleSu 彩蛋";
    title.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    title.textColor = [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:1.0];
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(20, 54, w - 40, 20)];
    tip.text = @"连点下方礼盒 20 次，欣赏彩蛋动画";
    tip.font = [UIFont systemFontOfSize:13.0];
    tip.textColor = [UIColor colorWithRed:0.55 green:0.56 blue:0.60 alpha:1.0];
    tip.textAlignment = NSTextAlignmentCenter;
    tip.numberOfLines = 1;
    [card addSubview:tip];

    UILabel *gift = [[UILabel alloc] initWithFrame:CGRectMake((w - 110) / 2.0, 84, 110, 96)];
    gift.text = @"🎁";
    gift.font = [UIFont systemFontOfSize:62.0];
    gift.textAlignment = NSTextAlignmentCenter;
    gift.userInteractionEnabled = YES;
    [card addSubview:gift];
    self.giftLabel = gift;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onGiftTap:)];
    [gift addGestureRecognizer:tap];

    UILabel *progress = [[UILabel alloc] initWithFrame:CGRectMake(0, 186, w, 18)];
    progress.text = [NSString stringWithFormat:@"0 / %ld", (long)kDKTempleEggTarget];
    progress.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    progress.textColor = [UIColor colorWithRed:0.55 green:0.56 blue:0.60 alpha:1.0];
    progress.textAlignment = NSTextAlignmentCenter;
    [card addSubview:progress];
    self.progressLabel = progress;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(0, h - 46, w, 46);
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:16.0];
    [close setTitleColor:[UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:1.0] forState:UIControlStateNormal];
    [close addTarget:self action:@selector(onCloseTap:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, h - 46, w, 0.5)];
    line.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.08];
    [card addSubview:line];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [UIView animateWithDuration:0.2 animations:^{
        self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    }];
}

- (void)onBackgroundTap:(UITapGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.view];
    if (!CGRectContainsPoint(self.card.frame, p)) [self closePanel];
}

- (void)onCloseTap:(UIButton *)b {
    [self closePanel];
}

- (void)onGiftTap:(UITapGestureRecognizer *)g {
    if (gDKTempleEggTaps >= kDKTempleEggTarget) return;
    gDKTempleEggTaps++;

    self.progressLabel.text = [NSString stringWithFormat:@"%ld / %ld", (long)gDKTempleEggTaps, (long)kDKTempleEggTarget];
    self.progressLabel.textColor = [UIColor colorWithRed:0.996 green:0.173 blue:0.333 alpha:1.0];

    if (!self.haptics) {
        self.haptics = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [self.haptics prepare];
    }
    [self.haptics impactOccurred];

    // 每次点击都从头起跳、允许打断，连点再快也不会排队，不会觉得"点了没反应"。
    [UIView animateWithDuration:0.06 delay:0.0
                        options:(UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut)
                     animations:^{
        self.giftLabel.transform = CGAffineTransformMakeScale(1.16, 1.16);
        self.giftLabel.alpha = 0.82;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.14 delay:0.0
                            options:(UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut)
                         animations:^{
            self.giftLabel.transform = CGAffineTransformIdentity;
            self.giftLabel.alpha = 1.0;
        } completion:nil];
    }];

    if (gDKTempleEggTaps >= kDKTempleEggTarget) [self unlock];
}

- (void)unlock {
    self.giftLabel.userInteractionEnabled = NO;
    UINotificationFeedbackGenerator *gen = [[UINotificationFeedbackGenerator alloc] init];
    [gen notificationOccurred:UINotificationFeedbackTypeSuccess];

    UIView *host = self.view;
    [UIView animateWithDuration:0.18 animations:^{
        self.card.alpha = 0.0;
        self.card.transform = CGAffineTransformMakeScale(0.88, 0.88);
    } completion:^(BOOL finished) {
        [self.card removeFromSuperview];
        [UIView animateWithDuration:0.6 animations:^{
            host.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.0];
        }];
        [self rainInView:host];
    }];
}

- (void)rainInView:(UIView *)host {
    host.userInteractionEnabled = NO;
    CGFloat H = MAX(host.bounds.size.height, CGRectGetHeight([UIScreen mainScreen].bounds));
    CGFloat W = MAX(host.bounds.size.width, CGRectGetWidth([UIScreen mainScreen].bounds));

    for (NSInteger i = 0; i < kDKTempleEggClownCount; i++) {
        NSTimeInterval delay = i * 0.055;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            CGFloat size = (CGFloat)(28 + arc4random_uniform(26));
            CGFloat x = (CGFloat)arc4random_uniform((uint32_t)MAX(1.0, W - size));
            UILabel *clown = [[UILabel alloc] initWithFrame:CGRectMake(x, -size - 24.0, size, size)];
            clown.text = @"🤡";
            clown.font = [UIFont systemFontOfSize:size * 0.78];
            clown.textAlignment = NSTextAlignmentCenter;
            clown.userInteractionEnabled = NO;
            [host addSubview:clown];

            CGFloat drift = (CGFloat)((int)arc4random_uniform(120) - 60);
            CGFloat dur = 2.6 + (CGFloat)arc4random_uniform(180) / 100.0;
            [UIView animateWithDuration:dur delay:0.0 options:UIViewAnimationOptionCurveLinear animations:^{
                clown.center = CGPointMake(clown.center.x + drift, H + size);
            } completion:^(BOOL finished) {
                [clown removeFromSuperview];
            }];

            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
            spin.fromValue = @0.0;
            CGFloat turns = (CGFloat)(arc4random_uniform(3) + 1);
            CGFloat dir = (arc4random_uniform(2) == 0) ? -1.0 : 1.0;
            spin.toValue = @(M_PI * 2.0 * turns * dir);
            spin.duration = dur;
            spin.repeatCount = HUGE_VALF;
            [clown.layer addAnimation:spin forKey:@"dtemplesu.spin"];
        });
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [DKTempleEggViewController tearDown];
    });
}

+ (void)tearDown {
    UIWindow *w = gDKTempleEggWindow;
    gDKTempleEggWindow = nil;
    gDKTempleEggTaps = 0;
    if (!w) return;
    [UIView animateWithDuration:0.25 animations:^{
        w.alpha = 0.0;
    } completion:^(BOOL finished) {
        w.hidden = YES;
        w.rootViewController = nil;
    }];
}

- (void)closePanel {
    [DKTempleEggViewController tearDown];
}

@end

#pragma mark - window

static UIWindowScene *DKTempleEggActiveScene(void) {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)scene;
        }
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (w.isKeyWindow && w.windowScene) return w.windowScene;
        }
    }
    return nil;
}

void DKTempleShowEasterEggPanel(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gDKTempleEggWindow) return;
        if (UIAccessibilityIsReduceMotionEnabled()) return;
        gDKTempleEggTaps = 0;

        UIWindow *window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        if (@available(iOS 13.0, *)) {
            UIWindowScene *scene = DKTempleEggActiveScene();
            if (scene) window.windowScene = scene;
        }
        window.windowLevel = UIWindowLevelAlert + 1;
        window.backgroundColor = [UIColor clearColor];
        window.rootViewController = [[DKTempleEggViewController alloc] init];
        window.hidden = NO;
        gDKTempleEggWindow = window;
    });
}
