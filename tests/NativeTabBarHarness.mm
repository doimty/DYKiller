// Compile the production implementation before its Logos hook/setting entry points.
// UIKit effects, the private UIKit platter, colour selection, item images and
// async mirroring are real. Only the Douyin host and unrelated modules are fixtures.
#import "DKGlassTabBarUnderTest.inc"

@implementation AWENormalModeTabBar
@end

@interface DKFixtureTextView : UIView
@property (nonatomic, strong) UILabel *label;
@end
@implementation DKFixtureTextView
@end

@interface DKFixtureButton : UIView
@property (nonatomic) long long type;
@property (nonatomic) NSInteger validIndex;
@property (nonatomic, strong) DKFixtureTextView *innerView;
@property (nonatomic, copy) NSString *tabID;
@end
@implementation DKFixtureButton
@end

@interface DKFixtureBar : AWENormalModeTabBar
@property (nonatomic, copy) NSArray *tabBarButtons;
@end
@implementation DKFixtureBar
@end

@interface DKFixtureController : UITabBarController
@property (nonatomic) NSInteger lastForwardedIndex;
@property (nonatomic) BOOL cameraForwarded;
@end
@implementation DKFixtureController
- (void)tabBarButtonDidTouchUpInside:(DKFixtureButton *)button gestureRecognizer:(id)gesture {
    self.lastForwardedIndex = button.validIndex;
}
- (void)plusTabBarButtonDidClick:(id)button { self.cameraForwarded = YES; }
@end

static DKTabBarCollapseSide fixtureCollapseSide = DKTabBarCollapseSideOff;
// Outside this test's scope: settings UI, optional custom photos, iPad layout,
// audio overlays and gesture installation. Do not replace glass/ink functions.
NSInteger DKAdjustValue(NSString *key) { return 100; }
void DKAudioVisualizerLayout(UIView *view) {}
void DKDoubleColumnImmersionSetNeedsUpdate(void) {}
void DKGlassPadElementsLayout(UIView *bar, CGRect frame) {}
CGFloat DKGlassPadGroupLeft(UIView *bar, CGRect frame) { return CGRectGetMinX(frame); }
void DKPlaybackOverlayRefresh(void) {}
UIImage *DKPlusIconCustom(void) { return nil; }
DKPlusStyle DKPlusCurrentStyle(void) { return DKPlusStyleCamera; }
void DKTabBarBackdropSetNeedsUpdate(void) {}
NSString *DKTabBarButtonTabID(id button) { return [button tabID]; }
DKTabBarCollapseSide DKTabBarCollapseCurrentSide(void) { return fixtureCollapseSide; }
void DKTabBarCollapseAttach(UIView *view) {}
void DKTabBarCollapseDetach(void) {}
DKTabBarStyle DKTabBarCurrentStyle(void) { return DKTabBarStyleIconText; }
UIImage *DKTabBarCustomIcon(NSString *tabID) { return nil; }
UIImage *DKTabBarCustomIconScaled(NSString *tabID, CGFloat side) { return nil; }
void DKTabBarPageImmersionSetNeedsUpdate(void) {}
BOOL DKTabBarRemovalHides(id button) { return NO; }

static NSString *DKDocuments(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

static CGFloat DKImageInkWhite(UIImage *image) {
    if (!image.CGImage) return -1;
    size_t width = CGImageGetWidth(image.CGImage), height = CGImageGetHeight(image.CGImage);
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width * 4,
                                                space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image.CGImage);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    const uint8_t *bytes = (const uint8_t *)pixels.bytes;
    double rgb = 0, alpha = 0;
    for (size_t i = 0; i < width * height * 4; i += 4) {
        rgb += bytes[i] + bytes[i + 1] + bytes[i + 2];
        alpha += bytes[i + 3];
    }
    return alpha ? rgb / (3 * alpha) : -1;
}

static BOOL DKTintIsDark(UIColor *tint) {
    CGFloat white = 1, alpha = 0;
    return tint && [tint getWhite:&white alpha:&alpha] && white < 0.01 && fabs(alpha - 0.30) < 0.01;
}

@interface DKNativeDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) DKFixtureController *controller;
@property (nonatomic, strong) DKFixtureBar *bar;
@property (nonatomic, strong) NSMutableDictionary *checks;
@property (nonatomic, strong) NSMutableDictionary *states;
@property (nonatomic, strong) NSArray *originalItems;
@end

