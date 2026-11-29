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
@class AWEFeedVideoButton;

#ifdef __cplusplus
extern "C" {
#endif

/// 右侧互动栏玻璃是否生效：系统可用且开关打开。
BOOL DKFeedSideRailGlassEnabled(void);

/// 右侧互动栈布局后同步玻璃圆盘；不是右侧栈时直接返回。由元素栈的统一布局入口调用。
void DKFeedSideRailGlassApplyStack(AWEElementStackView *stack);

/// 设置改变后立即刷新已见过的右侧互动栈。
void DKFeedSideRailGlassRefresh(void);

/// 按钮换图后重同步所在行（0.7.11）：点赞态切换只触发按钮自身布局，不一定触发栈布局；
/// 由已有的 AWEFeedVideoButton layoutSubviews 钩子调用。图片没变时直接返回。
void DKFeedSideRailGlassResyncButtonRow(AWEFeedVideoButton *button);

#ifdef __cplusplus
}
#endif

#endif /* DKFeedSideRailGlass_h */
