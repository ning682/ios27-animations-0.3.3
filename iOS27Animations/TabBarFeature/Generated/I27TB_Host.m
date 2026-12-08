#import "I27TB_Host.h"
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>
#import <limits.h>
#import <stdlib.h>
#import <string.h>

// The implementation lives in Swift; this narrow ObjC interface avoids importing a
// generated Swift header into the bridging header's own module.
@interface I27TBSystemTabsBridge : NSObject
+ (void)update:(UITabBar *)bar;
+ (void)detach:(UITabBar *)bar;
+ (void)suspend:(UITabBar *)bar;
+ (void)wakePresentation:(UITabBar *)bar;
+ (BOOL)usesOverlay:(UITabBar *)bar;
+ (UIView * _Nullable)overlayForHitTest:(UITabBar *)bar;
@end

// Keep declarations before every static function (including upstream helpers).
static UIView *I27TBHit(UITabBar *bar, SEL cmd, CGPoint pt, UIEvent *event);
static BOOL I27TBInstallHit(Class cls);
static UIControlEvents I27TBActivationEvent(UIControl *control);
static Class I27TBTabBarButtonClass(void);
static BOOL I27TBTabClassNameIgnored(const char *cname);
static UIImage *I27TBTabImageFromLayer(CALayer *layer, CGFloat scale);
static UIImage *I27TBTabSnapshotIconView(UIView *view, CGFloat scale);
static UIImage *I27TBTabExtractImageFromSubtree(UIView *root, CGFloat maxSlotWidth, CGFloat scale, BOOL allowSnapshot);
static NSArray<UIView *> *I27TBValidatedControls(UITabBar *bar, NSMutableArray<UIView *> *controls, NSUInteger count);
static BOOL I27TBIsBaseBar(UITabBar *bar);
static void I27TB_NGLayout(UITabBar *bar, SEL cmd);
static void I27TBWindow(UITabBar *bar, SEL cmd);
static void I27TBSelected(UITabBar *bar, SEL cmd, UITabBarItem *item);
static void I27TBSuperview(UITabBar *bar, SEL cmd);
static void I27TBCenter(UITabBar *bar, SEL cmd, CGPoint center);
static void I27TBBounds(UITabBar *bar, SEL cmd, CGRect bounds);
static void I27TBHidden(UITabBar *bar, SEL cmd, BOOL hidden);
static void I27TBAlpha(UITabBar *bar, SEL cmd, CGFloat alpha);
static void I27TBTransform(UITabBar *bar, SEL cmd, CGAffineTransform transform);
static void I27TBUserInteraction(UITabBar *bar, SEL cmd, BOOL enabled);
static void I27TBInstall(Class cls, SEL sel, IMP replacement, IMP *original, unsigned nargs);
static void I27TBInstallArg(Class cls, SEL sel, IMP replacement, IMP *original, const char *argEncoding);
static void I27TBInstallAll(void);

static char I27TBResourceAnchor;

typedef UIView *(*I27TBHitIMP)(UITabBar *, SEL, CGPoint, UIEvent *);
static I27TBHitIMP I27TBOrigHit;

static UIView *I27TBHit(UITabBar *bar, SEL cmd, CGPoint pt, UIEvent *event) {
    if (NSThread.isMainThread && I27TBIsEnabled() && !I27TBSystemTabIsCapturing() &&
        [bar isKindOfClass:UITabBar.class] &&
        [I27TBSystemTabsBridge usesOverlay:bar]) {
        if (!bar.hidden && bar.alpha > 0.01 && bar.userInteractionEnabled &&
            CGRectContainsPoint(CGRectInset(bar.bounds, -4.0, -16.0), pt)) {
            UIView *overlay = [I27TBSystemTabsBridge overlayForHitTest:bar];
            if (overlay && overlay.window == bar.window) {
                CGPoint mapped = [bar convertPoint:pt toView:overlay];
                if ([overlay pointInside:mapped withEvent:event]) {
                    UIView *hit = [overlay hitTest:mapped withEvent:event];
                    if (hit) return hit;
                }
            }
        }
        return nil;
    }
    return I27TBOrigHit(bar, cmd, pt, event);
}

