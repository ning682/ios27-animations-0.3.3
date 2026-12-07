#import "UIKit/UIKit.h"
#import <objc/runtime.h>
#import <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define CHECK(c) do { if(!(c)){fprintf(stderr,"FAIL %s:%d: %s\n",__func__,__LINE__,#c);exit(1);} } while(0)
static NSUInteger KGLHookCount;
static Class KGLHookClasses[8];
static SEL KGLHookSelectors[8];
static void KGLTestInputModeIsolation(void);
static void KGLTestModeFailClosed(void);
static void KGLTestProcessScope(void);
static void KGLTestExtensionProcess(void);
static void KGLTestThirdpartyStart(void);
// Exported from this executable so production dlsym(RTLD_DEFAULT,...) finds it.
__attribute__((visibility("default"),used))
void MSHookMessageEx(Class cls,SEL selector,IMP replacement,IMP *original) {
    CHECK(KGLHookCount<8);CHECK(cls && original);
    Method method=class_getInstanceMethod(cls,selector);CHECK(method);
    *original=method_getImplementation(method);
    // Never mutate a superclass's inherited Method, just like the existing tests.
    class_replaceMethod(cls,selector,replacement,method_getTypeEncoding(method));
    KGLHookClasses[KGLHookCount]=cls;KGLHookSelectors[KGLHookCount++]=selector;
}

typedef NS_ENUM(int,KGLFailure) { KGLNoFailure,KGLAllocFirst,KGLAllocSecond,KGLImageFirst,KGLImageSecond };
static NSCondition *KGLCondition;
static NSUInteger KGLStarts,KGLAllocationFailures,KGLImageFailures;
static BOOL KGLBlockNext,KGLBlocked,KGLReleased;
static KGLFailure KGLMode;
static _Thread_local KGLFailure KGLWorkerMode;
static _Thread_local NSUInteger KGLAllocationIndex,KGLImageIndex;
static void KGLInitGate(void) {
    static dispatch_once_t once;dispatch_once(&once,^{KGLCondition=[NSCondition new];});
}
static void KGLRasterEnter(CGSize size,CGFloat radius,CGFloat scale,BOOL dark,CGFloat brightness,CGFloat thickness) {
    (void)size;(void)radius;(void)scale;(void)dark;(void)brightness;(void)thickness;
    CHECK(!NSThread.isMainThread);KGLInitGate();[KGLCondition lock];KGLStarts++;
    KGLWorkerMode=KGLMode;KGLAllocationIndex=0;KGLImageIndex=0;
    if(KGLBlockNext){
        KGLBlockNext=NO;KGLBlocked=YES;[KGLCondition broadcast];
        NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:15];
        while(!KGLReleased)CHECK([KGLCondition waitUntilDate:limit]);
    }
    [KGLCondition unlock];
}
static void *KGLControlledCalloc(size_t count,size_t size) {
    NSUInteger index=++KGLAllocationIndex;
    if((KGLWorkerMode==KGLAllocFirst && index==1) || (KGLWorkerMode==KGLAllocSecond && index==2)){
        [KGLCondition lock];KGLAllocationFailures++;[KGLCondition unlock];return NULL;
    }
    return calloc(count,size);
}
static CGImageRef KGLControlledImage(CGContextRef context) CF_RETURNS_RETAINED;
static CGImageRef KGLControlledImage(CGContextRef context) {
    NSUInteger index=++KGLImageIndex;
    if((KGLWorkerMode==KGLImageFirst && index==1) || (KGLWorkerMode==KGLImageSecond && index==2)){
        [KGLCondition lock];KGLImageFailures++;[KGLCondition unlock];return NULL;
    }
    return CGBitmapContextCreateImage(context);
}
static void KGLControl(KGLFailure mode,BOOL block) {
    KGLInitGate();[KGLCondition lock];KGLMode=mode;
    if(block){KGLBlockNext=YES;KGLBlocked=NO;KGLReleased=NO;}[KGLCondition unlock];
}
static NSUInteger KGLStartCount(void) {
    KGLInitGate();[KGLCondition lock];NSUInteger n=KGLStarts;[KGLCondition unlock];return n;
}
static BOOL KGLIsBlocked(void) {
    [KGLCondition lock];BOOL b=KGLBlocked;[KGLCondition unlock];return b;
}
static void KGLRelease(void) {
    [KGLCondition lock];KGLReleased=YES;[KGLCondition broadcast];[KGLCondition unlock];
}

// Real implementations, original static state, hook wrappers, constructor,
// main-queue coalescing, serial worker, NSCache and weak captures all execute.
// Explicit scope boundary: candidate headers/hooks have their own suite.
#import "CandidateFeatures.h"
#include "KeyboardBackground.m"

