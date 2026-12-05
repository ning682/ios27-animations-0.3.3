#import "UIKit/UIKit.h"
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
