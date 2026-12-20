#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "GlassPreferences.h"
#import "GlassPlatterEdges.h"
#import "KeyboardContourMath.h"
#import <objc/message.h>
#import "KeyboardInputPolicy.h"

// Native geometry/material/input stay intact. Only owned CALayers draw inside
// a verified visible keyboard background region; never mask the full-screen host.
static BOOL NGKeyboardGlassEnabled=YES,NGPrefsLoaded,NGReadingPrefs,NGUpdating,NGKeyboardHiding;
static CGFloat NGEdgeBrightness=1.0,NGEdgeThickness=0.5,NGCornerRadius=14,NGCornerShape=2;
static BOOL NGHideCandidateControls,NGHideCandidateHighlight;
static void NGRefreshCandidateControls(void);
static void NGRefreshCandidateHighlight(void);
static CFTimeInterval NGLastPreferenceCheck;
static NSHashTable<UIView *> *NGHosts,*NGPendingHosts;
static Class NGInputHostClass,NGBackdropClass;
static const void *NGEdgeStateKey=&NGEdgeStateKey;
static const void *NGOwnerLinkKey=&NGOwnerLinkKey;
static void NGRefreshHosts(void);
static void NGDiscoverHosts(void);
static void NGRestoreKeyboardHosts(void);
static void NGApply(UIView *host);
static void NGQueueHost(UIView *host);

// Weak backlinks let a recycled backdrop refresh both the old and new owner.
// A backdrop is an observation point only: it never owns an edge layer.
@interface NGKeyboardOwnerLink : NSObject
@property(nonatomic,weak) UIView *host;
@end
@implementation NGKeyboardOwnerLink
@end

@interface NGKeyboardEdgeState : NSObject
@property(nonatomic,strong) CALayer *root;
@property(nonatomic,strong) CALayer *shade;
@property(nonatomic,strong) CALayer *glow;
@property(nonatomic,strong) CALayer *shadow;
@property(nonatomic,strong) NSArray *key;
@property(nonatomic,strong) NSArray *appliedKey;
@property(nonatomic,strong) id traitToken;
@property(nonatomic) CGRect region;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSUInteger failures;
@property(nonatomic) BOOL inFlight;
@property(nonatomic) CFTimeInterval retryAfter;
@property(nonatomic) BOOL shadowReady;
@property(nonatomic) CGSize shadowSize;
@property(nonatomic) CGFloat shadowCorner;
@property(nonatomic) CGFloat shadowCurve;
@property(nonatomic) CGFloat shadowBright;
@property(nonatomic) CGFloat shadowThick;
@end
@implementation NGKeyboardEdgeState
- (void)dealloc { [_root removeFromSuperlayer]; }
@end

@interface NGKeyboardEdgeImages : NSObject
@property(nonatomic,strong) UIImage *shade;
@property(nonatomic,strong) UIImage *glow;
@end
@implementation NGKeyboardEdgeImages
@end

#import "KeyboardContour.h"
#import "KeyboardRegion.h"

