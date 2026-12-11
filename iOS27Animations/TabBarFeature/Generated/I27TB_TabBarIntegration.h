#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Independent default-OFF feature. These names are already private: never rename.
FOUNDATION_EXPORT BOOL I27TBIsEnabled(void);
FOUNDATION_EXPORT BOOL I27TBStandaloneSearchEnabled(void);
FOUNDATION_EXPORT BOOL I27TBAdaptiveWidthEnabled(void);
FOUNDATION_EXPORT BOOL I27TBCanInstallHooks(void);
FOUNDATION_EXPORT void I27TBReloadPreferences(void);
FOUNDATION_EXPORT void I27TBInstallHostHooks(void);
// A synchronous renderer capture must finish before attaching/restoring layers.
FOUNDATION_EXPORT void I27TBDeferUntilCaptureEnds(void);
FOUNDATION_EXPORT void I27TBReconcileAfterCapture(void);
NS_ASSUME_NONNULL_END
