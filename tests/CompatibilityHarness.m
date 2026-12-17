#import <UIKit/UIKit.h>
#import "DKLegacyGlassView.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKTempleLoginPay.h"
#import "DKTempleStatusProbe.h"
#import "DKTempleSafeMem.h"

@interface DKProbeUser : NSObject
@property (nonatomic, copy) NSString *userID;
@end
@implementation DKProbeUser
@end
@interface AWEUserService : NSObject
@property (nonatomic, strong) DKProbeUser *currentLoginUser;
+ (instancetype)sharedService;
@end
@implementation AWEUserService
+ (instancetype)sharedService {
    static AWEUserService *service;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        service = [self new];
        service.currentLoginUser = [DKProbeUser new];
        service.currentLoginUser.userID = @"fixture-123";
    });
    return service;
}
@end
@interface DKFixtureGrouponImpl : NSObject @end
@implementation DKFixtureGrouponImpl @end
@interface DKFixturePayServiceImpl : NSObject @end
@implementation DKFixturePayServiceImpl @end

// Exercise the production accessibility branch without changing simulator-wide settings.
@interface DKReducedGlassFixture : DKLegacyGlassView @end
@implementation DKReducedGlassFixture
- (BOOL)dk_reduceTransparencyEnabled { return YES; }
@end

