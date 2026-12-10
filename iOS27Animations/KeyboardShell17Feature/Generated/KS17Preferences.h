#pragma once

#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

static NSString *const kKS17Domain = @"com.keyboardshell17.theme";
static NSString *const kKS17ChangedNotification = @"com.keyboardshell17.theme/ReloadPrefs";
static NSString *const kKS17SnapshotPath = @"/var/mobile/Library/Accessibility/KeyboardShell17-preferences.plist";

static inline double KS17ClampDouble(double value, double lo, double hi) {
    if (!isfinite(value)) return lo;
    if (value < lo) return lo;
    if (value > hi) return hi;
    return value;
}

static inline NSString *KS17SettingsPlistPath(void) {
    NSString *relative = @"/var/mobile/Library/Preferences/com.keyboardshell17.theme.plist";
    const char *(*resolveJBRoot)(const char *) = (const char *(*)(const char *))dlsym(RTLD_DEFAULT, "jbroot");
    if (resolveJBRoot) {
        const char *resolved = resolveJBRoot(relative.UTF8String);
        if (resolved && resolved[0]) {
            NSString *path = [NSString stringWithUTF8String:resolved];
            if (path.length) return path;
        }
    }
    return [@"/var/jb" stringByAppendingString:relative];
}

static inline NSString *KS17HexString(uint32_t hex) {
    return [NSString stringWithFormat:@"#%06X", (unsigned)(hex & 0xFFFFFFu)];
}

static inline BOOL KS17ParseHex(id value, uint32_t *outHex) {
    if ([value isKindOfClass:NSNumber.class]) {
        unsigned long long v = [value unsignedLongLongValue];
        if (outHex) *outHex = (uint32_t)(v & 0xFFFFFFu);
        return YES;
    }
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *str = [(NSString *)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([str hasPrefix:@"#"]) str = [str substringFromIndex:1];
    else if ([str hasPrefix:@"0x"] || [str hasPrefix:@"0X"]) str = [str substringFromIndex:2];
    if (str.length != 6) return NO;
    unsigned int parsed = 0;
    NSScanner *scanner = [NSScanner scannerWithString:str];
    if (![scanner scanHexInt:&parsed] || !scanner.isAtEnd) return NO;
    if (outHex) *outHex = (uint32_t)(parsed & 0xFFFFFFu);
    return YES;
}

static inline double KS17ParseDouble(id value, double fallback, double lo, double hi) {
    if ([value respondsToSelector:@selector(doubleValue)]) {
        return KS17ClampDouble([value doubleValue], lo, hi);
    }
    return KS17ClampDouble(fallback, lo, hi);
}

static inline void KS17ExtractHexAndAlpha(UIColor *color, uint32_t fallbackHex, CGFloat fallbackAlpha,
                                          uint32_t *outHex, CGFloat *outAlpha) {
    if (!color) {
        if (outHex) *outHex = fallbackHex;
        if (outAlpha) *outAlpha = (CGFloat)KS17ClampDouble(fallbackAlpha, 0.0, 1.0);
        return;
    }
    CGFloat r = 0, g = 0, b = 0, a = fallbackAlpha;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGColorRef cg = color.CGColor;
        a = CGColorGetAlpha(cg);
        CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGColorRef conv = srgb ? CGColorCreateCopyByMatchingToColorSpace(srgb, kCGRenderingIntentDefault, cg, NULL) : NULL;
        const CGFloat *c = conv ? CGColorGetComponents(conv) : CGColorGetComponents(cg);
        size_t n = conv ? CGColorGetNumberOfComponents(conv) : CGColorGetNumberOfComponents(cg);
        if (c && n >= 3) { r = c[0]; g = c[1]; b = c[2]; }
        else if (c && n >= 1) { r = g = b = c[0]; }
        else {
            if (conv) CGColorRelease(conv);
            if (srgb) CGColorSpaceRelease(srgb);
            if (outHex) *outHex = fallbackHex;
            if (outAlpha) *outAlpha = (CGFloat)KS17ClampDouble(a, 0.0, 1.0);
            return;
        }
        if (conv) CGColorRelease(conv);
        if (srgb) CGColorSpaceRelease(srgb);
    }
    uint32_t ri = (uint32_t)llround(fmin(1.0, fmax(0.0, r)) * 255.0);
    uint32_t gi = (uint32_t)llround(fmin(1.0, fmax(0.0, g)) * 255.0);
    uint32_t bi = (uint32_t)llround(fmin(1.0, fmax(0.0, b)) * 255.0);
    if (outHex) *outHex = (ri << 16) | (gi << 8) | bi;
    if (outAlpha) *outAlpha = (CGFloat)KS17ClampDouble(a, 0.0, 1.0);
}

static inline uint32_t KS17HexFromUIColor(UIColor *color, uint32_t fallback) {
    uint32_t hex = fallback;
    KS17ExtractHexAndAlpha(color, fallback, 1.0, &hex, NULL);
    return hex;
}

