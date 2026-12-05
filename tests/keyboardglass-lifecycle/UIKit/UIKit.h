#pragma once
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dispatch/dispatch.h>

// Only UIKit is replaced. Foundation, ObjC runtime, dispatch, CALayer and CG are real.
typedef NS_ENUM(NSInteger, UIUserInterfaceStyle) {
    UIUserInterfaceStyleUnspecified, UIUserInterfaceStyleLight, UIUserInterfaceStyleDark
};
typedef NS_ENUM(NSInteger, UIImageOrientation) { UIImageOrientationUp };
@interface UITraitCollection : NSObject
@property(nonatomic) CGFloat displayScale;
@property(nonatomic) UIUserInterfaceStyle userInterfaceStyle;
@end
@interface UIScreen : NSObject
@property(nonatomic) CGFloat scale;
+ (instancetype)mainScreen;
@end
@interface UIColor : NSObject
@property(nonatomic,readonly) CGColorRef CGColor;
+ (instancetype)blackColor;
@end
@interface UIImage : NSObject
@property(nonatomic,readonly) CGImageRef CGImage;
@property(nonatomic,readonly) CGSize size;
+ (instancetype)imageWithCGImage:(CGImageRef)image scale:(CGFloat)scale orientation:(UIImageOrientation)orientation;
@end
@class UIWindow;
@interface UIView : NSObject
@property(nonatomic) CGRect frame;
@property(nonatomic) CGRect bounds;
@property(nonatomic) CGFloat alpha;
@property(nonatomic) CGAffineTransform transform;
@property(nonatomic,getter=isHidden) BOOL hidden;
@property(nonatomic) BOOL clipsToBounds;
@property(nonatomic,getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property(nonatomic,strong) UIView *maskView;
@property(nonatomic,strong) UIColor *backgroundColor;
@property(nonatomic,strong) UITraitCollection *traitCollection;
@property(nonatomic,readonly,strong) CALayer *layer;
@property(nonatomic,readonly,weak) UIView *superview;
@property(nonatomic,readonly) NSArray<UIView *> *subviews;
@property(nonatomic,readonly) UIWindow *window;
@property(nonatomic,readonly) NSUInteger ngLayoutCalls;
@property(nonatomic,readonly) NSUInteger ngWindowCalls;
@property(nonatomic,readonly) NSUInteger ngParentCalls;
@property(nonatomic,readonly) NSUInteger ngTraitCalls;
- (instancetype)initWithFrame:(CGRect)frame;
- (void)addSubview:(UIView *)view;
- (void)removeFromSuperview;
- (void)layoutSubviews;
- (void)didMoveToWindow;
- (void)didMoveToSuperview;
- (void)traitCollectionDidChange:(UITraitCollection *)previous;
// Models native hierarchy teardown without an extra lifecycle notification.
- (void)ngDetachWithoutCallbacks;
@end
@interface UIWindow : UIView
@property(nonatomic,strong) UIScreen *screen;
@end
@interface UITextEffectsKeyboardWindow : UIWindow @end
@interface UIInputSetHostView : UIView @end
@interface UIKBBackdropView : UIView @end
@interface UIVisualEffectView : UIView
@property(nonatomic,strong) id effect;
@end
@interface UIKeyboard : UIView @end
@interface UIApplication : NSObject
@property(nonatomic,copy) NSArray<UIWindow *> *windows;
+ (instancetype)sharedApplication;
@end
FOUNDATION_EXPORT NSNotificationName const UIApplicationDidBecomeActiveNotification;
FOUNDATION_EXPORT NSNotificationName const UIKeyboardWillHideNotification;
FOUNDATION_EXPORT NSNotificationName const UIKeyboardDidHideNotification;
FOUNDATION_EXPORT NSNotificationName const UIKeyboardWillShowNotification;
FOUNDATION_EXPORT NSNotificationName const UIKeyboardDidShowNotification;
FOUNDATION_EXPORT NSNotificationName const UIKeyboardDidChangeFrameNotification;
FOUNDATION_EXPORT NSNotificationName const UIWindowDidBecomeKeyNotification;
FOUNDATION_EXPORT NSNotificationName const UITextInputCurrentInputModeDidChangeNotification;

// Pass-through registration spies: count before forwarding to real Foundation/CF.
FOUNDATION_EXPORT NSUInteger KGLNotificationObserverCount(void);
FOUNDATION_EXPORT NSUInteger KGLNotificationCallbackCount(void);
FOUNDATION_EXPORT NSUInteger KGLDarwinObserverCount(void);
FOUNDATION_EXPORT void KGLObserveCFRegistration(CFNotificationCenterRef center,
    const void *observer,CFNotificationCallback callback,CFStringRef name,
    const void *object,CFNotificationSuspensionBehavior behavior);
#define CFNotificationCenterAddObserver(...) KGLObserveCFRegistration(__VA_ARGS__)

@interface KGLFixtureBundle : NSBundle
@property(nonatomic,copy) NSString *testIdentifier;
@property(nonatomic,copy) NSString *testPath;
@property(nonatomic,copy) NSDictionary *testInfo;
@end
@interface KGLFixtureMode : NSObject
@property(nonatomic) BOOL extensionMode;
- (BOOL)isExtensionInputMode;
@end
@interface KGLInvalidFixtureMode : NSObject
- (int)isExtensionInputMode;
@end
@interface KGLThrowingFixtureMode : NSObject
- (BOOL)isExtensionInputMode;
@end
@interface UIKeyboardInputModeController : NSObject
@property(nonatomic,strong) id currentInputMode;
+ (instancetype)sharedInputModeController;
@end
