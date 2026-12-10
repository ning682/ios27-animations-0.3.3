#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

@interface KS17RootListController : PSListController <UIColorPickerViewControllerDelegate>
@property (nonatomic, copy) NSString *activeColorKey;
@property (nonatomic, copy) NSString *activeAlphaKey;
@end

@interface PSListController (CG27KS17)
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target bundle:(NSBundle *)bundle;
@end

@interface CG27KeyboardShell17Controller : KS17RootListController
@end

@implementation CG27KeyboardShell17Controller

- (NSArray *)specifiers {
    NSArray *current = [self valueForKey:@"_specifiers"];
    if (!current) {
        current = [self loadSpecifiersFromPlistName:@"KeyboardShell17"
                                              target:self
                                              bundle:[NSBundle bundleForClass:self.class]];
        [self setValue:current forKey:@"_specifiers"];
    }
    return current;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.tintColor = [UIColor colorWithRed:0.40 green:0.35 blue:0.98 alpha:1];
    [UISwitch appearanceWhenContainedInInstancesOfClasses:@[self.class]].onTintColor = UIColor.systemGreenColor;
    [UISlider appearanceWhenContainedInInstancesOfClasses:@[self.class]].minimumTrackTintColor = UIColor.systemBlueColor;
}

@end