static void KGLPumpFor(NSTimeInterval seconds) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:seconds];
    do { @autoreleasepool {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    }} while(deadline.timeIntervalSinceNow>0);
}
static void KGLUntil(BOOL (^predicate)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:8];
    while(!predicate()){
        CHECK(deadline.timeIntervalSinceNow>0);KGLPumpFor(0.005);
    }
}
static NGKeyboardEdgeState *KGLState(UIView *view) { return objc_getAssociatedObject(view,NGEdgeStateKey); }
static void KGLReady(UIView *view) {
    // Flush the lifecycle event first; an old appliedKey can still be current
    // until NGQueueHost's next main-queue turn starts the actual request.
    KGLPumpFor(0.01);
    KGLUntil(^BOOL{NGKeyboardEdgeState *s=KGLState(view);return s && !s.inFlight && s.appliedKey && [s.key isEqual:s.appliedKey];});
}
static NSUInteger KGLRoots(UIView *view) {
    NSUInteger n=0;for(CALayer *l in view.layer.sublayers)if([l.name isEqual:@"Ning.KeyboardGlass.EdgesOnly"])n++;return n;
}
static UITraitCollection *KGLTraits(BOOL dark) {
    UITraitCollection *t=[UITraitCollection new];t.displayScale=1;t.userInterfaceStyle=dark?UIUserInterfaceStyleDark:UIUserInterfaceStyleLight;return t;
}
@interface KGLScene : NSObject
@property(nonatomic,strong) UITextEffectsKeyboardWindow *window;
@property(nonatomic,strong) UIView *container;
@property(nonatomic,strong) UIInputSetHostView *host;
@property(nonatomic,strong) NSArray<UIKBBackdropView *> *backdrops;
@end
@implementation KGLScene @end
// Explicit fixture layout, NOT UIKit autoresizing or a device hierarchy.
// All three overlapping native backdrops cover the host; resize them together
// so stale/failure cases change the actual resolved region, not only bounds.
static void KGLResizeHost(KGLScene *s,CGRect bounds) {
    s.host.bounds=bounds;
    for(UIKBBackdropView *b in s.backdrops)if(b.superview==s.host)b.frame=bounds;
}
static KGLScene *KGLNewScene(void) {
    KGLScene *s=[KGLScene new];s.window=[[UITextEffectsKeyboardWindow alloc] initWithFrame:CGRectMake(0,0,400,900)];
    s.container=[[UIView alloc] initWithFrame:s.window.bounds];[s.window addSubview:s.container];
    s.host=[[UIInputSetHostView alloc] initWithFrame:CGRectMake(30,40,173,89)];
    s.host.traitCollection=KGLTraits(NO);s.host.layer.cornerRadius=23;
    [s.container addSubview:s.host];
    NSMutableArray *backdrops=[NSMutableArray new];
    for(int i=0;i<3;i++){
        UIKBBackdropView *b=[[UIKBBackdropView alloc] initWithFrame:s.host.bounds];
        b.userInteractionEnabled=(i!=1);[s.host addSubview:b];[backdrops addObject:b];
    }
    s.backdrops=backdrops;UIApplication.sharedApplication.windows=@[s.window];return s;
}
static uint64_t KGLHash(CGImageRef image) {
    CHECK(image);CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(image));CHECK(data);
    const UInt8 *p=CFDataGetBytePtr(data);size_t stride=CGImageGetBytesPerRow(image),width=CGImageGetWidth(image)*4;
    CHECK(stride>=width && (size_t)CFDataGetLength(data)>=stride*CGImageGetHeight(image));
    uint64_t hash=1469598103934665603ULL;
    for(size_t y=0;y<CGImageGetHeight(image);y++)for(size_t x=0;x<width;x++){hash^=p[y*stride+x];hash*=1099511628211ULL;}
    CFRelease(data);return hash;
}
static void KGLCheckPixels(UIView *host) {
    NGKeyboardEdgeState *s=KGLState(host);CHECK(s.appliedKey.count==8);
    CGFloat w=[s.appliedKey[0] doubleValue],h=[s.appliedKey[1] doubleValue],r=[s.appliedKey[2] doubleValue],scale=[s.appliedKey[3] doubleValue];
    BOOL dark=[s.appliedKey[4] boolValue];CGFloat brightness=[s.appliedKey[5] doubleValue],thickness=[s.appliedKey[6] doubleValue];
    int pw=(int)round((w+6)*scale),ph=(int)round((h+6)*scale);size_t len=(size_t)pw*ph*4;
    uint8_t *a=calloc(1,len),*b=calloc(1,len);CHECK(a && b);
    CGFloat shape=[s.appliedKey[7] doubleValue];
    CGFloat inset=MIN(2.0,MIN(w,h)/4)*scale;
    if(shape<=2)CHECK(NGGlassPlatterRender(pw,ph,(3+w/2)*scale,(3+h/2)*scale,w*scale/2-inset,h*scale/2-inset,MAX(0,r*scale-inset),0.50+thickness,brightness,dark,a,b));
    else CHECK(NGKeyboardRenderEdges(pw,ph,(3+w/2)*scale,(3+h/2)*scale,w*scale/2-inset,h*scale/2-inset,MAX(0,r*scale-inset),0.50+thickness,brightness,dark,a,b,shape));
    // Straight-edge samples are INSIDE the actual host contour/mask. The
    // strongest outside shade of our inset raster must survive host clipping.
    if(brightness>0 && w>16 && h>16){
        CGPoint points[4]={CGPointMake(1,h/2),CGPointMake(w-1,h/2),CGPointMake(w/2,3),CGPointMake(w/2,h-3)};
        CGPathRef clip=NGCreateKeyboardContour(CGRectMake(0,0,w,h),r,shape);
        for(int j=0;j<4;j++){
            CHECK(CGPathContainsPoint(clip,NULL,points[j],NO));
            size_t x=(size_t)((3+points[j].x)*scale),y=(size_t)((3+points[j].y)*scale);
            CHECK(a[(y*pw+x)*4+3]>0 || b[(y*pw+x)*4+3]>0);
        }
        CGPathRelease(clip);
    }
    CALayer *layers[]={s.shade,s.glow};uint8_t *buffers[]={a,b};
    for(int i=0;i<2;i++){
        CGImageRef image=(__bridge CGImageRef)layers[i].contents;CHECK(image);
        CHECK(CGImageGetWidth(image)==(size_t)pw && CGImageGetHeight(image)==(size_t)ph);
        CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(image));CHECK(data);
        size_t stride=CGImageGetBytesPerRow(image);CHECK(stride>=(size_t)pw*4);
        CHECK((size_t)CFDataGetLength(data)>=stride*(size_t)ph);
        for(int y=0;y<ph;y++)CHECK(memcmp(CFDataGetBytePtr(data)+y*stride,buffers[i]+(size_t)y*pw*4,(size_t)pw*4)==0);
        CFRelease(data);
    }
    free(a);free(b);
}
// Actual CALayer KVO catches even transient nil/stale publications between ticks.
@interface KGLProbe : NSObject
@property(nonatomic,strong) NSArray<CALayer *> *layers;
@property(nonatomic) NSUInteger writes;
@property(nonatomic) NSUInteger expectedWidth;
@property(nonatomic) BOOL rejectWrites;
- (instancetype)initWithState:(NGKeyboardEdgeState *)state;
- (void)stop;
@end
@implementation KGLProbe
- (instancetype)initWithState:(NGKeyboardEdgeState *)state {
    if((self=[super init])){_layers=@[state.shade,state.glow];for(CALayer *l in _layers)[l addObserver:self forKeyPath:@"contents" options:0 context:NULL];}return self;
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)key;(void)change;(void)context;CHECK(NSThread.isMainThread);CHECK(!self.rejectWrites);
    CGImageRef image=(__bridge CGImageRef)((CALayer *)object).contents;CHECK(image);
    if(self.expectedWidth)CHECK(CGImageGetWidth(image)==self.expectedWidth);self.writes++;
}
- (void)stop { for(CALayer *l in _layers)[l removeObserver:self forKeyPath:@"contents"];_layers=nil; }
- (void)dealloc { [self stop]; }
@end

