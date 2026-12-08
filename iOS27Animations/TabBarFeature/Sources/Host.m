#import "Host.h"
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
@interface NGSystemTabsBridge : NSObject
+ (void)update:(UITabBar *)bar;
+ (void)detach:(UITabBar *)bar;
+ (void)suspend:(UITabBar *)bar;
+ (void)wakePresentation:(UITabBar *)bar;
+ (BOOL)usesOverlay:(UITabBar *)bar;
+ (BOOL)hasPresentedOverlay:(UITabBar *)bar;
+ (UIView * _Nullable)overlayViewForBar:(UITabBar *)bar;
+ (CGRect)overlayFrameInBar:(UITabBar *)bar;
+ (UIView * _Nullable)overlayForHitTest:(UITabBar *)bar;
@end

// Keep declarations before every static function (including upstream helpers).
static UIView *NGHit(UITabBar *bar, SEL cmd, CGPoint pt, UIEvent *event);
static BOOL NGInstallHit(Class cls);
static UIControlEvents NGActivationEvent(UIControl *control);
static Class NGTabBarButtonClass(void);
static BOOL NGTabClassNameIgnored(const char *cname);
static UIImage *NGTabImageFromLayer(CALayer *layer, CGFloat scale);
static UIImage *NGTabSnapshotIconView(UIView *view, CGFloat scale);
static UIImage *NGTabExtractImageFromSubtree(UIView *root, CGFloat maxSlotWidth, CGFloat scale, BOOL allowSnapshot);
static NSArray<UIView *> *NGValidatedControls(UITabBar *bar, NSMutableArray<UIView *> *controls, NSUInteger count);
static BOOL NGIsBaseBar(UITabBar *bar);
static NSInteger NGFindWatchedLayerIndex(CALayer *layer);
static void NGRemoveWatchedSlot(NSUInteger idx);
static void NGRenderOverlayInContext(UIView *overlay, CGRect frameInBar, CGContextRef ctx);
static UIImage *NGRenderOverlayImage(UIView *overlay, CGRect frameInBar, CGFloat pad, CGFloat scale);
static UIView *NGSnapshotView(UITabBar *bar, SEL cmd, BOOL afterUpdates);
static UIView *NGResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates, UIEdgeInsets capInsets);
static BOOL NGDrawHierarchy(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates);
static void NGSetMask(CALayer *layer, SEL cmd, CALayer *mask);
static void NGRenderInContext(CALayer *layer, SEL cmd, CGContextRef ctx);
static void NGLayout(UITabBar *bar, SEL cmd);
static void NGWindow(UITabBar *bar, SEL cmd);
static void NGSelected(UITabBar *bar, SEL cmd, UITabBarItem *item);
static void NGSuperview(UITabBar *bar, SEL cmd);
static void NGCenter(UITabBar *bar, SEL cmd, CGPoint center);
static void NGBounds(UITabBar *bar, SEL cmd, CGRect bounds);
static void NGHidden(UITabBar *bar, SEL cmd, BOOL hidden);
static void NGAlpha(UITabBar *bar, SEL cmd, CGFloat alpha);
static void NGTransform(UITabBar *bar, SEL cmd, CGAffineTransform transform);
static void NGUserInteraction(UITabBar *bar, SEL cmd, BOOL enabled);
static void NGInstall(Class cls, SEL sel, IMP replacement, IMP *original, unsigned nargs);
static void NGInstallArg(Class cls, SEL sel, IMP replacement, IMP *original, const char *argEncoding);
static void NGInstallSnapshotHooks(Class cls);
static void NGInstallLayerHooks(void);
static void NGInstallAll(void);

static char I27TBResourceAnchor;

typedef UIView *(*NGHitIMP)(UITabBar *, SEL, CGPoint, UIEvent *);
static NGHitIMP NGOrigHit;

