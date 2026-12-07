#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <limits.h>
#include <stdlib.h>
#import <dlfcn.h>

// Profiles grant access only to the shared configuration file, never App data.
static NSInteger NGConfigAccessStatus = -1;
static NSString *NGConfigReadError;
static inline int NGApplyConfigAccessProfile(const char *profileName) {
    typedef int (*ApplyProfile)(const char *);
    static ApplyProfile apply;
    static void *handle;
    if (!apply) apply=(ApplyProfile)dlsym(RTLD_DEFAULT,"libSandy_applyProfile");
    if (!apply) {
        Dl_info info={0}; NSString *root=nil;
        if (dladdr((const void *)&NGApplyConfigAccessProfile,&info) && info.dli_fname) {
            NSString *library=[NSString stringWithUTF8String:info.dli_fname];
            for (NSString *suffix in @[@"/Library/MobileSubstrate/DynamicLibraries/", @"/usr/lib/TweakInject/", @"/Library/PreferenceBundles/"]) {
                NSRange range=[library rangeOfString:suffix options:NSBackwardsSearch];
                if (range.location!=NSNotFound) { root=[library substringToIndex:range.location]; break; }
            }
        }
        if (root) handle=dlopen([[root stringByAppendingString:@"/usr/lib/libsandy.dylib"] fileSystemRepresentation],RTLD_NOW|RTLD_LOCAL);
        if (!handle) handle=dlopen("/usr/lib/libsandy.dylib",RTLD_NOW|RTLD_LOCAL);
        if (handle) apply=(ApplyProfile)dlsym(handle,"libSandy_applyProfile");
    }
    return apply ? apply(profileName) : -1;
}
static inline int NGAcquireConfigReadAccess(void) { return NGApplyConfigAccessProfile("KeyboardGlass_ReadConfig"); }
static NSString *const NGDomain = @"com.ning.keyboardglass";
static NSString *const NGChanged = @"com.ning.keyboardglass/ReloadPrefs";
static inline NSArray<NSString *> *NGSkinIDs(void) {
    return @[@"default", @"clear"];
}
// Preserve existing user adjustments when upgrading from retired presets.
static inline NSString *NGNormalizeSkin(id skin) {
    if ([NGSkinIDs() containsObject:skin]) return skin;
    if ([skin isKindOfClass:NSString.class] && [@[@"frost",@"crystal",@"ice",@"smoke",@"liquid"] containsObject:skin]) return @"clear";
    return @"default";
}
static inline NSDictionary<NSString *, NSNumber *> *NGBaseValues(NSString *skin) {
    NSMutableDictionary *v = [@{@"BodyRed":@1, @"BodyGreen":@1, @"BodyBlue":@1,
        @"BodyOpacity":@0.059, @"BodyBrightness":@1, @"GradientStrength":@0,
        @"GradientAngle":@90, @"HighlightThickness":@1, @"HighlightBrightness":@0.49,
        @"HighlightWidth":@2, @"InnerShadow":@0, @"OuterShadow":@0,
        @"EdgeSoftness":@0.4, @"CornerRadius":@14, @"CornerShape":@2} mutableCopy];
    if ([skin isEqual:@"clear"]) [v addEntriesFromDictionary:@{@"BodyOpacity":@0.025,@"HighlightBrightness":@0.3,@"HighlightThickness":@0.5}];
    return v;
}
static inline NSDictionary *NGLimits(void) {
    return @{@"BodyRed":@[@0,@1],@"BodyGreen":@[@0,@1],@"BodyBlue":@[@0,@1],
        @"BodyOpacity":@[@0,@1],@"BodyBrightness":@[@0,@1.5],
        @"GradientStrength":@[@0,@1],@"GradientAngle":@[@0,@360],
        @"HighlightThickness":@[@0,@4],@"HighlightBrightness":@[@0,@1],
        @"HighlightWidth":@[@0,@14],@"InnerShadow":@[@0,@1],@"OuterShadow":@[@0,@1],
        @"EdgeSoftness":@[@0,@5],@"CornerRadius":@[@0,@40],@"CornerShape":@[@2,@5]};
}
static inline double NGNumber(id value, double fallback, double lo, double hi) {
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    double x = [value doubleValue];
    return isfinite(x) ? fmin(hi, fmax(lo, x)) : fallback;
}
// Each injected App consumes one immutable global snapshot, not its sandbox domain.
static NSDictionary *NGGlobalSnapshot;
static NSString *const NGSnapshotPath = @"/var/mobile/Library/Accessibility/KeyboardGlass-preferences.plist";
static inline NSDictionary *NGValidateSnapshot(id envelope) {
    if (![envelope isKindOfClass:NSDictionary.class] ||
        ![envelope[@"Schema"] isEqual:@1]) return nil;
    id config=envelope[@"Configuration"];
    if (![config isKindOfClass:NSDictionary.class]) return nil;
    if (![config[@"Skin"] isKindOfClass:NSString.class] ||
        ![config[@"SystemAlpha"] isKindOfClass:NSNumber.class] ||
        ![config[@"Overrides"] isKindOfClass:NSDictionary.class]) return nil;
    // Optional for compatibility with snapshots published by 0.1.16 and earlier.
    if (config[@"KeyboardGlassEnabled"] && ![config[@"KeyboardGlassEnabled"] isKindOfClass:NSNumber.class]) return nil;
    if (config[@"HideCandidateControls"] && ![config[@"HideCandidateControls"] isKindOfClass:NSNumber.class]) return nil;
    if (config[@"HideCandidateHighlight"] && ![config[@"HideCandidateHighlight"] isKindOfClass:NSNumber.class]) return nil;
    if (config[@"MaterialBlurEnabled"] && ![config[@"MaterialBlurEnabled"] isKindOfClass:NSNumber.class]) return nil;
    if (config[@"MaterialBlurStrength"] && (![config[@"MaterialBlurStrength"] isKindOfClass:NSNumber.class] ||
        !isfinite([config[@"MaterialBlurStrength"] doubleValue]) || [config[@"MaterialBlurStrength"] doubleValue]<0 ||
        [config[@"MaterialBlurStrength"] doubleValue]>1)) return nil;
    id gaussian=config[@"GaussianBlurStrength"];
    if (gaussian && (![gaussian isKindOfClass:NSNumber.class] ||
        !isfinite([gaussian doubleValue]) || [gaussian doubleValue]<0 || [gaussian doubleValue]>1)) return nil;
    for(NSString *key in @[@"EdgeBrightnessPercent",@"EdgeThicknessPercent"]) {
        id value=config[key];
        if(value && (![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue]) ||
            [value doubleValue]<0 || [value doubleValue]>100)) return nil;
    }
    double alpha=[config[@"SystemAlpha"] doubleValue];
    if (!isfinite(alpha) || alpha<0 || alpha>1) return nil;
    for (id key in config[@"Overrides"]) {
        if (![key isKindOfClass:NSString.class] ||
            ![config[@"Overrides"][key] isKindOfClass:NSDictionary.class]) return nil;
    }
    return config;
}
static inline BOOL NGLoadGlobalSnapshot(void) {
    NSError *error=nil;
    NSData *data=[NSData dataWithContentsOfFile:NGSnapshotPath options:0 error:&error];
    if (!data) {
        static CFAbsoluteTime lastAttempt=-100;
        CFAbsoluteTime now=CFAbsoluteTimeGetCurrent();
        if (now-lastAttempt>=5) {
            lastAttempt=now;
            NGConfigAccessStatus=NGAcquireConfigReadAccess();
        }
        error=nil;
        data=[NSData dataWithContentsOfFile:NGSnapshotPath options:0 error:&error];
    }
    NGConfigReadError=error ? [NSString stringWithFormat:@"%@:%ld",error.domain,(long)error.code] : nil;
    id envelope=data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:&error] : nil;
    NSDictionary *config=NGValidateSnapshot(envelope);
    // A transient unreadable/corrupt update must not discard a known-good snapshot.
    if (!config) {
        if (data) NGConfigReadError=error ? [NSString stringWithFormat:@"%@:%ld",error.domain,(long)error.code] : @"invalid-schema";
        return NO;
    }
    NGConfigReadError=nil;
    NGGlobalSnapshot=[config copy];
    return YES;
}
// Settings-only RootHide/Rootless image-relative plist path so PreferenceLoader
// and cfprefsd never split-brain on com.ning.keyboardglass.
static inline NSString *NGSettingsPlistPath(void) {
#ifdef NG_TESTING
    return nil;
#else
    Dl_info info={0};
    if (!dladdr((const void *)&NGSettingsPlistPath,&info) || !info.dli_fname) return nil;
    char resolved[PATH_MAX]={0};
    NSString *library=[NSString stringWithUTF8String:realpath(info.dli_fname,resolved) ?: info.dli_fname];
    for (NSString *suffix in @[@"/Library/PreferenceBundles/", @"/Library/MobileSubstrate/DynamicLibraries/", @"/usr/lib/TweakInject/"]) {
        NSRange range=[library rangeOfString:suffix options:NSBackwardsSearch];
        if (range.location!=NSNotFound) {
            NSString *prefix=[library substringToIndex:range.location];
            if ([prefix containsString:@".jbroot-"]) {
                return [prefix stringByAppendingFormat:@"/var/mobile/Library/Preferences/%@.plist", NGDomain];
            }
            return [NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist", NGDomain];
        }
    }
    return nil;
#endif
}
static inline NSDictionary *NGReadSavedSettingsDict(void) {
    NSString *path=NGSettingsPlistPath();
    if (!path) return nil;
    NSData *data=[NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    id plist=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}
static inline id NGReadSnapshotSetting(NSString *key) {
    NSData *data=[NSData dataWithContentsOfFile:NGSnapshotPath];
    if (!data) return nil;
    id envelope=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    NSDictionary *config=NGValidateSnapshot(envelope);
    return config ? config[key] : nil;
}
static inline id NGReadSettingsValue(NSString *key) {
    NSDictionary *disk=NGReadSavedSettingsDict();
    if (disk && disk[key] != nil) return disk[key];
    id cfValue=CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)NGDomain));
    if (cfValue != nil) return cfValue;
