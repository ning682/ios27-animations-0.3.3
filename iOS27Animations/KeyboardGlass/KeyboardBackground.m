#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <QuartzCore/QuartzCore.h>
#import "GlassRenderer.h"

static CGFloat NGSystemAlpha = 1.0;
static NSDictionary *NGContourValues;
static UIImage *NGContourMask;
static BOOL NGKeyboardGlassEnabled = YES;
static BOOL NGHideCandidateControls, NGHideCandidateHighlight;
static BOOL NGPrefsLoaded, NGReadingPrefs, NGUpdating;
static CFTimeInterval NGLastPreferenceCheck;
static void NGRefreshCandidateControls(void);
static void NGRefreshCandidateHighlight(void);
static NSHashTable<UIVisualEffectView *> *NGHosts;
static void NGRestoreKeyboardHosts(void);

static void NGReadPrefs(void) {
    if (NGReadingPrefs) return;
    NGReadingPrefs=YES;
    @try {
        NGLastPreferenceCheck=CACurrentMediaTime();
        CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
        NSDictionary *previous=NGGlobalSnapshot;
        NGLoadGlobalSnapshot();
        if (NGPrefsLoaded && previous && [previous isEqual:NGGlobalSnapshot]) return;
        NGPrefsLoaded=YES;
        id enabled=NGCopyPreference(@"KeyboardGlassEnabled");
        BOOL wasEnabled=NGKeyboardGlassEnabled;
        NGKeyboardGlassEnabled=![enabled isKindOfClass:NSNumber.class] || [enabled boolValue];
        if (!NGKeyboardGlassEnabled && !wasEnabled) return;
        NGSystemAlpha=NGNumber(NGCopyPreference(@"SystemAlpha"),1,0,1);
        NSDictionary *effective=NGEffectiveValues(NGSelectedSkin());
        NSDictionary *contour=@{@"CornerRadius":effective[@"CornerRadius"],
                                @"CornerShape":effective[@"CornerShape"],
                                @"EdgeSoftness":@0.4};
        if (![NGContourValues isEqual:contour]) {
            NGContourValues=contour;
            NGContourMask=nil;
        }
        NGHideCandidateControls=NGKeyboardGlassEnabled && NGNumber(NGCopyPreference(@"HideCandidateControls"),0,0,1)>0;
        NGHideCandidateHighlight=NGKeyboardGlassEnabled && NGNumber(NGCopyPreference(@"HideCandidateHighlight"),0,0,1)>0;
        if (!NGKeyboardGlassEnabled) NGRestoreKeyboardHosts();
        NGRefreshCandidateControls();
        NGRefreshCandidateHighlight();
    } @finally { NGReadingPrefs=NO; }
}

#import "CandidateControls.h"

// Work on the compositor's existing backdrop, never on the keyboard view's
// contents. Clip only our backdrop; never replace a system-owned mask.
static const void *NGBackdropStateKey=&NGBackdropStateKey;
@interface NGKeyboardBackdropState : NSObject
@property(nonatomic,weak) CALayer *layer;
@property(nonatomic,weak) UIVisualEffectView *host;
@property(nonatomic,strong) UIVisualEffect *nativeEffect;
@property(nonatomic,strong) UIVisualEffect *appliedEffect;
@property(nonatomic) float nativeOpacity;
@property(nonatomic) float appliedOpacity;
@property(nonatomic,strong) CALayer *contourMask;
@property(nonatomic,strong) CALayer *contourImage;
@property(nonatomic,strong) UIImage *appliedOutline;
@end
@implementation NGKeyboardBackdropState
@end

static void NGRestoreBackdrop(NGKeyboardBackdropState *state) {
    if (!state) return;
    UIVisualEffectView *host=state.host;
    if (host && state.appliedEffect && host.effect==state.appliedEffect) host.effect=state.nativeEffect;
    CALayer *layer=state.layer;
    if (!layer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        if (state.contourMask && layer.mask==state.contourMask) layer.mask=nil;
        if (layer.opacity==state.appliedOpacity && layer.opacity!=state.nativeOpacity) layer.opacity=state.nativeOpacity;
    } @finally { [CATransaction commit]; }
}