static UIView *NGHit(UITabBar *bar, SEL cmd, CGPoint pt, UIEvent *event) {
    if (NSThread.isMainThread && I27TBIsEnabled() && !NGSystemTabIsCapturing() &&
        [bar isKindOfClass:UITabBar.class] &&
        [NGSystemTabsBridge usesOverlay:bar]) {
        if (!bar.hidden && bar.alpha > 0.01 && bar.userInteractionEnabled &&
            CGRectContainsPoint(CGRectInset(bar.bounds, -4.0, -16.0), pt)) {
            UIView *overlay = [NGSystemTabsBridge overlayForHitTest:bar];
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
    return NGOrigHit(bar, cmd, pt, event);
}

static BOOL NGInstallHit(Class cls) {
    if (NGOrigHit) return YES;
    SEL sel = @selector(hitTest:withEvent:);
    Method method = class_getInstanceMethod(cls, sel);
    if (!method || method_getNumberOfArguments(method) != 4) return NO;
    char ret[8] = {0}, point[64] = {0}, event[8] = {0};
    method_getReturnType(method, ret, sizeof(ret));
    method_getArgumentType(method, 2, point, sizeof(point));
    method_getArgumentType(method, 3, event, sizeof(event));
    if (ret[0] != '@' || strcmp(point, @encode(CGPoint)) || event[0] != '@') return NO;
    NGHitIMP orig = (NGHitIMP)method_getImplementation(method);
    if (!orig || orig == NGHit) return NGOrigHit != NULL;
    NGOrigHit = orig;
    if (!class_addMethod(cls, sel, (IMP)NGHit, method_getTypeEncoding(method))) {
        NGOrigHit = (NGHitIMP)method_setImplementation(method, (IMP)NGHit);
    }
    return YES;
}

static NSUInteger NGTabCaptureDepth;
void NGSystemTabCaptureBegin(void) { NGTabCaptureDepth++; }
void NGSystemTabCaptureEnd(void) {
    if (NGTabCaptureDepth && --NGTabCaptureDepth == 0) I27TBReconcileAfterCapture();
}
BOOL NGSystemTabIsCapturing(void) { return NGTabCaptureDepth != 0; }

static const UIControlEvents kNGPrimary = UIControlEventPrimaryActionTriggered;
static UIControlEvents NGActivationEvent(UIControl *control) {
    UIControlEvents events = control.allControlEvents;
    if (events & kNGPrimary) return kNGPrimary;
    if (events & UIControlEventTouchUpInside) return UIControlEventTouchUpInside;
    return 0;
}

static Class NGTabBarButtonClass(void) {
    static Class cached;
    if (!cached) cached = NSClassFromString(@"UITabBarButton");
    return cached;
}

void NGSystemTabNote(NSString *reason, UITabBar *bar) {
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

static NSArray<UIView *> *NGValidatedControls(UITabBar *bar, NSMutableArray<UIView *> *controls, NSUInteger count) {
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

NSArray<UIView *> *NGSystemTabControls(UITabBar *bar, NSInteger expectedCount) {
    if (expectedCount < 2 || expectedCount > 5 || !bar.window) return nil;
    NSUInteger count = (NSUInteger)expectedCount;

    // Only UIKit-generated tab buttons qualify; custom bars remain untouched.
    Class button = NGTabBarButtonClass();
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
    return NGValidatedControls(bar, controls, count);
}

NSString *NGSystemTabButtonTitle(UIView *control, NSString *badgeValue) {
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

static char NGTabImageVisibleKey;

static BOOL NGTabClassNameIgnored(const char *cname) {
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

BOOL NGSystemTabImageIsVisible(UIImage *image) {
    if (!image) return NO;
    CGSize size = image.size;
    if (!isfinite(size.width) || !isfinite(size.height) || size.width < 1.0 || size.height < 1.0) return NO;
    if (@available(iOS 13.0, *)) {
        if (image.symbolImage) return YES;
    }
    NSNumber *cached = objc_getAssociatedObject(image, &NGTabImageVisibleKey);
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
    objc_setAssociatedObject(image, &NGTabImageVisibleKey, @(visible), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return visible;
}

static UIImage *NGTabImageFromLayer(CALayer *layer, CGFloat scale) {
    id contents = layer.contents;
    if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) return nil;
    CGImageRef cg = (__bridge CGImageRef)contents;
    CGFloat s = (isfinite(scale) && scale > 0) ? scale : 2.0;
    CGFloat w = (CGFloat)CGImageGetWidth(cg) / s;
    CGFloat h = (CGFloat)CGImageGetHeight(cg) / s;
    if (w < 4.0 || h < 4.0 || w > 128.0 || h > 128.0) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg scale:s orientation:UIImageOrientationUp];
    return NGSystemTabImageIsVisible(img) ? img : nil;
}

static UIImage *NGTabSnapshotIconView(UIView *view, CGFloat scale) {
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
    if (!NGSystemTabImageIsVisible(snap)) return nil;
    return [snap imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *NGTabExtractImageFromSubtree(UIView *root, CGFloat maxSlotWidth, CGFloat scale, BOOL allowSnapshot) {
    if (!root) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    UIImage *hiddenImage = nil;
    UIImage *layerImage = nil;
    UIView *vectorCandidate = nil;
    for (NSUInteger i = 0; i < queue.count && i < 64; ++i) {
        UIView *view = queue[i];
        const char *cname = class_getName([view class]);
        if (view != root && NGTabClassNameIgnored(cname)) continue;
        BOOL visible = !view.hidden && view.alpha > 0.01;
        CGRect vb = view.bounds;
        BOOL reasonableSize = vb.size.width <= maxSlotWidth * 1.45 && vb.size.height <= 96.0;
        if ([view isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)view;
            UIImage *image = (iv.highlighted && iv.highlightedImage) ? iv.highlightedImage : (iv.image ?: iv.highlightedImage);
            if (image && image.size.width <= 128.0 && image.size.height <= 128.0 &&
                NGSystemTabImageIsVisible(image)) {
                if (visible) return image;
                if (!hiddenImage) hiddenImage = image;
            }
        } else if ([view isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)view;
            UIImage *image = btn.currentImage ?: [btn imageForState:UIControlStateSelected] ?: [btn imageForState:UIControlStateNormal];
            if (image && image.size.width <= 128.0 && image.size.height <= 128.0 &&
                NGSystemTabImageIsVisible(image)) {
                if (visible) return image;
                if (!hiddenImage) hiddenImage = image;
            }
        } else if (visible && reasonableSize && ![view isKindOfClass:UILabel.class]) {
            if (!layerImage) {
                UIImage *cgImg = NGTabImageFromLayer(view.layer, scale);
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
        return NGTabSnapshotIconView(vectorCandidate, scale);
    }
    return nil;
}

UIImage *NGSystemTabButtonImage(UIView *control) {
    CGFloat scale = control.traitCollection.displayScale;
    if (!isfinite(scale) || scale <= 0) scale = UIScreen.mainScreen.scale;
    CGFloat slotW = MAX(control.bounds.size.width, 64.0);
    return NGTabExtractImageFromSubtree(control, slotW, scale, NO);
}

UIImage *NGSystemTabBarIconForTab(UITabBar *bar, UIView *control, NSInteger index, NSInteger count) {
    CGFloat scale = bar.traitCollection.displayScale;
    if (!isfinite(scale) || scale <= 0) scale = bar.window.screen.scale ?: UIScreen.mainScreen.scale;
    CGRect slot = control ? [control convertRect:control.bounds toView:bar] : CGRectZero;
    if (CGRectIsEmpty(slot) && count > 0 && bar.bounds.size.width > 0) {
        CGFloat w = bar.bounds.size.width / (CGFloat)count;
        slot = CGRectMake((CGFloat)index * w, 0, w, bar.bounds.size.height);
    }
    CGFloat slotW = MAX(slot.size.width, 64.0);
    // 1. Standard UIKit UITabBarButton image / button / layer contents.
    UIImage *direct = control ? NGTabExtractImageFromSubtree(control, slotW, scale, NO) : nil;
    if (direct) return direct;
    // 2. Custom UITabBar subclasses (e.g. WeChat MMTabBar) place icon views as
    // siblings of UITabBarButton directly on bar or inside a wrapper subview.
    Class buttonCls = NGTabBarButtonClass();
    CGFloat minX = CGRectGetMinX(slot) - 8.0;
    CGFloat maxX = CGRectGetMaxX(slot) + 8.0;
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    for (UIView *sub in bar.subviews) {
        if (sub == control || sub.hidden || sub.alpha <= 0.01) continue;
        if (buttonCls && [sub isKindOfClass:buttonCls]) continue;
        const char *cname = class_getName([sub class]);
        if (NGTabClassNameIgnored(cname)) continue;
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
                if (NGTabClassNameIgnored(ccname)) continue;
                CGRect cf = [child convertRect:child.bounds toView:bar];
                if (CGRectIsEmpty(cf) || cf.size.width > slotW * 1.45) continue;
                CGFloat cx = CGRectGetMidX(cf);
                if (cx >= minX && cx <= maxX) [candidates addObject:child];
            }
        }
    }
    for (UIView *cand in candidates) {
        UIImage *img = NGTabExtractImageFromSubtree(cand, slotW, scale, NO);
        if (img) return img;
    }
    for (UIView *cand in candidates) {
        UIImage *img = NGTabExtractImageFromSubtree(cand, slotW, scale, YES);
        if (img) return img;
    }
    // 3. Fallback vector snapshot inside UITabBarButton itself.
    if (control) {
        return NGTabExtractImageFromSubtree(control, slotW, scale, YES);
    }
    return nil;
}

BOOL NGSystemTabControlSelected(UIView *control) {
    if (![control respondsToSelector:@selector(isSelected)]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(control, @selector(isSelected));
}

BOOL NGSystemTabControlEnabled(UIView *control) {
    if ([control isKindOfClass:UIControl.class]) return ((UIControl *)control).enabled;
    return YES;
}

NSInteger NGSystemTabSelectedIndex(UITabBar *bar, NSArray<UIView *> *controls) {
    if (bar.selectedItem && bar.items) {
        NSUInteger index = [bar.items indexOfObjectIdenticalTo:bar.selectedItem];
        if (index != NSNotFound && index < controls.count) return (NSInteger)index;
    }
    for (NSUInteger i = 0; i < controls.count; i++) {
        if (NGSystemTabControlSelected(controls[i])) return (NSInteger)i;
    }
    return -1;
}

BOOL NGActivateSystemTabControl(UITabBar *bar, UIView *control, NSInteger index) {
    if (!NSThread.isMainThread || !I27TBIsEnabled() || NGSystemTabIsCapturing()) return NO;
    if (!bar || !control || !control.window || !bar.window || index < 0) return NO;
    Class buttonClass = NGTabBarButtonClass();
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
    UIControlEvents nativeEvent = NGActivationEvent(button);
    if (nativeEvent) {
        [button sendActionsForControlEvents:nativeEvent];
        return YES;
    }
    NGSystemTabNote(@"no-button-action", bar);
    return NO;
}

NSString *NGTabResourceBundlePath(void) {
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

static BOOL NGIsBaseBar(UITabBar *bar) {
    return NSThread.isMainThread && I27TBIsEnabled() && !NGSystemTabIsCapturing() &&
           [bar isKindOfClass:UITabBar.class];
}

#define NG_MAX_WATCHED_BARS 16
static void *NGWatchedLayerPtrs[NG_MAX_WATCHED_BARS];
static __weak UITabBar *NGWatchedBars[NG_MAX_WATCHED_BARS];
static __weak CALayer *NGWatchedMasks[NG_MAX_WATCHED_BARS];
static NSUInteger NGWatchedCount;

static BOOL NGInOverlayRender;
static BOOL NGInOverlaySnapshot;

static NSInteger NGFindWatchedLayerIndex(CALayer *layer) {
    if (!layer || NGWatchedCount == 0) return -1;
    void *ptr = (__bridge void *)layer;
    for (NSUInteger i = 0; i < NGWatchedCount; ++i) {
        if (NGWatchedLayerPtrs[i] == ptr) return (NSInteger)i;
    }
    return -1;
}

static void NGRemoveWatchedSlot(NSUInteger idx) {
    if (idx >= NGWatchedCount) return;
    NSUInteger last = NGWatchedCount - 1;
    if (idx != last) {
        NGWatchedLayerPtrs[idx] = NGWatchedLayerPtrs[last];
        NGWatchedBars[idx] = NGWatchedBars[last];
        NGWatchedMasks[idx] = NGWatchedMasks[last];
    }
    NGWatchedLayerPtrs[last] = NULL;
    NGWatchedBars[last] = nil;
    NGWatchedMasks[last] = nil;
    NGWatchedCount = last;
}

void NGSystemTabWatchBarLayer(UITabBar *bar, CALayer *mask) {
    if (!NSThread.isMainThread || !bar || !mask) return;
    CALayer *layer = bar.layer;
    if (!layer) return;
    void *ptr = (__bridge void *)layer;
    for (NSUInteger i = 0; i < NGWatchedCount; ) {
        UITabBar *existingBar = NGWatchedBars[i];
        CALayer *existingMask = NGWatchedMasks[i];
        if (!existingBar || !existingMask) {
            NGRemoveWatchedSlot(i);
            continue;
        }
        if (existingBar == bar || NGWatchedLayerPtrs[i] == ptr) {
            NGWatchedLayerPtrs[i] = ptr;
            NGWatchedBars[i] = bar;
            NGWatchedMasks[i] = mask;
            return;
        }
        ++i;
    }
    if (NGWatchedCount < NG_MAX_WATCHED_BARS) {
        NGWatchedLayerPtrs[NGWatchedCount] = ptr;
        NGWatchedBars[NGWatchedCount] = bar;
        NGWatchedMasks[NGWatchedCount] = mask;
        NGWatchedCount++;
    }
}

void NGSystemTabUnwatchBarLayer(UITabBar *bar) {
    if (!NSThread.isMainThread || !bar || NGWatchedCount == 0) return;
    void *ptr = (__bridge void *)bar.layer;
    for (NSUInteger i = 0; i < NGWatchedCount; ) {
        UITabBar *existingBar = NGWatchedBars[i];
        if (!existingBar || existingBar == bar || (ptr && NGWatchedLayerPtrs[i] == ptr)) {
            NGRemoveWatchedSlot(i);
            continue;
        }
        ++i;
    }
}

static void NGRenderOverlayInContext(UIView *overlay, CGRect frameInBar, CGContextRef ctx) {
    if (!overlay || !ctx || NGInOverlayRender || CGRectIsEmpty(frameInBar)) return;
    NGInOverlayRender = YES;
    BOOL wasHidden = overlay.hidden;
    CGFloat oldAlpha = overlay.alpha;
    BOOL needRestore = wasHidden || oldAlpha <= 0.01;
    if (needRestore) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        overlay.hidden = NO;
        overlay.alpha = 1.0;
        [CATransaction commit];
    }
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, frameInBar.origin.x, frameInBar.origin.y);
    CGRect bounds = overlay.bounds;
    if (!CGRectIsEmpty(bounds) && bounds.size.width > 0 && bounds.size.height > 0) {
        CGFloat sx = frameInBar.size.width / bounds.size.width;
        CGFloat sy = frameInBar.size.height / bounds.size.height;
        if (isfinite(sx) && isfinite(sy) && (fabs(sx - 1.0) > 0.001 || fabs(sy - 1.0) > 0.001)) {
            CGContextScaleCTM(ctx, sx, sy);
        }
        BOOL dark = (overlay.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
        BOOL reduce = UIAccessibilityIsReduceTransparencyEnabled();
        CGFloat radius = MIN(bounds.size.width, bounds.size.height) * 0.5;
        CGPathRef pill = CGPathCreateWithRoundedRect(bounds, radius, radius, NULL);
        if (pill) {
            CGContextAddPath(ctx, pill);
            CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:(dark ? 0.16 : 0.98)
                                                                  alpha:(reduce ? 1.0 : 0.94)].CGColor);
            CGContextFillPath(ctx);
            CGPathRelease(pill);
        }
        [overlay.layer renderInContext:ctx];
    }
    CGContextRestoreGState(ctx);
    if (needRestore) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        overlay.hidden = wasHidden;
        overlay.alpha = oldAlpha;
        [CATransaction commit];
    }
    NGInOverlayRender = NO;
}

static UIImage *NGRenderOverlayImage(UIView *overlay, CGRect frameInBar, CGFloat pad, CGFloat scale) {
    if (!overlay || CGRectIsEmpty(frameInBar)) return nil;
    CGSize canvas = CGSizeMake(frameInBar.size.width + pad * 2.0, frameInBar.size.height + pad * 2.0);
    if (canvas.width <= 0 || canvas.height <= 0) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    fmt.scale = (isfinite(scale) && scale > 0) ? scale : UIScreen.mainScreen.scale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvas format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGRect target = CGRectMake(pad, pad, frameInBar.size.width, frameInBar.size.height);
        NGRenderOverlayInContext(overlay, target, ctx.CGContext);
    }];
}

static UIView *(*NGOrigSnapshotView)(UITabBar *, SEL, BOOL);
static UIView *(*NGOrigResizableSnapshotView)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets);
static BOOL (*NGOrigDrawHierarchy)(UITabBar *, SEL, CGRect, BOOL);
static void (*NGOrigSetMask)(CALayer *, SEL, CALayer *);
static void (*NGOrigRenderInContext)(CALayer *, SEL, CGContextRef);

static UIView *NGSnapshotView(UITabBar *bar, SEL cmd, BOOL afterUpdates) {
    if (!NGInOverlaySnapshot && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *overlay = [NGSystemTabsBridge overlayViewForBar:bar];
        CGRect frameInBar = [NGSystemTabsBridge overlayFrameInBar:bar];
        if (overlay && !CGRectIsEmpty(frameInBar) && !CGRectIsEmpty(bar.bounds)) {
            NGInOverlaySnapshot = YES;
            UIView *wrap = [[UIView alloc] initWithFrame:bar.bounds];
            wrap.backgroundColor = UIColor.clearColor;
            wrap.opaque = NO;
            wrap.clipsToBounds = NO;
            wrap.userInteractionEnabled = NO;
            UIView *snap = nil;
            if (!overlay.hidden && overlay.window != nil && overlay.alpha > 0.01 && !CGRectIsEmpty(overlay.bounds)) {
                snap = [overlay snapshotViewAfterScreenUpdates:afterUpdates];
            }
            if (snap) {
                snap.frame = frameInBar;
                [wrap addSubview:snap];
            } else {
                CGFloat pad = 12.0;
                CGFloat scale = bar.traitCollection.displayScale;
                if (!isfinite(scale) || scale <= 0) scale = bar.window.screen.scale ?: UIScreen.mainScreen.scale;
                UIImage *img = NGRenderOverlayImage(overlay, frameInBar, pad, scale);
                if (img) {
                    UIImageView *iv = [[UIImageView alloc] initWithImage:img];
                    iv.frame = CGRectInset(frameInBar, -pad, -pad);
                    [wrap addSubview:iv];
                }
            }
            NGInOverlaySnapshot = NO;
            return wrap;
        }
    }
    return NGOrigSnapshotView(bar, cmd, afterUpdates);
}

static UIView *NGResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates, UIEdgeInsets capInsets) {
    if (!NGInOverlaySnapshot && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *overlay = [NGSystemTabsBridge overlayViewForBar:bar];
        CGRect frameInBar = [NGSystemTabsBridge overlayFrameInBar:bar];
        if (overlay && !CGRectIsEmpty(frameInBar) && !CGRectIsEmpty(rect)) {
            NGInOverlaySnapshot = YES;
            CGRect shifted = CGRectOffset(frameInBar, -rect.origin.x, -rect.origin.y);
            UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, rect.size.width, rect.size.height)];
            wrap.backgroundColor = UIColor.clearColor;
            wrap.opaque = NO;
            wrap.clipsToBounds = NO;
            wrap.userInteractionEnabled = NO;
            UIView *snap = nil;
            if (!overlay.hidden && overlay.window != nil && overlay.alpha > 0.01 && !CGRectIsEmpty(overlay.bounds)) {
                snap = [overlay snapshotViewAfterScreenUpdates:afterUpdates];
            }
            if (snap) {
                snap.frame = shifted;
                [wrap addSubview:snap];
            } else {
                CGFloat pad = 12.0;
                CGFloat scale = bar.traitCollection.displayScale;
                if (!isfinite(scale) || scale <= 0) scale = bar.window.screen.scale ?: UIScreen.mainScreen.scale;
                UIImage *img = NGRenderOverlayImage(overlay, shifted, pad, scale);
                if (img) {
                    UIImageView *iv = [[UIImageView alloc] initWithImage:img];
                    iv.frame = CGRectInset(shifted, -pad, -pad);
                    [wrap addSubview:iv];
                }
            }
            NGInOverlaySnapshot = NO;
            return wrap;
        }
    }
    return NGOrigResizableSnapshotView(bar, cmd, rect, afterUpdates, capInsets);
}

