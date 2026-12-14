#import <UIKit/UIKit.h>
#import "DesktopPreferences.h"
#import "GFFolderIPC.h"

static CFPropertyListRef I27LDFolderCopyPreference(CFStringRef key, CFStringRef domain) {
    if (!CFEqual(key, CFSTR("Enabled")) || !CFEqual(domain, CFSTR(GF_FOLDER_PREFS_DOMAIN))) {
        return CFPreferencesCopyAppValue(key, domain);
    }
    CFPreferencesAppSynchronize(I27LD_DOMAIN);
    return CFRetain(I27LDReadEnabled() ? kCFBooleanTrue : kCFBooleanFalse);
}

// Scope the preference adapter to this translation unit only.
#define CFPreferencesCopyAppValue I27LDFolderCopyPreference
#include "Upstream/Upstream/Folder/src/GFFolder.mm"
#undef CFPreferencesCopyAppValue

__attribute__((constructor)) static void I27LDInstallFolderSettings(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            GFChanged, I27LD_CHANGED, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
}
