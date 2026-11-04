//
//  DKDebugInspector.h
//  DYKiller
//

#ifndef DKDebugInspector_h
#define DKDebugInspector_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

void DKDebugInspectorInstall(void);
void DKDebugInspectorRefreshOverlay(void);

/// 从设置页等处触发一次页面导出，并把 diagnosticsText 一并打进包里（可空）。
void DKDebugExportPageWithDiagnostics(UIViewController *presenter, NSString *diagnosticsText);

#ifdef __cplusplus
}
#endif

#endif /* DKDebugInspector_h */