static NSArray *KGLNativeLayers(UIView *v) {
    NSMutableArray *result=[NSMutableArray new];
    for(CALayer *l in v.layer.sublayers)if(![l.name isEqual:@"Ning.KeyboardGlass.EdgesOnly"])[result addObject:l];return result;
}
static NSDictionary *KGLSnapshot(UIView *v) {
    CALayer *l=v.layer;CGRect frame=v.frame,bounds=v.bounds;CGAffineTransform transform=v.transform;
    return @{@"frame":[NSValue valueWithBytes:&frame objCType:@encode(CGRect)],
        @"bounds":[NSValue valueWithBytes:&bounds objCType:@encode(CGRect)],
        @"alpha":@(v.alpha),@"transform":[NSValue valueWithBytes:&transform objCType:@encode(CGAffineTransform)],
        @"layerTransform":[NSValue valueWithCATransform3D:l.transform],
        @"sublayerTransform":[NSValue valueWithCATransform3D:l.sublayerTransform],
        @"mask":l.mask?:NSNull.null,@"contents":l.contents?:NSNull.null,
        @"children":v.subviews,@"layers":KGLNativeLayers(v),@"radius":@(l.cornerRadius),
        @"clips":@(v.clipsToBounds),@"hidden":@(v.hidden),@"maskView":v.maskView?:NSNull.null,
        @"interaction":@(v.userInteractionEnabled),@"background":v.backgroundColor?:NSNull.null};
}
static void KGLTestOwnership(void) {
    KGLScene *s=KGLNewScene();
    KGLResizeHost(s,CGRectMake(-13,9,178,94));s.host.alpha=0.43;
    s.host.transform=CGAffineTransformMakeRotation(0.07);s.host.layer.cornerRadius=300;
    s.host.clipsToBounds=YES;s.host.layer.mask=[CALayer layer];s.host.maskView=[UIView new];
    uint32_t pixel=0xffabcdef;CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(&pixel,1,1,8,4,cs,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    CGImageRef image=CGBitmapContextCreateImage(ctx);s.host.layer.contents=(__bridge id)image;
    CGImageRelease(image);CGContextRelease(ctx);CGColorSpaceRelease(cs);
    NSArray *views=[@[s.host,s.container,s.window] arrayByAddingObjectsFromArray:s.backdrops];
    NSMutableArray *before=[NSMutableArray new];for(UIView *v in views)[before addObject:KGLSnapshot(v)];
    for(UIKBBackdropView *b in s.backdrops){CHECK(NGFindHost(b)==s.host);[b layoutSubviews];}
    KGLReady(s.host);CHECK(KGLRoots(s.host)==1);
    for(UIKBBackdropView *b in s.backdrops){CHECK(!KGLState(b));CHECK(KGLRoots(b)==0);}
    for(NSUInteger i=0;i<views.count;i++)CHECK([before[i] isEqual:KGLSnapshot(views[i])]);
    NGKeyboardEdgeState *state=KGLState(s.host);CHECK(CGRectEqualToRect(state.root.frame,s.host.bounds));
    CHECK(CGRectEqualToRect(state.shade.frame,CGRectMake(-3,-3,184,100)));
    CHECK(CGRectEqualToRect(CGPathGetBoundingBox(state.shadow.shadowPath),CGRectMake(0,0,178,94)));
    CHECK([state.key[2] doubleValue]==47);CHECK(NGNativeRadius(s.host,state.region.size)==47);
    UIView *chat=[UIView new];[s.container addSubview:chat];UIKBBackdropView *local=[UIKBBackdropView new];[chat addSubview:local];
    CHECK(!NGFindHost(chat) && !NGFindHost(local) && !NGFindHost(s.container));
    [local layoutSubviews];NGApply(chat);NGApply(s.container);KGLPumpFor(0.03);
    CHECK(!KGLState(chat) && !KGLState(local) && !KGLState(s.container));KGLCheckPixels(s.host);
    s.host.hidden=YES;[s.host layoutSubviews];KGLUntil(^BOOL{return !KGLState(s.host);});
    CHECK(!state.root.superlayer && KGLRoots(s.host)==0);
    s.host.hidden=NO;[s.host layoutSubviews];KGLReady(s.host);
    puts("PASS ownership: unique host root, fullsize backdrop observers, native geometry/material/input preserved; hidden host rejected");
}
static void KGLTestContour(void) {
    KGLScene *s=KGLNewScene();s.host.clipsToBounds=YES;s.host.userInteractionEnabled=NO;
    KGLResizeHost(s,CGRectMake(-4,6,173,89));
    NSArray *views=[@[s.window,s.container,s.host] arrayByAddingObjectsFromArray:s.backdrops];
    NSMutableArray *native=[NSMutableArray new];for(UIView *v in views)[native addObject:KGLSnapshot(v)];
    KGLReady(s.host);NGKeyboardEdgeState *state=KGLState(s.host);
    CHECK(!s.host.layer.mask && s.host.layer.cornerRadius==23);
    CHECK(CGRectEqualToRect(state.region,s.host.bounds) && CGRectEqualToRect(state.root.frame,state.region));
    CHECK([state.appliedKey[2] doubleValue]==14 && [state.appliedKey[7] doubleValue]==2);
    for(NSUInteger i=0;i<views.count;i++)CHECK([native[i] isEqual:KGLSnapshot(views[i])]);
    CHECK(KGLRoots(s.host)==1);KGLCheckPixels(s.host);
    CGPathRef circular=CGPathCreateCopy(state.shadow.shadowPath);
    KGLPreferences[@"CornerRadius"]=@31;KGLPreferences[@"CornerShape"]=@4;
    NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLUntil(^BOOL{return [state.appliedKey[2] doubleValue]==31 && [state.appliedKey[7] doubleValue]==4;});
    KGLReady(s.host);CHECK(!CGPathEqualToPath(circular,state.shadow.shadowPath));CGPathRelease(circular);
    for(NSUInteger i=0;i<views.count;i++)CHECK([native[i] isEqual:KGLSnapshot(views[i])]);
    KGLCheckPixels(s.host);NSUInteger starts=KGLStartCount();
    for(int i=0;i<40;i++){[s.host layoutSubviews];[s.backdrops[i%3] layoutSubviews];}
    KGLPumpFor(0.05);CHECK(KGLStartCount()==starts && KGLRoots(s.host)==1);
    KGLPreferences[@"KeyboardGlassEnabled"]=@NO;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLUntil(^BOOL{return !KGLState(s.host);});CHECK(!state.root.superlayer && KGLRoots(s.host)==0);
    for(NSUInteger i=0;i<views.count;i++)CHECK([native[i] isEqual:KGLSnapshot(views[i])]);

    KGLPreferences[@"KeyboardGlassEnabled"]=@YES;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLReady(s.host);state=KGLState(s.host);
    KGLProbe *probe=[[KGLProbe alloc] initWithState:state];probe.rejectWrites=YES;
    KGLControl(KGLNoFailure,YES);KGLPreferences[@"CornerRadius"]=@27;
    NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);KGLUntil(^BOOL{return KGLIsBlocked();});
    KGLPreferences[@"KeyboardGlassEnabled"]=@NO;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLUntil(^BOOL{return !KGLState(s.host);});
    for(NSUInteger i=0;i<views.count;i++)CHECK([native[i] isEqual:KGLSnapshot(views[i])]);
    KGLRelease();KGLUntil(^BOOL{return !state.inFlight;});KGLPumpFor(0.03);
    CHECK(probe.writes==0 && !state.root.superlayer && KGLRoots(s.host)==0);[probe stop];

    // Native mask/radius changes are fixture writes, never plugin ownership.
    CALayer *foreign=[CALayer layer];s.host.layer.mask=foreign;
    KGLPreferences[@"KeyboardGlassEnabled"]=@YES;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLReady(s.host);state=KGLState(s.host);
    CHECK(s.host.layer.mask==foreign && s.host.layer.cornerRadius==23);
    CHECK([state.appliedKey[2] doubleValue]==23 && [state.appliedKey[7] doubleValue]==2);
    NSDictionary *foreignSnapshot=KGLSnapshot(s.host);
    KGLPreferences[@"KeyboardGlassEnabled"]=@NO;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLUntil(^BOOL{return !KGLState(s.host);});CHECK([foreignSnapshot isEqual:KGLSnapshot(s.host)]);
    s.host.layer.cornerRadius=9;foreignSnapshot=KGLSnapshot(s.host);
    KGLPreferences[@"KeyboardGlassEnabled"]=@YES;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLReady(s.host);CHECK([KGLState(s.host).appliedKey[2] doubleValue]==9);
    KGLPreferences[@"KeyboardGlassEnabled"]=@NO;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLUntil(^BOOL{return !KGLState(s.host);});CHECK([foreignSnapshot isEqual:KGLSnapshot(s.host)]);
    puts("PASS contour: all native mask/radius/input snapshots unchanged; owned edge radius/shape update only; no stale disable publication");
}
static NSArray *KGLTreeSnapshot(UIView *view) {
    NSMutableArray *result=[NSMutableArray arrayWithObject:KGLSnapshot(view)];
    for(UIView *child in view.subviews)[result addObjectsFromArray:KGLTreeSnapshot(child)];
    return result;
}
static void KGLTestFullscreen(void) {
    KGLScene *s=KGLNewScene();
    for(UIKBBackdropView *b in s.backdrops)[b removeFromSuperview];
    s.host.frame=s.window.bounds;s.host.bounds=s.window.bounds;s.host.userInteractionEnabled=NO;
    NSArray *native=KGLTreeSnapshot(s.window);NGApply(s.host);KGLPumpFor(0.02);
    CHECK(!KGLState(s.host) && KGLRoots(s.host)==0 && [native isEqual:KGLTreeSnapshot(s.window)]);
    UIKBBackdropView *backdrop=s.backdrops[0];backdrop.frame=CGRectMake(0,600,400,300);
    [s.host addSubview:backdrop];native=KGLTreeSnapshot(s.window);KGLReady(s.host);
    NGKeyboardEdgeState *state=KGLState(s.host);
    CHECK(CGRectEqualToRect(state.region,CGRectMake(0,600,400,300)));
    CHECK(CGRectEqualToRect(state.root.frame,state.region) && !CGRectEqualToRect(state.root.frame,s.host.bounds));
    CHECK(KGLRoots(s.host)==1 && !KGLState(backdrop) && KGLRoots(backdrop)==0);
    CHECK([native isEqual:KGLTreeSnapshot(s.window)]);KGLCheckPixels(s.host);
    // Every invalidation starts with a distinct, genuinely resized background
    // and a blocked real worker. No setter propagates hidden/alpha in the stub.
    for(NSUInteger kind=0;kind<15;kind++){
        state=KGLState(s.host);KGLProbe *probe=[[KGLProbe alloc] initWithState:state];probe.rejectWrites=YES;
        KGLControl(KGLNoFailure,YES);backdrop.frame=CGRectMake(0,580,400,301+kind);
        [backdrop layoutSubviews];KGLUntil(^BOOL{return KGLIsBlocked();});
        UIView *complex=nil;
        switch(kind){
            case 0:backdrop.hidden=YES;break;
            case 1:backdrop.alpha=0;break;
            case 2:[backdrop removeFromSuperview];break;
            case 3:backdrop.frame=CGRectMake(0,-400,400,300);break;
            case 4:backdrop.frame=s.host.bounds;break;
            case 5:s.container.hidden=YES;break;
            case 6:s.host.hidden=YES;break;
            case 7:s.window.hidden=YES;break;
            case 8:s.container.alpha=0;break;
            case 9:s.window.alpha=0;break;
            case 10:s.host.alpha=0;break;
            case 11:s.window.bounds=CGRectZero;break;
            case 12:backdrop.frame=CGRectMake(0,600,79,300);break;
            case 13:backdrop.frame=CGRectMake(0,600,400,49);break;
            case 14:complex=[UIView new];[s.host addSubview:complex];
                for(int j=0;j<1025;j++)[complex addSubview:[UIView new]];
                [complex addSubview:backdrop];break;
        }
        native=KGLTreeSnapshot(s.window);NSDictionary *backdropNative=KGLSnapshot(backdrop);
        // Immediate means removal on the next explicit production evaluation;
        // UIKit setters do not pretend to synthesize hooks or touch dispatch.
        NGApply(s.host);CHECK(!KGLState(s.host) && !state.root.superlayer && KGLRoots(s.host)==0);
        [s.host layoutSubviews];KGLPumpFor(0.02);
        CHECK([native isEqual:KGLTreeSnapshot(s.window)] && [backdropNative isEqual:KGLSnapshot(backdrop)]);
        KGLRelease();KGLUntil(^BOOL{return !state.inFlight;});KGLPumpFor(0.02);
        CHECK(!KGLState(s.host) && KGLRoots(s.host)==0 && !state.root.superlayer && probe.writes==0);
        CHECK([native isEqual:KGLTreeSnapshot(s.window)]);[probe stop];
        s.container.hidden=NO;s.host.hidden=NO;s.window.hidden=NO;
        s.container.alpha=1;s.host.alpha=1;s.window.alpha=1;s.window.bounds=CGRectMake(0,0,400,900);
        backdrop.hidden=NO;backdrop.alpha=1;[complex removeFromSuperview];
        if(backdrop.superview!=s.host)[s.host addSubview:backdrop];
        backdrop.frame=CGRectMake(0,600,400,300);[backdrop layoutSubviews];KGLReady(s.host);
        CHECK(CGRectEqualToRect(KGLState(s.host).root.frame,CGRectMake(0,600,400,300)));
    }
    // A shallow verified UIKBBackdropView must stay active even when a deep
    // keycap/candidate subtree exceeds 256 views.
    {
        UIView *keytree=[UIView new];[s.host addSubview:keytree];
        for(int j=0;j<300;j++)[keytree addSubview:[UIView new]];
        [backdrop layoutSubviews];KGLPumpFor(0.02);
        CHECK(KGLState(s.host)!=nil && KGLRoots(s.host)==1);
        CHECK(CGRectEqualToRect(KGLState(s.host).root.frame,CGRectMake(0,600,400,300)));
        [keytree removeFromSuperview];
    }
    // Both hide notifications must gate layout, discovery and preference refresh
    // while native background geometry is deliberately left visible/stale.
    NSArray *hides=@[UIKeyboardWillHideNotification,UIKeyboardDidHideNotification];
    NSArray *shows=@[UIKeyboardWillShowNotification,UIKeyboardDidShowNotification];
    for(NSUInteger i=0;i<hides.count;i++){
        state=KGLState(s.host);KGLProbe *probe=[[KGLProbe alloc] initWithState:state];probe.rejectWrites=YES;
        KGLControl(KGLNoFailure,YES);backdrop.frame=CGRectMake(0,570,400,320+i);
        [backdrop layoutSubviews];KGLUntil(^BOOL{return KGLIsBlocked();});native=KGLTreeSnapshot(s.window);
        [NSNotificationCenter.defaultCenter postNotificationName:hides[i] object:nil];
        CHECK(!KGLState(s.host) && !state.root.superlayer && KGLRoots(s.host)==0);
        [s.host layoutSubviews];[backdrop layoutSubviews];
        NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
        KGLPumpFor(0.03);CHECK(!KGLState(s.host) && KGLRoots(s.host)==0);
        KGLRelease();KGLUntil(^BOOL{return !state.inFlight;});KGLPumpFor(0.02);
        CHECK(probe.writes==0 && !KGLState(s.host) && KGLRoots(s.host)==0);
        CHECK([native isEqual:KGLTreeSnapshot(s.window)]);[probe stop];
        backdrop.frame=CGRectMake(0,600,400,300);
        [NSNotificationCenter.defaultCenter postNotificationName:shows[i] object:nil];KGLReady(s.host);
        CHECK(CGRectEqualToRect(KGLState(s.host).root.frame,CGRectMake(0,600,400,300)));
    }
    CHECK(KGLHookCount==8);
    puts("PASS fullscreen: verified bottom region only; hidden/offscreen/fullscreen/complex backgrounds rejected; stale workers and hide-gated refresh cannot resurrect; native views/mask/radius/input unchanged");
}
static void KGLTestHooks(void) {
    CHECK(KGLHookCount==8);
    SEL selectors[]={@selector(layoutSubviews),@selector(didMoveToWindow),@selector(didMoveToSuperview),@selector(traitCollectionDidChange:)};
    Class classes[]={UIInputSetHostView.class,UIKBBackdropView.class};
    IMP saved[2][4];for(int i=0;i<2;i++)for(int j=0;j<4;j++)saved[i][j]=method_getImplementation(class_getInstanceMethod(classes[i],selectors[j]));
    for(int i=0;i<20;i++)NGInstallBackdropHook();CHECK(KGLHookCount==8);
    for(int i=0;i<2;i++)for(int j=0;j<4;j++){
        CHECK(KGLHookClasses[i*4+j]==classes[i] && sel_isEqual(KGLHookSelectors[i*4+j],selectors[j]));
        CHECK(saved[i][j]==method_getImplementation(class_getInstanceMethod(classes[i],selectors[j])));
    }
    CHECK((IMP)NGOriginalLayout[0]==(IMP)NGOriginalLayout[1]);
    CHECK((IMP)NGOriginalTrait[0]==(IMP)NGOriginalTrait[1]);
    for(Class cls in @[UIView.class,UIInputSetHostView.class,UIKBBackdropView.class]){
        UIView *v=[cls new];for(int i=0;i<12;i++){[v layoutSubviews];[v didMoveToWindow];[v didMoveToSuperview];[v traitCollectionDidChange:nil];}
        CHECK(v.ngLayoutCalls==12 && v.ngWindowCalls==12 && v.ngParentCalls==12 && v.ngTraitCalls==12);
    }
    CHECK(!NGHasVoidMethod(UIView.class,@selector(description),NO));
    puts("PASS hooks: exported installer exercised, 8 class-local slots, inherited originals once, repeated installation no recursion");
}
static void KGLSetStyle(KGLScene *s,BOOL dark,BOOL backdropEvent) {
    UITraitCollection *previous=s.host.traitCollection;s.host.traitCollection=KGLTraits(dark);
    if(backdropEvent)[s.backdrops[0] traitCollectionDidChange:previous];else [s.host traitCollectionDidChange:previous];
}
static void KGLTestTraits(void) {
    KGLScene *s=KGLNewScene();KGLReady(s.host);NGKeyboardEdgeState *state=KGLState(s.host);
    id oldShade=state.shade.contents,oldGlow=state.glow.contents;uint64_t light=KGLHash((__bridge CGImageRef)oldGlow);
    NSUInteger layouts=s.host.ngLayoutCalls+s.backdrops[0].ngLayoutCalls;
    KGLProbe *probe=[[KGLProbe alloc] initWithState:state];
    KGLControl(KGLNoFailure,YES);KGLSetStyle(s,YES,YES);KGLUntil(^BOOL{return KGLIsBlocked();});
    CHECK(state.shade.contents==oldShade && state.glow.contents==oldGlow);CHECK(probe.writes==0);
    KGLRelease();KGLReady(s.host);CHECK([state.appliedKey[4] boolValue]);
    CHECK(KGLHash((__bridge CGImageRef)state.glow.contents)!=light);KGLCheckPixels(s.host);
    KGLSetStyle(s,NO,NO);CHECK(state.shade.contents && state.glow.contents);KGLReady(s.host);
    CHECK(![state.appliedKey[4] boolValue]);CHECK(KGLHash((__bridge CGImageRef)state.glow.contents)==light);
    CHECK(probe.writes==4);CHECK(layouts==s.host.ngLayoutCalls+s.backdrops[0].ngLayoutCalls);
    [probe stop];puts("PASS traits: Light-Dark-Light via both trait wrappers, no layout, old complete pair retained until replacement");
}
static void KGLTestStale(BOOL color) {
    KGLScene *s=KGLNewScene();KGLReady(s.host);NGKeyboardEdgeState *state=KGLState(s.host);
    id old=state.shade.contents;KGLProbe *probe=[[KGLProbe alloc] initWithState:state];probe.expectedWidth=197;
    NSUInteger starts=KGLStartCount();KGLControl(KGLNoFailure,YES);
    if(color)KGLSetStyle(s,YES,YES);else {KGLResizeHost(s,CGRectMake(3,5,181,93));[s.host layoutSubviews];}
    KGLUntil(^BOOL{return KGLIsBlocked();});
    // No second worker can enter while the first holds the real serial queue.
    KGLResizeHost(s,CGRectMake(-6,7,191,101));s.host.traitCollection=KGLTraits(NO);
    if(color)[s.backdrops[1] traitCollectionDidChange:KGLTraits(YES)];
    // The size-only case intentionally sends no layout/event for its final size.
    KGLPumpFor(0.03);CHECK(KGLStartCount()==starts+1);CHECK(state.shade.contents==old);
    KGLRelease();KGLReady(s.host);CHECK([state.appliedKey[0] doubleValue]==191);
    CHECK([state.appliedKey[1] doubleValue]==101 && ![state.appliedKey[4] boolValue]);
    CHECK(KGLStartCount()==starts+2);CHECK(probe.writes==2);KGLCheckPixels(s.host);[probe stop];
    puts("PASS stale: obsolete in-flight color/size never published; completion re-reads latest bounds and traits");
}
static void KGLTestLifecycle(void) {
    KGLScene *s=KGLNewScene();KGLReady(s.host);NGKeyboardEdgeState *state=KGLState(s.host);
    [state.root removeFromSuperlayer];[s.backdrops[0] layoutSubviews];
    KGLUntil(^BOOL{return state.root.superlayer==s.host.layer;});CHECK(KGLState(s.host)==state && KGLRoots(s.host)==1);
    CALayer *native=[CALayer layer];[s.host.layer addSublayer:native];[s.host layoutSubviews];
    KGLUntil(^BOOL{return s.host.layer.sublayers.lastObject==state.root;});CHECK([KGLNativeLayers(s.host) lastObject]==native);
    // Old worker completion must not resurrect a detached/disassociated state.
    KGLControl(KGLNoFailure,YES);KGLResizeHost(s,CGRectMake(0,0,197,103));[s.host layoutSubviews];
    KGLUntil(^BOOL{return KGLIsBlocked();});[s.host removeFromSuperview];
    CHECK(!KGLState(s.host) && !state.root.superlayer && ![NGHosts containsObject:s.host]);
    UIView *other=[UIView new];[s.window addSubview:other];[other addSubview:s.host];
    KGLPumpFor(0.02);CHECK(KGLState(s.host)!=state);KGLRelease();KGLReady(s.host);
    CHECK(!state.root.superlayer && KGLRoots(s.host)==1);
    // A recycled observer refreshes its old owner and binds only to its new one.
    UIInputSetHostView *second=[[UIInputSetHostView alloc] initWithFrame:CGRectMake(0,0,137,67)];
    second.traitCollection=KGLTraits(NO);[s.container addSubview:second];
    [second addSubview:s.backdrops[0]];KGLReady(second);KGLReady(s.host);
    NGKeyboardOwnerLink *link=objc_getAssociatedObject(s.backdrops[0],NGOwnerLinkKey);
    CHECK(link.host==second && !KGLState(s.backdrops[0]));CHECK(KGLRoots(second)==1 && KGLRoots(s.host)==1);
    KGLPreferences[@"KeyboardGlassEnabled"]=@NO;NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    KGLUntil(^BOOL{return !KGLState(s.host) && !KGLState(second);});
    CHECK(KGLRoots(s.host)==0 && KGLRoots(second)==0);
    CHECK(!s.host.layer.mask && s.host.layer.cornerRadius==23);
    CHECK(!second.layer.mask && second.layer.cornerRadius==0);
    KGLPreferences[@"KeyboardGlassEnabled"]=@YES;
    [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
    KGLReady(s.host);KGLReady(second);CHECK(KGLHookCount==8);CHECK(KGLRoots(s.host)==1 && KGLRoots(second)==1);
    KGLCheckPixels(s.host);puts("PASS lifecycle: root reattach/z-order, off-window stale completion, parent/observer migration, disable-enable discovery");
}
static void KGLTestWeakOwner(void) {
    KGLScene *s;__weak UIView *gone;__weak NGKeyboardEdgeState *goneState;NGKeyboardOwnerLink *link;
    @autoreleasepool {
        s=KGLNewScene();KGLReady(s.host);gone=s.host;goneState=KGLState(s.host);
        link=objc_getAssociatedObject(s.backdrops[0],NGOwnerLinkKey);CHECK(link.host==s.host);
        [s.host ngDetachWithoutCallbacks];s.host=nil;
    }
    KGLUntil(^BOOL{return !gone && !goneState;});CHECK(!link.host);
    s.host=[[UIInputSetHostView alloc] initWithFrame:CGRectMake(0,0,151,71)];s.host.traitCollection=KGLTraits(NO);
    [s.container addSubview:s.host];[s.host addSubview:s.backdrops[0]];KGLReady(s.host);
    CHECK(link.host==s.host && KGLRoots(s.host)==1 && !KGLState(s.backdrops[0]));
    puts("PASS weak-owner: native teardown without notification zeroes owner/state; surviving observer migrates safely");
}
static void KGLTestInputModeIsolation(void) {
    KGLScene *s=KGLNewScene();KGLReady(s.host);NGKeyboardEdgeState *state=KGLState(s.host);
    CHECK(NGSystemKeyboardMode() && KGLRoots(s.host)==1 && KGLHookCount==8);
    KGLFixtureMode *mode=(id)UIKeyboardInputModeController.sharedInputModeController.currentInputMode;
    NSUInteger callbacks=KGLNotificationCallbackCount(),starts=KGLStartCount();
    KGLControl(KGLNoFailure,YES);KGLResizeHost(s,CGRectMake(0,0,197,103));[s.host layoutSubviews];
    KGLUntil(^BOOL{return KGLIsBlocked();});CHECK(KGLStartCount()==starts+1);
    mode.extensionMode=YES;
    [NSNotificationCenter.defaultCenter postNotificationName:UITextInputCurrentInputModeDidChangeNotification object:nil];
    CHECK(KGLNotificationCallbackCount()==callbacks+1 && NGInputModeChanging);
    CHECK(!KGLState(s.host) && !state.root.superlayer && KGLRoots(s.host)==0);
    // Every ordinary rediscovery route remains gated while the third-party
    // provider is active, including a completion from the already-running worker.
    [s.host layoutSubviews];NGPreferenceChanged(NULL,NULL,NULL,NULL,NULL);
    [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillShowNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardDidShowNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillHideNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardDidHideNotification object:nil];
    // Clear the independent hide gate while third-party mode remains active.
    // Show must not bypass mode isolation or revive an owned root.
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillShowNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardDidShowNotification object:nil];
    KGLPumpFor(0.04);CHECK(!NGInputModeChanging && !NGKeyboardHiding && !KGLState(s.host) && KGLRoots(s.host)==0);
    CHECK(KGLHookCount==8);KGLRelease();KGLUntil(^BOOL{return !state.inFlight;});KGLPumpFor(0.02);
    CHECK(!state.root.superlayer && !KGLState(s.host) && KGLRoots(s.host)==0);

    callbacks=KGLNotificationCallbackCount();mode.extensionMode=NO;
    [NSNotificationCenter.defaultCenter postNotificationName:UITextInputCurrentInputModeDidChangeNotification object:nil];
    CHECK(KGLNotificationCallbackCount()==callbacks+1 && NGInputModeChanging);
    KGLUntil(^BOOL{return !NGInputModeChanging && KGLState(s.host)!=nil;});
    KGLReady(s.host);CHECK(KGLRoots(s.host)==1 && KGLHookCount==8);
    puts("PASS input-mode-isolation: synchronous detach; worker, layout, prefs and app/keyboard notifications cannot restore third-party root; system mode returns one root without rehooking");
}
static void KGLTestModeFailClosed(void) {
    KGLScene *s=KGLNewScene();KGLReady(s.host);CHECK(KGLRoots(s.host)==1);
    UIKeyboardInputModeController *controller=UIKeyboardInputModeController.sharedInputModeController;
    id values[]={NSNull.null,[KGLInvalidFixtureMode new],[KGLThrowingFixtureMode new]};
    const char *labels[]={"nil mode","invalid return ABI","throwing mode getter"};
    for(NSUInteger i=0;i<3;i++){
        controller.currentInputMode=values[i]==NSNull.null?nil:values[i];
        CHECK(!NGSystemKeyboardMode());[s.host layoutSubviews];
        CHECK(!KGLState(s.host) && KGLRoots(s.host)==0);
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
        [s.host layoutSubviews];KGLPumpFor(0.02);
        CHECK(!KGLState(s.host) && KGLRoots(s.host)==0 && KGLHookCount==8);
        (void)labels[i];
    }
    controller.currentInputMode=[KGLFixtureMode new];
    [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
    KGLReady(s.host);CHECK(KGLRoots(s.host)==1 && KGLHookCount==8);
    puts("PASS mode-fail-closed: nil object, wrong BOOL ABI and thrown getter stay isolated; valid mode recovers one root");
}
static void KGLTestProcessScope(void) {
    KGLFixtureBundle *bundle=[KGLFixtureBundle new];bundle.testIdentifier=@"com.example.app";
    bundle.testPath=@"/Fixture/Host.app";bundle.testInfo=@{};
    CHECK(NGAllowsApplicationHooksForBundle(bundle));
    bundle.testPath=@"/Fixture/Keyboard.appex";CHECK(!NGAllowsApplicationHooksForBundle(bundle));
    bundle.testPath=@"/Fixture/Host.app";bundle.testInfo=@{@"NSExtension":@{}};
    CHECK(!NGAllowsApplicationHooksForBundle(bundle));
    bundle.testInfo=@{};bundle.testIdentifier=@"com.tencent.wetype";
    CHECK(!NGAllowsApplicationHooksForBundle(bundle));
    bundle.testIdentifier=@"com.tencent.wetype.keyboard";
    CHECK(!NGAllowsApplicationHooksForBundle(bundle));
    bundle.testIdentifier=@"com.tencent.mm";CHECK(NGAllowsApplicationHooksForBundle(bundle));
    CHECK(!NGAllowsApplicationHooksForBundle(nil) && NGAllowsApplicationHooks());
    puts("PASS process-scope: .appex path and NSExtension rejected; WeType base/suffix rejected; ordinary WeChat allowed");
}
static void KGLTestExtensionProcess(void) {
    NSBundle *bundle=NSBundle.mainBundle;KGLPumpFor(0.05);
    CHECK([bundle.bundlePath.pathExtension.lowercaseString isEqualToString:@"appex"]);
    CHECK([bundle.infoDictionary[@"NSExtension"] isKindOfClass:NSDictionary.class]);
    CHECK(!NGAllowsApplicationHooks() && KGLHookCount==0);
    CHECK(KGLDarwinObserverCount()==0 && KGLNotificationObserverCount()==0);
    CHECK(KGLNotificationCallbackCount()==0);
    puts("PASS extension-process: extension constructor exits before hooks and all observers are registered");
}
static void KGLTestThirdpartyStart(void) {
    KGLPumpFor(0.03);
    CHECK(!NGSystemKeyboardMode() && KGLHookCount==0);
    CHECK(KGLNotificationObserverCount()==8 && KGLDarwinObserverCount()==1);
    KGLScene *s=KGLNewScene();CHECK(KGLRoots(s.host)==0);
    KGLFixtureMode *mode=(id)UIKeyboardInputModeController.sharedInputModeController.currentInputMode;
    mode.extensionMode=NO;NSUInteger callbacks=KGLNotificationCallbackCount();
    [NSNotificationCenter.defaultCenter postNotificationName:UITextInputCurrentInputModeDidChangeNotification object:nil];
    CHECK(KGLNotificationCallbackCount()==callbacks+1 && NGInputModeChanging && KGLHookCount==0);
    KGLUntil(^BOOL{return !NGInputModeChanging && KGLHookCount==8;});
    KGLReady(s.host);CHECK(NGSystemKeyboardMode() && KGLRoots(s.host)==1 && KGLHookCount==8);
    puts("PASS thirdparty-start: constructor installs zero hooks in extension mode; notification to system mode installs exactly eight once");
}
static void KGLTestFailure(KGLFailure mode) {
    KGLScene *s=KGLNewScene();KGLReady(s.host);NGKeyboardEdgeState *state=KGLState(s.host);
    id oldShade=state.shade.contents,oldGlow=state.glow.contents;
    KGLProbe *probe=[[KGLProbe alloc] initWithState:state];probe.rejectWrites=YES;
    NSUInteger starts=KGLStartCount();KGLControl(mode,NO);KGLResizeHost(s,CGRectMake(0,0,199,107));[s.backdrops[0] layoutSubviews];
    KGLUntil(^BOOL{return state.failures==3 && !state.inFlight;});CHECK(KGLStartCount()==starts+3);
    CHECK(state.shade.contents==oldShade && state.glow.contents==oldGlow && probe.writes==0);
    // Cooldown expiry alone must not cause another automatic attempt.
    KGLPumpFor(1.15);CHECK(KGLStartCount()==starts+3);CHECK(state.failures==3 && !state.inFlight);
    CHECK(state.shade.contents==oldShade && state.glow.contents==oldGlow);
    [KGLCondition lock];NSUInteger failures=(mode==KGLAllocFirst || mode==KGLAllocSecond)?KGLAllocationFailures:KGLImageFailures;[KGLCondition unlock];
    CHECK(failures==3);KGLControl(KGLNoFailure,NO);probe.rejectWrites=NO;probe.expectedWidth=205;
    [s.host layoutSubviews];KGLReady(s.host);CHECK(KGLStartCount()==starts+4);
    CHECK(state.failures==0 && state.retryAfter==0 && probe.writes==2);KGLCheckPixels(s.host);[probe stop];
    puts("PASS failure: actual calloc/CGImage-pair failure branch, exactly 3 attempts, old pair stays, later event recovers same key");
}
int main(int argc,const char **argv) {
    @autoreleasepool {
        CHECK(argc==2 && NSThread.isMainThread);
        KGLPreferences=[@{@"KeyboardGlassEnabled":@YES,@"EdgeBrightnessPercent":@100,@"EdgeThicknessPercent":@50} mutableCopy];
        // The real constructor now defers installation to the main queue.
        // Pump it rather than installing hooks ourselves or requiring sync init.
        KGLInitGate();
        NSString *name=[NSString stringWithUTF8String:argv[1]];
        if([name isEqual:@"extension-process"]){KGLPumpFor(0.05);CHECK(KGLHookCount==0);}
        else if([name isEqual:@"thirdparty-start"]){KGLPumpFor(0.03);CHECK(KGLHookCount==0);}
        else KGLUntil(^BOOL{return KGLHookCount==8;});
        if([name isEqual:@"ownership"])KGLTestOwnership();
        else if([name isEqual:@"contour"])KGLTestContour();
        else if([name isEqual:@"fullscreen"])KGLTestFullscreen();
        else if([name isEqual:@"hooks"])KGLTestHooks();
        else if([name isEqual:@"traits"])KGLTestTraits();
        else if([name isEqual:@"stale-color"])KGLTestStale(YES);
        else if([name isEqual:@"stale-size"])KGLTestStale(NO);
        else if([name isEqual:@"lifecycle"])KGLTestLifecycle();
        else if([name isEqual:@"weak-owner"])KGLTestWeakOwner();
        else if([name isEqual:@"input-mode-isolation"])KGLTestInputModeIsolation();
        else if([name isEqual:@"mode-fail-closed"])KGLTestModeFailClosed();
        else if([name isEqual:@"process-scope"])KGLTestProcessScope();
        else if([name isEqual:@"extension-process"])KGLTestExtensionProcess();
        else if([name isEqual:@"thirdparty-start"])KGLTestThirdpartyStart();
        else if([name isEqual:@"failure-alloc-first"])KGLTestFailure(KGLAllocFirst);
        else if([name isEqual:@"failure-alloc-second"])KGLTestFailure(KGLAllocSecond);
        else if([name isEqual:@"failure-image-first"])KGLTestFailure(KGLImageFirst);
        else if([name isEqual:@"failure-image-second"])KGLTestFailure(KGLImageSecond);
        else {fprintf(stderr,"Unknown case: %s\n",argv[1]);return 2;}
    }
    return 0;
}
