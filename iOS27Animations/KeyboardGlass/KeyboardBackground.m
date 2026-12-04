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
static void NGApplyCandidateBackgrounds(UIView *root);
static void NGApplyAuxiliaryBackground(UIVisualEffectView *host);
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
@property(nonatomic,weak) UIVisualEffectView *host;
@property(nonatomic,strong) UIVisualEffect *nativeEffect;
@property(nonatomic,strong) UIVisualEffect *systemLightEffect;
@property(nonatomic) BOOL systemEffectOwned;
@property(nonatomic,weak) UIView *nativeBackdropChild;
@property(nonatomic) CGFloat nativeBackdropAlpha;
@property(nonatomic) CGFloat appliedNativeBackdropAlpha;
@property(nonatomic,strong) CALayer *contourMask;
@property(nonatomic,strong) CALayer *contourImage;
@property(nonatomic,strong) UIImage *appliedOutline;
@end
@implementation NGKeyboardBackdropState
@end

static void NGRestoreBackdrop(NGKeyboardBackdropState *state) {
    if (!state) return;
    UIVisualEffectView *host=state.host;
    UIView *backdrop=state.nativeBackdropChild;
    if (backdrop && fabs(backdrop.alpha-state.appliedNativeBackdropAlpha)<0.0001)
        backdrop.alpha=state.nativeBackdropAlpha;
    if (state.contourMask && backdrop.layer.mask==state.contourMask)
        backdrop.layer.mask=nil;
    if (host && state.systemEffectOwned && host.effect==state.systemLightEffect)
        host.effect=state.nativeEffect;
}