static BOOL NGDrawHierarchy(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates) {
    if (!NGInOverlaySnapshot && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *overlay = [NGSystemTabsBridge overlayViewForBar:bar];
        CGRect frameInBar = [NGSystemTabsBridge overlayFrameInBar:bar];
        CGRect bounds = bar.bounds;
        if (overlay && !CGRectIsEmpty(frameInBar) && !CGRectIsEmpty(bounds) &&
            bounds.size.width > 0 && bounds.size.height > 0) {
            NGInOverlaySnapshot = YES;
            CGFloat sx = rect.size.width / bounds.size.width;
            CGFloat sy = rect.size.height / bounds.size.height;
            CGRect mapped = CGRectMake(rect.origin.x + frameInBar.origin.x * sx,
                                       rect.origin.y + frameInBar.origin.y * sy,
                                       frameInBar.size.width * sx,
                                       frameInBar.size.height * sy);
            BOOL ok = NO;
            if (!overlay.hidden && overlay.window != nil && overlay.alpha > 0.01 && !CGRectIsEmpty(overlay.bounds)) {
                ok = [overlay drawViewHierarchyInRect:mapped afterScreenUpdates:afterUpdates];
            } else {
                CGContextRef ctx = UIGraphicsGetCurrentContext();
                if (ctx) {
                    NGRenderOverlayInContext(overlay, mapped, ctx);
                    ok = YES;
                }
            }
            NGInOverlaySnapshot = NO;
            if (ok) return YES;
        }
    }
    return NGOrigDrawHierarchy(bar, cmd, rect, afterUpdates);
}

