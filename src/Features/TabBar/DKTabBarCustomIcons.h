//
//  DKTabBarCustomIcons.h
//  DYKiller
//
//  底栏五个按钮的自定义图片：设置页选图 → 圆形裁剪 → 按抖音 tabID 存成 PNG。
//  与拍摄图标（DKPlusIcon）同一路做法：文件是唯一的状态来源，有图片即生效，
//  清除即恢复抖音默认，不另设开关。
//

#ifndef DKTabBarCustomIcons_h
#define DKTabBarCustomIcons_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 该 tab 的自定义图片；未设置返回 nil。只在主线程调用。
UIImage *DKTabBarCustomIcon(NSString *tabID);

/// 该 tab 的自定义图片，按边长缩放后的原色图；未设置或边长非法返回 nil。只在主线程调用。
UIImage *DKTabBarCustomIconScaled(NSString *tabID, CGFloat side);

/// 丢掉内存缓存并刷新两种底栏（下一次取图重新读盘）。
void DKTabBarCustomIconReload(void);

/// 设置行显示的状态文案：已自定义 / 抖音默认。
NSString *DKTabBarCustomIconDetail(NSString *tabID);

#ifdef __cplusplus
}
#endif

#endif /* DKTabBarCustomIcons_h */
