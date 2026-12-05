#pragma once
#import <UIKit/UIKit.h>
#import "NotificationGlassNamespace.h"

NS_ASSUME_NONNULL_BEGIN
// Eligibility never consults the 27-animation preferences. A legacy NPG class
// makes this module fail closed for the remainder of the SpringBoard process.
FOUNDATION_EXPORT BOOL I27NGCanInstallHooks(void);
FOUNDATION_EXPORT BOOL I27NGIsEnabled(void);
FOUNDATION_EXPORT void I27NGReloadPreferences(void);

// Main-thread entry points; installation is idempotent and preserves IMP chains.
FOUNDATION_EXPORT void I27NGInstallPlatterHooks(void);
FOUNDATION_EXPORT void I27NGRestoreAllMaterials(void);
FOUNDATION_EXPORT void I27NGRefreshMaterialView(UIView *view);
NS_ASSUME_NONNULL_END