static void NGSetMask(CALayer *layer, SEL cmd, CALayer *mask) {
    if (NSThread.isMainThread && NGWatchedCount > 0 && I27TBIsEnabled()) {
        NSInteger idx = NGFindWatchedLayerIndex(layer);
        if (idx >= 0) {
            UITabBar *bar = NGWatchedBars[idx];
            CALayer *expected = NGWatchedMasks[idx];
            if (!bar || !expected || bar.layer != layer) {
                NGRemoveWatchedSlot((NSUInteger)idx);
            } else if (mask != expected) {
                NGOrigSetMask(layer, cmd, expected);
                return;
            }
        }
    }
    NGOrigSetMask(layer, cmd, mask);
}

static void NGRenderInContext(CALayer *layer, SEL cmd, CGContextRef ctx) {
    if (NSThread.isMainThread && NGWatchedCount > 0 && !NGInOverlayRender &&
        !NGSystemTabIsCapturing() && I27TBIsEnabled()) {
        NSInteger idx = NGFindWatchedLayerIndex(layer);
        if (idx >= 0) {
            UITabBar *bar = NGWatchedBars[idx];
            CALayer *expected = NGWatchedMasks[idx];
            if (!bar || !expected || bar.layer != layer) {
                NGRemoveWatchedSlot((NSUInteger)idx);
            } else if ([NGSystemTabsBridge hasPresentedOverlay:bar]) {
                UIView *overlay = [NGSystemTabsBridge overlayViewForBar:bar];
                CGRect frameInBar = [NGSystemTabsBridge overlayFrameInBar:bar];
                if (overlay && !CGRectIsEmpty(frameInBar)) {
                    NGRenderOverlayInContext(overlay, frameInBar, ctx);
                    return;
                }
            }
        }
    }
    NGOrigRenderInContext(layer, cmd, ctx);
}