static void NGRestoreKeyboardHosts(void) {
    for (UIVisualEffectView *host in NGHosts.allObjects) {
        NGKeyboardBackdropState *state=objc_getAssociatedObject(host,NGBackdropStateKey);
        objc_setAssociatedObject(host,NGBackdropStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NGRestoreBackdrop(state);
    }
    [NGHosts removeAllObjects];
}

// Some auxiliary keyboard backgrounds use UIKBVisualEffectView. Only enroll
// that background class inside
// those exact containers; never treat cells, buttons or app blur views as hosts.
static BOOL NGIsAuxiliaryKeyboardBackground(UIView *view) {
    Class visual=NSClassFromString(@"UIKBVisualEffectView");
    Class main=NSClassFromString(@"UIKBBackdropView");
    if (!visual || ![view isKindOfClass:visual] ||
        ![view isKindOfClass:UIVisualEffectView.class] ||
        (main && [view isKindOfClass:main])) return NO;
    BOOL scoped=NO,remoteKeyboard=NO;
    for (UIView *parent=view.superview; parent; parent=parent.superview) {
        if ([NSStringFromClass(parent.class) isEqualToString:@"UIRemoteKeyboardWindow"])
            remoteKeyboard=YES;
        // Never stack another Light inside a material already handled by the
        // main or auxiliary route. Check beyond the nearest candidate container.
        if ([parent isKindOfClass:visual] || (main && [parent isKindOfClass:main])) return NO;
        for (NSString *name in @[@"TUICandidateCell",@"TUICandidateBaseCell",
                                @"TUICandidateArrowButton",@"TUIPredictionViewCell"]) {
            Class cls=NSClassFromString(name);
            if (cls && [parent isKindOfClass:cls]) return NO;
        }
        for (NSString *name in @[@"TUICandidateView",@"TUISystemInputAssistantView"]) {
            Class cls=NSClassFromString(name);
            if (cls && [parent isKindOfClass:cls]) scoped=YES;
        }
        if (parent==view.window) break;
    }
    if (scoped) return YES;
    // Some keyboards do not expose TUICandidateView as the visible bar's
    // ancestor. For that case, accept only the backdrop-sized keyboard-owned
    // effect host, never a tiny cell/button or the keyboard dock.
    if (!remoteKeyboard || view.hidden || view.alpha<=0 || !view.window) return NO;
    CGRect rect=[view convertRect:view.bounds toView:view.window];
    if (CGRectGetWidth(rect)<200 || CGRectGetHeight(rect)<20 || CGRectGetHeight(rect)>100) return NO;
    if (CGRectGetMinY(rect)<CGRectGetMinY(view.window.bounds)+180) return NO;
    return YES;
}

static void NGCollect(UIView *root, NSMutableArray<UIVisualEffectView *> *out, NSUInteger depth) {
    if (!root || depth > 20 || root.hidden || root.alpha <= 0.0) return;
    if ([NSStringFromClass(root.class) containsString:@"KeyboardDock"]) return;
    Class backdrop = NSClassFromString(@"UIKBBackdropView");
    if ((backdrop && [root isKindOfClass:backdrop]) || NGIsAuxiliaryKeyboardBackground(root)) {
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
    if (!NGKeyboardGlassEnabled || !host.window || CGRectIsEmpty(host.bounds)) {
        if (state) {
            NGRestoreBackdrop(state);
            objc_setAssociatedObject(host,NGBackdropStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [NGHosts removeObject:host];
        }
        return;
    }
    if (!state) {
        state=[NGKeyboardBackdropState new];
        state.host=host;
        state.nativeEffect=host.effect;
        state.systemLightEffect=[UIBlurEffect effectWithStyle:UIBlurEffectStyleLight];
        objc_setAssociatedObject(host,NGBackdropStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!NGHosts) NGHosts=[NSHashTable weakObjectsHashTable];
        [NGHosts addObject:host];
    }
    // Both the main backdrop and candidate bar use UIKit's own Light effect.
    // Keep its native backdrop/content/mask; add no tint or sibling blur view.
    if (host.effect!=state.systemLightEffect) {
        if (state.systemEffectOwned) state.nativeEffect=host.effect;
        state.systemEffectOwned=YES;
        host.effect=state.systemLightEffect;
    }
    Class childClass=NSClassFromString(@"_UIVisualEffectBackdropView");
    UIView *child=nil;
    if (childClass) for (UIView *v in host.subviews)
        if ([v isKindOfClass:childClass]) { child=v; break; }
    if (child!=state.nativeBackdropChild) {
        UIView *old=state.nativeBackdropChild;
        if (old && fabs(old.alpha-state.appliedNativeBackdropAlpha)<0.0001)
            old.alpha=state.nativeBackdropAlpha;
        if (old && state.contourMask && old.layer.mask==state.contourMask)
            old.layer.mask=nil;
        state.nativeBackdropChild=child;
        state.nativeBackdropAlpha=child ? child.alpha : 1.0;
    } else if (child && fabs(child.alpha-state.appliedNativeBackdropAlpha)>0.0001) {
        state.nativeBackdropAlpha=child.alpha; // UIKit supplied a new native baseline.
    }
    if (child) {
        CGFloat alpha=state.nativeBackdropAlpha*NGSystemAlpha;
        if (fabs(child.alpha-alpha)>0.0001) child.alpha=alpha;
        state.appliedNativeBackdropAlpha=alpha;
        NGApplyContour(host,child.layer,state);
    }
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
static void (*NGOriginalWindow)(id,SEL);
static void (*NGOriginalParent)(id,SEL);
static void NGHostMoved(UIVisualEffectView *host) {
    if (NGUpdating || NGReadingPrefs) return;
    if (host.window && host.superview) {
        [host setNeedsLayout];
        return;
    }
    NGUpdating=YES;
    @try {
        NGKeyboardBackdropState *state=objc_getAssociatedObject(host,NGBackdropStateKey);
        objc_setAssociatedObject(host,NGBackdropStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [NGHosts removeObject:host];
        NGRestoreBackdrop(state);
    } @finally { NGUpdating=NO; }
}
static void NGWindow(id self, SEL cmd) {
    NGOriginalWindow(self,cmd);
    NGHostMoved(self);
}
static void NGParent(id self, SEL cmd) {
    NGOriginalParent(self,cmd);
    NGHostMoved(self);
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
static void (*NGAuxiliaryOriginalLayout)(id,SEL);
static void (*NGAuxiliaryOriginalWindow)(id,SEL);
static void (*NGAuxiliaryOriginalParent)(id,SEL);
static void NGApplyAuxiliaryBackground(UIVisualEffectView *host) {
    // UIKBBackdropView may inherit the hooked base methods. Its dedicated
    // wrappers own that state; the auxiliary path must not restore/recreate it.
    Class main=NSClassFromString(@"UIKBBackdropView");
    if (main && [host isKindOfClass:main]) return;
    if (NGUpdating || NGReadingPrefs) return;
    BOOL scoped=NGIsAuxiliaryKeyboardBackground(host);
    NGKeyboardBackdropState *previous=objc_getAssociatedObject(host,NGBackdropStateKey);
    if (!scoped && !previous) return;
    NGUpdating=YES;
    @try {
        if (!NGPrefsLoaded || CACurrentMediaTime()-NGLastPreferenceCheck>1) NGReadPrefs();
        if (scoped) {
            NGApply(host); // Native system Light layer; no tint or plugin sibling.
        } else {
            // A reused material that left the candidate subtree is not ours.
            NGKeyboardBackdropState *state=objc_getAssociatedObject(host,NGBackdropStateKey);
            if (state) {
                objc_setAssociatedObject(host,NGBackdropStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [NGHosts removeObject:host];
                NGRestoreBackdrop(state);
            }
        }
        if (previous!=objc_getAssociatedObject(host,NGBackdropStateKey)) {
            // Joining/leaving a slice changes the shared outer contour. Only
            // invalidate on ownership changes, not every layout (no ping-pong).
            for (UIVisualEffectView *other in NGHosts.allObjects)
                if (other!=host) [other setNeedsLayout];
        }
    } @finally { NGUpdating=NO; }
}
static void NGApplyCandidateBackgrounds(UIView *root) {
    if (!root || root.hidden || root.alpha<=0) return;
    if ([NSStringFromClass(root.class) containsString:@"KeyboardDock"]) return;
    Class visual=NSClassFromString(@"UIKBVisualEffectView");
    if (visual && [root isKindOfClass:visual] && [root isKindOfClass:UIVisualEffectView.class]) {
        NGApplyAuxiliaryBackground((UIVisualEffectView *)root);
        return;
    }
    for (UIView *child in root.subviews) NGApplyCandidateBackgrounds(child);
}
static void NGAuxiliaryLayout(id self,SEL cmd) {
    NGAuxiliaryOriginalLayout(self,cmd);
    NGApplyAuxiliaryBackground(self);
}
static void NGAuxiliaryWindow(id self,SEL cmd) {
    NGAuxiliaryOriginalWindow(self,cmd);
    NGApplyAuxiliaryBackground(self);
}
static void NGAuxiliaryParent(id self,SEL cmd) {
    NGAuxiliaryOriginalParent(self,cmd);
    NGApplyAuxiliaryBackground(self);
}
static void NGInstallAuxiliaryBackgroundHooks(void) {
    typedef void (*Hook)(Class,SEL,IMP,IMP *);
    Hook hook=(Hook)dlsym(RTLD_DEFAULT,"MSHookMessageEx");
    Class cls=NSClassFromString(@"UIKBVisualEffectView");
    if (!hook || !cls || ![cls isSubclassOfClass:UIVisualEffectView.class]) return;
    static BOOL layoutDone=NO,windowDone=NO,parentDone=NO;
    if (!layoutDone && NGHasVoidMethod(cls,@selector(layoutSubviews))) {
        layoutDone=YES;
        hook(cls,@selector(layoutSubviews),(IMP)NGAuxiliaryLayout,(IMP *)&NGAuxiliaryOriginalLayout);
    }
    if (!windowDone && NGHasVoidMethod(cls,@selector(didMoveToWindow))) {
        windowDone=YES;
        hook(cls,@selector(didMoveToWindow),(IMP)NGAuxiliaryWindow,(IMP *)&NGAuxiliaryOriginalWindow);
    }
    if (!parentDone && NGHasVoidMethod(cls,@selector(didMoveToSuperview))) {
        parentDone=YES;
        hook(cls,@selector(didMoveToSuperview),(IMP)NGAuxiliaryParent,(IMP *)&NGAuxiliaryOriginalParent);
    }
}

static void NGInstallBackdropHook(void) {
        NGInstallAuxiliaryBackgroundHooks();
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
        static BOOL windowInstalled=NO,parentInstalled=NO;
        if (!windowInstalled && NGHasVoidMethod(cls,@selector(didMoveToWindow))) {
            windowInstalled=YES;
            hook(cls,@selector(didMoveToWindow),(IMP)NGWindow,(IMP *)&NGOriginalWindow);
        }
        if (!parentInstalled && NGHasVoidMethod(cls,@selector(didMoveToSuperview))) {
            parentInstalled=YES;
            hook(cls,@selector(didMoveToSuperview),(IMP)NGParent,(IMP *)&NGOriginalParent);
        }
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
