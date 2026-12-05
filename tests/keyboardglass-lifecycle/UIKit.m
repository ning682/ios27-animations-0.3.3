#import "UIKit/UIKit.h"
#import <objc/runtime.h>

static NSUInteger KGLNotificationRegistrations,KGLNotificationCallbacks,KGLDarwinRegistrations;
NSUInteger KGLNotificationObserverCount(void) { return KGLNotificationRegistrations; }
NSUInteger KGLNotificationCallbackCount(void) { return KGLNotificationCallbacks; }
NSUInteger KGLDarwinObserverCount(void) { return KGLDarwinRegistrations; }
void KGLObserveCFRegistration(CFNotificationCenterRef center,const void *observer,
    CFNotificationCallback callback,CFStringRef name,const void *object,
    CFNotificationSuspensionBehavior behavior) {
    if(center==CFNotificationCenterGetDarwinNotifyCenter())KGLDarwinRegistrations++;
    // Parentheses bypass the function-like fixture macro, not the real CF call.
    (CFNotificationCenterAddObserver)(center,observer,callback,name,object,behavior);
}
@interface NSNotificationCenter (KGLFixtureObservers)
- (id)kglAddObserverForName:(NSNotificationName)name object:(id)object
    queue:(NSOperationQueue *)queue usingBlock:(void (^)(NSNotification *))block;
@end
@implementation NSNotificationCenter (KGLFixtureObservers)
+ (void)load {
    method_exchangeImplementations(class_getInstanceMethod(self,@selector(addObserverForName:object:queue:usingBlock:)),
        class_getInstanceMethod(self,@selector(kglAddObserverForName:object:queue:usingBlock:)));
}
- (id)kglAddObserverForName:(NSNotificationName)name object:(id)object
    queue:(NSOperationQueue *)queue usingBlock:(void (^)(NSNotification *))block {
    if(self!=NSNotificationCenter.defaultCenter || ![name hasPrefix:@"KGL."])
        return [self kglAddObserverForName:name object:object queue:queue usingBlock:block];
    KGLNotificationRegistrations++;
    return [self kglAddObserverForName:name object:object queue:queue usingBlock:^(NSNotification *note){
        KGLNotificationCallbacks++;block(note);
    }];
}
@end