static void NGRestoreKeyboardHosts(void) {
    for (UIVisualEffectView *host in NGHosts.allObjects) {
        NGKeyboardBackdropState *state=objc_getAssociatedObject(host,NGBackdropStateKey);
        objc_setAssociatedObject(host,NGBackdropStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NGRestoreBackdrop(state);
    }
    [NGHosts removeAllObjects];
}

static CALayer *NGKeyboardBackdrop(UIVisualEffectView *host) {
    Class viewClass=NSClassFromString(@"_UIVisualEffectBackdropView");
    Class layerClass=NSClassFromString(@"CABackdropLayer");
    if (!viewClass || !layerClass) return nil;
    for (UIView *child in host.subviews) {
        if (![child isKindOfClass:viewClass]) continue;
        if ([child.layer isKindOfClass:layerClass]) return child.layer;
        for (CALayer *layer in child.layer.sublayers)
            if ([layer isKindOfClass:layerClass]) return layer;
    }
    return nil;
}

static void NGCollect(UIView *root, NSMutableArray<UIVisualEffectView *> *out, NSUInteger depth) {
    if (!root || depth > 20 || root.hidden || root.alpha <= 0.0) return;
    if ([NSStringFromClass(root.class) containsString:@"KeyboardDock"]) return;
    Class backdrop = NSClassFromString(@"UIKBBackdropView");
    if (backdrop && [root isKindOfClass:backdrop]) {
        if (root.window && !CGRectIsEmpty(root.bounds)) [out addObject:(UIVisualEffectView *)root];
        return;
    }
    for (UIView *child in root.subviews) NGCollect(child, out, depth + 1);
}
static CGRect NGJoinedRect(UIVisualEffectView *host) {
    UIView *root = host.superview;
    for (UIView *v = root; v && v != host.window; v = v.superview) {
        NSString *name = NSStringFromClass(v.class);
        if ([name containsString:@"InputSetHost"]) { root = v; break; }
        if ([name containsString:@"KeyboardDock"]) break;
        if ([name containsString:@"InputSetContainer"]) break;
    }
    if (!root) return [host convertRect:host.bounds toView:host.window];
    NSMutableArray<UIVisualEffectView *> *all = [NSMutableArray array];
    NGCollect(root, all, 0);
    CGRect joined = [host convertRect:host.bounds toView:host.window];
    for (NSUInteger pass = 0; pass < all.count; pass++) {
        BOOL changed = NO;
        for (UIVisualEffectView *other in all) {
            if (other.window != host.window) continue;
            CGRect r = [other convertRect:other.bounds toView:host.window];
            if (fabs(CGRectGetMinX(r) - CGRectGetMinX(joined)) > 3.0 ||
                fabs(CGRectGetWidth(r) - CGRectGetWidth(joined)) > 3.0) continue;
            if (CGRectGetMinY(r) > CGRectGetMaxY(joined) + 2.0 ||
                CGRectGetMaxY(r) < CGRectGetMinY(joined) - 2.0) continue;
            CGRect next = CGRectUnion(joined, r);
            if (!CGRectEqualToRect(next, joined)) { joined = next; changed = YES; }
        }
        if (!changed) break;
    }
    return joined;
}
// The bitmap is alpha geometry only (the mask's RGB is never displayed).
// All aligned slices crop the same contour to avoid rounding internal seams.
static void NGApplyContour(UIVisualEffectView *host, CALayer *layer, NGKeyboardBackdropState *state) {
    CGRect joined=NGJoinedRect(host);
    if (layer.mask && layer.mask!=state.contourMask) return;
    if (CGRectGetWidth(joined)<200 || CGRectGetHeight(joined)<100 ||
        [NGContourValues[@"CornerRadius"] doubleValue]<=0 || CGRectIsEmpty(layer.bounds)) {
        if (state.contourMask && layer.mask==state.contourMask) layer.mask=nil;
        return;
    }
    if (!NGContourMask) {
        NSMutableDictionary *values=[NGBaseValues(@"default") mutableCopy];
        [values addEntriesFromDictionary:NGContourValues];
        NGContourMask=NGDrawOutline(values);
    }
    UIImage *image=NGContourMask;
    if (!image.CGImage) return;
    if (!state.contourMask) {
        state.contourMask=[CALayer layer];
        state.contourImage=[CALayer layer];
        state.contourMask.masksToBounds=YES;
        [state.contourMask addSublayer:state.contourImage];
    }
    CALayer *mask=state.contourMask,*outline=state.contourImage;
    CGRect bounds=layer.bounds;
    CGPoint center=CGPointMake(CGRectGetMidX(bounds),CGRectGetMidY(bounds));
    if (!CGRectEqualToRect(mask.bounds,bounds)) mask.bounds=bounds;
    if (!CGPointEqualToPoint(mask.position,center)) mask.position=center;
    if (state.appliedOutline!=image) {
        outline.contents=(__bridge id)image.CGImage;
        outline.contentsScale=image.scale;
        outline.contentsGravity=kCAGravityResize;
        UIEdgeInsets c=image.capInsets;
        CGSize size=image.size;
        outline.contentsCenter=CGRectMake(c.left/size.width,c.top/size.height,
            (size.width-c.left-c.right)/size.width,(size.height-c.top-c.bottom)/size.height);
        state.appliedOutline=image;
    }
    CGRect target=[layer convertRect:[host convertRect:joined fromView:host.window] fromLayer:host.layer];
    if (!CGRectEqualToRect(outline.frame,target)) outline.frame=target;
    if (layer.mask!=mask) layer.mask=mask;
}

static void NGApply(UIVisualEffectView *host) {
    NGKeyboardBackdropState *state=objc_getAssociatedObject(host,NGBackdropStateKey);
    if (!host.window || CGRectIsEmpty(host.bounds)) {
        if (state) {
            NGRestoreBackdrop(state);
            objc_setAssociatedObject(host,NGBackdropStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [NGHosts removeObject:host];
        }
        return;
    }
    CALayer *layer=NGKeyboardBackdrop(host);
    if (state && state.layer && state.layer!=layer) {
        NGRestoreBackdrop(state);
        objc_setAssociatedObject(host,NGBackdropStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [NGHosts removeObject:host];
        state=nil;
    }
    if (!state) {
        state=[NGKeyboardBackdropState new];
        state.host=host;
        state.nativeEffect=host.effect;
        state.layer=layer;
        state.nativeOpacity=layer ? layer.opacity : 1.0f;
        state.appliedOpacity=state.nativeOpacity;
        objc_setAssociatedObject(host,NGBackdropStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!NGHosts) NGHosts=[NSHashTable weakObjectsHashTable];
        [NGHosts addObject:host];
    } else if (state.appliedEffect && host.effect!=state.appliedEffect) {
        // UIKit replaced its own effect: preserve that new native baseline.
        state.nativeEffect=host.effect;
        state.appliedEffect=nil;
    }
    // UIKit owns the live blur. Do not gate this setter on the presence of a
    // private CABackdropLayer: some keyboard hosts expose no such layer.
    if (!state.appliedEffect) {
        UIBlurEffect *light=[UIBlurEffect effectWithStyle:UIBlurEffectStyleLight];
        if (light) {
            host.effect=light;
            state.appliedEffect=host.effect;
        }
    }
    // The effect setter can replace the backdrop hierarchy. Re-query before
    // changing only the optional opacity and plugin-owned contour mask.
    layer=NGKeyboardBackdrop(host);
    if (layer!=state.layer) {
        CALayer *old=state.layer;
        if (old && state.contourMask && old.mask==state.contourMask) old.mask=nil;
        if (old && old.opacity==state.appliedOpacity) old.opacity=state.nativeOpacity;
        state.layer=layer;
        state.contourMask=nil;
        state.contourImage=nil;
        state.appliedOutline=nil;
        state.nativeOpacity=layer ? layer.opacity : 1.0f;
        state.appliedOpacity=state.nativeOpacity;
    }
    if (!layer) return; // Light remains active; no optional private-layer edits.
    if (layer.opacity!=state.appliedOpacity) state.nativeOpacity=layer.opacity;
    float opacity=state.nativeOpacity*(float)NGSystemAlpha;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        if (layer.opacity!=opacity) layer.opacity=opacity;
        state.appliedOpacity=layer.opacity;
        NGApplyContour(host,layer,state);
    } @finally { [CATransaction commit]; }
}

static void (*NGOriginalLayout)(id,SEL);
static void NGLayout(id self, SEL cmd) {
    NGOriginalLayout(self,cmd);
    if (NGUpdating || NGReadingPrefs) return;
    NGUpdating=YES;
    @try {
        if (!NGPrefsLoaded || CACurrentMediaTime()-NGLastPreferenceCheck>1) NGReadPrefs();
        if (NGKeyboardGlassEnabled) NGApply(self);
    } @finally { NGUpdating=NO; }
}
static void NGPreferenceChanged(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)observer; (void)name; (void)object; (void)info;
    dispatch_async(dispatch_get_main_queue(), ^{
        NGReadPrefs();
        for (UIVisualEffectView *host in NGHosts.allObjects) [host setNeedsLayout];
    });
}
static BOOL NGHasVoidMethod(Class cls, SEL selector) {
    Method m=class_getInstanceMethod(cls,selector);
    if (!m || method_getNumberOfArguments(m)!=2) return NO;
    char *type=method_copyReturnType(m);
    BOOL ok=type && strcmp(type,"v")==0;
    free(type);
    return ok;
}
#import "CandidateHighlight.h"

static void NGInstallCandidateHooks(void) {
    NGInstallCandidateHighlightHooks();
    typedef void (*CandidateHook)(Class,SEL,IMP,IMP *);
    CandidateHook hook=(CandidateHook)dlsym(RTLD_DEFAULT,"MSHookMessageEx");
    if (!hook) return;
    SEL selector=@selector(layoutSubviews);
    Class candidateClass=NSClassFromString(@"TUICandidateView");
    Class arrowClass=NSClassFromString(@"TUICandidateArrowButton");
    static BOOL candidateInstalled=NO, arrowInstalled=NO;
    if (!candidateInstalled && candidateClass && [candidateClass isSubclassOfClass:UIView.class] && NGHasVoidMethod(candidateClass,selector)) {
        candidateInstalled=YES;
        hook(candidateClass,selector,(IMP)NGCandidateLayout,(IMP *)&NGOriginalCandidateLayout);
    }
    if (!arrowInstalled && arrowClass && [arrowClass isSubclassOfClass:UIView.class] && NGHasVoidMethod(arrowClass,selector)) {
        arrowInstalled=YES;
        hook(arrowClass,selector,(IMP)NGArrowLayout,(IMP *)&NGOriginalArrowLayout);
    }
}
static void NGInstallBackdropHook(void) {
        Class cls=NSClassFromString(@"UIKBBackdropView");
        SEL sel=@selector(layoutSubviews);
        if (!cls || ![cls isSubclassOfClass:UIVisualEffectView.class] || !NGHasVoidMethod(cls,sel)) return;
        typedef void (*Hook)(Class,SEL,IMP,IMP *);
        Hook hook=(Hook)dlsym(RTLD_DEFAULT,"MSHookMessageEx");
        if (!hook) return;
        static BOOL installed=NO;
        if (installed) return;
        installed=YES;
        hook(cls,sel,(IMP)NGLayout,(IMP *)&NGOriginalLayout);
}
__attribute__((constructor)) static void NGInstall(void) {
    @autoreleasepool {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            NGPreferenceChanged, (__bridge CFStringRef)NGChanged, NULL, CFNotificationSuspensionBehaviorCoalesce);
        for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIKeyboardWillShowNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
                    NGReadPrefs();
                    for (UIVisualEffectView *host in NGHosts.allObjects) [host setNeedsLayout];
                }];
        }
        NGInstallCandidateHooks();
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *note) { NGInstallCandidateHooks(); NGInstallBackdropHook(); }];
        NGInstallBackdropHook();
    }
}
