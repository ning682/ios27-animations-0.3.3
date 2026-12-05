#import "GlassPreferences.h"
#include <stdio.h>
#include <stdlib.h>

static void NGRequire(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

static NSDictionary *NGReadFreshControllerValues(void) {
    // Mirrors the production preference getter after a controller is recreated.
    return NGEffectiveValues(NGSelectedSkin());
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NGRequire(argc == 2, @"expected produce or consume mode");
        NSString *mode = [NSString stringWithUTF8String:argv[1]];
        if ([mode isEqualToString:@"produce"]) {
            CFPreferencesSetAppValue(CFSTR("Skin"), CFSTR("clear"), (__bridge CFStringRef)NGDomain);
            NSDictionary *legacy = @{
                @"default": @{@"CornerRadius": @14, @"HighlightWidth": @7},
                @"clear": @{@"CornerRadius": @21, @"LegacyOnly": @9, @"HighlightWidth": @7}
            };
            CFPreferencesSetAppValue(CFSTR("Overrides"), (__bridge CFDictionaryRef)legacy,
                                     (__bridge CFStringRef)NGDomain);
            CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);

            NGRequire(NGSetSharedOverride(@"CornerRadius", @29.5), @"radius setter rejected key");
            NGRequire(NGSetSharedOverride(@"CornerShape", @4.25), @"shape setter rejected key");
            NSError *error = nil;
            NGRequire(NGPublishGlobalSnapshot(&error),
                      [NSString stringWithFormat:@"snapshot publish failed: %@", error]);

            id stored = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Overrides"),
                                                    (__bridge CFStringRef)NGDomain));
            NSDictionary *all = [stored isKindOfClass:NSDictionary.class] ? stored : @{};
            NSDictionary *shared = all[@"*"];
            NSDictionary *defaultLegacy = all[@"default"];
            NSDictionary *clearLegacy = all[@"clear"];
            NGRequire([shared[@"CornerRadius"] doubleValue] == 29.5, @"saved radius mismatch");
            NGRequire([shared[@"CornerShape"] doubleValue] == 4.25, @"saved shape mismatch");
            NGRequire([shared[@"HighlightWidth"] doubleValue] == 7, @"legacy non-corner override was lost");
            NGRequire([defaultLegacy[@"CornerRadius"] doubleValue] == 14, @"default legacy entry was lost");
            NGRequire([clearLegacy[@"CornerRadius"] doubleValue] == 21 &&
                      [clearLegacy[@"LegacyOnly"] doubleValue] == 9, @"other legacy entries were lost");
        } else if ([mode isEqualToString:@"consume"]) {
            CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
            NSDictionary *settingsValues = NGReadFreshControllerValues();
            NGRequire([NGSelectedSkin() isEqualToString:@"clear"], @"new controller skin read mismatch");
            NGRequire(fabs([settingsValues[@"CornerRadius"] doubleValue] - 29.5) < 1e-6,
                      @"new controller did not read saved radius");
            NGRequire(fabs([settingsValues[@"CornerShape"] doubleValue] - 4.25) < 1e-6,
                      @"new controller did not read saved shape");
            NGRequire([settingsValues[@"HighlightWidth"] doubleValue] == 7,
                      @"new controller lost the migrated non-corner override");

            NGRequire(NGLoadGlobalSnapshot(), @"renderer snapshot load failed");
            NSDictionary *rendererValues = NGEffectiveValues(NGSelectedSkin());
            NGRequire(fabs([rendererValues[@"CornerRadius"] doubleValue] - 29.5) < 1e-6,
                      @"renderer snapshot radius mismatch");
            NGRequire(fabs([rendererValues[@"CornerShape"] doubleValue] - 4.25) < 1e-6,
                      @"renderer snapshot shape mismatch");
            NSDictionary *snapshotOverrides = NGCopyPreference(@"Overrides");
            NGRequire([snapshotOverrides[@"*"][ @"HighlightWidth"] doubleValue] == 7,
                      @"snapshot dropped the migrated non-corner override");
        } else if ([mode isEqualToString:@"cleanup"]) {
            CFPreferencesSetAppValue(CFSTR("Skin"), NULL, (__bridge CFStringRef)NGDomain);
            CFPreferencesSetAppValue(CFSTR("Overrides"), NULL, (__bridge CFStringRef)NGDomain);
            CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
            [NSFileManager.defaultManager removeItemAtPath:NGSnapshotPath error:nil];
        } else {
            NGRequire(NO, @"unknown mode");
        }
    }
    return 0;
}
