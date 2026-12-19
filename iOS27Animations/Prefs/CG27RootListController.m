#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import "../../shared/LiquidSwitchConfiguration.h"
#import "../../shared/TabBarConfiguration.h"
#import "../../shared/KeyboardShellConfiguration.h"
#import "../KeyboardGlass/GlassPreferences.h"
#import "../KeyboardShell17/KS17Preferences.h"
#import "CG27PageController.h"
#import "../LiquidDesktopFeature/DesktopPreferences.h"
#import "../../shared/GlassEditMenuConfiguration.h"
#import "../../shared/GlassExtrasConfiguration.h"
#import "../../shared/SystemGlassConfiguration.h"
#include <spawn.h>
#include <unistd.h>

static NSString *const kCG27Domain = @"com.ning.ios2627anims";
static NSString *const kCG27BannerChanged = @"com.ning.ios2627anims/changed";
static NSString *const kCG27NotificationGlassDomain = @"com.ning.notificationplatterglass";
static NSString *const kCG27NotificationGlassChanged = @"com.ning.notificationplatterglass.preferences-changed";

static void CG27NotifyNotificationGlass(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kCG27NotificationGlassDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kCG27NotificationGlassChanged, NULL, NULL, YES);
}

@interface PSListController (CG27)
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target bundle:(NSBundle *)bundle;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath;
@end

static void CG27PublishLiquidSwitchPreference(void) {
    NSError *error = nil;
    if (!CG27LSPublishSavedPreference(&error))
        NSLog(@"[iOS27Switch] Settings publish failed: %@:%ld", error.domain, (long)error.code);
}

static NSString *CG27L(NSString *key) {
    return [[NSBundle bundleWithIdentifier:@"com.ning.ios2627anims.prefs"] localizedStringForKey:key value:key table:@"Root"];
}

static UIColor *CG27Tint(void) {
    return [UIColor colorWithRed:0.40 green:0.35 blue:0.98 alpha:1];
}

// All pages share this controller. Tint each actual slider, rather than
// recolouring every control or inheriting the page's purple tint.
static void CG27ApplySliderTint(UIView *view) {
    if ([view isKindOfClass:UISlider.class]) {
        UISlider *slider = (UISlider *)view;
        slider.tintColor = UIColor.systemBlueColor;
        slider.minimumTrackTintColor = UIColor.systemBlueColor;
    }
    for (UIView *child in view.subviews) CG27ApplySliderTint(child);
}

