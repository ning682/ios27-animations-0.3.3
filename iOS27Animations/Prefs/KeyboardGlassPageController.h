#import "CG27PageController.h"

@interface CG27KeyboardGlassController : CG27PageController
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)changed;
- (void)resetCurrentSkin;
- (void)resetAll;
@end