static void (*NGOrigLayout)(UITabBar *, SEL);
static void (*NGOrigWindow)(UITabBar *, SEL);
static void (*NGOrigSelected)(UITabBar *, SEL, UITabBarItem *);
static void (*NGOrigSuperview)(UITabBar *, SEL);
static void (*NGOrigCenter)(UITabBar *, SEL, CGPoint);
static void (*NGOrigBounds)(UITabBar *, SEL, CGRect);
static void (*NGOrigHidden)(UITabBar *, SEL, BOOL);
static void (*NGOrigAlpha)(UITabBar *, SEL, CGFloat);
static void (*NGOrigTransform)(UITabBar *, SEL, CGAffineTransform);
static void (*NGOrigUserInteraction)(UITabBar *, SEL, BOOL);

static BOOL NGInLayout;

static void NGLayout(UITabBar *bar, SEL cmd) {
    NGOrigLayout(bar, cmd);
    if (NGInLayout) return;
    if (NGIsBaseBar(bar) && !NGSystemTabIsCapturing()) {
        NGInLayout = YES;
        NGSystemTabNote(@"layout", bar);
        [NGSystemTabsBridge update:bar];
        NGInLayout = NO;
    }
}

static void NGWindow(UITabBar *bar, SEL cmd) {
    NGOrigWindow(bar, cmd);
    if (NGIsBaseBar(bar)) {
        if (!bar.window) [NGSystemTabsBridge suspend:bar];
        else {
            [NGSystemTabsBridge update:bar];
            if ([NGSystemTabsBridge hasPresentedOverlay:bar]) [NGSystemTabsBridge wakePresentation:bar];
        }
    }
}

