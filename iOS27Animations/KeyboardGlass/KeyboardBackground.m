#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "GlassPreferences.h"
#import "GlassPlatterEdges.h"

// Native background ownership is deliberately absent. No effect, tint, alpha,
// mask, filters, clipping, keycaps or candidate controls are changed.
static BOOL NGKeyboardGlassEnabled=YES,NGPrefsLoaded,NGReadingPrefs,NGUpdating;
static CGFloat NGEdgeBrightness=1.0,NGEdgeThickness=0.5;
static CFTimeInterval NGLastPreferenceCheck;
static NSHashTable<UIVisualEffectView *> *NGHosts;
static const void *NGEdgeStateKey=&NGEdgeStateKey;
static void NGRefreshHosts(void);
static void NGRestoreKeyboardHosts(void);
static void NGApply(UIVisualEffectView *host);

@interface NGKeyboardEdgeState : NSObject
@property(nonatomic,strong) CALayer *root;
@property(nonatomic,strong) CALayer *shade;
@property(nonatomic,strong) CALayer *glow;
@property(nonatomic,strong) CALayer *shadow;
@property(nonatomic,strong) NSArray *key;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL inFlight;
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
        NGPrefsLoaded=YES;
        if(!NGKeyboardGlassEnabled) NGRestoreKeyboardHosts();
    } @finally { NGReadingPrefs=NO; }
}
static void NGRemoveHost(UIVisualEffectView *host) {
    NGKeyboardEdgeState *state=objc_getAssociatedObject(host,NGEdgeStateKey);
    state.generation++;
    [state.root removeFromSuperlayer];
    objc_setAssociatedObject(host,NGEdgeStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NGHosts removeObject:host];
}
static void NGRestoreKeyboardHosts(void) {
    for(UIVisualEffectView *host in NGHosts.allObjects) NGRemoveHost(host);
}

static CGFloat NGNativeRadius(UIVisualEffectView *host) {
    // Observe only the actual native background layers. Never use legacy user
    // CornerRadius/CornerShape values to change the system keyboard contour.
    CGFloat radius=host.layer.cornerRadius;
    for(UIView *child in host.subviews) {
        if([NSStringFromClass(child.class) containsString:@"Backdrop"])
            radius=MAX(radius,child.layer.cornerRadius);
    }
    if(!isfinite(radius)) return 0;
    return MIN(MAX(radius,0),MIN(host.bounds.size.width,host.bounds.size.height)/2);
}
static NGKeyboardEdgeImages *NGMakeEdgeImages(CGSize size,CGFloat radius,CGFloat scale,BOOL dark,
    CGFloat brightness,CGFloat thickness) {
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
    BOOL ok=NGGlassPlatterRender(w,h,(margin+size.width/2)*scale,(margin+size.height/2)*scale,
        size.width*scale/2,size.height*scale/2,radius*scale,0.50+thickness,brightness,dark,shade,glow);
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
static void NGRequestEdges(UIVisualEffectView *host,NGKeyboardEdgeState *state,
    CGSize size,CGFloat radius,CGFloat scale,BOOL dark,CGFloat brightness,CGFloat thickness) {
    NSArray *key=@[@(size.width),@(size.height),@(radius),@(scale),@(dark),@(brightness),@(thickness)];
    if([state.key isEqual:key])return;
    state.key=key;
    NSUInteger generation=++state.generation;
    state.shade.hidden=YES;state.glow.hidden=YES;
    if(state.inFlight)return;
    state.inFlight=YES;
    static dispatch_queue_t queue;
    static NSCache<NSArray *,NGKeyboardEdgeImages *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{queue=dispatch_queue_create("com.ning.keyboardglass.edges",DISPATCH_QUEUE_SERIAL);
        cache=[NSCache new];cache.countLimit=6;cache.totalCostLimit=24*1024*1024;});
    __weak UIVisualEffectView *weakHost=host;
    __weak NGKeyboardEdgeState *weakState=state;
    dispatch_async(queue,^{ @autoreleasepool {
        // If already superseded/detached, do not rasterize a queued request.
        NGKeyboardEdgeImages *images=[cache objectForKey:key];
        if(!images){images=NGMakeEdgeImages(size,radius,scale,dark,brightness,thickness);
            if(images)[cache setObject:images forKey:key cost:(NSUInteger)(images.shade.size.width*scale*images.shade.size.height*scale*8)];}
        dispatch_async(dispatch_get_main_queue(),^{
            UIVisualEffectView *current=weakHost;NGKeyboardEdgeState *active=weakState;
            if(!current || !active)return;
            active.inFlight=NO;
            if(objc_getAssociatedObject(current,NGEdgeStateKey)!=active || !current.window)return;
            if(active.generation!=generation){active.key=nil;NGApply(current);return;}
            if(!images.shade.CGImage || !images.glow.CGImage){active.key=nil;return;}
            [CATransaction begin];[CATransaction setDisableActions:YES];
            active.shade.contents=(__bridge id)images.shade.CGImage;
            active.glow.contents=(__bridge id)images.glow.CGImage;
            active.shade.contentsScale=scale;active.glow.contentsScale=scale;
            active.shade.hidden=NO;active.glow.hidden=NO;
            [CATransaction commit];
        });
    }});
}