#ifndef NG_TESTING
    return NGReadSnapshotSetting(key);
#else
    return nil;
#endif
}
static inline void NGWriteSettingsValue(NSString *key, id value) {
    if (!key) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)NGDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    NSString *path=NGSettingsPlistPath();
    if (!path) return;
    NSMutableDictionary *dict=[NGReadSavedSettingsDict() mutableCopy] ?: [NSMutableDictionary dictionary];
    if (value != nil) dict[key]=value;
    else [dict removeObjectForKey:key];
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:dict format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data) return;
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:NULL];
    [data writeToFile:path options:NSDataWritingAtomic error:NULL];
}
// Settings-only migration. Keep legacy entries as a backup; '*' takes precedence
// even when empty, so cleared shared adjustments cannot resurrect old values.
static inline void NGMigrateSharedOverrides(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    id saved=NGReadSettingsValue(@"Overrides");
    if ([saved isKindOfClass:NSDictionary.class] && [saved[@"*"] isKindOfClass:NSDictionary.class]) return;
    id skin=NGReadSettingsValue(@"Skin");
    if (![skin isKindOfClass:NSString.class]) skin=@"default";
    NSMutableDictionary *all=[saved isKindOfClass:NSDictionary.class] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
    id legacy=all[skin];
    all[@"*"]=[legacy isKindOfClass:NSDictionary.class] ? [legacy copy] : @{};
    NGWriteSettingsValue(@"Overrides", all);
}
static inline BOOL NGPublishGlobalSnapshot(NSError **error) {
    NGMigrateSharedOverrides();
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    id skin=NGReadSettingsValue(@"Skin");
    id alpha=NGReadSettingsValue(@"SystemAlpha");
    id overrides=NGReadSettingsValue(@"Overrides");
    id hide=NGReadSettingsValue(@"HideCandidateControls");
    id highlight=NGReadSettingsValue(@"HideCandidateHighlight");
    id blur=NGReadSettingsValue(@"MaterialBlurEnabled");
    id strength=NGReadSettingsValue(@"MaterialBlurStrength");
    id enabled=NGReadSettingsValue(@"KeyboardGlassEnabled");
    id gaussian=NGReadSettingsValue(@"GaussianBlurStrength");
    id edgeBrightness=NGReadSettingsValue(@"EdgeBrightnessPercent");
    id edgeThickness=NGReadSettingsValue(@"EdgeThicknessPercent");
    NSDictionary *config=@{@"GaussianBlurStrength":@(NGNumber(gaussian,0.5,0,1)),
        @"EdgeBrightnessPercent":@(NGNumber(edgeBrightness,100,0,100)),
        @"EdgeThicknessPercent":@(NGNumber(edgeThickness,50,0,100)),@"KeyboardGlassEnabled":@(![enabled isKindOfClass:NSNumber.class] || [enabled boolValue]),
        @"MaterialBlurEnabled":@([blur isKindOfClass:NSNumber.class] && [blur boolValue]),
        @"MaterialBlurStrength":@(NGNumber(strength,0.5,0,1)),@"Skin":NGNormalizeSkin(skin),
        @"HideCandidateHighlight":@([highlight isKindOfClass:NSNumber.class] && [highlight boolValue]),
        @"HideCandidateControls":@([hide isKindOfClass:NSNumber.class] && [hide boolValue]),
        @"SystemAlpha":@(NGNumber(alpha,1,0,1)),
        @"Overrides":[overrides isKindOfClass:NSDictionary.class] ? overrides : @{}};
    NSDictionary *envelope=@{@"Schema":@1,@"Configuration":config};
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:envelope format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if (!data || ![data writeToFile:NGSnapshotPath options:NSDataWritingAtomic error:error]) return NO;
    return [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0644} ofItemAtPath:NGSnapshotPath error:error];
}
static inline id NGCopyPreference(NSString *key) {
    if (NGGlobalSnapshot) return NGGlobalSnapshot[key];
    return NGReadSettingsValue(key);
}
static inline NSString *NGSelectedSkin(void) {
    id skin = NGCopyPreference(@"Skin");
    return NGNormalizeSkin(skin);
}
// The '*' entry contains explicitly adjusted values shared by every skin.
// Legacy data has only per-skin entries; use the active skin until Settings migrates it.
static inline NSDictionary *NGSharedOverrides(id all, NSString *skin) {
    if (![all isKindOfClass:NSDictionary.class]) return @{};
    id shared=all[@"*"];
    if ([shared isKindOfClass:NSDictionary.class]) return shared;
    id legacy=all[skin];
    return [legacy isKindOfClass:NSDictionary.class] ? legacy : @{};
}
static inline NSDictionary *NGOverridesForSkin(NSString *skin) {
    return NGSharedOverrides(NGCopyPreference(@"Overrides"),skin);
}
static inline NSDictionary *NGEffectiveValues(NSString *skin) {
    NSMutableDictionary *v = [NGBaseValues(skin) mutableCopy];
    NSDictionary *saved = NGOverridesForSkin(skin), *limits = NGLimits();
    for (NSString *key in limits) {
        NSArray *range = limits[key];
        v[key] = @(NGNumber(saved[key], [v[key] doubleValue], [range[0] doubleValue], [range[1] doubleValue]));
    }
    return v;
}
static inline BOOL NGSetSharedOverride(NSString *key, id value) {
    if (![key isEqual:@"CornerRadius"] && ![key isEqual:@"CornerShape"]) return NO;
    NSArray *range=NGLimits()[key];
    NSString *skin=NGSelectedSkin();
    double fallback=[NGBaseValues(skin)[key] doubleValue];
    NSNumber *normalized=@(NGNumber(value,fallback,[range[0] doubleValue],[range[1] doubleValue]));
    NGMigrateSharedOverrides();
    CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
    id saved=NGReadSettingsValue(@"Overrides");
    NSMutableDictionary *all=[saved isKindOfClass:NSDictionary.class]?[saved mutableCopy]:[NSMutableDictionary dictionary];
    NSDictionary *current=NGSharedOverrides(all,skin);
    NSMutableDictionary *shared=[current mutableCopy]?:[NSMutableDictionary dictionary];
    shared[key]=normalized;
    all[@"*"]=shared;
    NGWriteSettingsValue(@"Overrides", all);
    return YES;
}
