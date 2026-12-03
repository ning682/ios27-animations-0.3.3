#import "KeyboardGlassPageController.h"
#import "../KeyboardGlass/GlassPreferences.h"
#import <CoreFoundation/CoreFoundation.h>
@implementation CG27KeyboardGlassController
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    NSString *key = [specifier propertyForKey:@"key"];
    if (NGLimits()[key]) return NGEffectiveValues(NGSelectedSkin())[key];
    if ([key isEqual:@"HideCandidateControls"] || [key isEqual:@"HideCandidateHighlight"] || [key isEqual:@"MaterialBlurEnabled"]) {
        id value=NGCopyPreference(key);
        return @([value isKindOfClass:NSNumber.class] && [value boolValue]);
    }
    if ([key isEqual:@"GaussianBlurStrength"]) return @(100.0*NGNumber(NGCopyPreference(key),0.5,0,1));
    if ([key isEqual:@"MaterialBlurStrength"]) return @(NGNumber(NGCopyPreference(key),0.5,0,1));
    if ([key isEqual:@"Skin"]) return NGSelectedSkin();
    if ([key isEqual:@"SystemAlpha"]) return @(NGNumber(NGCopyPreference(key), 1, 0, 1));
    return [specifier propertyForKey:@"default"];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Publish existing values on upgrade without resetting any preferences.
    [self changed];
}
- (void)changed {
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    NSError *publishError=nil;
    BOOL published=NGPublishGlobalSnapshot(&publishError);
    NSString *status=[NSString stringWithFormat:@"[KeyboardGlass Settings] global-config=%@ path=%@ error=%@\n",
        published ? @"published" : @"failed", NGSnapshotPath, publishError];
    NSLog(@"%@",status);
    NSString *logPath=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/KeyboardGlass-settings-sync.log"];
    [status writeToFile:logPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)NGChanged, NULL, NULL, true);
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return;
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    // Migrate the previously active skin before writing a new skin choice.
    NGMigrateSharedOverrides();
    if (NGLimits()[key]) {
        NSString *skin = NGSelectedSkin();
        id saved = NGCopyPreference(@"Overrides");
        NSMutableDictionary *all = [saved isKindOfClass:NSDictionary.class] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
        NSMutableDictionary *selected = [NGOverridesForSkin(skin) mutableCopy];
        NSArray *range = NGLimits()[key];
        selected[key] = @(NGNumber(value, [NGBaseValues(skin)[key] doubleValue], [range[0] doubleValue], [range[1] doubleValue]));
        all[@"*"] = selected;
        CFPreferencesSetAppValue(CFSTR("Overrides"), (__bridge CFPropertyListRef)all, (__bridge CFStringRef)NGDomain);
    } else if ([key isEqual:@"Skin"] && [NGSkinIDs() containsObject:value]) {
        CFPreferencesSetAppValue(CFSTR("Skin"), (__bridge CFPropertyListRef)value, (__bridge CFStringRef)NGDomain);
    } else if ([key isEqual:@"HideCandidateControls"] || [key isEqual:@"HideCandidateHighlight"] || [key isEqual:@"MaterialBlurEnabled"]) {
        if (![value isKindOfClass:NSNumber.class]) return;
        CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFNumberRef)@([value boolValue]), (__bridge CFStringRef)NGDomain);
    } else if ([key isEqual:@"GaussianBlurStrength"]) {
        CFPreferencesSetAppValue(CFSTR("GaussianBlurStrength"), (__bridge CFNumberRef)@(NGNumber(value,50,0,100)/100.0), (__bridge CFStringRef)NGDomain);
    } else if ([key isEqual:@"MaterialBlurStrength"]) {
        CFPreferencesSetAppValue(CFSTR("MaterialBlurStrength"), (__bridge CFNumberRef)@(NGNumber(value,0.5,0,1)), (__bridge CFStringRef)NGDomain);
    } else if ([key isEqual:@"SystemAlpha"]) {
        CFPreferencesSetAppValue(CFSTR("SystemAlpha"), (__bridge CFNumberRef)@(NGNumber(value,1,0,1)), (__bridge CFStringRef)NGDomain);
    } else return;
    [self changed];
    if ([key isEqual:@"Skin"]) {
        [self reloadSpecifiers];
    }
}
- (void)resetCurrentSkin {
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    id saved = NGCopyPreference(@"Overrides");
    NSMutableDictionary *all = [saved isKindOfClass:NSDictionary.class] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
    all[@"*"] = @{};
    CFPreferencesSetAppValue(CFSTR("Overrides"), (__bridge CFPropertyListRef)all, (__bridge CFStringRef)NGDomain);
    [self changed]; [self reloadSpecifiers];
}
- (void)resetAll {
    for (NSString *key in @[@"Skin",@"Overrides",@"SystemAlpha",@"GaussianBlurStrength",@"HideCandidateControls",@"HideCandidateHighlight",@"MaterialBlurEnabled",@"MaterialBlurStrength",@"BlurEnabled",@"BlurStrength"]) {
        CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, (__bridge CFStringRef)NGDomain);
    }
    [self changed]; [self reloadSpecifiers];
}
@end
