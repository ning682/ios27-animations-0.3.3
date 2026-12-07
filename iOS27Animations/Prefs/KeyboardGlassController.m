#import "KeyboardGlassPageController.h"
#import "../KeyboardGlass/GlassPreferences.h"
#import <CoreFoundation/CoreFoundation.h>

@implementation CG27KeyboardGlassController
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    NSString *key=[specifier propertyForKey:@"key"];
    if([key isEqual:@"EdgeBrightnessPercent"]) return @(NGNumber(NGCopyPreference(key),100,0,100));
    if([key isEqual:@"EdgeThicknessPercent"]) return @(NGNumber(NGCopyPreference(key),50,0,100));
    if([key isEqual:@"CornerRadius"] || [key isEqual:@"CornerShape"]) return NGEffectiveValues(NGSelectedSkin())[key];
    if([key isEqual:@"HideCandidateControls"] || [key isEqual:@"HideCandidateHighlight"]) {
        id saved = NGCopyPreference(key);
        if([saved isKindOfClass:NSNumber.class]) return @([saved boolValue]);
        return [specifier propertyForKey:@"default"] ?: @NO;
    }
    return [specifier propertyForKey:@"default"];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Republish saved appearance values, including the shared corner controls.
    [self changed];
}
- (void)changed {
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    NSError *error=nil;
    if(!NGPublishGlobalSnapshot(&error)) NSLog(@"[KeyboardGlass Settings] publish failed: %@",error);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)NGChanged,NULL,NULL,true);
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key=[specifier propertyForKey:@"key"];
    if (NGSetSharedOverride(key,value)) { [self changed]; return; }
    if([key isEqual:@"HideCandidateControls"] || [key isEqual:@"HideCandidateHighlight"]) {
        BOOL enabled = [value isKindOfClass:NSNumber.class] && [value boolValue];
        NGWriteSettingsValue(key, @(enabled));
        [self changed];
        return;
    }
    double fallback=[key isEqual:@"EdgeBrightnessPercent"]?100:50;
    if(![key isEqual:@"EdgeBrightnessPercent"] && ![key isEqual:@"EdgeThicknessPercent"]) return;
    double next=NGNumber(value,fallback,0,100);
    NGWriteSettingsValue(key, @(next));
    [self changed];
}
@end
