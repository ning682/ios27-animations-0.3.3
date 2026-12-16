// Use the pinned menu implementation verbatim. Only the SpringBoard seed
// uses the combined switch; the original process-local config cache remains.
#import "../../shared/GlassExtrasConfiguration.h"
#define L3Preferences I27OriginalL3Preferences
#import "Integrated/Liquid3D/L3Settings.h"
#undef L3Preferences

static NSDictionary *I27MenuPreferences(void) {
    CFPreferencesAppSynchronize(I27EXTRAS_DOMAIN);
    NSMutableDictionary *values = [I27OriginalL3Preferences() mutableCopy] ?: [NSMutableDictionary dictionary];
    values[@"Enabled"] = @(I27GlassFlag(I27GLASS3D_KEY));
    return values;
}
#define L3Preferences I27MenuPreferences
#import "Integrated/Liquid3D/L3Menu.mm"
#undef L3Preferences