@implementation CG27PageController

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSString *plist = [self.specifier propertyForKey:@"plist"] ?: @"Root";
        _specifiers = [[self loadSpecifiersFromPlistName:plist target:self
                                                  bundle:[NSBundle bundleForClass:self.class]] mutableCopy];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.tintColor = CG27Tint();
    [UISwitch appearanceWhenContainedInInstancesOfClasses:@[self.class]].onTintColor = UIColor.systemGreenColor;
    [UISlider appearanceWhenContainedInInstancesOfClasses:@[self.class]].minimumTrackTintColor = UIColor.systemBlueColor;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isEqualToString:@"KeyboardGlassEnabled"] &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:NGDomain]) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
        id saved = NGReadSettingsValue(@"KeyboardGlassEnabled");
        if ([saved isKindOfClass:NSNumber.class]) return @([saved boolValue]);
        id fallback = [specifier propertyForKey:@"default"];
        return [fallback isKindOfClass:NSNumber.class] ? @([fallback boolValue]) : @YES;
    }
    return [super readPreferenceValue:specifier];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key=[specifier propertyForKey:@"key"];
    BOOL menu = [key isEqualToString:(__bridge NSString *)I27GLASS3D_KEY];
    if ((menu || [key isEqualToString:(__bridge NSString *)I27POPUPGLASS_KEY]) &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:kCG27Domain]) {
        BOOL flag = NO;
        if (!CG27TBDecodeBoolean(value, &flag)) return;
        [super setPreferenceValue:@(flag) specifier:specifier];
        CFPreferencesSetAppValue((__bridge CFStringRef)key, flag ? kCFBooleanTrue : kCFBooleanFalse, I27EXTRAS_DOMAIN);
        CFPreferencesAppSynchronize(I27EXTRAS_DOMAIN);
        if (menu) I27Publish3D(NO); else I27PublishPopup(NO);
        return;
    }
    if (([key isEqualToString:I27GSEnabledKey] ||
         [key isEqualToString:I27GSSearchKey] ||
         [key isEqualToString:I27GSFloatingKey] ||
         [key isEqualToString:I27GSLibraryKey] ||
         [key isEqualToString:I27GSSpotlightKey] ||
         [key isEqualToString:I27GSNavigationKey] ||
         [key isEqualToString:I27GSDiagnosticsKey] ||
         [key isEqualToString:I27GSExcludeKey]) &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:I27GSDomain]) {
        [super setPreferenceValue:value specifier:specifier];
        CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value,
                                 (__bridge CFStringRef)I27GSDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)I27GSDomain);
        NSError *sgError = nil;
        if (!I27GSPublishSavedPreference(&sgError))
            NSLog(@"[iOS27SystemGlass] Settings publish failed: %@:%ld", sgError.domain, (long)sgError.code);
        return;
    }
    if ([key hasPrefix:@"TabBarHide"] &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:CG27TBDomain] &&
        ([key isEqualToString:CG27TBHideMasterKey] || [CG27TBHiddenKeys() containsObject:key])) {
        BOOL flag = NO;
        if (!CG27TBDecodeBoolean(value, &flag)) return;
        [super setPreferenceValue:@(flag) specifier:specifier];
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
            flag ? kCFBooleanTrue : kCFBooleanFalse, (__bridge CFStringRef)CG27TBDomain);
        NSError *error = nil;
        if (!CG27TBPublishSavedPreference(&error))
            NSLog(@"[iOS27TabBar] Settings publish failed: %@:%ld", error.domain, (long)error.code);
        return;
    }
    if ([key isEqualToString:I27EMKey] && [[specifier propertyForKey:@"defaults"] isEqualToString:I27EMDomain]) {
        BOOL flag = NO;
        if (!CG27TBDecodeBoolean(value, &flag)) return;
        [super setPreferenceValue:@(flag) specifier:specifier];
        CFPreferencesSetAppValue((__bridge CFStringRef)I27EMKey,
            flag ? kCFBooleanTrue : kCFBooleanFalse, (__bridge CFStringRef)I27EMDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)I27EMDomain);
        if (!I27EMPublish(flag)) NSLog(@"[GlassEditMenu] could not publish switch preference");
        return;
    }
    [super setPreferenceValue:value specifier:specifier];
    if (([key isEqualToString:CG27TBKey] ||
         [key isEqualToString:CG27TBStandaloneSearchKey] ||
         [key isEqualToString:CG27TBAdaptiveWidthKey]) &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:CG27TBDomain]) {
        BOOL flag = NO;
        if (!CG27TBDecodeBoolean(value, &flag)) return;
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
            flag ? kCFBooleanTrue : kCFBooleanFalse, (__bridge CFStringRef)CG27TBDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)CG27TBDomain);
        CG27TBConfig config = CG27TBDefaultConfig();
        (void)CG27TBReadSnapshotConfig(&config);
        id savedEnabled = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)CG27TBKey, (__bridge CFStringRef)CG27TBDomain));
        id savedSearch = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)CG27TBStandaloneSearchKey, (__bridge CFStringRef)CG27TBDomain));
        id savedAdaptive = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)CG27TBAdaptiveWidthKey, (__bridge CFStringRef)CG27TBDomain));
        (void)CG27TBDecodeBoolean(savedEnabled, &config.enabled);
        (void)CG27TBDecodeBoolean(savedSearch, &config.standaloneSearch);
        (void)CG27TBDecodeBoolean(savedAdaptive, &config.adaptiveWidth);
        if ([key isEqualToString:CG27TBKey]) config.enabled = flag;
        else if ([key isEqualToString:CG27TBStandaloneSearchKey]) config.standaloneSearch = flag;
        else if ([key isEqualToString:CG27TBAdaptiveWidthKey]) config.adaptiveWidth = flag;
        NSError *error = nil;
        if (!CG27TBPublishConfig(config, &error))
            NSLog(@"[iOS27TabBar] Settings publish failed: %@:%ld", error.domain, (long)error.code);
        return;
    }
    if ([[specifier propertyForKey:@"defaults"] isEqualToString:kCG27NotificationGlassDomain]) {
        // Explicitly flush the saved value before SpringBoard handles the change.
        CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value,
            (__bridge CFStringRef)kCG27NotificationGlassDomain);
        CG27NotifyNotificationGlass();
        return;
    }
    if ([key isEqualToString:(__bridge NSString *)I27LD_KEY] &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:(__bridge NSString *)I27LD_DOMAIN]) {
        CFPreferencesSetAppValue(I27LD_KEY, [value boolValue] ? kCFBooleanTrue : kCFBooleanFalse, I27LD_DOMAIN);
        CFPreferencesAppSynchronize(I27LD_DOMAIN);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            I27LD_CHANGED, NULL, NULL, YES);
        return;
    }
    if ([key isEqualToString:@"BannerAnimationEnabled"] || [key hasPrefix:@"Banner"]) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)kCG27Domain);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge CFStringRef)kCG27BannerChanged, NULL, NULL, YES);
        return;
    }
    if ([key isEqualToString:@"KeyboardShellEnabled"] &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:CG27KSDomain]) {
        BOOL enabled = NO;
        if (!CG27KSDecodeBoolean(value, &enabled)) return;
        CFPreferencesSetAppValue((__bridge CFStringRef)CG27KSKey,
            enabled ? kCFBooleanTrue : kCFBooleanFalse, (__bridge CFStringRef)CG27KSDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)CG27KSDomain);
        NSError *error = nil;
        if (!CG27KSPublishValue(enabled, &error))
            NSLog(@"[iOS27KeyboardShell] Settings publish failed: %@:%ld", error.domain, (long)error.code);
        return;
    }
    if ([key isEqualToString:@"Flashlight27Enabled"] &&
        [[specifier propertyForKey:@"defaults"] isEqualToString:kCG27Domain]) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)kCG27Domain);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge CFStringRef)kCG27BannerChanged, NULL, NULL, YES);
        return;
    }
    if ([key isEqualToString:@"KeyboardGlassEnabled"]) {
        NGWriteSettingsValue(@"KeyboardGlassEnabled", @([value boolValue]));
        NSError *error=nil;
        if (!NGPublishGlobalSnapshot(&error)) NSLog(@"[KeyboardGlass Settings] master switch publish failed: %@",error);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),(__bridge CFStringRef)NGChanged,NULL,NULL,true);
        return;
    }
    if (![[specifier propertyForKey:@"key"] isEqualToString:@"LiquidSwitchEnabled"] ||
        ![[specifier propertyForKey:@"defaults"] isEqualToString:CG27LSDomain]) return;
    CFPreferencesAppSynchronize((__bridge CFStringRef)CG27LSDomain);
    BOOL enabled = NO;
    if (!CG27LSDecodeBoolean(value, &enabled)) return;
    NSError *error = nil;
    if (!CG27LSPublishValue(enabled, &error))
        NSLog(@"[iOS27Switch] Settings save publish failed: %@:%ld", error.domain, (long)error.code);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if ((![self.specifier propertyForKey:@"plist"] || [[self.specifier propertyForKey:@"plist"] isEqual:@"Root"]) &&
        CFPreferencesAppSynchronize((__bridge CFStringRef)I27EMDomain)) {
        NSDictionary *saved = nil;
        BOOL flag = NO;
        if (CG27TBSavedDictionaryFromImage(&saved, NULL) &&
            CG27TBReadSavedBoolKey(saved, I27EMKey, &flag, NULL)) {
            BOOL live = NO;
            if (!I27EMRead(&live) || live != flag) (void)I27EMPublish(flag);
        }
    }
    NSString *page = [self.specifier propertyForKey:@"plist"];
    if (page.length && ![page isEqualToString:@"Root"] && ![page isEqualToString:@"TabBarHiddenTabs"]) {
        self.navigationController.navigationBar.tintColor = CG27Tint();
        return;
    }
    CG27PublishLiquidSwitchPreference();
    NSError *tabBarError = nil;
    if (!CG27TBPublishSavedPreference(&tabBarError))
        NSLog(@"[iOS27TabBar] Settings refresh publish failed: %@:%ld", tabBarError.domain, (long)tabBarError.code);
    NSError *ksError = nil;
    if (!CG27KSPublishSavedPreference(&ksError))
        NSLog(@"[iOS27KeyboardShell] Settings refresh publish failed: %@:%ld", ksError.domain, (long)ksError.code);
    NSError *sgError = nil;
    if (!I27GSPublishSavedPreference(&sgError))
        NSLog(@"[iOS27SystemGlass] Settings refresh publish failed: %@:%ld", sgError.domain, (long)sgError.code);
    if (!page.length || [page isEqualToString:@"Root"]) {
        I27Publish3D(NO);
        I27PublishPopup(NO);
    }
    self.navigationController.navigationBar.tintColor = CG27Tint();
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.navigationController.navigationBar.tintColor = nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    PSSpecifier *spec = [cell respondsToSelector:@selector(specifier)] ? [(id)cell specifier] : nil;
    if ([spec propertyForKey:@"action"]) cell.textLabel.textColor = UIColor.labelColor;
    CG27ApplySliderTint(cell.contentView);
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([PSListController instancesRespondToSelector:_cmd])
        [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    CG27ApplySliderTint(cell.contentView);
}