static BOOL I27TBInstallHit(Class cls) {
    if (I27TBOrigHit) return YES;
    SEL sel = @selector(hitTest:withEvent:);
    Method method = class_getInstanceMethod(cls, sel);
    if (!method || method_getNumberOfArguments(method) != 4) return NO;
    char ret[8] = {0}, point[64] = {0}, event[8] = {0};
    method_getReturnType(method, ret, sizeof(ret));
    method_getArgumentType(method, 2, point, sizeof(point));
    method_getArgumentType(method, 3, event, sizeof(event));
    if (ret[0] != '@' || strcmp(point, @encode(CGPoint)) || event[0] != '@') return NO;
    I27TBHitIMP orig = (I27TBHitIMP)method_getImplementation(method);
    if (!orig || orig == I27TBHit) return I27TBOrigHit != NULL;
    I27TBOrigHit = orig;
    if (!class_addMethod(cls, sel, (IMP)I27TBHit, method_getTypeEncoding(method))) {
        I27TBOrigHit = (I27TBHitIMP)method_setImplementation(method, (IMP)I27TBHit);
    }
    return YES;
}

static NSUInteger I27TBTabCaptureDepth;
void I27TBSystemTabCaptureBegin(void) { I27TBTabCaptureDepth++; }
void I27TBSystemTabCaptureEnd(void) {
    if (I27TBTabCaptureDepth && --I27TBTabCaptureDepth == 0) I27TBReconcileAfterCapture();
}
BOOL I27TBSystemTabIsCapturing(void) { return I27TBTabCaptureDepth != 0; }

static const UIControlEvents I27TBNGPrimary = UIControlEventPrimaryActionTriggered;
static UIControlEvents I27TBActivationEvent(UIControl *control) {
    UIControlEvents events = control.allControlEvents;
    if (events & I27TBNGPrimary) return I27TBNGPrimary;
    if (events & UIControlEventTouchUpInside) return UIControlEventTouchUpInside;
    return 0;
}

static Class I27TBTabBarButtonClass(void) {
    static Class cached;
    if (!cached) cached = NSClassFromString(@"UITabBarButton");
    return cached;
}

void I27TBSystemTabNote(NSString *reason, UITabBar *bar) {
    static NSMutableDictionary<NSString *, NSNumber *> *counts;
    static dispatch_queue_t logQueue;
    static dispatch_once_t queueOnce;
    if (!NSThread.isMainThread) return;
    if (!counts) counts = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%@/%@", reason, bar ? NSStringFromClass(object_getClass(bar)) : @"process"];
    NSInteger count = [counts[key] integerValue];
    if (count >= 8) return;
    counts[key] = @(count + 1);
    NSString *line = [NSString stringWithFormat:@"%@ %@ bars=%lu selected=%@ view=%.0fx%.0f\n", [NSDate date], key, (unsigned long)bar.items.count, bar.selectedItem ? @"yes" : @"no", bar.bounds.size.width, bar.bounds.size.height];
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/TheseusSystemTabs.log"];
    dispatch_once(&queueOnce, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        logQueue = dispatch_queue_create("com.ning.ios27anims.tabbar.log", attr);
    });
    dispatch_async(logQueue, ^{
        @autoreleasepool {
            NSFileManager *fm = NSFileManager.defaultManager;
            [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:nil attributes:nil];
            NSFileHandle *fd = [NSFileHandle fileHandleForWritingAtPath:path];
            @try { [fd seekToEndOfFile]; [fd writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; } @catch (NSException *e) { (void)e; }
            [fd closeFile];
        }
    });
}

static NSArray<UIView *> *I27TBValidatedControls(UITabBar *bar, NSMutableArray<UIView *> *controls, NSUInteger count) {
    if (controls.count != count) return nil;
    [controls sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = [a convertPoint:CGPointMake(CGRectGetMidX(a.bounds), CGRectGetMidY(a.bounds)) toView:bar].x;
        CGFloat bx = [b convertPoint:CGPointMake(CGRectGetMidX(b.bounds), CGRectGetMidY(b.bounds)) toView:bar].x;
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];
    if (bar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) {
        controls = [[controls.reverseObjectEnumerator allObjects] mutableCopy];
    }
    CGFloat last = NAN;
    for (UIView *control in controls) {
        CGRect frame = [control convertRect:control.bounds toView:bar];
        CGFloat center = CGRectGetMidX(frame);
        if (!isfinite(center) || frame.size.width < 20 || !CGRectContainsPoint(bar.bounds, CGPointMake(center, CGRectGetMidY(frame))) || (isfinite(last) && fabs(last-center) < 15)) return nil;
        last = center;
    }
    return controls;
}

