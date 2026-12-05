#import "I27TB_TabBarIntegration.h"
#import "I27TB_Host.h"
#import "../../../shared/TabBarConfiguration.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <dispatch/dispatch.h>
#import <stdatomic.h>
#import <stdbool.h>

// The generator namespaces this *interface*, not the standalone conflict string.
@interface I27TBSystemTabsBridge : NSObject
+ (void)update:(UITabBar *)bar;
+ (void)detachAll;
+ (void)refreshVisible;
@end

static atomic_bool I27TBEligible = ATOMIC_VAR_INIT(false);
static atomic_bool I27TBEnabled = ATOMIC_VAR_INIT(false);
static atomic_bool I27TBLegacyConflict = ATOMIC_VAR_INIT(false);
static atomic_bool I27TBImageCheckPending = ATOMIC_VAR_INIT(false);
static NSUInteger I27TBScanGeneration;
static BOOL I27TBNeedsCaptureReconcile;

static void I27TBRestoreOwnedUI(void);
static BOOL I27TBReadEnabled(void);
static BOOL I27TBAllowsMainApplication(void);
static void I27TBScanVisibleWindows(NSUInteger generation);
static void I27TBScheduleVisibleScans(void);
static void I27TBPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object, CFDictionaryRef userInfo);
static void I27TBImageAdded(const struct mach_header *header, intptr_t slide);
static void I27TBInitializeOnMain(void);
static void I27TBInitialize(void);

static void I27TBRestoreOwnedUI(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ I27TBRestoreOwnedUI(); });
        return;
    }
    ++I27TBScanGeneration;
    if (I27TBSystemTabIsCapturing()) {
        I27TBNeedsCaptureReconcile = YES;
        return;
    }
    // Deliberately no enabled gate: a fail-closed transition must also restore.
    [I27TBSystemTabsBridge detachAll];
}

BOOL I27TBCanInstallHooks(void) {
    if (!atomic_load(&I27TBEligible) || atomic_load(&I27TBLegacyConflict)) return NO;
    // NAMESPACE CONTRACT: preserve this literal EXACTLY. It is the OTHER package.
    if (objc_lookUpClass("NGSystemTabsBridge") != Nil) {
        atomic_store(&I27TBEnabled, false);
        if (!atomic_exchange(&I27TBLegacyConflict, true)) I27TBRestoreOwnedUI();
        return NO;
    }
    return YES;
}

BOOL I27TBIsEnabled(void) {
    return atomic_load(&I27TBEnabled) && I27TBCanInstallHooks();
}

static BOOL I27TBReadEnabled(void) {
    BOOL enabled = NO;
    // Exact-file libSandy access + shared snapshot; NEVER another app's CFPreferences.
    CG27TBAcquireReadAccess();
    return CG27TBReadSnapshot(&enabled) && enabled;
}