@interface DKCompatibilityDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation DKCompatibilityDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *controller = [UIViewController new];
    self.window.rootViewController = controller;
    controller.view.backgroundColor = UIColor.systemBlueColor;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 180, 340, 100)];
    label.text = @"iOS 15 fallback · blur + capsule + rim";
    label.numberOfLines = 0;
    [controller.view addSubview:label];
    DKLegacyGlassView *glass = [[DKLegacyGlassView alloc] initWithFrame:CGRectMake(20, 300, 260, 62)];
    [controller.view addSubview:glass];
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSMutableDictionary *checks = [NSMutableDictionary dictionary];
        [glass layoutIfNeeded];
        checks[@"blur_is_system_effect"] = @([glass.effect isKindOfClass:UIBlurEffect.class]);
        checks[@"capsule_radius"] = @(fabs(glass.layer.cornerRadius - 31) < 0.01);
        BOOL gradientRim = NO;
        for (CALayer *sub in glass.layer.sublayers) {
            if ([sub isKindOfClass:CAGradientLayer.class] && [sub.mask isKindOfClass:CAShapeLayer.class] && !sub.hidden
                && ((CAGradientLayer *)sub).colors.count == 6 && ((CAShapeLayer *)sub.mask).path != NULL) gradientRim = YES;
        }
        checks[@"highlight_rim"] = @(gradientRim);
        glass.clearMaterial = YES;
        glass.frame = CGRectMake(20, 300, 180, 40);
        [glass layoutIfNeeded];
        checks[@"resize_updates_radius"] = @(fabs(glass.layer.cornerRadius - 20) < 0.01);
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [glass layoutIfNeeded];
        checks[@"dark_clear_still_blurs"] = @([glass.effect isKindOfClass:UIBlurEffect.class]);
        DKReducedGlassFixture *reduced = [[DKReducedGlassFixture alloc] initWithFrame:CGRectMake(20, 380, 260, 62)];
        reduced.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [controller.view addSubview:reduced];
        [reduced layoutIfNeeded];
        CGFloat white = 1, alpha = 0;
        [reduced.contentView.backgroundColor getWhite:&white alpha:&alpha];
        checks[@"reduced_dark_is_opaque_and_dark"] = @(reduced.effect == nil && fabs(white - 0.12) < 0.01 && alpha == 1);
        checks[@"reduced_keeps_highlight_rim"] = @(reduced.layer.borderWidth > 0 && reduced.layer.borderColor != NULL);
        reduced.clearMaterial = YES;
        [reduced layoutIfNeeded];
        [reduced.contentView.backgroundColor getWhite:&white alpha:&alpha];
        checks[@"reduced_clear_keeps_dark_contrast"] = @(reduced.effect == nil && fabs(white - 0.12) < 0.01 && alpha == 1);
        reduced.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        [reduced setNeedsLayout];
        [reduced layoutIfNeeded];
        [reduced.contentView.backgroundColor getWhite:&white alpha:&alpha];
        checks[@"reduced_light_is_opaque_and_light"] = @(reduced.effect == nil && fabs(white - 0.94) < 0.01 && alpha == 1);
        checks[@"legacy_tabbar_unlocked"] = @(DKGlassKeyAvailable(DKKeyGlassTabBar));
        checks[@"native_chat_stays_locked"] = @(!DKGlassKeyAvailable(DKKeyChatInputGlass));
        checks[@"native_collapse_stays_locked"] = @(!DKGlassKeyAvailable(DKKeyGlassTabBarCollapse));
        checks[@"native_sticker_stays_locked"] = @(!DKGlassKeyAvailable(DKKeyChatStickerGlass));
        checks[@"account_runtime_read"] = @([DKTempleCheckAccountIdentifier() isEqualToString:@"fixture-123"]);
        checks[@"capability_runtime_read"] = @(DKTempleCheckGrouponActive() && DKTempleCheckPayActive());
        vm_address_t region = 0;
        BOOL allocated = vm_allocate(mach_task_self(), &region, 2 * vm_page_size, VM_FLAGS_ANYWHERE) == KERN_SUCCESS;
        if (allocated) vm_protect(mach_task_self(), region + vm_page_size, vm_page_size, FALSE, VM_PROT_NONE);
        uint32_t value = 42;
        checks[@"memory_bounds"] = @(allocated && !DKTempleSafeReadableRange((void *)(region + vm_page_size - 1), 8));
        if (allocated) vm_protect(mach_task_self(), region, vm_page_size, FALSE, VM_PROT_READ);
        checks[@"memory_write_restores_protection"] = @(allocated && DKTempleSafeWrite((void *)region, &value, sizeof(value)) && *(uint32_t *)region == 42);
        vm_prot_t protection = 0;
        checks[@"memory_protection_restored"] = @(allocated && DKTempleRegion((void *)region, sizeof(value), &protection) && protection == VM_PROT_READ);
        if (allocated) vm_deallocate(mach_task_self(), region, 2 * vm_page_size);
        NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        NSBundle *foundation = [NSBundle bundleForClass:NSString.class];
        NSString *foundationID = foundation.bundleIdentifier;
        DKTempleSessionStart();
        DKTempleSessionStart(); // install must be idempotent
        checks[@"identity_main_bundle_only"] = @([NSBundle.mainBundle.bundleIdentifier isEqual:@"com.ss.iphone.ugc.Aweme"] && [foundation.bundleIdentifier isEqual:foundationID]);
        checks[@"identity_info_consistency"] = @([[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleIdentifier"] isEqual:NSBundle.mainBundle.infoDictionary[@"CFBundleIdentifier"]]);
        checks[@"identity_preserves_version"] = @([[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:version]);
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://example.invalid/"]];
        [request setValue:@"com.doimty.DKCompatibility" forHTTPHeaderField:@"X-Bundle-ID"];
        [request setValue:@"unchanged" forHTTPHeaderField:@"X-Unrelated"];
        checks[@"identity_matching_header"] = @([[request valueForHTTPHeaderField:@"X-Bundle-ID"] isEqual:@"com.ss.iphone.ugc.Aweme"]);
        checks[@"identity_other_header_preserved"] = @([[request valueForHTTPHeaderField:@"X-Unrelated"] isEqual:@"unchanged"]);
        [request setValue:@"another.app" forHTTPHeaderField:@"X-Bundle-ID"];
        checks[@"identity_other_app_preserved"] = @([[request valueForHTTPHeaderField:@"X-Bundle-ID"] isEqual:@"another.app"]);
        [request setValue:nil forHTTPHeaderField:@"X-Bundle-ID"];
        checks[@"identity_header_removal_preserved"] = @([request valueForHTTPHeaderField:@"X-Bundle-ID"] == nil);
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.HTTPAdditionalHeaders = @{@"X-App-Bundle-ID": @"com.doimty.DKCompatibility", @"Accept": @"application/json"};
        checks[@"identity_session_headers"] = @([configuration.HTTPAdditionalHeaders[@"X-App-Bundle-ID"] isEqual:@"com.ss.iphone.ugc.Aweme"] && [configuration.HTTPAdditionalHeaders[@"Accept"] isEqual:@"application/json"]);
        BOOL passed = YES;
        for (NSNumber *value in checks.allValues) if (!value.boolValue) passed = NO;
        NSDictionary *result = @{@"passed": @(passed), @"checks": checks, @"runtime": UIDevice.currentDevice.systemVersion,
            @"scope": @"Simulated host fixtures on current simulator; no Douyin or iOS 15 device verification", @"hooks": DKTempleRuntimeSummary()};
        NSString *path = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"compatibility.json"];
        [[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:nil] writeToFile:path atomically:YES];
    });
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(DKCompatibilityDelegate.class)); }
}