NSArray<UIView *> *I27TBSystemTabControls(UITabBar *bar, NSInteger expectedCount) {
    if (expectedCount < 2 || expectedCount > 5 || !bar.window) return nil;
    NSUInteger count = (NSUInteger)expectedCount;

    // Only UIKit-generated tab buttons qualify; custom bars remain untouched.
    Class button = I27TBTabBarButtonClass();
    if (!button) return nil;
    NSMutableArray<UIView *> *controls = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<UIView *> *queue = [bar.subviews mutableCopy];
    for (NSUInteger index = 0; index < queue.count && index < 128; index++) {
        UIView *view = queue[index];
        if (view.hidden) continue;
        if ([view isKindOfClass:button] && [view isKindOfClass:UIControl.class]) {
            if (CGRectIsEmpty(view.bounds)) return nil;
            [controls addObject:view];
        } else {
            [queue addObjectsFromArray:view.subviews];
        }
        if (queue.count > 128 || controls.count > count) return nil;
    }
    return I27TBValidatedControls(bar, controls, count);
}

NSString *I27TBSystemTabButtonTitle(UIView *control, NSString *badgeValue) {
    // Do not use badge text or a full accessibility utterance as a visible title.
    NSMutableArray<UIView *> *queue = [control.subviews mutableCopy];
    NSString *title = nil;
    for (NSUInteger i = 0; i < queue.count && i < 32; ++i) {
        UIView *view = queue[i];
        const char *cname = class_getName([view class]);
        if (cname && strcasestr(cname, "badge") != NULL) continue;
        if ([view isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)view;
            NSString *text = [label.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (text.length > 0 && ![text isEqualToString:badgeValue] && (!view.hidden || title == nil)) {
                if (!view.hidden) return text;
                title = text;
            }
        }
        if (queue.count + view.subviews.count <= 32) [queue addObjectsFromArray:view.subviews];
    }
    return title;
}

static char I27TBTabImageVisibleKey;

static BOOL I27TBTabClassNameIgnored(const char *cname) {
    if (!cname) return NO;
    return strcasestr(cname, "badge") != NULL ||
           strcasestr(cname, "reddot") != NULL ||
           strcasestr(cname, "background") != NULL ||
           strcasestr(cname, "backdrop") != NULL ||
           strcasestr(cname, "separator") != NULL ||
           strcasestr(cname, "divider") != NULL ||
           strcasestr(cname, "shadow") != NULL ||
           strcasestr(cname, "theseus") != NULL;
}

BOOL I27TBSystemTabImageIsVisible(UIImage *image) {
    if (!image) return NO;
    CGSize size = image.size;
    if (!isfinite(size.width) || !isfinite(size.height) || size.width < 1.0 || size.height < 1.0) return NO;
    if (@available(iOS 13.0, *)) {
        if (image.symbolImage) return YES;
    }
    NSNumber *cached = objc_getAssociatedObject(image, &I27TBTabImageVisibleKey);
    if (cached != nil) return cached.boolValue;
    uint8_t alpha[16 * 16] = {0};
    CGContextRef ctx = CGBitmapContextCreate(alpha, 16, 16, 8, 16, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    BOOL visible = YES;
    if (ctx) {
        CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
        CGImageRef cg = image.CGImage;
        if (cg) {
            CGContextDrawImage(ctx, CGRectMake(0, 0, 16, 16), cg);
        } else {
            UIGraphicsPushContext(ctx);
            CGContextTranslateCTM(ctx, 0, 16);
            CGContextScaleCTM(ctx, 1, -1);
            [image drawInRect:CGRectMake(0, 0, 16, 16)];
            UIGraphicsPopContext();
        }
        CGContextRelease(ctx);
        visible = NO;
        for (NSUInteger i = 0; i < sizeof(alpha); ++i) {
            if (alpha[i] > 0) { visible = YES; break; }
        }
    }
    objc_setAssociatedObject(image, &I27TBTabImageVisibleKey, @(visible), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return visible;
}

static UIImage *I27TBTabImageFromLayer(CALayer *layer, CGFloat scale) {
    id contents = layer.contents;
    if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) return nil;
    CGImageRef cg = (__bridge CGImageRef)contents;
    CGFloat s = (isfinite(scale) && scale > 0) ? scale : 2.0;
    CGFloat w = (CGFloat)CGImageGetWidth(cg) / s;
    CGFloat h = (CGFloat)CGImageGetHeight(cg) / s;
    if (w < 4.0 || h < 4.0 || w > 128.0 || h > 128.0) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg scale:s orientation:UIImageOrientationUp];
    return I27TBSystemTabImageIsVisible(img) ? img : nil;
}

static UIImage *I27TBTabSnapshotIconView(UIView *view, CGFloat scale) {
    CGRect bounds = view.bounds;
    if (CGRectIsEmpty(bounds) || bounds.size.width < 10.0 || bounds.size.height < 10.0 ||
        bounds.size.width > 64.0 || bounds.size.height > 64.0) return nil;
    NSMutableArray<UIView *> *hiddenSubs = [NSMutableArray array];
    for (UIView *sub in view.subviews) {
        if (sub.hidden) continue;
        const char *cname = class_getName([sub class]);
        if ([sub isKindOfClass:UILabel.class] || (cname && (strcasestr(cname, "badge") != NULL || strcasestr(cname, "reddot") != NULL))) {
            sub.hidden = YES;
            [hiddenSubs addObject:sub];
        }
    }
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    fmt.scale = (isfinite(scale) && scale > 0) ? scale : 2.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:bounds.size format:fmt];
    UIImage *snap = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [view.layer renderInContext:ctx.CGContext];
    }];
    for (UIView *sub in hiddenSubs) sub.hidden = NO;
    if (!I27TBSystemTabImageIsVisible(snap)) return nil;
    return [snap imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *I27TBTabExtractImageFromSubtree(UIView *root, CGFloat maxSlotWidth, CGFloat scale, BOOL allowSnapshot) {
    if (!root) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    UIImage *hiddenImage = nil;
    UIImage *layerImage = nil;
    UIView *vectorCandidate = nil;
    for (NSUInteger i = 0; i < queue.count && i < 64; ++i) {
        UIView *view = queue[i];
        const char *cname = class_getName([view class]);
        if (view != root && I27TBTabClassNameIgnored(cname)) continue;
        BOOL visible = !view.hidden && view.alpha > 0.01;
        CGRect vb = view.bounds;
        BOOL reasonableSize = vb.size.width <= maxSlotWidth * 1.45 && vb.size.height <= 96.0;
        if ([view isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)view;
            UIImage *image = (iv.highlighted && iv.highlightedImage) ? iv.highlightedImage : (iv.image ?: iv.highlightedImage);
            if (image && image.size.width <= 128.0 && image.size.height <= 128.0 &&
                I27TBSystemTabImageIsVisible(image)) {
                if (visible) return image;
                if (!hiddenImage) hiddenImage = image;
            }
        } else if ([view isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)view;
            UIImage *image = btn.currentImage ?: [btn imageForState:UIControlStateSelected] ?: [btn imageForState:UIControlStateNormal];
            if (image && image.size.width <= 128.0 && image.size.height <= 128.0 &&
                I27TBSystemTabImageIsVisible(image)) {
                if (visible) return image;
                if (!hiddenImage) hiddenImage = image;
            }
        } else if (visible && reasonableSize && ![view isKindOfClass:UILabel.class]) {
            if (!layerImage) {
                UIImage *cgImg = I27TBTabImageFromLayer(view.layer, scale);
                if (cgImg) layerImage = cgImg;
            }
            if (allowSnapshot && !vectorCandidate && view != root &&
                vb.size.width >= 14.0 && vb.size.height >= 14.0 &&
                vb.size.width <= 56.0 && vb.size.height <= 56.0 &&
                vb.size.width <= vb.size.height * 2.0 && vb.size.height <= vb.size.width * 2.0) {
                if (view.layer.sublayers.count > 0 || [view class] != UIView.class) {
                    vectorCandidate = view;
                }
            }
        }
        if (queue.count + view.subviews.count <= 64) [queue addObjectsFromArray:view.subviews];
    }
    if (layerImage) return layerImage;
    if (hiddenImage) return hiddenImage;
    if (allowSnapshot && vectorCandidate) {
        return I27TBTabSnapshotIconView(vectorCandidate, scale);
    }
    return nil;
}

UIImage *I27TBSystemTabButtonImage(UIView *control) {
    CGFloat scale = control.traitCollection.displayScale;
    if (!isfinite(scale) || scale <= 0) scale = UIScreen.mainScreen.scale;
    CGFloat slotW = MAX(control.bounds.size.width, 64.0);
    return I27TBTabExtractImageFromSubtree(control, slotW, scale, NO);
}

UIImage *I27TBSystemTabBarIconForTab(UITabBar *bar, UIView *control, NSInteger index, NSInteger count) {
    CGFloat scale = bar.traitCollection.displayScale;
    if (!isfinite(scale) || scale <= 0) scale = bar.window.screen.scale ?: UIScreen.mainScreen.scale;
    CGRect slot = control ? [control convertRect:control.bounds toView:bar] : CGRectZero;
    if (CGRectIsEmpty(slot) && count > 0 && bar.bounds.size.width > 0) {
        CGFloat w = bar.bounds.size.width / (CGFloat)count;
        slot = CGRectMake((CGFloat)index * w, 0, w, bar.bounds.size.height);
    }
    CGFloat slotW = MAX(slot.size.width, 64.0);
    // 1. Standard UIKit UITabBarButton image / button / layer contents.
    UIImage *direct = control ? I27TBTabExtractImageFromSubtree(control, slotW, scale, NO) : nil;
    if (direct) return direct;
    // 2. Custom UITabBar subclasses (e.g. WeChat MMTabBar) place icon views as
    // siblings of UITabBarButton directly on bar or inside a wrapper subview.
    Class buttonCls = I27TBTabBarButtonClass();
    CGFloat minX = CGRectGetMinX(slot) - 8.0;
    CGFloat maxX = CGRectGetMaxX(slot) + 8.0;
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    for (UIView *sub in bar.subviews) {
        if (sub == control || sub.hidden || sub.alpha <= 0.01) continue;
        if (buttonCls && [sub isKindOfClass:buttonCls]) continue;
        const char *cname = class_getName([sub class]);
        if (I27TBTabClassNameIgnored(cname)) continue;
        CGRect f = [sub convertRect:sub.bounds toView:bar];
        if (CGRectIsEmpty(f)) continue;
        if (f.size.width <= slotW * 1.45) {
            CGFloat cx = CGRectGetMidX(f);
            if (cx >= minX && cx <= maxX) [candidates addObject:sub];
        } else {
            // Full-width container inside custom tab bar holding per-tab item views.
            for (UIView *child in sub.subviews) {
                if (child == control || child.hidden || child.alpha <= 0.01) continue;
                if (buttonCls && [child isKindOfClass:buttonCls]) continue;
                const char *ccname = class_getName([child class]);
                if (I27TBTabClassNameIgnored(ccname)) continue;
                CGRect cf = [child convertRect:child.bounds toView:bar];
                if (CGRectIsEmpty(cf) || cf.size.width > slotW * 1.45) continue;
                CGFloat cx = CGRectGetMidX(cf);
                if (cx >= minX && cx <= maxX) [candidates addObject:child];
            }
        }
    }
    for (UIView *cand in candidates) {
        UIImage *img = I27TBTabExtractImageFromSubtree(cand, slotW, scale, NO);
        if (img) return img;
    }
    for (UIView *cand in candidates) {
        UIImage *img = I27TBTabExtractImageFromSubtree(cand, slotW, scale, YES);
        if (img) return img;
    }
    // 3. Fallback vector snapshot inside UITabBarButton itself.
    if (control) {
        return I27TBTabExtractImageFromSubtree(control, slotW, scale, YES);
    }
    return nil;
}

BOOL I27TBSystemTabControlSelected(UIView *control) {
    if (![control respondsToSelector:@selector(isSelected)]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(control, @selector(isSelected));
}

BOOL I27TBSystemTabControlEnabled(UIView *control) {
    if ([control isKindOfClass:UIControl.class]) return ((UIControl *)control).enabled;
    return YES;
}

NSInteger I27TBSystemTabSelectedIndex(UITabBar *bar, NSArray<UIView *> *controls) {
    if (bar.selectedItem && bar.items) {
        NSUInteger index = [bar.items indexOfObjectIdenticalTo:bar.selectedItem];
        if (index != NSNotFound && index < controls.count) return (NSInteger)index;
    }
    for (NSUInteger i = 0; i < controls.count; i++) {
        if (I27TBSystemTabControlSelected(controls[i])) return (NSInteger)i;
    }
    return -1;
}

BOOL I27TBActivateSystemTabControl(UITabBar *bar, UIView *control, NSInteger index) {
    if (!NSThread.isMainThread || !I27TBIsEnabled() || I27TBSystemTabIsCapturing()) return NO;
    if (!bar || !control || !control.window || !bar.window || index < 0) return NO;
    Class buttonClass = I27TBTabBarButtonClass();
    if (![control isKindOfClass:buttonClass] || ![control isKindOfClass:UIControl.class]) return NO;
    UIControl *button = (UIControl *)control;
    if (!button.enabled) return NO;
    // UIKit handles selection before dispatching its private control event.
    SEL buttonUp = NSSelectorFromString(@"_buttonUp:");
    Method method = class_getInstanceMethod(object_getClass(bar), buttonUp);
    if (method && method_getNumberOfArguments(method) == 3) {
        char ret[8] = {0}, arg[8] = {0};
        method_getReturnType(method, ret, sizeof(ret));
        method_getArgumentType(method, 2, arg, sizeof(arg));
        if (ret[0] == 'v' && arg[0] == '@') {
            ((void (*)(id, SEL, id))objc_msgSend)(bar, buttonUp, control);
            return YES;
        }
    }
    UIControlEvents nativeEvent = I27TBActivationEvent(button);
    if (nativeEvent) {
        [button sendActionsForControlEvents:nativeEvent];
        return YES;
    }
    I27TBSystemTabNote(@"no-button-action", bar);
    return NO;
}

NSString *I27TBTabResourceBundlePath(void) {
    NSString *relative = @"Library/Application Support/iOS27Animations/TabBarResources.bundle";
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    // Anchor only to this integrated image, never to 27TabBar's standalone dylib.
    Dl_info info = {0};
    if (dladdr(&I27TBResourceAnchor, &info) && info.dli_fname) {
        char resolved[PATH_MAX] = {0};
        const char *raw = realpath(info.dli_fname, resolved) ?: info.dli_fname;
        NSString *image = [NSString stringWithUTF8String:raw];
        for (NSString *suffix in @[@"/Library/MobileSubstrate/DynamicLibraries/iOS2627Anims.dylib",
                                   @"/usr/lib/TweakInject/iOS2627Anims.dylib"]) {
            if ([image hasSuffix:suffix]) {
                NSString *prefix = [image substringToIndex:image.length - suffix.length];
                [candidates addObject:[prefix stringByAppendingPathComponent:relative]];
            }
        }
        // Also accept a resources bundle staged alongside the integrated dylib.
        [candidates addObject:[image.stringByDeletingLastPathComponent
                               stringByAppendingPathComponent:@"TabBarResources.bundle"]];
    }
    // roothide's C resolver is optional; this adds no new link-time dependency.
    const char *(*resolveJBRoot)(const char *) = (const char *(*)(const char *))dlsym(RTLD_DEFAULT, "jbroot");
    if (resolveJBRoot) {
        const char *path = resolveJBRoot("/Library/Application Support/iOS27Animations/TabBarResources.bundle");
        if (path) {
            NSString *translated = [NSString stringWithUTF8String:path];
            if (translated.length) [candidates addObject:translated];
        }
    }
    [candidates addObject:[@"/var/jb" stringByAppendingPathComponent:relative]];
    [candidates addObject:[@"/" stringByAppendingPathComponent:relative]];
    for (NSString *path in candidates) {
        if ([NSFileManager.defaultManager fileExistsAtPath:
                [path stringByAppendingPathComponent:@"default.metallib"]]) return path;
    }
    return nil;
}

static BOOL I27TBIsBaseBar(UITabBar *bar) {
    return NSThread.isMainThread && I27TBIsEnabled() && !I27TBSystemTabIsCapturing() &&
           [bar isKindOfClass:UITabBar.class];
}

static void (*I27TBOrigLayout)(UITabBar *, SEL);
static void (*I27TBOrigWindow)(UITabBar *, SEL);
static void (*I27TBOrigSelected)(UITabBar *, SEL, UITabBarItem *);
static void (*I27TBOrigSuperview)(UITabBar *, SEL);
static void (*I27TBOrigCenter)(UITabBar *, SEL, CGPoint);
static void (*I27TBOrigBounds)(UITabBar *, SEL, CGRect);
static void (*I27TBOrigHidden)(UITabBar *, SEL, BOOL);
static void (*I27TBOrigAlpha)(UITabBar *, SEL, CGFloat);
static void (*I27TBOrigTransform)(UITabBar *, SEL, CGAffineTransform);
static void (*I27TBOrigUserInteraction)(UITabBar *, SEL, BOOL);

static BOOL I27TBInLayout;

static void I27TB_NGLayout(UITabBar *bar, SEL cmd) {
    I27TBOrigLayout(bar, cmd);
    if (I27TBInLayout) return;
    if (I27TBIsBaseBar(bar) && !I27TBSystemTabIsCapturing()) {
        I27TBInLayout = YES;
        I27TBSystemTabNote(@"layout", bar);
        [I27TBSystemTabsBridge update:bar];
        I27TBInLayout = NO;
    }
}

static void I27TBWindow(UITabBar *bar, SEL cmd) {
    I27TBOrigWindow(bar, cmd);
    if (I27TBIsBaseBar(bar)) {
        if (!bar.window) [I27TBSystemTabsBridge suspend:bar];
        else [I27TBSystemTabsBridge update:bar];
    }
}

static void I27TBSelected(UITabBar *bar, SEL cmd, UITabBarItem *item) {
    I27TBOrigSelected(bar, cmd, item);
    if (I27TBIsBaseBar(bar) && bar.window) [bar setNeedsLayout];
}

static void I27TBSuperview(UITabBar *bar, SEL cmd) {
    I27TBOrigSuperview(bar, cmd);
    if (!I27TBIsBaseBar(bar)) return;
    if (!bar.superview || !bar.window) [I27TBSystemTabsBridge suspend:bar];
    else [I27TBSystemTabsBridge update:bar];
}

static void I27TBCenter(UITabBar *bar, SEL cmd, CGPoint center) {
    BOOL changed = !CGPointEqualToPoint(bar.center, center);
    I27TBOrigCenter(bar, cmd, center);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge usesOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBBounds(UITabBar *bar, SEL cmd, CGRect bounds) {
    BOOL changed = !CGRectEqualToRect(bar.bounds, bounds);
    I27TBOrigBounds(bar, cmd, bounds);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge usesOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBHidden(UITabBar *bar, SEL cmd, BOOL hidden) {
    BOOL changed = bar.hidden != hidden;
    I27TBOrigHidden(bar, cmd, hidden);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge usesOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBAlpha(UITabBar *bar, SEL cmd, CGFloat alpha) {
    BOOL changed = fabs(bar.alpha - alpha) > 0.001;
    I27TBOrigAlpha(bar, cmd, alpha);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge usesOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBTransform(UITabBar *bar, SEL cmd, CGAffineTransform transform) {
    BOOL changed = !CGAffineTransformEqualToTransform(bar.transform, transform);
    I27TBOrigTransform(bar, cmd, transform);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge usesOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBUserInteraction(UITabBar *bar, SEL cmd, BOOL enabled) {
    BOOL changed = bar.userInteractionEnabled != enabled;
    I27TBOrigUserInteraction(bar, cmd, enabled);
    if (changed && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge usesOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBInstall(Class cls, SEL sel, IMP replacement, IMP *original, unsigned nargs) {
    Method method = class_getInstanceMethod(cls, sel);
    if (*original || !method || method_getNumberOfArguments(method) != nargs) return;
    char ret[8] = {0};
    method_getReturnType(method, ret, sizeof(ret));
    if (ret[0] != 'v') return;
    if (nargs == 3) {
        char arg[16] = {0};
        method_getArgumentType(method, 2, arg, sizeof(arg));
        if (arg[0] != '@') return;
    }
    IMP impl = method_getImplementation(method);
    if (!impl || impl == replacement) return;
    *original = impl;
    // Do not alter an inherited implementation on UIView.
    if (!class_addMethod(cls, sel, replacement, method_getTypeEncoding(method))) {
        *original = method_setImplementation(method, replacement);
    }
}

static void I27TBInstallArg(Class cls, SEL sel, IMP replacement, IMP *original, const char *argEncoding) {
    Method method = class_getInstanceMethod(cls, sel);
    if (*original || !method || method_getNumberOfArguments(method) != 3) return;
    char ret[8] = {0}, arg[64] = {0};
    method_getReturnType(method, ret, sizeof(ret));
    method_getArgumentType(method, 2, arg, sizeof(arg));
    if (ret[0] != 'v' || strcmp(arg, argEncoding) != 0) return;
    IMP impl = method_getImplementation(method);
    if (!impl || impl == replacement) return;
    *original = impl;
    if (!class_addMethod(cls, sel, replacement, method_getTypeEncoding(method))) {
        *original = method_setImplementation(method, replacement);
    }
}

static void I27TBInstallAll(void) {
    I27TBSystemTabNote(@"loaded-own-replacement", nil);
    Class cls = UITabBar.class;
    if (!I27TBInstallHit(cls)) { I27TBSystemTabNote(@"hit-hook-rejected", nil); return; }
    I27TBInstall(cls, @selector(layoutSubviews), (IMP)I27TB_NGLayout, (IMP *)&I27TBOrigLayout, 2);
    I27TBInstall(cls, @selector(didMoveToWindow), (IMP)I27TBWindow, (IMP *)&I27TBOrigWindow, 2);
    I27TBInstall(cls, @selector(setSelectedItem:), (IMP)I27TBSelected, (IMP *)&I27TBOrigSelected, 3);
    I27TBInstall(cls, @selector(didMoveToSuperview), (IMP)I27TBSuperview, (IMP *)&I27TBOrigSuperview, 2);
    I27TBInstallArg(cls, @selector(setCenter:), (IMP)I27TBCenter, (IMP *)&I27TBOrigCenter, @encode(CGPoint));
    I27TBInstallArg(cls, @selector(setBounds:), (IMP)I27TBBounds, (IMP *)&I27TBOrigBounds, @encode(CGRect));
    I27TBInstallArg(cls, @selector(setHidden:), (IMP)I27TBHidden, (IMP *)&I27TBOrigHidden, @encode(BOOL));
    I27TBInstallArg(cls, @selector(setAlpha:), (IMP)I27TBAlpha, (IMP *)&I27TBOrigAlpha, @encode(CGFloat));
    I27TBInstallArg(cls, @selector(setTransform:), (IMP)I27TBTransform, (IMP *)&I27TBOrigTransform, @encode(CGAffineTransform));
    I27TBInstallArg(cls, @selector(setUserInteractionEnabled:), (IMP)I27TBUserInteraction, (IMP *)&I27TBOrigUserInteraction, @encode(BOOL));
    I27TBSystemTabNote(I27TBOrigLayout ? @"own-replacement-hooks-installed" : @"layout-hook-rejected", nil);
}

void I27TBInstallHostHooks(void) {
    if (!NSThread.isMainThread || !I27TBCanInstallHooks() || I27TBSystemTabIsCapturing()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ I27TBInstallAll(); });
}
