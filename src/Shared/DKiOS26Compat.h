#ifndef DKiOS26Compat_h
#define DKiOS26Compat_h

#import <UIKit/UIKit.h>

#if !defined(__IPHONE_26_0)
typedef NS_ENUM(NSInteger, UIGlassEffectStyle) {
    UIGlassEffectStyleRegular = 0,
    UIGlassEffectStyleClear = 1,
};

API_AVAILABLE(ios(26.0))
@interface UIGlassEffect : UIVisualEffect
+ (instancetype)effectWithStyle:(UIGlassEffectStyle)style;
@property (nonatomic, copy) UIColor *tintColor;
@property (nonatomic) BOOL interactive;
@end

API_AVAILABLE(ios(26.0))
@interface UIGlassContainerEffect : UIVisualEffect
@property (nonatomic) CGFloat spacing;
@end

// 16.5 SDK stub: no class-level availability so property/variable types compile; runtime goes through NSClassFromString.
@interface UICornerRadius : NSObject
+ (instancetype)fixedRadius:(CGFloat)radius;
+ (instancetype)containerConcentricRadiusWithMinimum:(CGFloat)minimum;
@end

// 16.5 SDK stub: no class-level availability so property/variable types compile; runtime goes through NSClassFromString.
@interface UICornerConfiguration : NSObject
+ (instancetype)configurationWithUniformRadius:(UICornerRadius *)radius;
+ (instancetype)configurationWithUniformTopRadius:(UICornerRadius *)topRadius
                               uniformBottomRadius:(UICornerRadius *)bottomRadius;
+ (instancetype)configurationWithUniformTopRadius:(UICornerRadius *)topRadius
                                  bottomLeftRadius:(UICornerRadius *)bottomLeftRadius
                                 bottomRightRadius:(UICornerRadius *)bottomRightRadius;
+ (instancetype)capsuleConfiguration;
@end

@interface UIView (DKiOS26Compat)
@property (nonatomic, copy) UICornerConfiguration *cornerConfiguration;
@end

API_AVAILABLE(ios(26.0))
@interface UIScrollEdgeEffect : NSObject
@property (nonatomic, getter=isHidden) BOOL hidden;
@end

@interface UIScrollView (DKiOS26Compat)
@property (nonatomic, strong, readonly) UIScrollEdgeEffect *topEdgeEffect API_AVAILABLE(ios(26.0));
@end

typedef NS_ENUM(NSInteger, UITabBarMinimizeBehavior) {
    UITabBarMinimizeBehaviorAutomatic = 0,
    UITabBarMinimizeBehaviorNever,
    UITabBarMinimizeBehaviorOnScrollDown,
    UITabBarMinimizeBehaviorOnScrollUp,
};

@interface UIButtonConfiguration (DKiOS26Compat)
+ (instancetype)glassButtonConfiguration API_AVAILABLE(ios(26.0));
+ (instancetype)clearGlassButtonConfiguration API_AVAILABLE(ios(26.0));
+ (instancetype)prominentGlassButtonConfiguration API_AVAILABLE(ios(26.0));
+ (instancetype)prominentClearGlassButtonConfiguration API_AVAILABLE(ios(26.0));
@end

@interface UITabBarController (DKiOS26Compat)
@property (nonatomic) UITabBarMinimizeBehavior tabBarMinimizeBehavior API_AVAILABLE(ios(26.0));
@end
#endif

#if !defined(__IPHONE_17_0)
API_AVAILABLE(ios(17.0))
@interface NSSymbolContentTransition : NSObject
@end
API_AVAILABLE(ios(17.0))
@interface NSSymbolReplaceContentTransition : NSSymbolContentTransition
+ (instancetype)replaceDownUpTransition;
@end
@interface UIImageView (DKiOS17CompatSymbol)
- (void)setSymbolImage:(UIImage *)symbolImage withContentTransition:(NSSymbolContentTransition *)transition API_AVAILABLE(ios(17.0));
@end
#endif

#if !defined(__IPHONE_17_0)
@interface UIWindowScene (DKiOS17Compat)
- (id)registerForTraitChanges:(NSArray *)traits
                  withHandler:(void (^)(id traitEnvironment, UITraitCollection *previousCollection))handler API_AVAILABLE(ios(17.0));
- (void)unregisterForTraitChanges:(id)registration API_AVAILABLE(ios(17.0));
@end
@interface UIView (DKiOS17Compat)
- (id)registerForTraitChanges:(NSArray *)traits
                  withHandler:(void (^)(id traitEnvironment, UITraitCollection *previousCollection))handler API_AVAILABLE(ios(17.0));
- (void)unregisterForTraitChanges:(id)registration API_AVAILABLE(ios(17.0));
@end
@interface UIViewController (DKiOS17Compat)
- (id)registerForTraitChanges:(NSArray *)traits
                  withHandler:(void (^)(id traitEnvironment, UITraitCollection *previousCollection))handler API_AVAILABLE(ios(17.0));
- (void)unregisterForTraitChanges:(id)registration API_AVAILABLE(ios(17.0));
@end
#endif

#if !defined(__IPHONE_26_0)
@interface UIView (DKiOS26CompatCorner)
- (CGFloat)effectiveRadiusForCorner:(UIRectCorner)corner API_AVAILABLE(ios(26.0));
@end
#endif

static inline Class DKTraitUserInterfaceStyleClass(void) {
    return NSClassFromString(@"UITraitUserInterfaceStyle");
}

static inline Class DKGlassEffectClass(void) {
    return NSClassFromString(@"UIGlassEffect");
}

static inline Class DKGlassContainerEffectClass(void) {
    return NSClassFromString(@"UIGlassContainerEffect");
}

static inline Class DKCornerConfigurationClass(void) {
    return NSClassFromString(@"UICornerConfiguration");
}

static inline Class DKCornerRadiusClass(void) {
    return NSClassFromString(@"UICornerRadius");
}

#endif /* DKiOS26Compat_h */