static BOOL I27TBAllowsMainApplication(void) {
    if (@available(iOS 16.0, *)) {
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *identifier = bundle.bundleIdentifier;
        NSString *path = bundle.bundlePath.lowercaseString;
        if (!identifier.length || ![path.pathExtension isEqualToString:@"app"] ||
            [path containsString:@".appex/"] ||
            [bundle.infoDictionary[@"NSExtension"] isKindOfClass:NSDictionary.class] ||
            [identifier isEqualToString:@"com.apple.springboard"] ||
            [NSProcessInfo.processInfo.processName isEqualToString:@"SpringBoard"] ||
            UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return NO;
        NSString *executable = bundle.executableURL.lastPathComponent;
        if (!executable.length || ![executable isEqualToString:NSProcessInfo.processInfo.processName]) return NO;
        // Superset of KeyboardGlass/ApplicationHookScope.h's WeType exclusion.
        for (NSString *keyboard in @[@"com.tencent.wetype", @"com.sogou.sogouinput",
                @"com.baidu.inputMethod", @"com.baidu.inputMethodiPhone",
                @"com.iflytek.inputime", @"com.touchtype.swiftkey",
                @"com.google.ios.inputmethod", @"com.apple.Keyboard",
                @"com.apple.keyboard", @"com.apple.UIKit.KeyboardManagement"]) {
            if ([identifier isEqualToString:keyboard] ||
                [identifier hasPrefix:[keyboard stringByAppendingString:@"."]]) return NO;
        }
        return YES;
    }
    return NO;
}

static void I27TBScanVisibleWindows(NSUInteger generation) {
    if (generation != I27TBScanGeneration || !I27TBIsEnabled()) return;
    if (I27TBSystemTabIsCapturing()) { I27TBDeferUntilCaptureEnds(); return; }
    // Swift refresh owns the bounded scenes/windows/view walk and calls update:.
    [I27TBSystemTabsBridge refreshVisible];
}

static void I27TBScheduleVisibleScans(void) {
    NSUInteger generation = ++I27TBScanGeneration;
    const double delays[] = {0.0, 0.20, 0.60};
    for (NSUInteger i = 0; i < sizeof(delays) / sizeof(delays[0]); ++i) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ I27TBScanVisibleWindows(generation); });
    }
}

void I27TBReloadPreferences(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ I27TBReloadPreferences(); });
        return;
    }
    ++I27TBScanGeneration;
    BOOL enabled = I27TBCanInstallHooks() && I27TBReadEnabled();
    atomic_store(&I27TBEnabled, enabled);
    if (I27TBSystemTabIsCapturing()) { I27TBDeferUntilCaptureEnds(); return; }
    I27TBNeedsCaptureReconcile = NO;
    if (!enabled) { I27TBRestoreOwnedUI(); return; }
    I27TBInstallHostHooks();
    I27TBScheduleVisibleScans();
}

void I27TBDeferUntilCaptureEnds(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ I27TBDeferUntilCaptureEnds(); });
        return;
    }
    I27TBNeedsCaptureReconcile = YES;
    if (!I27TBSystemTabIsCapturing()) I27TBReconcileAfterCapture();
}

void I27TBReconcileAfterCapture(void) {
    if (!NSThread.isMainThread || I27TBSystemTabIsCapturing() || !I27TBNeedsCaptureReconcile) return;
    I27TBNeedsCaptureReconcile = NO;
    // Do not mutate a renderer's view tree while its capture stack is unwinding.
    dispatch_async(dispatch_get_main_queue(), ^{ I27TBReloadPreferences(); });
}

static void I27TBPreferencesChanged(__unused CFNotificationCenterRef center, __unused void *observer,
                                   __unused CFStringRef name, __unused const void *object,
                                   __unused CFDictionaryRef userInfo) {
    I27TBReloadPreferences();
}

static void I27TBImageAdded(__unused const struct mach_header *header, __unused intptr_t slide) {
    // Never use ObjC/UIKit while dyld holds its loader lock. Coalesce on main.
    if (atomic_exchange(&I27TBImageCheckPending, true)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        atomic_store(&I27TBImageCheckPending, false);
        (void)I27TBCanInstallHooks();
    });
}

static void I27TBInitializeOnMain(void) {
    if (!I27TBAllowsMainApplication()) return;
    atomic_store(&I27TBEligible, true);
    _dyld_register_func_for_add_image(I27TBImageAdded);
    if (!I27TBCanInstallHooks()) return;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        I27TBPreferencesChanged, (__bridge CFStringRef)CG27TBChanged, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
            UIApplicationDidBecomeActiveNotification, UIWindowDidBecomeVisibleNotification,
            UISceneDidActivateNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                I27TBReloadPreferences();
            }];
    }
    I27TBReloadPreferences();
}

// The only constructor in the runtime Sources / generated TabBar feature.
__attribute__((constructor)) static void I27TBInitialize(void) {
    @autoreleasepool {
        dispatch_async(dispatch_get_main_queue(), ^{ I27TBInitializeOnMain(); });
    }
}