@implementation DKNativeDelegate
- (void)setHostColour:(UIColor *)colour {
    for (DKFixtureButton *button in self.bar.tabBarButtons) button.innerView.label.textColor = colour;
}
- (void)capture:(NSString *)name {
    [self.window layoutIfNeeded];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:self.window.bounds];
    UIImage *image = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
        [self.window drawViewHierarchyInRect:self.window.bounds afterScreenUpdates:YES];
    }];
    [UIImagePNGRepresentation(image) writeToFile:[DKDocuments() stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
    self.states[name] = @{@"material": DKGlassPlatterGlassStatus(), @"ink": DKGlassInkStatus(),
        @"platter_class": gPlatter ? NSStringFromClass(gPlatter.class) : @"nil",
        @"bar_style": @(gBar.overrideUserInterfaceStyle), @"ink_style": @(gInkStyle),
        @"platter_style": @(gPlatter.traitCollection.userInterfaceStyle),
        @"selected_image_white": @(DKImageInkWhite(gBar.items.firstObject.selectedImage))};
}
- (void)afterLayout:(dispatch_block_t)block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), block);
}
- (void)checkAppearance:(NSString *)name style:(UIUserInterfaceStyle)style {
    self.checks[[name stringByAppendingString:@"_bar"]] = @(gBar.overrideUserInterfaceStyle == style);
    self.checks[[name stringByAppendingString:@"_platter"]] = @(gPlatter && gPlatter.traitCollection.userInterfaceStyle == style);
    self.checks[[name stringByAppendingString:@"_camera"]] = @(gPlusKey.overrideUserInterfaceStyle == style);
    BOOL matchingInk = gInkStyle == style && gBar.items.count == 4;
    for (UITabBarItem *item in gBar.items) {
        CGFloat white = style == UIUserInterfaceStyleDark ? 1 : 0;
        matchingInk = matchingInk && fabs(DKImageInkWhite(item.selectedImage) - white) < 0.01
            && fabs(DKImageInkWhite(item.image) - white) < 0.01;
    }
    self.checks[[name stringByAppendingString:@"_baked_ink"]] = @(matchingInk);
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.checks = [NSMutableDictionary dictionary];
    self.states = [NSMutableDictionary dictionary];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:DKKeyGlassTabBar];
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:DKKeyGlassTabBarClear];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleLight; // Douyin pins its window light.
    self.controller = [DKFixtureController new];
    self.controller.viewControllers = @[[UIViewController new], [UIViewController new], [UIViewController new], [UIViewController new]];
    self.controller.tabBar.hidden = YES;
    self.controller.view.backgroundColor = [UIColor colorWithWhite:0.50 alpha:1];
    self.window.rootViewController = self.controller;
    // A varied backdrop allows inspecting the native material in the evidence screenshots.
    for (NSInteger i = 0; i < 10; i++) {
        UIView *stripe = [[UIView alloc] initWithFrame:CGRectMake(i * 50, 0, 25, 1000)];
        stripe.backgroundColor = [UIColor colorWithRed:0.24 green:0.42 blue:0.61 alpha:1];
        [self.controller.view addSubview:stripe];
    }
    UILabel *description = [[UILabel alloc] initWithFrame:CGRectMake(24, 100, 330, 130)];
    description.text = @"DYKiller native tab bar\nReal UIKit glass / fixture host\nVideo: dark glass + white ink\nBright page: light glass + black ink";
    description.numberOfLines = 0;
    description.textColor = UIColor.whiteColor;
    [self.controller.view addSubview:description];
    CGRect bounds = self.window.bounds;
    self.bar = [[DKFixtureBar alloc] initWithFrame:CGRectMake(0, CGRectGetHeight(bounds) - 140, CGRectGetWidth(bounds), 110)];
    UITabBarAppearance *appearance = [UITabBarAppearance new];
    [appearance configureWithTransparentBackground];
    self.bar.standardAppearance = appearance;
    self.bar.scrollEdgeAppearance = appearance;
    NSArray *titles = @[@"首页", @"朋友", @"消息", @"我", @"拍摄"];
    NSArray *tabIDs = @[@"homepage_home", @"homepage_familiar", @"homepage_notification", @"homepage_profile", @"homepage_publish"];
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count; i++) {
        DKFixtureButton *button = [DKFixtureButton new];
        button.type = i == 4 ? 2 : 0;
        button.validIndex = i == 4 ? 0 : (NSInteger)i;
        button.tabID = tabIDs[i];
        button.innerView = [DKFixtureTextView new];
        button.innerView.label = [UILabel new];
        button.innerView.label.text = titles[i];
        button.innerView.label.textColor = UIColor.whiteColor;
        [button.innerView addSubview:button.innerView.label];
        [button addSubview:button.innerView];
        [self.bar addSubview:button];
        [buttons addObject:button];
    }
    self.bar.tabBarButtons = buttons;
    [self.controller.view addSubview:self.bar];
    [self.window makeKeyAndVisible];
    [self afterLayout:^{
        DKGlassUpdate(self.bar);
        [self afterLayout:^{ [self regularDark]; }];
    }];
    return YES;
}
- (void)regularDark {
    self.checks[@"window_stays_light"] = @(self.window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleLight);
    self.checks[@"native_not_legacy"] = @(gBar && !gLegacyCapsule && [gPlusKey.effect isKindOfClass:UIGlassEffect.class]);
    self.checks[@"real_uikit_platter"] = @(gPlatter && [gPlatter isKindOfClass:NSClassFromString(kDKPlatterClass)]);
    self.checks[@"four_mirrored_tabs"] = @(gBar.items.count == 4);
    [self checkAppearance:@"regular_video" style:UIUserInterfaceStyleDark];
    [self capture:@"native-regular-video"];
    self.originalItems = gBar.items;
    [self setHostColour:[UIColor colorWithRed:22.0/255 green:24.0/255 blue:35.0/255 alpha:1]];
    DKGlassScheduleMirror(); // No production layout hook: the async mirror must update both itself.
    [self afterLayout:^{ [self regularLight]; }];
}
- (void)regularLight {
    [self checkAppearance:@"regular_bright_page" style:UIUserInterfaceStyleLight];
    self.checks[@"async_keeps_item_identity"] = @(self.originalItems.firstObject == gBar.items.firstObject);
    [self capture:@"native-regular-bright"];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:DKKeyGlassTabBarClear];
    [self setHostColour:UIColor.whiteColor];
    gGlassStyle = UIUserInterfaceStyleUnspecified; // Same invalidation as the production material-setting callback.
    DKGlassUpdate(self.bar);
    [self afterLayout:^{ [self clearDark]; }];
}
- (void)clearDark {
    [self checkAppearance:@"clear_video" style:UIUserInterfaceStyleDark];
    UIGlassEffect *effect = [gPlatter valueForKey:kDKPlatterGlassKey];
    self.checks[@"clear_video_native_tinted_platter"] = @([effect isKindOfClass:UIGlassEffect.class] && DKTintIsDark(effect.tintColor));
    self.checks[@"clear_video_native_tinted_camera"] = @(DKTintIsDark(((UIGlassEffect *)gPlusKey.effect).tintColor));
    [self capture:@"native-clear-video"];
    [self setHostColour:UIColor.blackColor];
    DKGlassScheduleMirror();
    [self afterLayout:^{ [self clearLight]; }];
}
- (void)clearLight {
    [self checkAppearance:@"clear_bright_page" style:UIUserInterfaceStyleLight];
    self.checks[@"clear_bright_removes_dark_tint"] = @(((UIGlassEffect *)[gPlatter valueForKey:kDKPlatterGlassKey]).tintColor == nil && ((UIGlassEffect *)gPlusKey.effect).tintColor == nil);
    [self capture:@"native-clear-bright"];
    UIColor *dynamic = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? UIColor.whiteColor : UIColor.blackColor;
    }];
    [self setHostColour:dynamic];
    DKGlassSyncAppearance(self.bar.tabBarButtons, 0, UIUserInterfaceStyleLight);
    UIColor *sample = gInkHostColor;
    NSUInteger resolves = gInkResolveCount;
    DKGlassSyncAppearance(self.bar.tabBarButtons, 0, UIUserInterfaceStyleDark);
    self.checks[@"dynamic_same_pointer_reresolves"] = @(sample == gInkHostColor && gInkResolveCount == resolves + 1 && gInkStyle == UIUserInterfaceStyleDark);
    // UIKit resolves descendant traitCollection on its next view update. Verify
    // the effective trait after that update, as in the other material cases.
    [self afterLayout:^{
        [self checkAppearance:@"dynamic_dark" style:UIUserInterfaceStyleDark];
        NSUInteger applies = gInkApplyCount;
        DKGlassSyncAppearance(self.bar.tabBarButtons, 0, UIUserInterfaceStyleDark);
        self.checks[@"stable_colour_does_not_rebuild"] = @(gInkApplyCount == applies && gInkResolveCount == resolves + 1);
        [self setHostColour:[UIColor colorWithWhite:0 alpha:0.1]];
        DKGlassSyncAppearance(self.bar.tabBarButtons, 0, UIUserInterfaceStyleLight);
        self.checks[@"transition_fade_keeps_polarity"] = @(gGlassStyle == UIUserInterfaceStyleDark && gInkStyle == UIUserInterfaceStyleDark);
        [(DKGlassTabBarProxy *)gProxy forwardSelectionAtIndex:2];
        [(DKGlassTabBarProxy *)gProxy plusKeyDidTap];
        self.checks[@"host_tab_and_camera_forwarding"] = @(self.controller.lastForwardedIndex == 2 && self.controller.cameraForwarded);
        // Clear -> Regular must restore UIKit's effect while keeping page traits aligned.
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:DKKeyGlassTabBarClear];
        [self setHostColour:UIColor.whiteColor];
        gGlassStyle = UIUserInterfaceStyleUnspecified;
        DKGlassUpdate(self.bar);
        [self afterLayout:^{ [self restoredRegular]; }];
    }];
}
- (void)restoredRegular {
    [self checkAppearance:@"restored_regular" style:UIUserInterfaceStyleDark];
    self.checks[@"regular_restores_original_effect"] = @(objc_getAssociatedObject(gPlatter, &kDKPlatterAppliedStyleKey) == nil);
    fixtureCollapseSide = DKTabBarCollapseSideLeft;
    DKGlassUpdate(self.bar);
    [self afterLayout:^{ [self collapseHost]; }];
}
- (void)collapseHost {
    self.checks[@"controller_managed_bar_uses_page_style"] = @(gBarHost && gBarHost.overrideUserInterfaceStyle == UIUserInterfaceStyleDark && gBar.overrideUserInterfaceStyle == UIUserInterfaceStyleDark);
    self.checks[@"collapse_platter_uses_page_style"] = @(gCollapsePlatter && gCollapsePlatter.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    [self capture:@"native-controller-video"];
    DKGlassTeardown(self.bar, self.bar.tabBarButtons);
    fixtureCollapseSide = DKTabBarCollapseSideOff;
    // Force only this production rendering path, without pretending to run iOS 15.
    DKGlassLegacyUpdate(self.bar);
    [self afterLayout:^{
        self.checks[@"forced_legacy_video_style"] = @(gLegacyCapsule.overrideUserInterfaceStyle == UIUserInterfaceStyleDark && gInkStyle == UIUserInterfaceStyleDark && [gPlusKey.effect isKindOfClass:UIBlurEffect.class]);
        [self legacyVideoWithClear:NO brightFrame:YES];
    }];
}
- (void)legacyVideoWithClear:(BOOL)clear brightFrame:(BOOL)brightFrame {
    // Test the video page over an all-white frame as well as an all-black frame.
    // Hide fixture stripes so a background sample has one unambiguous source.
    for (UIView *view in self.controller.view.subviews) if (view != self.bar) view.hidden = YES;
    self.controller.view.backgroundColor = brightFrame ? UIColor.whiteColor : UIColor.blackColor;
    [NSUserDefaults.standardUserDefaults setBool:clear forKey:DKKeyGlassTabBarClear];
    [self setHostColour:UIColor.whiteColor];
    DKGlassLegacyUpdate(self.bar);
    [self afterLayout:^{
        NSString *name = [NSString stringWithFormat:@"legacy-%@-video-%@-frame", clear ? @"clear" : @"regular", brightFrame ? @"white" : @"black"];
        CGFloat white = 1, alpha = 0;
        [gLegacyCapsule.contentView.backgroundColor getWhite:&white alpha:&alpha];
        self.checks[[name stringByAppendingString:@"_dark_tint"]] = @(white < 0.01 && alpha >= 0.34 && gLegacyCapsule.overrideUserInterfaceStyle == UIUserInterfaceStyleDark);
        BOOL gradientRim = gLegacyCapsule.layer.borderWidth > 0;
        for (CALayer *sub in gLegacyCapsule.layer.sublayers) {
            if ([sub isKindOfClass:CAGradientLayer.class] && [sub.mask isKindOfClass:CAShapeLayer.class] && !sub.hidden
                && ((CAGradientLayer *)sub).colors.count == 6 && ((CAShapeLayer *)sub.mask).path != NULL) gradientRim = YES;
        }
        self.checks[[name stringByAppendingString:@"_rim_and_blur"]] = @(gradientRim && [gLegacyCapsule.effect isKindOfClass:UIBlurEffect.class]);
        [self capture:name];
        [self recordLegacyContrast:name];
        if (!clear) [self legacyVideoWithClear:YES brightFrame:brightFrame];
        else if (brightFrame) [self legacyVideoWithClear:NO brightFrame:NO];
        else {
            self.controller.view.backgroundColor = UIColor.whiteColor;
            [self setHostColour:UIColor.blackColor];
            DKGlassScheduleMirror();
            [self afterLayout:^{
                self.checks[@"forced_legacy_async_bright_style"] = @(gLegacyCapsule.overrideUserInterfaceStyle == UIUserInterfaceStyleLight && gInkStyle == UIUserInterfaceStyleLight && [gPlusKey.effect isKindOfClass:UIBlurEffect.class]);
                [self capture:@"legacy-clear-bright-page"];
                [self recordLegacyContrast:@"legacy-clear-bright-page"];
                [self finish];
            }];
        }
    }];
}
- (void)recordLegacyContrast:(NSString *)name {
    UIImage *image = [UIImage imageWithContentsOfFile:[DKDocuments() stringByAppendingPathComponent:[name stringByAppendingString:@".png"]]];
    size_t width = CGImageGetWidth(image.CGImage), height = CGImageGetHeight(image.CGImage);
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width * 4,
                                                space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image.CGImage);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    const uint8_t *bytes = (const uint8_t *)pixels.bytes;
    auto linear = [](double value) { return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4); };
    // PNG reloads have scale=1; derive pixel density from the captured window.
    CGFloat scaleX = width / CGRectGetWidth(self.window.bounds);
    CGFloat scaleY = height / CGRectGetHeight(self.window.bounds);
    double minimum = 100;
    NSMutableArray *samples = [NSMutableArray array];
    for (NSUInteger i = 0; i < gLegacyButtons.count; i++) {
        UIButton *button = gLegacyButtons[i];
        // Beside the artwork, inside the capsule/selection, away from the rim.
        CGPoint point = [button convertPoint:CGPointMake(CGRectGetWidth(button.bounds) - 8, CGRectGetMidY(button.bounds)) toView:self.window];
        size_t x = MIN(width - 1, (size_t)MAX(0, point.x * scaleX));
        size_t y = MIN(height - 1, (size_t)MAX(0, point.y * scaleY));
        const uint8_t *pixel = bytes + (y * width + x) * 4;
        double r = pixel[0] / 255.0, g = pixel[1] / 255.0, b = pixel[2] / 255.0;
        BOOL selected = gBar.items[i] == gBar.selectedItem;
        double inkAlpha = selected ? 1 : kDKInkSecondaryAlpha;
        double ink = gInkStyle == UIUserInterfaceStyleDark ? 1 : 0;
        double background = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
        double text = 0.2126 * linear(ink * inkAlpha + r * (1 - inkAlpha))
            + 0.7152 * linear(ink * inkAlpha + g * (1 - inkAlpha))
            + 0.0722 * linear(ink * inkAlpha + b * (1 - inkAlpha));
        double ratio = (MAX(background, text) + 0.05) / (MIN(background, text) + 0.05);
        minimum = MIN(minimum, ratio);
        [samples addObject:@{@"tab": gBar.items[i].accessibilityLabel, @"background_rgb": @[@(pixel[0]), @(pixel[1]), @(pixel[2])], @"contrast": @(ratio)}];
    }
    NSMutableDictionary *state = [self.states[name] mutableCopy];
    state[@"background_samples"] = samples;
    state[@"minimum_contrast"] = @(minimum);
    self.states[name] = state;
    self.checks[[name stringByAppendingString:@"_contrast_4_5"]] = @(gLegacyButtons.count == 4 && minimum >= 4.5);
}
- (void)finish {
    BOOL passed = YES;
    for (NSNumber *value in self.checks.allValues) if (!value.boolValue) passed = NO;
    NSDictionary *result = @{@"passed": @(passed), @"checks": self.checks, @"states": self.states,
        @"runtime": UIDevice.currentDevice.systemVersion,
        @"scope": @"Production DKGlassTabBar functions and real UIKit glass on simulator; Douyin host fixtures. Not Douyin 41.3.0 or physical iOS 15/26.7.3 verification."};
    [[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:nil]
        writeToFile:[DKDocuments() stringByAppendingPathComponent:@"native-tabbar.json"] atomically:YES];
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(DKNativeDelegate.class)); }
}
