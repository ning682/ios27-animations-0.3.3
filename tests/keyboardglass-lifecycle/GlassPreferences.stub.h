#pragma once
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <math.h>
static NSString *const NGDomain=@"com.ning.keyboardglass.lifecycle.test";
static NSString *const NGChanged=@"com.ning.keyboardglass.lifecycle.test/ReloadPrefs";
static NSMutableDictionary *KGLPreferences;
static inline id NGCopyPreference(NSString *key) { return KGLPreferences[key]; }
static inline BOOL NGLoadGlobalSnapshot(void) { return YES; }
static inline NSString *NGSelectedSkin(void) { return @"default"; }
static inline NSDictionary *NGEffectiveValues(NSString *skin) {
    (void)skin;return @{@"CornerRadius":KGLPreferences[@"CornerRadius"]?:@14,
                       @"CornerShape":KGLPreferences[@"CornerShape"]?:@2};
}
static inline double NGNumber(id value,double fallback,double lo,double hi) {
    if(![value isKindOfClass:NSNumber.class])return fallback;
    double x=[value doubleValue];return isfinite(x)?fmin(hi,fmax(lo,x)):fallback;
}
static inline Boolean KGLNoPreferenceSynchronize(CFStringRef domain) { (void)domain;return true; }
#define CFPreferencesAppSynchronize KGLNoPreferenceSynchronize
