//
//  DKGlassGuard.h
//  玻璃效果与音频可视化守卫：iOS 15+ 模拟底栏，iOS 26+ 系统液态与其他玻璃。
//

#ifndef DKGlassGuard_h
#define DKGlassGuard_h

#import <Foundation/Foundation.h>
#import "DKiOS26Compat.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 当前系统是否具备液态玻璃 API（iOS 26.0+）。进程内只算一次。
BOOL DKGlassOSAvailable(void);

/// 底栏可使用系统液态或 iOS 15+ 毛玻璃模拟；其余玻璃仍受系统 API 守卫。
BOOL DKGlassTabBarOSAvailable(void);

/// 逐项判断系统能力，供偏好读取与设置锁共用。
BOOL DKGlassKeyAvailable(NSString *key);

/// 该键是否属于液态玻璃 / 音频可视化守卫表。
BOOL DKGlassIsGatedKey(NSString *key);

#ifdef __cplusplus
}
#endif

#endif /* DKGlassGuard_h */
