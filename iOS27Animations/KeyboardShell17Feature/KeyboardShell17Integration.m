#import "KeyboardShell17Integration.h"
#import "../../shared/KeyboardShellConfiguration.h"
#import "../KeyboardGlass/ApplicationHookScope.h"
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>
#import <stdatomic.h>
#import <stdbool.h>

static atomic_bool I27KS17Eligible = ATOMIC_VAR_INIT(false);
static atomic_bool I27KS17HasValidConfig = ATOMIC_VAR_INIT(false);
static atomic_bool I27KS17Enabled = ATOMIC_VAR_INIT(false);
static BOOL I27KS17HooksStarted = NO;

static NSString *const kI27KS17GlassChanged = @"com.ning.keyboardglass/ReloadPrefs";

@interface I27KS17RuntimeGate : NSObject
+ (BOOL)isEnabled;
@end

@implementation I27KS17RuntimeGate
+ (BOOL)isEnabled {
    return I27KS17IsEnabled();
}
@end

BOOL I27KS17IsEnabled(void) {
    return atomic_load_explicit(&I27KS17Enabled, memory_order_relaxed) &&
           atomic_load_explicit(&I27KS17Eligible, memory_order_relaxed);
}

void I27KS17AcquireKS17SnapshotAccess(void) {
    CG27KSAcquireKS17SnapshotAccess();
}

static BOOL I27KS17LoadEnabled(BOOL *outEnabled) {
    BOOL enabled = NO;
    CG27KSAcquireReadAccess();
    if (!CG27KSReadSnapshot(&enabled)) return NO;
    if (outEnabled) *outEnabled = enabled;
    return YES;
}

static BOOL I27KS17AllowsCurrentProcess(void) {
    if (@available(iOS 17.0, *)) {
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *identifier = bundle.bundleIdentifier;
        NSString *proc = NSProcessInfo.processInfo.processName;
        if ([proc isEqualToString:@"InputUI"] || [proc isEqualToString:@"MobileNotes"]) {
            return YES;
        }
        return NGAllowsApplicationHooksForBundle(bundle) && identifier.length > 0;
    }
    return NO;
}

void I27KS17ReloadPreferences(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ I27KS17ReloadPreferences(); });
        return;
    }
    if (!atomic_load(&I27KS17Eligible)) return;
    BOOL enabled = NO;
    if (!I27KS17LoadEnabled(&enabled)) return;
    BOOL wasKnown = atomic_exchange(&I27KS17HasValidConfig, true);
    BOOL previous = atomic_exchange(&I27KS17Enabled, enabled);
    if (enabled) {
        I27KS17AcquireKS17SnapshotAccess();
        if (!I27KS17HooksStarted) {
            I27KS17HooksStarted = YES;
            I27KS17StartHooks();
        } else if (!wasKnown || !previous) {
            I27KS17RefreshAfterEnable();
        }
        if (!wasKnown || !previous) {
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                (__bridge CFStringRef)kI27KS17GlassChanged, NULL, NULL, YES);
        }
    } else if (wasKnown && previous) {
        I27KS17DeactivateAll();
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge CFStringRef)kI27KS17GlassChanged, NULL, NULL, YES);
    }
}

static void I27KS17PreferenceChanged(__unused CFNotificationCenterRef center, __unused void *observer,
                                     __unused CFStringRef name, __unused const void *object,
                                     __unused CFDictionaryRef userInfo) {
    I27KS17ReloadPreferences();
}

__attribute__((constructor)) static void I27KS17Initialize(void) {
    @autoreleasepool {
        if (!I27KS17AllowsCurrentProcess()) return;
        atomic_store(&I27KS17Eligible, true);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            I27KS17PreferenceChanged, (__bridge CFStringRef)CG27KSChanged, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        BOOL enabled = NO;
        if (I27KS17LoadEnabled(&enabled)) {
            atomic_store(&I27KS17HasValidConfig, true);
            atomic_store(&I27KS17Enabled, enabled);
            if (enabled) {
                I27KS17AcquireKS17SnapshotAccess();
                if (NSThread.isMainThread) {
                    I27KS17HooksStarted = YES;
                    I27KS17StartHooks();
                } else {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (I27KS17IsEnabled() && !I27KS17HooksStarted) {
                            I27KS17HooksStarted = YES;
                            I27KS17StartHooks();
                        }
                    });
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!atomic_load(&I27KS17HasValidConfig)) {
                I27KS17ReloadPreferences();
                for (NSNumber *delay in @[@0.5, @2.0, @5.0]) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        if (!atomic_load(&I27KS17HasValidConfig)) I27KS17ReloadPreferences();
                    });
                }
            }
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                    if (!atomic_load(&I27KS17HasValidConfig)) I27KS17ReloadPreferences();
                }];
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                    if (!atomic_load(&I27KS17HasValidConfig)) I27KS17ReloadPreferences();
                }];
        });
    }
}
