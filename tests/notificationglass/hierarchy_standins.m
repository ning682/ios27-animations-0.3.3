// Minimal Linux Objective-C stand-ins. Only hierarchy selection is exercised;
// this does not emulate UIKit rendering, animation, signing or device behavior.
#include <objc/runtime.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>
typedef unsigned long NSUInteger;
#define NS_ENUM(t,n) t n; enum
#define __unused __attribute__((unused))
__attribute__((objc_root_class))
@interface NSObject { Class isa; }
+ (id)new;
+ (Class)class;
- (Class)class;
- (BOOL)isKindOfClass:(Class)cls;
@end
@implementation NSObject
+ (id)new { return class_createInstance(self, 0); }
+ (Class)class { return self; }
- (Class)class { return object_getClass(self); }
- (BOOL)isKindOfClass:(Class)cls {
    for (Class c = object_getClass(self); c; c = class_getSuperclass(c)) if (c == cls) return YES;
    return NO;
}
@end
@interface NSString : NSObject { @public const char *bytes; unsigned int length; }
- (BOOL)isEqualToString:(NSString *)other;
- (BOOL)containsString:(NSString *)other;
@end
@implementation NSString
- (BOOL)isEqualToString:(NSString *)other { return other && strcmp(bytes, other->bytes) == 0; }
- (BOOL)containsString:(NSString *)other { return other && strstr(bytes, other->bytes) != NULL; }
@end
static NSString *NSStringFromClass(Class cls) {
    NSString *s = [NSString new]; s->bytes = cls ? class_getName(cls) : ""; return s;
}
typedef struct { unsigned long state; id *itemsPtr; unsigned long *mutationsPtr; unsigned long extra[5]; } NSFastEnumerationState;
@interface NSArray<__covariant Element> : NSObject { @public id entries[64]; NSUInteger used; }
+ (id)arrayWithObjects:(const id [])objects count:(NSUInteger)count;
- (NSUInteger)count;
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id *)buffer count:(NSUInteger)len;
@end
@implementation NSArray
+ (id)arrayWithObjects:(const id [])objects count:(NSUInteger)count {
    assert(count < 64); NSArray *a = [self new]; a->used = count;
    for (NSUInteger i = 0; i < count; ++i) a->entries[i] = objects[i]; return a;
}
- (NSUInteger)count { return used; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id *)buffer count:(NSUInteger)len {
    (void)buffer; (void)len; static unsigned long mutation;
    if (state->state) return 0;
    state->state = 1; state->itemsPtr = entries; state->mutationsPtr = &mutation; return used;
}
@end
@interface CALayer : NSObject
- (NSString *)description;
@end
@implementation CALayer
- (NSString *)description { return @"MTMaterialLayer NCNotification platters"; }
@end
@interface UIView : NSObject {
    UIView *_superview, *_window;
    NSArray<UIView *> *_subviews;
    NSString *_accessibilityIdentifier;
}
@property(assign) UIView *superview;
@property(assign) UIView *window;
@property(assign) NSArray<UIView *> *subviews;
@property(assign) NSString *accessibilityIdentifier;
- (CALayer *)layer;
- (BOOL)isDescendantOfView:(UIView *)other;
@end
@implementation UIView
@synthesize superview = _superview, window = _window, subviews = _subviews, accessibilityIdentifier = _accessibilityIdentifier;
- (CALayer *)layer { return [CALayer new]; }
- (BOOL)isDescendantOfView:(UIView *)other {
    for (UIView *v = self; v; v = v.superview) if (v == other) return YES;
    return NO;
}
@end
#define VIEW_CLASS(n,p) @interface n : p @end @implementation n @end
@interface UIControl : UIView { BOOL _selected, _highlighted; }
@property(assign) BOOL selected;
@property(assign) BOOL highlighted;
@end
@implementation UIControl
@synthesize selected = _selected, highlighted = _highlighted;
@end
VIEW_CLASS(UIButton, UIControl)
VIEW_CLASS(UILabel, UIView)
VIEW_CLASS(UIImageView, UIView)
VIEW_CLASS(UIVisualEffectView, UIView)
VIEW_CLASS(CSQuickActionsButton, UIControl)
VIEW_CLASS(CSQuickActionsView, UIView)
VIEW_CLASS(NCNotificationListView, UIView)
VIEW_CLASS(NCNotificationListCell, UIView)
VIEW_CLASS(NCNotificationShortLookView, UIView)
VIEW_CLASS(NCNotificationSummaryPlatterContainingView, UIView)
VIEW_CLASS(NCNotificationSummaryPlatterView, UIView)
VIEW_CLASS(PLPlatterView, UIView)
VIEW_CLASS(MTMaterialView, UIView)
VIEW_CLASS(PLPlatterCustomContentView, UIView)
static void add(UIView *parent, UIView *child) {
    if (!parent.subviews) parent.subviews = [NSArray new];
    assert(parent.subviews->used < 64);
    parent.subviews->entries[parent.subviews->used++] = child;
    child.superview = parent;
}
// Legacy private-getter branches are outside this new scope test.
static UIView *NPGActionReadView(UIView *v, const char *s) { (void)v; (void)s; return nil; }
static UIView *NPGActionReadIvarView(UIView *v, const char *s) { (void)v; (void)s; return nil; }