static void NGSelected(UITabBar *bar, SEL cmd, UITabBarItem *item) {
    NGOrigSelected(bar, cmd, item);
    if (NGIsBaseBar(bar) && bar.window) [bar setNeedsLayout];
}

static void NGSuperview(UITabBar *bar, SEL cmd) {
    NGOrigSuperview(bar, cmd);
    if (!NGIsBaseBar(bar)) return;
    if (!bar.superview || !bar.window) [NGSystemTabsBridge suspend:bar];
    else {
        [NGSystemTabsBridge update:bar];
        if ([NGSystemTabsBridge hasPresentedOverlay:bar]) [NGSystemTabsBridge wakePresentation:bar];
    }
}

static void NGCenter(UITabBar *bar, SEL cmd, CGPoint center) {
    BOOL changed = !CGPointEqualToPoint(bar.center, center);
    NGOrigCenter(bar, cmd, center);
    if ((changed || bar.layer.animationKeys.count > 0) && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar])
        [NGSystemTabsBridge wakePresentation:bar];
}

static void NGBounds(UITabBar *bar, SEL cmd, CGRect bounds) {
    BOOL changed = !CGRectEqualToRect(bar.bounds, bounds);
    NGOrigBounds(bar, cmd, bounds);
    if ((changed || bar.layer.animationKeys.count > 0) && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar])
        [NGSystemTabsBridge wakePresentation:bar];
}