static void NGReadPrefs(void) {
    if(NGReadingPrefs) return;
    NGReadingPrefs=YES;
    @try {
        NGLastPreferenceCheck=CACurrentMediaTime();
        CFPreferencesAppSynchronize((__bridge CFStringRef)NGDomain);
        NGLoadGlobalSnapshot();
        id enabled=NGCopyPreference(@"KeyboardGlassEnabled");
        NGKeyboardGlassEnabled=![enabled isKindOfClass:NSNumber.class] || [enabled boolValue];
        NGEdgeBrightness=NGNumber(NGCopyPreference(@"EdgeBrightnessPercent"),100,0,100)/100.0;
        NGEdgeThickness=NGNumber(NGCopyPreference(@"EdgeThicknessPercent"),50,0,100)/100.0;
        NSDictionary *contour=NGEffectiveValues(NGSelectedSkin());
        NGCornerRadius=NGNumber(contour[@"CornerRadius"],14,0,40);
        NGCornerShape=NGNumber(contour[@"CornerShape"],2,2,5);
        NGHideCandidateControls=NGKeyboardGlassEnabled && NGNumber(NGCopyPreference(@"HideCandidateControls"),0,0,1)>0;
        NGHideCandidateHighlight=NGKeyboardGlassEnabled && NGNumber(NGCopyPreference(@"HideCandidateHighlight"),0,0,1)>0;
        NGPrefsLoaded=YES;
        if(!NGKeyboardGlassEnabled) NGRestoreKeyboardHosts();
        NGRefreshCandidateControls();NGRefreshCandidateHighlight();
    } @finally { NGReadingPrefs=NO; }
}
static void NGRemoveHost(UIView *host) {
    NGKeyboardEdgeState *state=objc_getAssociatedObject(host,NGEdgeStateKey);
    state.generation++;
    // Removal touches only our layer/state; native input geometry is untouched.
    SEL unregister=NSSelectorFromString(@"unregisterForTraitChanges:");
    if(state.traitToken && [host respondsToSelector:unregister])
        ((void(*)(id,SEL,id))objc_msgSend)(host,unregister,state.traitToken);
    state.traitToken=nil;
    [state.root removeFromSuperlayer];
    objc_setAssociatedObject(host,NGEdgeStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NGHosts removeObject:host];
}
static void NGRestoreKeyboardHosts(void) {
    for(UIView *host in NGHosts.allObjects) NGRemoveHost(host);
}
static UIView *NGFindHost(UIView *view) {
    for(NSUInteger depth=0;view && depth<32;view=view.superview,depth++)
        if(NGInputHostClass && [view isKindOfClass:NGInputHostClass])return view;
    return nil; // Never fall back to a window, chat input or generic container.
}
static CGFloat NGNativeRadius(UIView *host,CGSize size) {
    // Corner controls shape our perimeter, not the native full-screen host.
    CGFloat radius=host.layer.mask?host.layer.cornerRadius:NGCornerRadius;
    if(!isfinite(radius))return 0;
    return MIN(MAX(radius,0),MIN(size.width,size.height)/2);
}
static NGKeyboardEdgeImages *NGMakeEdgeImages(CGSize size,CGFloat radius,CGFloat scale,BOOL dark,
    CGFloat brightness,CGFloat thickness,CGFloat shape) {
    // Keep NPG's native-scale profile and BGRA format. The body is the native
    // keyboard bounds: unlike a replacement platter, no inset changes its size.
    const CGFloat margin=3;
    CGSize pixels=CGSizeMake(round((size.width+2*margin)*scale),round((size.height+2*margin)*scale));
    if(!isfinite(pixels.width) || !isfinite(pixels.height) || pixels.width<1 || pixels.height<1 ||
       pixels.width>8192 || pixels.height>8192 || pixels.width*pixels.height>8*1024*1024) return nil;
    int w=(int)pixels.width,h=(int)pixels.height;
    size_t length=(size_t)w*(size_t)h*4;
    uint8_t *shade=calloc(1,length),*glow=calloc(1,length);
    if(!shade || !glow){free(shade);free(glow);return nil;}
    const CGFloat inset=MIN(2.0,MIN(size.width,size.height)/4)*scale;
    BOOL ok=NGKeyboardRenderEdges(w,h,(margin+size.width/2)*scale,(margin+size.height/2)*scale,
        size.width*scale/2-inset,size.height*scale/2-inset,MAX(0,radius*scale-inset),0.50+thickness,brightness,dark,shade,glow,shape);
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef a=ok && space?CGBitmapContextCreate(shade,w,h,8,(size_t)w*4,space,
        kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst):NULL;
    CGContextRef b=ok && space?CGBitmapContextCreate(glow,w,h,8,(size_t)w*4,space,
        kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst):NULL;
    CGImageRef ai=a?CGBitmapContextCreateImage(a):NULL,bi=b?CGBitmapContextCreateImage(b):NULL;
    NGKeyboardEdgeImages *pair=nil;
    if(ai && bi){
        pair=[NGKeyboardEdgeImages new];
        pair.shade=[UIImage imageWithCGImage:ai scale:scale orientation:UIImageOrientationUp];
        pair.glow=[UIImage imageWithCGImage:bi scale:scale orientation:UIImageOrientationUp];
    }
    if(ai)CGImageRelease(ai);if(bi)CGImageRelease(bi);
    if(a)CGContextRelease(a);if(b)CGContextRelease(b);
    if(space)CGColorSpaceRelease(space);
    free(shade);free(glow);
    return pair;
}

