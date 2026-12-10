#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT BOOL I27KS17IsEnabled(void);
FOUNDATION_EXPORT void I27KS17AcquireKS17SnapshotAccess(void);
FOUNDATION_EXPORT void I27KS17StartHooks(void);
FOUNDATION_EXPORT void I27KS17RefreshAfterEnable(void);
FOUNDATION_EXPORT void I27KS17DeactivateAll(void);
FOUNDATION_EXPORT void I27KS17ReloadPreferences(void);
NS_ASSUME_NONNULL_END