static void NGHidden(UITabBar *bar, SEL cmd, BOOL hidden) {
    BOOL changed = bar.hidden != hidden;
    NGOrigHidden(bar, cmd, hidden);
    if ((changed || bar.layer.animationKeys.count > 0) && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar])
        [NGSystemTabsBridge wakePresentation:bar];
}

static void NGAlpha(UITabBar *bar, SEL cmd, CGFloat alpha) {
    BOOL changed = fabs(bar.alpha - alpha) > 0.001;
    NGOrigAlpha(bar, cmd, alpha);
    if ((changed || bar.layer.animationKeys.count > 0) && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar])
        [NGSystemTabsBridge wakePresentation:bar];
}

static void NGTransform(UITabBar *bar, SEL cmd, CGAffineTransform transform) {
    BOOL changed = !CGAffineTransformEqualToTransform(bar.transform, transform);
    NGOrigTransform(bar, cmd, transform);
    if ((changed || bar.layer.animationKeys.count > 0) && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar])
        [NGSystemTabsBridge wakePresentation:bar];
}

static void NGUserInteraction(UITabBar *bar, SEL cmd, BOOL enabled) {
    BOOL changed = bar.userInteractionEnabled != enabled;
    NGOrigUserInteraction(bar, cmd, enabled);
    if (changed && NGIsBaseBar(bar) && [NGSystemTabsBridge hasPresentedOverlay:bar])
        [NGSystemTabsBridge wakePresentation:bar];
}