// A single serial worker, one in-flight request per host. A changed revision
// never installs old images over new geometry. All layer writes are main-thread.
static void NGRequestEdges(UIView *host,NGKeyboardEdgeState *state,
    CGSize size,CGFloat radius,CGFloat scale,BOOL dark,CGFloat brightness,CGFloat thickness,CGFloat shape) {
    // Reuse the matching immutable request. Do not bypass a changed generation,
    // in-flight completion, or failure recovery even when sizes change A->B->A.
    NSArray *prior=state.key;
    if(prior && prior==state.appliedKey && prior.count==8 &&
       [prior[0] doubleValue]==size.width && [prior[1] doubleValue]==size.height &&
       [prior[2] doubleValue]==radius && [prior[3] doubleValue]==scale &&
       [prior[4] boolValue]==dark && [prior[5] doubleValue]==brightness &&
       [prior[6] doubleValue]==thickness && [prior[7] doubleValue]==shape)return;
    NSArray *key=@[@(size.width),@(size.height),@(radius),@(scale),@(dark),@(brightness),@(thickness),@(shape)];
    if(![state.key isEqual:key]){
        state.key=key;state.generation++;state.failures=0;state.retryAfter=0;
    }
    if([state.appliedKey isEqual:key] || state.inFlight)return;
    // Two automatic retries at most. A later lifecycle event may try again
    // after the cooldown; there is no permanent failed-key latch or timer loop.
    if(state.failures>=3){
        if(CACurrentMediaTime()<state.retryAfter)return;
        state.failures=0;
    }
    static dispatch_queue_t queue;
    static NSCache<NSArray *,NGKeyboardEdgeImages *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{queue=dispatch_queue_create("com.ning.keyboardglass.edges",DISPATCH_QUEUE_SERIAL);
        cache=[NSCache new];cache.countLimit=6;cache.totalCostLimit=24*1024*1024;});
    // Fast-path: NSCache is thread-safe; install already-rasterized edge bitmaps
    // synchronously on frame 0 so re-showing the keyboard never flashes blank.
    NGKeyboardEdgeImages *cached=[cache objectForKey:key];
    if(cached.shade.CGImage && cached.glow.CGImage){
        state.shade.contents=(__bridge id)cached.shade.CGImage;
        state.glow.contents=(__bridge id)cached.glow.CGImage;
        state.shade.contentsScale=scale;state.glow.contentsScale=scale;
        state.shade.hidden=NO;state.glow.hidden=NO;
        state.appliedKey=key;state.failures=0;state.retryAfter=0;
        return;
    }
    NSUInteger generation=state.generation;
    state.inFlight=YES;
    __weak UIView *weakHost=host;
    __weak NGKeyboardEdgeState *weakState=state;
    dispatch_async(queue,^{ @autoreleasepool {
        // Worker touches only captured scalars and its cache. The main-thread
        // completion checks ownership, current traits and the latest revision.
        NGKeyboardEdgeImages *images=[cache objectForKey:key];
        if(!images){images=NGMakeEdgeImages(size,radius,scale,dark,brightness,thickness,shape);
            if(images)[cache setObject:images forKey:key cost:(NSUInteger)(images.shade.size.width*scale*images.shade.size.height*scale*8)];}
        dispatch_async(dispatch_get_main_queue(),^{
            UIView *current=weakHost;NGKeyboardEdgeState *active=weakState;
            if(!current || !active)return;
            if(objc_getAssociatedObject(current,NGEdgeStateKey)!=active || !current.window){
                active.inFlight=NO;return;
            }
            // Re-read current bounds/traits even if UIKit has not laid out yet.
            // inFlight stays set during this call so it cannot launch twice.
            NGApply(current);
            active.inFlight=NO;
            if(objc_getAssociatedObject(current,NGEdgeStateKey)!=active)return;
            if(active.generation!=generation){NGApply(current);return;}
            if(!images.shade.CGImage || !images.glow.CGImage){
                active.failures++;
                active.retryAfter=CACurrentMediaTime()+1;
                if(active.failures<3)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.10*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    UIView *retryHost=weakHost;NGKeyboardEdgeState *retryState=weakState;
                    if(retryHost && retryState && retryState.generation==generation &&
                       objc_getAssociatedObject(retryHost,NGEdgeStateKey)==retryState)NGApply(retryHost);
                });
                return; // Keep the last complete image pair visible on failure.
            }
            [CATransaction begin];[CATransaction setDisableActions:YES];
            active.shade.contents=(__bridge id)images.shade.CGImage;
            active.glow.contents=(__bridge id)images.glow.CGImage;
            active.shade.contentsScale=scale;active.glow.contentsScale=scale;
            active.shade.hidden=NO;active.glow.hidden=NO;
            active.appliedKey=key;active.failures=0;active.retryAfter=0;
            [CATransaction commit];
        });
    }});
}