// Fixture-only process/mode providers. Production policy remains unchanged.
@implementation KGLFixtureBundle
- (NSString *)bundleIdentifier { return self.testIdentifier; }
- (NSString *)bundlePath { return self.testPath; }
- (NSDictionary *)infoDictionary { return self.testInfo ?: @{}; }
@end
@interface NSBundle (KGLFixtureMain)
+ (NSBundle *)kglFixtureMain;
@end
@implementation NSBundle (KGLFixtureMain)
+ (void)load {
    method_exchangeImplementations(class_getClassMethod(self,@selector(mainBundle)),
        class_getClassMethod(self,@selector(kglFixtureMain)));
}
+ (NSBundle *)kglFixtureMain {
    static KGLFixtureBundle *bundle;static dispatch_once_t once;
    dispatch_once(&once,^{
        bundle=[KGLFixtureBundle new];bundle.testIdentifier=@"com.example.fixture";
        BOOL extension=[NSProcessInfo.processInfo.arguments containsObject:@"extension-process"];
        bundle.testPath=extension?@"/Fixture/Keyboard.appex":@"/Fixture/Host.app";
        bundle.testInfo=extension?@{@"NSExtension":@{@"NSExtensionPointIdentifier":@"com.apple.keyboard-service"}}:@{};
    });return bundle;
}
@end
@implementation KGLFixtureMode
- (BOOL)isExtensionInputMode { return self.extensionMode; }
@end
@implementation KGLInvalidFixtureMode
- (int)isExtensionInputMode { return 0; }
@end
@implementation KGLThrowingFixtureMode
- (BOOL)isExtensionInputMode { @throw [NSException exceptionWithName:@"KGLFixtureModeFailure" reason:nil userInfo:nil]; }
@end
@implementation UIKeyboardInputModeController
+ (instancetype)sharedInputModeController {
    static UIKeyboardInputModeController *controller;static dispatch_once_t once;
    dispatch_once(&once,^{
        controller=[self new];KGLFixtureMode *mode=[KGLFixtureMode new];
        mode.extensionMode=[NSProcessInfo.processInfo.arguments containsObject:@"thirdparty-start"];
        controller.currentInputMode=mode;
    });return controller;
}
@end
@implementation UITraitCollection
- (instancetype)init { if((self=[super init])){_displayScale=1;_userInterfaceStyle=UIUserInterfaceStyleLight;}return self; }
@end
@implementation UIScreen
+ (instancetype)mainScreen { static UIScreen *s;static dispatch_once_t once;dispatch_once(&once,^{s=[UIScreen new];s.scale=2;});return s; }
@end
@implementation UIColor { CGColorRef _color; }
+ (instancetype)blackColor { static UIColor *c;static dispatch_once_t once;dispatch_once(&once,^{c=[UIColor new];c->_color=CGColorCreateGenericRGB(0,0,0,1);});return c; }
- (CGColorRef)CGColor { return _color; }
- (void)dealloc { if(_color)CGColorRelease(_color); }
@end
@implementation UIImage { CGImageRef _image;CGFloat _scale; }
+ (instancetype)imageWithCGImage:(CGImageRef)image scale:(CGFloat)scale orientation:(UIImageOrientation)orientation {
    (void)orientation;if(!image)return nil;UIImage *value=[self new];value->_image=CGImageRetain(image);value->_scale=scale;return value;
}
- (CGImageRef)CGImage { return _image; }
- (CGSize)size { return CGSizeMake(CGImageGetWidth(_image)/_scale,CGImageGetHeight(_image)/_scale); }
- (void)dealloc { if(_image)CGImageRelease(_image); }
@end
@implementation UIView {
    NSMutableArray<UIView *> *_children;
    __weak UIView *_parent;
    CALayer *_layer;
    UITraitCollection *_traits;
    NSUInteger _ngLayoutCalls,_ngWindowCalls,_ngParentCalls,_ngTraitCalls;
}
- (instancetype)init { if((self=[super init])){_layer=[CALayer layer];_children=[NSMutableArray new];_userInteractionEnabled=YES;}return self; }
- (instancetype)initWithFrame:(CGRect)frame { if((self=[self init]))self.frame=frame;return self; }
- (CALayer *)layer { return _layer; }
- (CGRect)frame { return _layer.frame; }
- (void)setFrame:(CGRect)value { _layer.frame=value; }
- (CGRect)bounds { return _layer.bounds; }
- (void)setBounds:(CGRect)value { _layer.bounds=value; }
- (CGFloat)alpha { return _layer.opacity; }
- (void)setAlpha:(CGFloat)value { _layer.opacity=(float)value; }
- (CGAffineTransform)transform { return _layer.affineTransform; }
- (void)setTransform:(CGAffineTransform)value { _layer.affineTransform=value; }
- (BOOL)isHidden { return _layer.hidden; }
- (void)setHidden:(BOOL)value { _layer.hidden=value; }
- (BOOL)clipsToBounds { return _layer.masksToBounds; }
- (void)setClipsToBounds:(BOOL)value { _layer.masksToBounds=value; }
- (UIView *)superview { return _parent; }
- (NSArray<UIView *> *)subviews { return [_children copy]; }
- (UIWindow *)window { if([self isKindOfClass:UIWindow.class])return (UIWindow *)self;return _parent.window; }
- (UITraitCollection *)traitCollection { return _traits ?: _parent.traitCollection ?: [UITraitCollection new]; }
- (void)setTraitCollection:(UITraitCollection *)value { _traits=value; }
- (void)ngNotifyWindow { [self didMoveToWindow];for(UIView *v in self.subviews)[v ngNotifyWindow]; }
- (void)addSubview:(UIView *)view {
    NSCAssert(view!=self,@"self parent");[view removeFromSuperview];
    [_children addObject:view];view->_parent=self;[_layer addSublayer:view.layer];
    [view didMoveToSuperview];[view ngNotifyWindow];
}
- (void)ngDetachWithoutCallbacks {
    UIView *parent=_parent;if(parent)[parent->_children removeObjectIdenticalTo:self];
    _parent=nil;[_layer removeFromSuperlayer];
}
- (void)removeFromSuperview {
    if(!_parent)return;[self ngDetachWithoutCallbacks];[self didMoveToSuperview];[self ngNotifyWindow];
}
- (void)layoutSubviews { _ngLayoutCalls++; }
- (void)didMoveToWindow { _ngWindowCalls++; }
- (void)didMoveToSuperview { _ngParentCalls++; }
- (void)traitCollectionDidChange:(UITraitCollection *)previous { (void)previous;_ngTraitCalls++; }
- (NSUInteger)ngLayoutCalls { return _ngLayoutCalls; }
- (NSUInteger)ngWindowCalls { return _ngWindowCalls; }
- (NSUInteger)ngParentCalls { return _ngParentCalls; }
- (NSUInteger)ngTraitCalls { return _ngTraitCalls; }
@end
@implementation UIWindow
- (instancetype)init { if((self=[super init]))_screen=UIScreen.mainScreen;return self; }
@end
@implementation UITextEffectsKeyboardWindow @end
@implementation UIInputSetHostView @end
@implementation UIKBBackdropView @end
@implementation UIVisualEffectView @end
@implementation UIKeyboard @end
@implementation UIApplication
+ (instancetype)sharedApplication { static UIApplication *a;static dispatch_once_t once;dispatch_once(&once,^{a=[self new];a.windows=@[];});return a; }
@end
NSNotificationName const UIApplicationDidBecomeActiveNotification=@"KGL.ApplicationActive";
NSNotificationName const UIKeyboardWillHideNotification=@"KGL.KeyboardWillHide";
NSNotificationName const UIKeyboardDidHideNotification=@"KGL.KeyboardDidHide";
NSNotificationName const UIKeyboardWillShowNotification=@"KGL.KeyboardWillShow";
NSNotificationName const UIKeyboardDidShowNotification=@"KGL.KeyboardDidShow";
NSNotificationName const UIKeyboardDidChangeFrameNotification=@"KGL.KeyboardFrame";
NSNotificationName const UIWindowDidBecomeKeyNotification=@"KGL.WindowKey";
NSNotificationName const UITextInputCurrentInputModeDidChangeNotification=@"KGL.InputModeChanged";