static void NGInstall(Class cls, SEL sel, IMP replacement, IMP *original, unsigned nargs) {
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

static void NGInstallArg(Class cls, SEL sel, IMP replacement, IMP *original, const char *argEncoding) {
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

static void NGInstallSnapshotHooks(Class cls) {
    if (!NGOrigSnapshotView) {
        SEL sel = @selector(snapshotViewAfterScreenUpdates:);
        Method m = class_getInstanceMethod(cls, sel);
        if (m && method_getNumberOfArguments(m) == 3) {
            char ret[8] = {0}, arg[16] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, arg, sizeof(arg));
            if (ret[0] == '@' && strcmp(arg, @encode(BOOL)) == 0) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)NGSnapshotView) {
                    NGOrigSnapshotView = (UIView *(*)(UITabBar *, SEL, BOOL))orig;
                    if (!class_addMethod(cls, sel, (IMP)NGSnapshotView, method_getTypeEncoding(m))) {
                        NGOrigSnapshotView = (UIView *(*)(UITabBar *, SEL, BOOL))method_setImplementation(m, (IMP)NGSnapshotView);
                    }
                }
            }
        }
    }
    if (!NGOrigResizableSnapshotView) {
        SEL sel = @selector(resizableSnapshotViewFromRect:afterScreenUpdates:withCapInsets:);
        Method m = class_getInstanceMethod(cls, sel);
        if (m && method_getNumberOfArguments(m) == 5) {
            char ret[8] = {0}, a0[64] = {0}, a1[16] = {0}, a2[64] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, a0, sizeof(a0));
            method_getArgumentType(m, 3, a1, sizeof(a1));
            method_getArgumentType(m, 4, a2, sizeof(a2));
            if (ret[0] == '@' && strcmp(a0, @encode(CGRect)) == 0 &&
                strcmp(a1, @encode(BOOL)) == 0 && strcmp(a2, @encode(UIEdgeInsets)) == 0) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)NGResizableSnapshotView) {
                    NGOrigResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))orig;
                    if (!class_addMethod(cls, sel, (IMP)NGResizableSnapshotView, method_getTypeEncoding(m))) {
                        NGOrigResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))method_setImplementation(m, (IMP)NGResizableSnapshotView);
                    }
                }
            }
        }
    }
    if (!NGOrigDrawHierarchy) {
        SEL sel = @selector(drawViewHierarchyInRect:afterScreenUpdates:);
        Method m = class_getInstanceMethod(cls, sel);
        if (m && method_getNumberOfArguments(m) == 4) {
            char ret[16] = {0}, a0[64] = {0}, a1[16] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, a0, sizeof(a0));
            method_getArgumentType(m, 3, a1, sizeof(a1));
            if (strcmp(ret, @encode(BOOL)) == 0 && strcmp(a0, @encode(CGRect)) == 0 &&
                strcmp(a1, @encode(BOOL)) == 0) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)NGDrawHierarchy) {
                    NGOrigDrawHierarchy = (BOOL (*)(UITabBar *, SEL, CGRect, BOOL))orig;
                    if (!class_addMethod(cls, sel, (IMP)NGDrawHierarchy, method_getTypeEncoding(m))) {
                        NGOrigDrawHierarchy = (BOOL (*)(UITabBar *, SEL, CGRect, BOOL))method_setImplementation(m, (IMP)NGDrawHierarchy);
                    }
                }
            }
        }
    }
}

static void NGInstallLayerHooks(void) {
    Class layerCls = CALayer.class;
    NGInstall(layerCls, @selector(setMask:), (IMP)NGSetMask, (IMP *)&NGOrigSetMask, 3);
    if (!NGOrigRenderInContext) {
        SEL sel = @selector(renderInContext:);
        Method m = class_getInstanceMethod(layerCls, sel);
        if (m && method_getNumberOfArguments(m) == 3) {
            char ret[8] = {0}, arg[64] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, arg, sizeof(arg));
            if (ret[0] == 'v' && arg[0] == '^') {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)NGRenderInContext) {
                    NGOrigRenderInContext = (void (*)(CALayer *, SEL, CGContextRef))orig;
                    if (!class_addMethod(layerCls, sel, (IMP)NGRenderInContext, method_getTypeEncoding(m))) {
                        NGOrigRenderInContext = (void (*)(CALayer *, SEL, CGContextRef))method_setImplementation(m, (IMP)NGRenderInContext);
                    }
                }
            }
        }
    }
}

static void NGInstallAll(void) {
    NGSystemTabNote(@"loaded-own-replacement", nil);
    Class cls = UITabBar.class;
    if (!NGInstallHit(cls)) { NGSystemTabNote(@"hit-hook-rejected", nil); return; }
    NGInstall(cls, @selector(layoutSubviews), (IMP)NGLayout, (IMP *)&NGOrigLayout, 2);
    NGInstall(cls, @selector(didMoveToWindow), (IMP)NGWindow, (IMP *)&NGOrigWindow, 2);
    NGInstall(cls, @selector(setSelectedItem:), (IMP)NGSelected, (IMP *)&NGOrigSelected, 3);
    NGInstall(cls, @selector(didMoveToSuperview), (IMP)NGSuperview, (IMP *)&NGOrigSuperview, 2);
    NGInstallArg(cls, @selector(setCenter:), (IMP)NGCenter, (IMP *)&NGOrigCenter, @encode(CGPoint));
    NGInstallArg(cls, @selector(setBounds:), (IMP)NGBounds, (IMP *)&NGOrigBounds, @encode(CGRect));
    NGInstallArg(cls, @selector(setHidden:), (IMP)NGHidden, (IMP *)&NGOrigHidden, @encode(BOOL));
    NGInstallArg(cls, @selector(setAlpha:), (IMP)NGAlpha, (IMP *)&NGOrigAlpha, @encode(CGFloat));
    NGInstallArg(cls, @selector(setTransform:), (IMP)NGTransform, (IMP *)&NGOrigTransform, @encode(CGAffineTransform));
    NGInstallArg(cls, @selector(setUserInteractionEnabled:), (IMP)NGUserInteraction, (IMP *)&NGOrigUserInteraction, @encode(BOOL));
    NGInstallSnapshotHooks(cls);
    NGInstallLayerHooks();
    NGSystemTabNote(NGOrigLayout ? @"own-replacement-hooks-installed" : @"layout-hook-rejected", nil);
}

void I27TBInstallHostHooks(void) {
    if (!NSThread.isMainThread || !I27TBCanInstallHooks() || NGSystemTabIsCapturing()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ NGInstallAll(); });
}