static void NGRegisterHostTraits(UIView *host,NGKeyboardEdgeState *state) {
    if(state.traitToken)return;
    SEL selector=NSSelectorFromString(@"registerForTraitChanges:withHandler:");
    if(![host respondsToSelector:selector])return;
    NSMutableArray *traits=[NSMutableArray array];
    for(NSString *name in @[@"UITraitUserInterfaceStyle",@"UITraitDisplayScale"]){
        Class trait=NSClassFromString(name);if(trait)[traits addObject:trait];
    }
    if(!traits.count)return;
    __weak UIView *weakHost=host;
    void (^handler)(id,UITraitCollection *)=^(__unused id environment,__unused UITraitCollection *previous){
        dispatch_async(dispatch_get_main_queue(),^{NGQueueHost(weakHost);});
    };
    state.traitToken=((id(*)(id,SEL,id,id))objc_msgSend)(host,selector,traits,handler);
}
static void NGApply(UIView *host) {
    if(!host)return;
    if(NGFindHost(host)!=host)return;
    CGRect rect=host.bounds;
    if(!NGKeyboardGlassEnabled || NGKeyboardHiding || !NGSystemKeyboardMode() || !host.window || !host.superview || CGRectIsEmpty(rect) ||
       !isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
       !isfinite(rect.size.width) || !isfinite(rect.size.height) ||
       !NGVisibleKeyboardRegion(host,&rect)) {
        NGRemoveHost(host);return;
    }
    NGKeyboardEdgeState *state=objc_getAssociatedObject(host,NGEdgeStateKey);
    if(!state){
        state=[NGKeyboardEdgeState new];state.root=[CALayer layer];
        state.shadow=[CALayer layer];state.shade=[CALayer layer];state.glow=[CALayer layer];
        state.root.name=@"Ning.KeyboardGlass.EdgesOnly";
        [state.glow setCompositingFilter:@"plusL"];
        [state.root addSublayer:state.shadow];[state.root addSublayer:state.shade];[state.root addSublayer:state.glow];
        objc_setAssociatedObject(host,NGEdgeStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if(!NGHosts)NGHosts=[NSHashTable weakObjectsHashTable];[NGHosts addObject:host];
    }
    NGRegisterHostTraits(host,state);
    CGFloat scale=host.traitCollection.displayScale;
    if(!isfinite(scale) || scale<=0)scale=host.window.screen.scale;
    if(isfinite(scale) && scale>0){
        CGFloat x0=round(rect.origin.x*scale)/scale,y0=round(rect.origin.y*scale)/scale;
        CGFloat w0=round(rect.size.width*scale)/scale,h0=round(rect.size.height*scale)/scale;
        if(w0>0 && h0>0)rect=CGRectMake(x0,y0,w0,h0);
    }
    state.region=rect;
    CGFloat radius=NGNativeRadius(host,rect.size);
    BOOL dark=host.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    // Child layers inherit all native geometry, ancestor animation, visibility
    // and opacity automatically. Never clear a system clipping flag to show a
    // shadow: clipping imposed by UIKit is intentionally respected.
    if(state.root.superlayer!=host.layer || host.layer.sublayers.lastObject!=state.root)
        [host.layer addSublayer:state.root];
    if(!CGRectEqualToRect(state.root.frame,rect))state.root.frame=rect;
    // Visibility is inherited. Copying a transient host.hidden into our root
    // would latch it off if UIKit later unhides without another layout.
    if(state.root.hidden)state.root.hidden=NO;
    CGRect bounds=CGRectMake(0,0,rect.size.width,rect.size.height);
    CGRect insetBounds=CGRectInset(bounds,-3,-3);
    if(!CGRectEqualToRect(state.shade.frame,insetBounds))state.shade.frame=insetBounds;
    if(!CGRectEqualToRect(state.glow.frame,insetBounds))state.glow.frame=insetBounds;
    if(!CGRectEqualToRect(state.shadow.frame,bounds))state.shadow.frame=bounds;
    CGFloat shape=host.layer.mask?2:NGCornerShape;
    if(!state.shadowReady || !CGSizeEqualToSize(state.shadowSize,bounds.size) ||
       fabs(state.shadowCorner-radius)>0.01 || fabs(state.shadowCurve-shape)>0.01){
        CGPathRef path=NGCreateKeyboardContour(bounds,radius,shape);
        state.shadow.shadowPath=path;CGPathRelease(path);
        state.shadowSize=bounds.size;state.shadowCorner=radius;state.shadowCurve=shape;
    }
    if(!state.shadowReady){
        state.shadow.shadowColor=UIColor.blackColor.CGColor;
        state.shadow.shadowOffset=CGSizeMake(0,8.03);
    }
    if(!state.shadowReady || fabs(state.shadowThick-NGEdgeThickness)>1e-4 ||
       fabs(state.shadowBright-NGEdgeBrightness)>1e-4){
        state.shadow.shadowRadius=2.8*(0.5+NGEdgeThickness);
        state.shadow.shadowOpacity=(float)(0.015*NGEdgeBrightness);
        state.shadowThick=NGEdgeThickness;state.shadowBright=NGEdgeBrightness;
    }
    state.shadowReady=YES;
    NGRequestEdges(host,state,bounds.size,radius,scale,dark,NGEdgeBrightness,NGEdgeThickness,shape);
    [CATransaction commit];
}
static void NGQueueHost(UIView *host) {
    if(!host)return;
    if(!NGPendingHosts)NGPendingHosts=[NSHashTable weakObjectsHashTable];
    [NGPendingHosts addObject:host];
    static BOOL scheduled;
    if(scheduled)return;
    scheduled=YES;
    dispatch_async(dispatch_get_main_queue(),^{
        scheduled=NO;
        NSArray<UIView *> *hosts=NGPendingHosts.allObjects;
        [NGPendingHosts removeAllObjects];
        if(NGUpdating || NGReadingPrefs){for(UIView *item in hosts)NGQueueHost(item);return;}
        NGUpdating=YES;
        @try {
            if(!NGPrefsLoaded || CACurrentMediaTime()-NGLastPreferenceCheck>30)NGReadPrefs();
            for(UIView *item in hosts)NGApply(item);
        } @finally {NGUpdating=NO;}
    });
}
static void NGObserveView(UIView *view) {
    if(!NGSystemKeyboardMode()){NGRestoreKeyboardHosts();return;}
    NGKeyboardOwnerLink *link=objc_getAssociatedObject(view,NGOwnerLinkKey);
    UIView *owner=NGFindHost(view),*previous=link.host;
    if(previous!=owner)NGQueueHost(previous);
    if(!link && owner){link=[NGKeyboardOwnerLink new];objc_setAssociatedObject(view,NGOwnerLinkKey,link,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
    link.host=owner;
    if(owner && (!owner.window || !owner.superview))NGRemoveHost(owner);
    else NGQueueHost(owner);
}
static void NGRefreshHosts(void) {
    // Apply directly on the next main turn, not by hoping for another layout.
    for(UIView *host in NGHosts.allObjects)NGQueueHost(host);
}
// Separate original slots for each class: hooking an inherited implementation
// must not overwrite another hook's original or recurse on re-installation.
static void (*NGOriginalLayout[2])(id,SEL);
static void (*NGOriginalWindow[2])(id,SEL);
static void (*NGOriginalParent[2])(id,SEL);
static void (*NGOriginalTrait[2])(id,SEL,UITraitCollection *);
#define NG_HOOK_WRAPPERS(N) \
static void NGLayout##N(id self,SEL cmd){NGOriginalLayout[N](self,cmd);NGObserveView(self);} \
static void NGWindow##N(id self,SEL cmd){NGOriginalWindow[N](self,cmd);NGObserveView(self);} \
static void NGParent##N(id self,SEL cmd){NGOriginalParent[N](self,cmd);NGObserveView(self);} \
static void NGTrait##N(id self,SEL cmd,UITraitCollection *previous){NGOriginalTrait[N](self,cmd,previous);NGObserveView(self);}
NG_HOOK_WRAPPERS(0)
NG_HOOK_WRAPPERS(1)
#undef NG_HOOK_WRAPPERS
static void NGPreferenceChanged(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info){
    (void)center;(void)observer;(void)name;(void)object;(void)info;
    dispatch_async(dispatch_get_main_queue(),^{NGReadPrefs();NGDiscoverHosts();NGRefreshHosts();});
}
static BOOL NGHasVoidMethod(Class cls,SEL selector,BOOL trait) {
    Method method=class_getInstanceMethod(cls,selector);
    if(!method || method_getNumberOfArguments(method)!=(trait?3u:2u))return NO;
    char *type=method_copyReturnType(method);
    BOOL ok=type && strcmp(type,"v")==0;free(type);
    if(trait){char *arg=method_copyArgumentType(method,2);ok=ok && arg && arg[0]=='@';free(arg);}
    return ok;
}
#import "CandidateFeatures.h"

static void NGInstallBackdropHook(void) {
    if(!NGSystemKeyboardMode())return;
    static BOOL allDone;
    if(allDone)return;
    NGInputHostClass=NSClassFromString(@"UIInputSetHostView");
    NGBackdropClass=NSClassFromString(@"UIKBBackdropView");
    typedef void (*Hook)(Class,SEL,IMP,IMP *);
    Hook hook=(Hook)dlsym(RTLD_DEFAULT,"MSHookMessageEx");if(!hook)return;
    Class classes[2]={NGInputHostClass,NGBackdropClass};
    SEL selectors[4]={@selector(layoutSubviews),@selector(didMoveToWindow),@selector(didMoveToSuperview),@selector(traitCollectionDidChange:)};
    IMP replacements[2][4]={{(IMP)NGLayout0,(IMP)NGWindow0,(IMP)NGParent0,(IMP)NGTrait0},
                            {(IMP)NGLayout1,(IMP)NGWindow1,(IMP)NGParent1,(IMP)NGTrait1}};
    static BOOL done[2][4];
    for(NSUInteger i=0;i<2;i++){
        Class cls=classes[i];
        if(!cls || ![cls isSubclassOfClass:UIView.class])continue;
        for(NSUInteger j=0;j<4;j++)if(!done[i][j] && NGHasVoidMethod(cls,selectors[j],j==3)){
            IMP *slot=j==0?(IMP *)&NGOriginalLayout[i]:j==1?(IMP *)&NGOriginalWindow[i]:
                      j==2?(IMP *)&NGOriginalParent[i]:(IMP *)&NGOriginalTrait[i];
            done[i][j]=YES;hook(cls,selectors[j],replacements[i][j],slot);
        }
    }
    allDone=done[0][0] && done[0][1] && done[0][2] && done[0][3] &&
            done[1][0] && done[1][1] && done[1][2] && done[1][3];
}
static BOOL NGHasKeyboardWindow(void) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSArray<UIWindow *> *windows=UIApplication.sharedApplication.windows;
#pragma clang diagnostic pop
    for(UIWindow *window in windows){
        if(NGKeyboardWindow(window))return YES;
    }
    return NO;
}
static void NGDiscoverHosts(void) {
    if(!NGSystemKeyboardMode()){NGRestoreKeyboardHosts();return;}
    // Bounded discovery for an already-visible keyboard after foregrounding or
    // lazy UIKit class loading. Inspect keyboard windows only; no app view scan.
    // Remote keyboard windows can be absent from UIWindowScene.windows. Keep
    // this legacy discovery path; scope the SDK deprecation exception to the
    // read itself, without relaxing warnings for the rest of this file.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSArray<UIWindow *> *windows=UIApplication.sharedApplication.windows;
#pragma clang diagnostic pop
    for(UIWindow *window in windows){
        if(!NGKeyboardWindow(window))continue;
        NSMutableArray<UIView *> *queue=[NSMutableArray arrayWithObject:window];
        NSUInteger head=0,visited=0;
        while(head<queue.count && visited++<1024){
            UIView *view=queue[head++];
            if(NGInputHostClass && [view isKindOfClass:NGInputHostClass]){NGObserveView(view);continue;}
            if(queue.count<1024)[queue addObjectsFromArray:view.subviews];
        }
    }
}
__attribute__((constructor)) static void NGInstall(void) {
    @autoreleasepool {
        if(!NGAllowsApplicationHooks())return;
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,NGPreferenceChanged,
            (__bridge CFStringRef)NGChanged,NULL,CFNotificationSuspensionBehaviorCoalesce);
        for(NSNotificationName name in @[UIApplicationDidBecomeActiveNotification,UIKeyboardWillShowNotification,
            UIKeyboardDidShowNotification,UIKeyboardDidChangeFrameNotification,UIWindowDidBecomeKeyNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
                if([note.name isEqual:UIKeyboardWillShowNotification] || [note.name isEqual:UIKeyboardDidShowNotification])NGKeyboardHiding=NO;
                else if([note.name isEqual:UIKeyboardDidChangeFrameNotification] && NGKeyboardHiding){
                    id endValue=note.userInfo[@"UIKeyboardFrameEndUserInfoKey"];
                    if([endValue isKindOfClass:NSValue.class]){
                        CGRect endFrame=CGRectZero;
                        if(strcmp([endValue objCType],@encode(CGRect))==0)[endValue getValue:&endFrame];
                        if(!CGRectIsEmpty(endFrame) && endFrame.size.height>=50){
                            CGFloat maxY=0;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                            for(UIWindow *w in UIApplication.sharedApplication.windows)
                                if(NGKeyboardWindow(w) && CGRectGetMaxY(w.bounds)>maxY)maxY=CGRectGetMaxY(w.bounds);
#pragma clang diagnostic pop
                            if(maxY<=0 || CGRectGetMinY(endFrame)<maxY-10)NGKeyboardHiding=NO;
                        }
                    }
                }
                BOOL isBecomeActive=[note.name isEqual:UIApplicationDidBecomeActiveNotification];
                if(isBecomeActive && !NGHasKeyboardWindow())return;
                if(!NGPrefsLoaded || isBecomeActive)NGReadPrefs();
                NGInstallBackdropHook();NGInstallCandidateHooks();NGDiscoverHosts();
                if(NGHosts.count>0)NGRefreshHosts();
                if([note.name isEqual:UIKeyboardDidShowNotification]){
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                        if(!NGKeyboardHiding){NGDiscoverHosts();NGRefreshHosts();}
                    });
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.40*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                        if(!NGKeyboardHiding && NGHosts.count==0){NGDiscoverHosts();NGRefreshHosts();}
                    });
                }}];
        for(NSNotificationName name in @[UIKeyboardWillHideNotification,UIKeyboardDidHideNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){
                NGKeyboardHiding=YES;NGRestoreKeyboardHosts();}];
        [NSNotificationCenter.defaultCenter addObserverForName:UITextInputCurrentInputModeDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){
            // Invalidate before the old worker or a layout can publish. Resolve
            // the new provider on the next turn; never change the selected mode.
            NGInputModeChanging=YES;NGRestoreKeyboardHosts();
            NGRefreshCandidateControls();NGRefreshCandidateHighlight();
            dispatch_async(dispatch_get_main_queue(),^{
                NGInputModeChanging=NO;
                NGInstallBackdropHook();NGInstallCandidateHooks();NGReadPrefs();NGDiscoverHosts();NGRefreshHosts();
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.15*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    if(!NGInputModeChanging && !NGKeyboardHiding){NGDiscoverHosts();NGRefreshHosts();}
                });
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.40*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    if(!NGInputModeChanging && !NGKeyboardHiding && NGHosts.count==0){NGDiscoverHosts();NGRefreshHosts();}
                });
            });
        }];
        dispatch_async(dispatch_get_main_queue(),^{
            NGInstallBackdropHook();NGInstallCandidateHooks();NGReadPrefs();NGDiscoverHosts();
        });
    }
}
