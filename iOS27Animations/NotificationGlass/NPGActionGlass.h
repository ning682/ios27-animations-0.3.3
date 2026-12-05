#pragma once
#import <UIKit/UIKit.h>
#import "NotificationGlassNamespace.h"

// Main-thread, idempotent installation; all callbacks share the independent gate.
FOUNDATION_EXPORT void NPGInstallActionGlassHooks(void);
FOUNDATION_EXPORT void I27NGRestoreAllActionGlass(void);
FOUNDATION_EXPORT void I27NGRefreshActionView(UIView *control);
