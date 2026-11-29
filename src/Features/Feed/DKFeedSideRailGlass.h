//
//  DKFeedSideRailGlass.h
//  DYKiller
//
//  视频右侧互动栏液态玻璃：头像、点赞、评论、分享与玩同款按钮后面垫玻璃。
//

#ifndef DKFeedSideRailGlass_h
#define DKFeedSideRailGlass_h

#import <UIKit/UIKit.h>

@class AWEElementStackView;

#ifdef __cplusplus
extern "C" {
#endif

/// 右侧互动栏玻璃是否生效：系统可用且开关打开。
BOOL DKFeedSideRailGlassEnabled(void);

/// 右侧互动栈布局后同步玻璃圆盘；不是右侧栈时直接返回。由元素栈的统一布局入口调用。
void DKFeedSideRailGlassApplyStack(AWEElementStackView *stack);

/// 设置改变后立即刷新已见过的右侧互动栈。
void DKFeedSideRailGlassRefresh(void);

#ifdef __cplusplus
}
#endif

#endif /* DKFeedSideRailGlass_h */
