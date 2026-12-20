#import "NotificationGlassIntegration.h"
#import "NPGActionGlass.h"
#import "NPGGlassPlatterView.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <stdatomic.h>
#import <stdbool.h>

static CFStringRef const I27NGDomain = CFSTR("com.ning.notificationplatterglass");
static CFStringRef const I27NGEnabledKey = CFSTR("NotificationGlassEnabled");
static CFStringRef const I27NGChanged = CFSTR("com.ning.notificationplatterglass.preferences-changed");
static atomic_bool I27NGEligible = ATOMIC_VAR_INIT(false);
static atomic_bool I27NGEnabled = ATOMIC_VAR_INIT(false);
static atomic_bool I27NGLegacyConflict = ATOMIC_VAR_INIT(false);
static NSUInteger I27NGScanGeneration;

static void I27NGRestoreOwnedUI(void);
static BOOL I27NGReadEnabled(void);
static void I27NGScanVisibleWindows(NSUInteger generation);
static void I27NGScheduleVisibleScans(void);
static void I27NGPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                    CFStringRef name, const void *object, CFDictionaryRef userInfo);
static void I27NGInitialize(void);

static void I27NGRestoreOwnedUI(void) {
    // Never call the enabled gate here: restore must work after fail-closed.
    I27NGRestoreAllMaterials();
    I27NGRestoreAllActionGlass();
}

BOOL I27NGCanInstallHooks(void) {
    if (!atomic_load(&I27NGEligible) || atomic_load(&I27NGLegacyConflict)) return NO;
    if (objc_lookUpClass("I27LDNotifGlassOwner") != Nil) return NO;
    if (objc_lookUpClass("NPGGlassPlatterView") != Nil) {
        atomic_store(&I27NGEnabled, false);
        if (!atomic_exchange(&I27NGLegacyConflict, true)) {
            if (NSThread.isMainThread) I27NGRestoreOwnedUI();
            else dispatch_async(dispatch_get_main_queue(), ^{ I27NGRestoreOwnedUI(); });
        }
        return NO;
    }
    return YES;
}

BOOL I27NGIsEnabled(void) {
    return atomic_load(&I27NGEnabled) && I27NGCanInstallHooks();
}

static BOOL I27NGReadEnabled(void) {
    CFPreferencesAppSynchronize(I27NGDomain);
    CFPropertyListRef value = CFPreferencesCopyAppValue(I27NGEnabledKey, I27NGDomain);
    BOOL enabled = NO; // Missing, malformed and wrong-type values fail closed.
    if (value && CFGetTypeID(value) == CFBooleanGetTypeID()) enabled = CFBooleanGetValue(value);
    else if (value && CFGetTypeID(value) == CFNumberGetTypeID()) {
        int number = 0;
        if (CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &number)) enabled = number != 0;
    }
    if (value) CFRelease(value);
    return enabled;
}

static void I27NGScanVisibleWindows(NSUInteger generation) {
    if (generation != I27NGScanGeneration || !I27NGIsEnabled()) return;
    enum { kMaxScenes = 16, kMaxWindowCandidates = 128, kMaxWindows = 32, kMaxNodes = 4096, kMaxDepth = 48 };
    NSMutableOrderedSet<UIWindow *> *windows = [NSMutableOrderedSet orderedSet];
    UIApplication *application = UIApplication.sharedApplication;
    NSUInteger scenesVisited = 0, windowCandidates = 0;
    for (UIScene *scene in application.connectedScenes) {
        if (windows.count >= kMaxWindows || scenesVisited++ >= kMaxScenes || windowCandidates >= kMaxWindowCandidates) break;
        if (![scene isKindOfClass:UIWindowScene.class] ||
            (scene.activationState != UISceneActivationStateForegroundActive &&
             scene.activationState != UISceneActivationStateForegroundInactive)) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (windows.count >= kMaxWindows || windowCandidates++ >= kMaxWindowCandidates) break;
            if (!window.hidden && window.alpha > 0.01) [windows addObject:window];
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    windowCandidates = 0; // Separate bounded fallback for legacy SB windows.
    for (UIWindow *window in application.windows) {
        if (windows.count >= kMaxWindows || windowCandidates++ >= kMaxWindowCandidates) break;
        if (!window.hidden && window.alpha > 0.01) [windows addObject:window];
    }
#pragma clang diagnostic pop
    NSMutableArray<UIView *> *queue = [NSMutableArray array];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
    for (UIWindow *window in windows) { [queue addObject:window]; [depths addObject:@0]; }
    for (NSUInteger index = 0; index < queue.count && index < kMaxNodes; ++index) {
        if (generation != I27NGScanGeneration || !I27NGIsEnabled()) return;
        UIView *view = queue[index];
        NSUInteger depth = depths[index].unsignedIntegerValue;
        if (!view.window || view.hidden || view.layer.hidden || view.alpha <= 0.01 ||
            [view isKindOfClass:NPGGlassPlatterView.class]) continue;
        I27NGRefreshMaterialView(view);
        I27NGRefreshActionView(view);
        if (depth >= kMaxDepth || [view isKindOfClass:UIVisualEffectView.class]) continue;
        for (UIView *child in view.subviews) {
            if (queue.count >= kMaxNodes) break;
            [queue addObject:child];
            [depths addObject:@(depth + 1)];
        }
    }
}

static void I27NGScheduleVisibleScans(void) {
    NSUInteger generation = ++I27NGScanGeneration;
    // Three finite passes cover windows attached just after preference delivery.
    // There is no polling loop and no SpringBoard restart/respring.
    const double delays[] = {0.0, 0.20, 0.60};
    for (NSUInteger i = 0; i < sizeof(delays) / sizeof(delays[0]); ++i) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ I27NGScanVisibleWindows(generation); });
    }
}

void I27NGReloadPreferences(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ I27NGReloadPreferences(); });
        return;
    }
    ++I27NGScanGeneration; // Invalidate all outstanding enable-time scans.
    BOOL enabled = I27NGCanInstallHooks() && I27NGReadEnabled();
    atomic_store(&I27NGEnabled, enabled);
    if (!enabled) { I27NGRestoreOwnedUI(); return; }
    I27NGInstallPlatterHooks();
    NPGInstallActionGlassHooks();
    I27NGScheduleVisibleScans();
}

static void I27NGPreferencesChanged(__unused CFNotificationCenterRef center, __unused void *observer,
                                    __unused CFStringRef name, __unused const void *object,
                                    __unused CFDictionaryRef userInfo) {
    I27NGReloadPreferences();
}

__attribute__((constructor)) static void I27NGInitialize(void) {
    @autoreleasepool {
        if (@available(iOS 17.0, *)) {
            if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"] ||
                ![NSProcessInfo.processInfo.processName isEqualToString:@"SpringBoard"]) return;
            atomic_store(&I27NGEligible, true);
            if (!I27NGCanInstallHooks()) return;
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                I27NGPreferencesChanged, I27NGChanged, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
            // UIKit access is deferred out of dyld constructors.
            dispatch_async(dispatch_get_main_queue(), ^{ I27NGReloadPreferences(); });
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                    I27NGReloadPreferences();
                }];
        }
    }
}