static inline UIColor *KS17UIColorFromHexAlpha(uint32_t hex, CGFloat alpha) {
    return [UIColor colorWithRed:((hex >> 16) & 255) / 255.0
                           green:((hex >> 8) & 255) / 255.0
                            blue:(hex & 255) / 255.0
                           alpha:(CGFloat)KS17ClampDouble(alpha, 0.0, 1.0)];
}

static inline UIColor *KS17UIColorFromHex(uint32_t hex) {
    return KS17UIColorFromHexAlpha(hex, 1.0);
}

static inline NSDictionary *KS17ReadConfigDictionary(void) {
    NSDictionary *snap = [NSDictionary dictionaryWithContentsOfFile:kKS17SnapshotPath];
    if ([snap isKindOfClass:NSDictionary.class] && [snap[@"Schema"] isEqual:@1] &&
        [snap[@"Configuration"] isKindOfClass:NSDictionary.class]) {
        return snap[@"Configuration"];
    }
    NSString *plistPath = KS17SettingsPlistPath();
    NSDictionary *fileDict = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    if ([fileDict isKindOfClass:NSDictionary.class] && fileDict.count > 0) return fileDict;
    NSDictionary *fallbackDict = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.keyboardshell17.theme.plist"];
    if ([fallbackDict isKindOfClass:NSDictionary.class] && fallbackDict.count > 0) return fallbackDict;
    CFPreferencesAppSynchronize((__bridge CFStringRef)kKS17Domain);
    CFDictionaryRef cfDict = CFPreferencesCopyMultiple(NULL, (__bridge CFStringRef)kKS17Domain,
                                                       kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (cfDict) return CFBridgingRelease(cfDict);
    return @{};
}

static inline NSMutableDictionary *KS17NormalizedConfig(NSDictionary *raw) {
    NSMutableDictionary *cfg = [NSMutableDictionary dictionary];
    BOOL baseOn = [raw[@"CustomBaseEnabled"] respondsToSelector:@selector(boolValue)] ? [raw[@"CustomBaseEnabled"] boolValue] : NO;
    BOOL capOn = [raw[@"CustomCapEnabled"] respondsToSelector:@selector(boolValue)] ? [raw[@"CustomCapEnabled"] boolValue] : NO;
    BOOL hideHighlight = [raw[@"HideCandidateHighlight"] respondsToSelector:@selector(boolValue)] ? [raw[@"HideCandidateHighlight"] boolValue] : NO;
    uint32_t baseHex = 0xE1E2E6;
    uint32_t capHex = 0xFFFFFF;
    KS17ParseHex(raw[@"CustomBaseColor"], &baseHex);
    KS17ParseHex(raw[@"CustomCapColor"], &capHex);
    double baseAlpha = KS17ParseDouble(raw[@"CustomBaseAlpha"], 1.0, 0.0, 1.0);
    double capAlpha = KS17ParseDouble(raw[@"CustomCapAlpha"], 1.0, 0.0, 1.0);
    double capRadius = KS17ParseDouble(raw[@"CapCornerRadius"], 8.5, 0.0, 22.0);
    cfg[@"CustomBaseEnabled"] = @(baseOn);
    cfg[@"CustomBaseColor"] = KS17HexString(baseHex);
    cfg[@"CustomBaseAlpha"] = @(baseAlpha);
    cfg[@"CustomCapEnabled"] = @(capOn);
    cfg[@"CustomCapColor"] = KS17HexString(capHex);
    cfg[@"CustomCapAlpha"] = @(capAlpha);
    cfg[@"CapCornerRadius"] = @(capRadius);
    cfg[@"HideCandidateHighlight"] = @(hideHighlight);
    return cfg;
}

static inline void KS17WriteConfigDictionary(NSDictionary *raw) {
    NSMutableDictionary *cfg = KS17NormalizedConfig(raw);
    NSString *plistPath = KS17SettingsPlistPath();
    NSString *dir = plistPath.stringByDeletingLastPathComponent;
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:cfg format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (plistData) {
        [plistData writeToFile:plistPath atomically:YES];
        [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:plistPath error:nil];
    }
    [cfg enumerateKeysAndObjectsUsingBlock:^(NSString *key, id val, BOOL *stop) {
        (void)stop;
        CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)val, (__bridge CFStringRef)kKS17Domain);
    }];
    CFPreferencesAppSynchronize((__bridge CFStringRef)kKS17Domain);

    NSDictionary *envelope = @{@"Schema": @1, @"Configuration": cfg};
    NSString *snapDir = kKS17SnapshotPath.stringByDeletingLastPathComponent;
    [NSFileManager.defaultManager createDirectoryAtPath:snapDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *snapData = [NSPropertyListSerialization dataWithPropertyList:envelope format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (snapData) {
        [snapData writeToFile:kKS17SnapshotPath atomically:YES];
        [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:kKS17SnapshotPath error:nil];
    }
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kKS17ChangedNotification,
                                         NULL, NULL, YES);
}
