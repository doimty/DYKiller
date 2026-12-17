#import <UIKit/UIKit.h>

// iOS 15+ fallback: system blur, continuous capsule, tint and highlight rim.
// No UIGlassEffect/UICornerConfiguration or private UIKit calls.
@interface DKLegacyGlassView : UIVisualEffectView
@property (nonatomic) BOOL clearMaterial;
@end