static void NGApply(UIVisualEffectView *host) {
    if(!NGKeyboardGlassEnabled || !host.window || !host.superview || CGRectIsEmpty(host.bounds)) {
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
    CGFloat scale=host.traitCollection.displayScale;
    if(!isfinite(scale) || scale<=0)scale=host.window.screen.scale;
    CGFloat radius=NGNativeRadius(host);
    BOOL dark=host.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    // Child layers inherit all native geometry, ancestor animation, visibility
    // and opacity automatically. Never clear a system clipping flag to show a
    // shadow: clipping imposed by UIKit is intentionally respected.
    if(state.root.superlayer!=host.layer)[host.layer addSublayer:state.root];
    state.root.frame=host.bounds;
    state.root.hidden=host.hidden;
    CGRect bounds=CGRectMake(0,0,host.bounds.size.width,host.bounds.size.height);
    state.shade.frame=CGRectInset(bounds,-3,-3);state.glow.frame=state.shade.frame;
    state.shadow.frame=bounds;
    CGPathRef path=CGPathCreateWithRoundedRect(bounds,radius,radius,NULL);
    state.shadow.shadowPath=path;CGPathRelease(path);
    state.shadow.shadowColor=UIColor.blackColor.CGColor;
    state.shadow.shadowOffset=CGSizeMake(0,8.03);
    state.shadow.shadowRadius=2.8*(0.5+NGEdgeThickness);
    state.shadow.shadowOpacity=(float)(0.015*NGEdgeBrightness);
    NGRequestEdges(host,state,bounds.size,radius,scale,dark,NGEdgeBrightness,NGEdgeThickness);
    [CATransaction commit];
}
static void NGRefreshHosts(void) {
    for(UIVisualEffectView *host in NGHosts.allObjects)[host setNeedsLayout];
}
static void (*NGOriginalLayout)(id,SEL);
static void (*NGOriginalWindow)(id,SEL);
static void (*NGOriginalParent)(id,SEL);
static void NGLayout(id self,SEL cmd) {
    NGOriginalLayout(self,cmd);
    if(NGUpdating || NGReadingPrefs)return;
    NGUpdating=YES;
    @try {
        if(!NGPrefsLoaded || CACurrentMediaTime()-NGLastPreferenceCheck>1)NGReadPrefs();
        NGApply(self);
    } @finally {NGUpdating=NO;}
}
static void NGHostMoved(UIVisualEffectView *host) {
    if(!host.window || !host.superview)NGRemoveHost(host);
    else [host setNeedsLayout];
}
static void NGWindow(id self,SEL cmd){NGOriginalWindow(self,cmd);NGHostMoved(self);}
static void NGParent(id self,SEL cmd){NGOriginalParent(self,cmd);NGHostMoved(self);}
static void NGPreferenceChanged(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info){
    (void)center;(void)observer;(void)name;(void)object;(void)info;
    dispatch_async(dispatch_get_main_queue(),^{NGReadPrefs();NGRefreshHosts();});
}
static BOOL NGHasVoidMethod(Class cls,SEL selector) {
    Method method=class_getInstanceMethod(cls,selector);
    if(!method || method_getNumberOfArguments(method)!=2)return NO;
    char *type=method_copyReturnType(method);BOOL ok=type && strcmp(type,"v")==0;free(type);return ok;
}
static void NGInstallBackdropHook(void) {
    Class cls=NSClassFromString(@"UIKBBackdropView");
    if(!cls || ![cls isSubclassOfClass:UIVisualEffectView.class])return;
    typedef void (*Hook)(Class,SEL,IMP,IMP *);
    Hook hook=(Hook)dlsym(RTLD_DEFAULT,"MSHookMessageEx");if(!hook)return;
    static BOOL layoutDone,windowDone,parentDone;
    if(!layoutDone && NGHasVoidMethod(cls,@selector(layoutSubviews))){layoutDone=YES;hook(cls,@selector(layoutSubviews),(IMP)NGLayout,(IMP *)&NGOriginalLayout);}
    if(!windowDone && NGHasVoidMethod(cls,@selector(didMoveToWindow))){windowDone=YES;hook(cls,@selector(didMoveToWindow),(IMP)NGWindow,(IMP *)&NGOriginalWindow);}
    if(!parentDone && NGHasVoidMethod(cls,@selector(didMoveToSuperview))){parentDone=YES;hook(cls,@selector(didMoveToSuperview),(IMP)NGParent,(IMP *)&NGOriginalParent);}
}
__attribute__((constructor)) static void NGInstall(void) {
    @autoreleasepool {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,NGPreferenceChanged,
            (__bridge CFStringRef)NGChanged,NULL,CFNotificationSuspensionBehaviorCoalesce);
        for(NSNotificationName name in @[UIApplicationDidBecomeActiveNotification,UIKeyboardWillShowNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){
                NGReadPrefs();NGInstallBackdropHook();NGRefreshHosts();}];
        NGInstallBackdropHook();
    }
}