@end

@interface CG27RootListController : CG27PageController
@end

@implementation CG27RootListController

- (void)viewDidLoad {
    [super viewDidLoad];
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 128)];
    UILabel *title = [UILabel new];
    title.text = @"iOS27features";
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBold];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:title];
    UILabel *thanks = [UILabel new];
    thanks.text = @"感谢「半生年华」https://abc07968695-a11y.github.io/Sileo/\n感谢「ba31k」提供部分源码https://repo.ba31k.com/";
    thanks.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
    thanks.textColor = UIColor.secondaryLabelColor;
    thanks.textAlignment = NSTextAlignmentCenter;
    thanks.numberOfLines = 2;
    thanks.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:thanks];
    [title.centerXAnchor constraintEqualToAnchor:header.centerXAnchor].active = YES;
    [title.topAnchor constraintEqualToAnchor:header.topAnchor constant:24].active = YES;
    [thanks.centerXAnchor constraintEqualToAnchor:header.centerXAnchor].active = YES;
    [thanks.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:8].active = YES;
    self.table.tableHeaderView = header;
}

- (void)resetSettings {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:CG27L(@"Reset settings?")
        message:CG27L(@"All settings return to defaults.") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:CG27L(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:CG27L(@"Reset") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        [self performReset];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)performReset {
    CFStringRef domain = (__bridge CFStringRef)kCG27Domain;
    CFArrayRef stored = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (stored) {
        for (NSString *key in (__bridge NSArray *)stored)
            if (![key isEqualToString:@"Enabled"] && ![key isEqualToString:@"PromptStage"]) CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, domain);
        CFRelease(stored);
    }
    CFPreferencesAppSynchronize(domain);
    (void)I27EMPublish(NO);
    I27Publish3D(YES);
    I27PublishPopup(YES);
    NSError *sgError = nil;
    if (!I27GSPublishSavedPreference(&sgError))
        NSLog(@"[iOS27SystemGlass] Reset publish failed: %@:%ld", sgError.domain, (long)sgError.code);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        I27LD_CHANGED, NULL, NULL, YES);
    NSError *tabBarError = nil;
    if (!CG27TBPublishConfig(CG27TBDefaultConfig(), &tabBarError))
        NSLog(@"[iOS27TabBar] Reset publish failed: %@:%ld", tabBarError.domain, (long)tabBarError.code);
    // Reset only this module's six known keys; leave any standalone-only data intact.
    for (NSString *key in @[@"NotificationGlassEnabled", @"BlurStyleIndex", @"BlurIntensityPercent",
                            @"BlurOpacityPercent", @"EdgeBrightnessPercent", @"EdgeThicknessPercent"])
        CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, (__bridge CFStringRef)kCG27NotificationGlassDomain);
    CG27NotifyNotificationGlass();
    NGWriteSettingsValue(@"KeyboardGlassEnabled", @YES);
    NGWriteSettingsValue(@"EdgeBrightnessPercent", nil);
    NGWriteSettingsValue(@"EdgeThicknessPercent", nil);
    NSError *keyboardError = nil;
    if (!NGPublishGlobalSnapshot(&keyboardError))
        NSLog(@"[KeyboardGlass Settings] reset publish failed: %@", keyboardError);
    NSError *ksError = nil;
    if (!CG27KSPublishValue(NO, &ksError))
        NSLog(@"[iOS27KeyboardShell] Reset publish failed: %@:%ld", ksError.domain, (long)ksError.code);
    KS17WriteConfigDictionary(@{
        @"CustomBaseEnabled": @NO,
        @"CustomBaseColor": @"#E1E2E6",
        @"CustomBaseAlpha": @1.0,
        @"CustomCapEnabled": @NO,
        @"CustomCapColor": @"#FFFFFF",
        @"CustomCapAlpha": @1.0,
        @"CapCornerRadius": @8.5,
        @"HideCandidateHighlight": @NO,
    });
    NSError *error = nil;
    if (!CG27LSPublishValue(NO, &error))
        NSLog(@"[iOS27Switch] Reset publish failed: %@:%ld", error.domain, (long)error.code);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kCG27BannerChanged, NULL, NULL, YES);
    [self reloadSpecifiers];
}

- (void)respring {
    for (NSString *tool in @[@"/var/jb/usr/bin/sbreload", @"/usr/bin/sbreload", @"/var/jb/usr/bin/killall", @"/usr/bin/killall"]) {
        if (access(tool.fileSystemRepresentation, X_OK) != 0) continue;
        BOOL killall = [tool hasSuffix:@"killall"];
        const char *argv[] = {tool.fileSystemRepresentation, killall ? "SpringBoard" : NULL, NULL};
        pid_t pid;
        if (posix_spawn(&pid, argv[0], NULL, NULL, (char *const *)argv, NULL) == 0) return;
    }
}

@end
