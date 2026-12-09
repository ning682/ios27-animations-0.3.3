#import "I27TB_Host.h"
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>
#import <limits.h>
#import <pthread.h>
#import <stdatomic.h>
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
+ (BOOL)hasPresentedOverlay:(UITabBar *)bar;
+ (UIView * _Nullable)overlayViewForBar:(UITabBar *)bar;
+ (CGRect)overlayFrameInBar:(UITabBar *)bar;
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
static NSInteger I27TBFindWatchedLayerIndex(CALayer *layer);
static BOOL I27TBIsWatchedLayerPtrFast(void *ptr);
static void I27TBRemoveWatchedSlot(NSUInteger idx);
static void I27TBRemovePortalSlot(NSUInteger idx);
static void I27TBTrackPortalOverlay(CALayer *portalLayer);
static BOOL I27TBHasTrackedPortalOverlay(CALayer *portalLayer);
static UITabBar *I27TBFindWatchedBarForLayer(CALayer *layer, BOOL *outIsExact);
static UITabBar *I27TBFindWatchedBarForView(UIView *view, BOOL *outIsExact);
static void I27TBRenderOverlayInContextUnlocked(UIView *overlay, CGRect frameInBar, CGContextRef ctx);
static void I27TBRenderOverlayInContext(UIView *overlay, CGRect frameInBar, CGContextRef ctx);
static UIImage *I27TBRenderOverlayImage(UIView *overlay, CGRect frameInBar, CGFloat pad, CGFloat scale);
static UIView *I27TBMakeOverlaySnapshotView(UITabBar *bar, CGRect rect, BOOL afterUpdates);
static void I27TBClearPortalOverlay(CALayer *portalLayer);
static void I27TBApplyPortalOverlay(CALayer *portalLayer, UITabBar *bar);
static void I27TBPortalSetSourceLayer(CALayer *portalLayer, SEL cmd, CALayer *sourceLayer);
static void I27TBPortalViewSetSourceView(UIView *portalView, SEL cmd, UIView *sourceView);
static id I27TBPortalViewInitWithSourceView(UIView *portalView, SEL cmd, UIView *sourceView);
static UIView *I27TBSnapshotView(UITabBar *bar, SEL cmd, BOOL afterUpdates);
static UIView *I27TBSnapshotViewZeroArg(UITabBar *bar, SEL cmd);
static UIView *I27TBPrivateSnapshotView(UITabBar *bar, SEL cmd, BOOL afterUpdates);
static UIView *I27TBResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates, UIEdgeInsets capInsets);
static UIView *I27TBPrivateResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates, UIEdgeInsets capInsets);
static UIView *I27TBLegacyResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, UIEdgeInsets capInsets);
static BOOL I27TBDrawHierarchy(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates);
static void I27TBSetMask(CALayer *layer, SEL cmd, CALayer *mask);
static void I27TBRenderInContext(CALayer *layer, SEL cmd, CGContextRef ctx);
static IMP I27TBFindSubclassOrigIMP(Class cls, SEL sel, IMP fallback);
static void I27TBEnsureSubclassSnapshotHooks(Class cls);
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
static void I27TBInstallSnapshotHooks(Class cls);
static void I27TBInstallLayerHooks(void);
static void I27TBInstallPortalHooks(void);
static void I27TBInstallAll(void);

static char I27TBResourceAnchor;

typedef UIView *(*I27TBHitIMP)(UITabBar *, SEL, CGPoint, UIEvent *);
static I27TBHitIMP I27TBOrigHit;

static UIView *I27TBHit(UITabBar *bar, SEL cmd, CGPoint pt, UIEvent *event) {
    if (pthread_main_np() && I27TBIsEnabled() && !I27TBSystemTabIsCapturing() &&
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
    return pthread_main_np() && I27TBIsEnabled() && !I27TBSystemTabIsCapturing() &&
           [bar isKindOfClass:UITabBar.class];
}

#define I27TB_MAX_WATCHED_BARS 16
static void *I27TBWatchedLayerPtrs[I27TB_MAX_WATCHED_BARS];
static void *I27TBWatchedMaskPtrs[I27TB_MAX_WATCHED_BARS];
static _Atomic(void *) I27TBWatchedLayerPtrsAtomic[I27TB_MAX_WATCHED_BARS];
static __weak UITabBar *I27TBWatchedBars[I27TB_MAX_WATCHED_BARS];
static __weak CALayer *I27TBWatchedMasks[I27TB_MAX_WATCHED_BARS];
static NSUInteger I27TBWatchedCount;
static atomic_uint I27TBWatchedCountAtomic = ATOMIC_VAR_INIT(0);

#define I27TB_MAX_PORTAL_OVERLAYS 16
static void *I27TBActivePortalPtrs[I27TB_MAX_PORTAL_OVERLAYS];
static __weak CALayer *I27TBActivePortalLayers[I27TB_MAX_PORTAL_OVERLAYS];
static NSUInteger I27TBActivePortalCount;
static atomic_uint I27TBActivePortalCountAtomic = ATOMIC_VAR_INIT(0);

static BOOL I27TBInOverlayRender;
static BOOL I27TBInOverlaySnapshot;

static NSInteger I27TBFindWatchedLayerIndex(CALayer *layer) {
    if (!layer || I27TBWatchedCount == 0) return -1;
    void *ptr = (__bridge void *)layer;
    for (NSUInteger i = 0; i < I27TBWatchedCount; ++i) {
        if (I27TBWatchedLayerPtrs[i] == ptr) return (NSInteger)i;
    }
    return -1;
}

static BOOL I27TBIsWatchedLayerPtrFast(void *ptr) {
    unsigned int count = atomic_load_explicit(&I27TBWatchedCountAtomic, memory_order_relaxed);
    if (__builtin_expect(count == 0 || !ptr, 1)) return NO;
    if (count > I27TB_MAX_WATCHED_BARS) count = I27TB_MAX_WATCHED_BARS;
    for (unsigned int i = 0; i < count; ++i) {
        if (atomic_load_explicit(&I27TBWatchedLayerPtrsAtomic[i], memory_order_relaxed) == ptr) {
            return YES;
        }
    }
    return NO;
}

static void I27TBRemoveWatchedSlot(NSUInteger idx) {
    if (idx >= I27TBWatchedCount) return;
    NSUInteger last = I27TBWatchedCount - 1;
    if (idx != last) {
        I27TBWatchedLayerPtrs[idx] = I27TBWatchedLayerPtrs[last];
        I27TBWatchedMaskPtrs[idx] = I27TBWatchedMaskPtrs[last];
        atomic_store_explicit(&I27TBWatchedLayerPtrsAtomic[idx], I27TBWatchedLayerPtrs[last], memory_order_relaxed);
        I27TBWatchedBars[idx] = I27TBWatchedBars[last];
        I27TBWatchedMasks[idx] = I27TBWatchedMasks[last];
    }
    I27TBWatchedLayerPtrs[last] = NULL;
    I27TBWatchedMaskPtrs[last] = NULL;
    atomic_store_explicit(&I27TBWatchedLayerPtrsAtomic[last], NULL, memory_order_relaxed);
    I27TBWatchedBars[last] = nil;
    I27TBWatchedMasks[last] = nil;
    I27TBWatchedCount = last;
    atomic_store_explicit(&I27TBWatchedCountAtomic, (unsigned int)last, memory_order_release);
}

static void I27TBRemovePortalSlot(NSUInteger idx) {
    if (idx >= I27TBActivePortalCount) return;
    NSUInteger last = I27TBActivePortalCount - 1;
    if (idx != last) {
        I27TBActivePortalPtrs[idx] = I27TBActivePortalPtrs[last];
        I27TBActivePortalLayers[idx] = I27TBActivePortalLayers[last];
    }
    I27TBActivePortalPtrs[last] = NULL;
    I27TBActivePortalLayers[last] = nil;
    I27TBActivePortalCount = last;
    atomic_store_explicit(&I27TBActivePortalCountAtomic, (unsigned int)last, memory_order_release);
}

static void I27TBTrackPortalOverlay(CALayer *portalLayer) {
    if (!portalLayer) return;
    void *ptr = (__bridge void *)portalLayer;
    for (NSUInteger i = 0; i < I27TBActivePortalCount; ) {
        CALayer *existing = I27TBActivePortalLayers[i];
        if (!existing) {
            I27TBRemovePortalSlot(i);
            continue;
        }
        if (existing == portalLayer || I27TBActivePortalPtrs[i] == ptr) {
            I27TBActivePortalPtrs[i] = ptr;
            I27TBActivePortalLayers[i] = portalLayer;
            return;
        }
        ++i;
    }
    if (I27TBActivePortalCount < I27TB_MAX_PORTAL_OVERLAYS) {
        I27TBActivePortalPtrs[I27TBActivePortalCount] = ptr;
        I27TBActivePortalLayers[I27TBActivePortalCount] = portalLayer;
        I27TBActivePortalCount++;
        atomic_store_explicit(&I27TBActivePortalCountAtomic, (unsigned int)I27TBActivePortalCount, memory_order_release);
    }
}

static BOOL I27TBHasTrackedPortalOverlay(CALayer *portalLayer) {
    if (__builtin_expect(atomic_load_explicit(&I27TBActivePortalCountAtomic, memory_order_relaxed) == 0 || !portalLayer, 1)) {
        return NO;
    }
    void *ptr = (__bridge void *)portalLayer;
    for (NSUInteger i = 0; i < I27TBActivePortalCount; ++i) {
        if (I27TBActivePortalPtrs[i] == ptr) return YES;
    }
    return NO;
}

static char I27TBPortalOverlayLayerKey;
static Class I27TBPortalLayerClass;

static UITabBar *I27TBFindWatchedBarForLayer(CALayer *layer, BOOL *outIsExact) {
    if (outIsExact) *outIsExact = NO;
    if (!layer || I27TBWatchedCount == 0) return nil;
    CALayer *cur = layer;
    for (int hop = 0; cur && hop < 8; ++hop) {
        NSInteger idx = I27TBFindWatchedLayerIndex(cur);
        if (idx >= 0) {
            UITabBar *bar = I27TBWatchedBars[idx];
            CALayer *expected = I27TBWatchedMasks[idx];
            if (!bar || !expected || bar.layer != cur) {
                I27TBRemoveWatchedSlot((NSUInteger)idx);
                return nil;
            }
            if (outIsExact) *outIsExact = (hop == 0);
            return bar;
        }
        cur = cur.superlayer;
    }
    return nil;
}

static UITabBar *I27TBFindWatchedBarForView(UIView *view, BOOL *outIsExact) {
    if (outIsExact) *outIsExact = NO;
    if (!view || I27TBWatchedCount == 0) return nil;
    UIView *cur = view;
    for (int hop = 0; cur && hop < 8; ++hop) {
        if ([cur isKindOfClass:UITabBar.class]) {
            NSInteger idx = I27TBFindWatchedLayerIndex(cur.layer);
            if (idx >= 0) {
                UITabBar *bar = I27TBWatchedBars[idx];
                CALayer *expected = I27TBWatchedMasks[idx];
                if (!bar || !expected || bar != cur) {
                    I27TBRemoveWatchedSlot((NSUInteger)idx);
                    return nil;
                }
                if (outIsExact) *outIsExact = (hop == 0);
                return bar;
            }
        }
        cur = cur.superview;
    }
    return nil;
}

void I27TBSystemTabWatchBarLayer(UITabBar *bar, CALayer *mask) {
    if (!pthread_main_np() || !bar || !mask) return;
    CALayer *layer = bar.layer;
    if (!layer) return;
    void *ptr = (__bridge void *)layer;
    void *maskPtr = (__bridge void *)mask;
    // Steady-state O(1) fast return: avoids object_getClass and __weak lock
    // traffic on 120Hz presentation frames when the exact (layer, mask) is
    // already registered.
    for (NSUInteger i = 0; i < I27TBWatchedCount; ++i) {
        if (I27TBWatchedLayerPtrs[i] == ptr && I27TBWatchedMaskPtrs[i] == maskPtr) {
            return;
        }
    }
    Class barCls = object_getClass(bar);
    if (barCls && barCls != UITabBar.class) {
        I27TBEnsureSubclassSnapshotHooks(barCls);
    }
    for (NSUInteger i = 0; i < I27TBWatchedCount; ) {
        UITabBar *existingBar = I27TBWatchedBars[i];
        CALayer *existingMask = I27TBWatchedMasks[i];
        if (!existingBar || !existingMask) {
            I27TBRemoveWatchedSlot(i);
            continue;
        }
        if (existingBar == bar || I27TBWatchedLayerPtrs[i] == ptr) {
            I27TBWatchedLayerPtrs[i] = ptr;
            I27TBWatchedMaskPtrs[i] = maskPtr;
            atomic_store_explicit(&I27TBWatchedLayerPtrsAtomic[i], ptr, memory_order_release);
            I27TBWatchedBars[i] = bar;
            I27TBWatchedMasks[i] = mask;
            return;
        }
        ++i;
    }
    if (I27TBWatchedCount < I27TB_MAX_WATCHED_BARS) {
        I27TBWatchedLayerPtrs[I27TBWatchedCount] = ptr;
        I27TBWatchedMaskPtrs[I27TBWatchedCount] = maskPtr;
        atomic_store_explicit(&I27TBWatchedLayerPtrsAtomic[I27TBWatchedCount], ptr, memory_order_release);
        I27TBWatchedBars[I27TBWatchedCount] = bar;
        I27TBWatchedMasks[I27TBWatchedCount] = mask;
        I27TBWatchedCount++;
        atomic_store_explicit(&I27TBWatchedCountAtomic, (unsigned int)I27TBWatchedCount, memory_order_release);
    }
}

void I27TBSystemTabUnwatchBarLayer(UITabBar *bar) {
    if (!pthread_main_np() || !bar || I27TBWatchedCount == 0) return;
    void *ptr = (__bridge void *)bar.layer;
    for (NSUInteger i = 0; i < I27TBWatchedCount; ) {
        UITabBar *existingBar = I27TBWatchedBars[i];
        if (!existingBar || existingBar == bar || (ptr && I27TBWatchedLayerPtrs[i] == ptr)) {
            I27TBRemoveWatchedSlot(i);
            continue;
        }
        ++i;
    }
}

static void I27TBRenderOverlayInContextUnlocked(UIView *overlay, CGRect frameInBar, CGContextRef ctx) {
    if (!overlay || !ctx || CGRectIsEmpty(frameInBar)) return;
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
            CGContextSaveGState(ctx);
            CGContextSetShadowWithColor(
                ctx,
                CGSizeMake(0.0, 4.0),
                dark ? 12.0 : 10.0,
                [UIColor colorWithWhite:0.0 alpha:(dark ? 0.30 : 0.09)].CGColor
            );
            CGContextAddPath(ctx, pill);
            CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:(dark ? 0.14 : 0.98)
                                                                  alpha:(reduce ? 1.0 : (dark ? 0.92 : 0.94))].CGColor);
            CGContextFillPath(ctx);
            CGContextRestoreGState(ctx);

            CGContextAddPath(ctx, pill);
            CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:(dark ? 1.0 : 0.0)
                                                                    alpha:(dark ? 0.14 : 0.06)].CGColor);
            CGContextSetLineWidth(ctx, 0.5);
            CGContextStrokePath(ctx);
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
}

static void I27TBRenderOverlayInContext(UIView *overlay, CGRect frameInBar, CGContextRef ctx) {
    if (!overlay || !ctx || I27TBInOverlayRender || CGRectIsEmpty(frameInBar)) return;
    I27TBInOverlayRender = YES;
    I27TBRenderOverlayInContextUnlocked(overlay, frameInBar, ctx);
    I27TBInOverlayRender = NO;
}

static UIImage *I27TBRenderOverlayImage(UIView *overlay, CGRect frameInBar, CGFloat pad, CGFloat scale) {
    if (!overlay || CGRectIsEmpty(frameInBar)) return nil;
    CGSize canvas = CGSizeMake(frameInBar.size.width + pad * 2.0, frameInBar.size.height + pad * 2.0);
    if (canvas.width <= 0 || canvas.height <= 0) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    fmt.scale = (isfinite(scale) && scale > 0) ? scale : UIScreen.mainScreen.scale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvas format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGRect target = CGRectMake(pad, pad, frameInBar.size.width, frameInBar.size.height);
        I27TBRenderOverlayInContext(overlay, target, ctx.CGContext);
    }];
}

static UIView *I27TBMakeOverlaySnapshotView(UITabBar *bar, CGRect rect, BOOL afterUpdates) {
    UIView *overlay = [I27TBSystemTabsBridge overlayViewForBar:bar];
    CGRect frameInBar = [I27TBSystemTabsBridge overlayFrameInBar:bar];
    if (!overlay || CGRectIsEmpty(frameInBar) || CGRectIsEmpty(rect)) return nil;
    I27TBInOverlaySnapshot = YES;
    CGRect shifted = CGRectOffset(frameInBar, -rect.origin.x, -rect.origin.y);
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, rect.size.width, rect.size.height)];
    wrap.backgroundColor = UIColor.clearColor;
    wrap.opaque = NO;
    wrap.clipsToBounds = NO;
    wrap.userInteractionEnabled = NO;
    UIView *snap = nil;
    if (afterUpdates && !overlay.hidden && overlay.window != nil && overlay.alpha > 0.01 && !CGRectIsEmpty(overlay.bounds)) {
        snap = [overlay snapshotViewAfterScreenUpdates:YES];
    }
    if (snap) {
        snap.frame = shifted;
        [wrap addSubview:snap];
    } else {
        CGFloat pad = 12.0;
        CGFloat scale = bar.traitCollection.displayScale;
        if (!isfinite(scale) || scale <= 0) scale = bar.window.screen.scale ?: UIScreen.mainScreen.scale;
        UIImage *img = I27TBRenderOverlayImage(overlay, shifted, pad, scale);
        if (img) {
            UIImageView *iv = [[UIImageView alloc] initWithImage:img];
            iv.frame = CGRectInset(shifted, -pad, -pad);
            [wrap addSubview:iv];
        }
    }
    I27TBInOverlaySnapshot = NO;
    I27TBSystemTabNote(@"snapshot-bar-intercepted", bar);
    return wrap;
}

static void I27TBClearPortalOverlay(CALayer *portalLayer) {
    if (__builtin_expect(!I27TBHasTrackedPortalOverlay(portalLayer), 1)) return;
    void *ptr = (__bridge void *)portalLayer;
    for (NSUInteger i = 0; i < I27TBActivePortalCount; ) {
        CALayer *existingLayer = I27TBActivePortalLayers[i];
        if (!existingLayer || existingLayer == portalLayer || I27TBActivePortalPtrs[i] == ptr) {
            I27TBRemovePortalSlot(i);
            continue;
        }
        ++i;
    }
    CALayer *existing = objc_getAssociatedObject(portalLayer, &I27TBPortalOverlayLayerKey);
    if (existing) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [existing removeFromSuperlayer];
        [CATransaction commit];
        objc_setAssociatedObject(portalLayer, &I27TBPortalOverlayLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void I27TBApplyPortalOverlay(CALayer *portalLayer, UITabBar *bar) {
    if (!portalLayer || !bar) return;
    UIView *overlay = [I27TBSystemTabsBridge overlayViewForBar:bar];
    CGRect frameInBar = [I27TBSystemTabsBridge overlayFrameInBar:bar];
    if (!overlay || CGRectIsEmpty(frameInBar)) {
        I27TBClearPortalOverlay(portalLayer);
        return;
    }
    CGFloat pad = 12.0;
    CGFloat scale = bar.traitCollection.displayScale;
    if (!isfinite(scale) || scale <= 0) scale = bar.window.screen.scale ?: UIScreen.mainScreen.scale;
    UIImage *img = I27TBRenderOverlayImage(overlay, frameInBar, pad, scale);
    if (!img || !img.CGImage) {
        I27TBClearPortalOverlay(portalLayer);
        return;
    }
    CALayer *layer = objc_getAssociatedObject(portalLayer, &I27TBPortalOverlayLayerKey);
    if (!layer) {
        layer = [CALayer layer];
        layer.contentsGravity = kCAGravityResize;
        objc_setAssociatedObject(portalLayer, &I27TBPortalOverlayLayerKey, layer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    I27TBTrackPortalOverlay(portalLayer);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.contents = (__bridge id)img.CGImage;
    layer.contentsScale = img.scale > 0 ? img.scale : scale;
    layer.frame = CGRectInset(frameInBar, -pad, -pad);
    layer.hidden = NO;
    layer.opacity = 1.0;
    if (layer.superlayer != portalLayer) {
        [layer removeFromSuperlayer];
        [portalLayer addSublayer:layer];
    }
    [CATransaction commit];
}

static UIView *(*I27TBOrigSnapshotView)(UITabBar *, SEL, BOOL);
static UIView *(*I27TBOrigSnapshotViewZeroArg)(UITabBar *, SEL);
static UIView *(*I27TBOrigPrivateSnapshotView)(UITabBar *, SEL, BOOL);
static UIView *(*I27TBOrigResizableSnapshotView)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets);
static UIView *(*I27TBOrigPrivateResizableSnapshotView)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets);
static UIView *(*I27TBOrigLegacyResizableSnapshotView)(UITabBar *, SEL, CGRect, UIEdgeInsets);
static BOOL (*I27TBOrigDrawHierarchy)(UITabBar *, SEL, CGRect, BOOL);
static void (*I27TBOrigSetMask)(CALayer *, SEL, CALayer *);
static void (*I27TBOrigRenderInContext)(CALayer *, SEL, CGContextRef);
static void (*I27TBOrigPortalSetSourceLayer)(CALayer *, SEL, CALayer *);
static void (*I27TBOrigPortalViewSetSourceView)(UIView *, SEL, UIView *);
static id (*I27TBOrigPortalViewInitWithSourceView)(UIView *, SEL, UIView *);

#define I27TB_MAX_SUBCLASS_SNAP_HOOKS 32
typedef struct {
    Class cls;
    SEL sel;
    IMP orig;
} I27TBSubclassSnapEntry;
static I27TBSubclassSnapEntry I27TBSubclassSnapHooks[I27TB_MAX_SUBCLASS_SNAP_HOOKS];
static NSUInteger I27TBSubclassSnapHookCount;
static Class I27TBCheckedSubclasses[8];
static NSUInteger I27TBCheckedSubclassCount;
static BOOL I27TBInSnapshotFallback;

static IMP I27TBFindSubclassOrigIMP(Class cls, SEL sel, IMP fallback) {
    if (I27TBInSnapshotFallback) return fallback;
    for (NSUInteger i = 0; i < I27TBSubclassSnapHookCount; ++i) {
        if (I27TBSubclassSnapHooks[i].cls == cls && I27TBSubclassSnapHooks[i].sel == sel) {
            return I27TBSubclassSnapHooks[i].orig;
        }
    }
    return fallback;
}

static void I27TBPortalSetSourceLayer(CALayer *portalLayer, SEL cmd, CALayer *sourceLayer) {
    if (sourceLayer &&
        atomic_load_explicit(&I27TBWatchedCountAtomic, memory_order_relaxed) > 0 &&
        pthread_main_np() && I27TBIsEnabled() && !I27TBSystemTabIsCapturing()) {
        BOOL exact = NO;
        UITabBar *bar = I27TBFindWatchedBarForLayer(sourceLayer, &exact);
        if (bar && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
            I27TBOrigPortalSetSourceLayer(portalLayer, cmd, nil);
            if (exact) I27TBApplyPortalOverlay(portalLayer, bar);
            else I27TBClearPortalOverlay(portalLayer);
            I27TBSystemTabNote(@"portal-layer-intercepted", bar);
            return;
        }
    }
    if (__builtin_expect(atomic_load_explicit(&I27TBActivePortalCountAtomic, memory_order_relaxed) > 0, 0) &&
        pthread_main_np()) {
        I27TBClearPortalOverlay(portalLayer);
    }
    I27TBOrigPortalSetSourceLayer(portalLayer, cmd, sourceLayer);
}

static void I27TBPortalViewSetSourceView(UIView *portalView, SEL cmd, UIView *sourceView) {
    I27TBOrigPortalViewSetSourceView(portalView, cmd, sourceView);
    if (__builtin_expect(atomic_load_explicit(&I27TBWatchedCountAtomic, memory_order_relaxed) == 0, 1)) {
        if (__builtin_expect(atomic_load_explicit(&I27TBActivePortalCountAtomic, memory_order_relaxed) > 0, 0) &&
            !sourceView && pthread_main_np()) {
            I27TBClearPortalOverlay(portalView.layer);
        }
        return;
    }
    if (!pthread_main_np() || !I27TBIsEnabled() || I27TBSystemTabIsCapturing()) return;
    if (!sourceView) {
        if (__builtin_expect(atomic_load_explicit(&I27TBActivePortalCountAtomic, memory_order_relaxed) > 0, 0)) {
            I27TBClearPortalOverlay(portalView.layer);
        }
        return;
    }
    BOOL exact = NO;
    UITabBar *bar = I27TBFindWatchedBarForView(sourceView, &exact);
    if (bar && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        CALayer *layer = portalView.layer;
        if (I27TBOrigPortalSetSourceLayer && I27TBPortalLayerClass && [layer isKindOfClass:I27TBPortalLayerClass]) {
            I27TBOrigPortalSetSourceLayer(layer, @selector(setSourceLayer:), nil);
        }
        if (exact) I27TBApplyPortalOverlay(layer, bar);
        else I27TBClearPortalOverlay(layer);
        I27TBSystemTabNote(@"portal-view-intercepted", bar);
    }
}

static id I27TBPortalViewInitWithSourceView(UIView *portalView, SEL cmd, UIView *sourceView) {
    UIView *res = I27TBOrigPortalViewInitWithSourceView(portalView, cmd, sourceView);
    if (res && sourceView &&
        atomic_load_explicit(&I27TBWatchedCountAtomic, memory_order_relaxed) > 0 &&
        pthread_main_np() && I27TBIsEnabled() && !I27TBSystemTabIsCapturing()) {
        BOOL exact = NO;
        UITabBar *bar = I27TBFindWatchedBarForView(sourceView, &exact);
        if (bar && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
            CALayer *layer = res.layer;
            if (I27TBOrigPortalSetSourceLayer && I27TBPortalLayerClass && [layer isKindOfClass:I27TBPortalLayerClass]) {
                I27TBOrigPortalSetSourceLayer(layer, @selector(setSourceLayer:), nil);
            }
            if (exact) I27TBApplyPortalOverlay(layer, bar);
            else I27TBClearPortalOverlay(layer);
            I27TBSystemTabNote(@"portal-view-intercepted", bar);
        }
    }
    return res;
}

static UIView *I27TBSnapshotView(UITabBar *bar, SEL cmd, BOOL afterUpdates) {
    if (!I27TBInOverlaySnapshot && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *wrap = I27TBMakeOverlaySnapshotView(bar, bar.bounds, afterUpdates);
        if (wrap) return wrap;
    }
    UIView *(*orig)(UITabBar *, SEL, BOOL) =
        (UIView *(*)(UITabBar *, SEL, BOOL))I27TBFindSubclassOrigIMP(object_getClass(bar), cmd, (IMP)I27TBOrigSnapshotView);
    BOOL prev = I27TBInSnapshotFallback;
    I27TBInSnapshotFallback = YES;
    UIView *res = orig(bar, cmd, afterUpdates);
    I27TBInSnapshotFallback = prev;
    return res;
}

static UIView *I27TBSnapshotViewZeroArg(UITabBar *bar, SEL cmd) {
    if (!I27TBInOverlaySnapshot && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *wrap = I27TBMakeOverlaySnapshotView(bar, bar.bounds, NO);
        if (wrap) return wrap;
    }
    UIView *(*orig)(UITabBar *, SEL) =
        (UIView *(*)(UITabBar *, SEL))I27TBFindSubclassOrigIMP(object_getClass(bar), cmd, (IMP)I27TBOrigSnapshotViewZeroArg);
    BOOL prev = I27TBInSnapshotFallback;
    I27TBInSnapshotFallback = YES;
    UIView *res = orig(bar, cmd);
    I27TBInSnapshotFallback = prev;
    return res;
}

static UIView *I27TBPrivateSnapshotView(UITabBar *bar, SEL cmd, BOOL afterUpdates) {
    if (!I27TBInOverlaySnapshot && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *wrap = I27TBMakeOverlaySnapshotView(bar, bar.bounds, afterUpdates);
        if (wrap) return wrap;
    }
    UIView *(*orig)(UITabBar *, SEL, BOOL) =
        (UIView *(*)(UITabBar *, SEL, BOOL))I27TBFindSubclassOrigIMP(object_getClass(bar), cmd, (IMP)I27TBOrigPrivateSnapshotView);
    BOOL prev = I27TBInSnapshotFallback;
    I27TBInSnapshotFallback = YES;
    UIView *res = orig(bar, cmd, afterUpdates);
    I27TBInSnapshotFallback = prev;
    return res;
}

static UIView *I27TBResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates, UIEdgeInsets capInsets) {
    if (!I27TBInOverlaySnapshot && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *wrap = I27TBMakeOverlaySnapshotView(bar, rect, afterUpdates);
        if (wrap) return wrap;
    }
    UIView *(*orig)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets) =
        (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))I27TBFindSubclassOrigIMP(object_getClass(bar), cmd, (IMP)I27TBOrigResizableSnapshotView);
    BOOL prev = I27TBInSnapshotFallback;
    I27TBInSnapshotFallback = YES;
    UIView *res = orig(bar, cmd, rect, afterUpdates, capInsets);
    I27TBInSnapshotFallback = prev;
    return res;
}

static UIView *I27TBPrivateResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates, UIEdgeInsets capInsets) {
    if (!I27TBInOverlaySnapshot && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *wrap = I27TBMakeOverlaySnapshotView(bar, rect, afterUpdates);
        if (wrap) return wrap;
    }
    UIView *(*orig)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets) =
        (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))I27TBFindSubclassOrigIMP(object_getClass(bar), cmd, (IMP)I27TBOrigPrivateResizableSnapshotView);
    BOOL prev = I27TBInSnapshotFallback;
    I27TBInSnapshotFallback = YES;
    UIView *res = orig(bar, cmd, rect, afterUpdates, capInsets);
    I27TBInSnapshotFallback = prev;
    return res;
}

static UIView *I27TBLegacyResizableSnapshotView(UITabBar *bar, SEL cmd, CGRect rect, UIEdgeInsets capInsets) {
    if (!I27TBInOverlaySnapshot && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *wrap = I27TBMakeOverlaySnapshotView(bar, rect, NO);
        if (wrap) return wrap;
    }
    UIView *(*orig)(UITabBar *, SEL, CGRect, UIEdgeInsets) =
        (UIView *(*)(UITabBar *, SEL, CGRect, UIEdgeInsets))I27TBFindSubclassOrigIMP(object_getClass(bar), cmd, (IMP)I27TBOrigLegacyResizableSnapshotView);
    BOOL prev = I27TBInSnapshotFallback;
    I27TBInSnapshotFallback = YES;
    UIView *res = orig(bar, cmd, rect, capInsets);
    I27TBInSnapshotFallback = prev;
    return res;
}

static BOOL I27TBDrawHierarchy(UITabBar *bar, SEL cmd, CGRect rect, BOOL afterUpdates) {
    if (!I27TBInOverlaySnapshot && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
        UIView *overlay = [I27TBSystemTabsBridge overlayViewForBar:bar];
        CGRect frameInBar = [I27TBSystemTabsBridge overlayFrameInBar:bar];
        CGRect bounds = bar.bounds;
        if (overlay && !CGRectIsEmpty(frameInBar) && !CGRectIsEmpty(bounds) &&
            bounds.size.width > 0 && bounds.size.height > 0) {
            I27TBInOverlaySnapshot = YES;
            CGFloat sx = rect.size.width / bounds.size.width;
            CGFloat sy = rect.size.height / bounds.size.height;
            CGRect mapped = CGRectMake(rect.origin.x + frameInBar.origin.x * sx,
                                       rect.origin.y + frameInBar.origin.y * sy,
                                       frameInBar.size.width * sx,
                                       frameInBar.size.height * sy);
            BOOL ok = NO;
            if (afterUpdates && !overlay.hidden && overlay.window != nil && overlay.alpha > 0.01 && !CGRectIsEmpty(overlay.bounds)) {
                ok = [overlay drawViewHierarchyInRect:mapped afterScreenUpdates:YES];
            } else {
                CGContextRef ctx = UIGraphicsGetCurrentContext();
                if (ctx) {
                    I27TBRenderOverlayInContext(overlay, mapped, ctx);
                    ok = YES;
                }
            }
            I27TBInOverlaySnapshot = NO;
            if (ok) {
                I27TBSystemTabNote(@"snapshot-bar-intercepted", bar);
                return YES;
            }
        }
    }
    BOOL (*orig)(UITabBar *, SEL, CGRect, BOOL) =
        (BOOL (*)(UITabBar *, SEL, CGRect, BOOL))I27TBFindSubclassOrigIMP(object_getClass(bar), cmd, (IMP)I27TBOrigDrawHierarchy);
    BOOL prev = I27TBInSnapshotFallback;
    I27TBInSnapshotFallback = YES;
    BOOL res = orig(bar, cmd, rect, afterUpdates);
    I27TBInSnapshotFallback = prev;
    return res;
}

static void I27TBSetMask(CALayer *layer, SEL cmd, CALayer *mask) {
    // Ultra-fast lock-free pointer filter: 99.999% of CALayer -setMask: calls
    // (e.g. cell/avatar corner tweaks like XHWYCellCorner / WCRefine) exit in
    // ~1ns with zero ObjC messaging and zero runtime locks.
    if (__builtin_expect(!I27TBIsWatchedLayerPtrFast((__bridge void *)layer), 1)) {
        I27TBOrigSetMask(layer, cmd, mask);
        return;
    }
    if (pthread_main_np() && I27TBIsEnabled()) {
        NSInteger idx = I27TBFindWatchedLayerIndex(layer);
        if (idx >= 0) {
            UITabBar *bar = I27TBWatchedBars[idx];
            CALayer *expected = I27TBWatchedMasks[idx];
            if (!bar || !expected || bar.layer != layer) {
                I27TBRemoveWatchedSlot((NSUInteger)idx);
            } else if (mask != expected) {
                I27TBOrigSetMask(layer, cmd, expected);
                I27TBSystemTabNote(@"mask-reset-blocked", bar);
                return;
            }
        }
    }
    I27TBOrigSetMask(layer, cmd, mask);
}

static void I27TBRenderInContext(CALayer *layer, SEL cmd, CGContextRef ctx) {
    if (__builtin_expect(atomic_load_explicit(&I27TBWatchedCountAtomic, memory_order_relaxed) == 0 ||
                         I27TBInOverlayRender || I27TBSystemTabIsCapturing() ||
                         !pthread_main_np() || !I27TBIsEnabled(), 1)) {
        I27TBOrigRenderInContext(layer, cmd, ctx);
        return;
    }
    {
        BOOL exact = NO;
        UITabBar *directBar = I27TBFindWatchedBarForLayer(layer, &exact);
        if (directBar && [I27TBSystemTabsBridge hasPresentedOverlay:directBar]) {
            if (!exact) return;
            UIView *overlay = [I27TBSystemTabsBridge overlayViewForBar:directBar];
            CGRect frameInBar = [I27TBSystemTabsBridge overlayFrameInBar:directBar];
            if (overlay && !CGRectIsEmpty(frameInBar)) {
                I27TBRenderOverlayInContext(overlay, frameInBar, ctx);
                I27TBSystemTabNote(@"render-bar-intercepted", directBar);
                return;
            }
        }

        UITabBar *matchedBars[I27TB_MAX_WATCHED_BARS];
        UIView *matchedOverlays[I27TB_MAX_WATCHED_BARS];
        BOOL savedBarHidden[I27TB_MAX_WATCHED_BARS];
        BOOL savedOverlayHidden[I27TB_MAX_WATCHED_BARS];
        NSUInteger matchCount = 0;

        for (NSUInteger i = 0; i < I27TBWatchedCount; ) {
            UITabBar *bar = I27TBWatchedBars[i];
            CALayer *expected = I27TBWatchedMasks[i];
            if (!bar || !expected || (__bridge void *)bar.layer != I27TBWatchedLayerPtrs[i]) {
                I27TBRemoveWatchedSlot(i);
                continue;
            }
            // Check pointer ancestry FIRST before bridging into Swift
            // hasPresentedOverlay:, avoiding unnecessary Swift calls on
            // non-ancestor snapshots (cells, avatars, bubbles).
            CALayer *ancestor = bar.layer.superlayer;
            BOOL isAncestor = NO;
            for (int hop = 0; ancestor && hop < 10; ++hop) {
                if (ancestor == layer) {
                    isAncestor = YES;
                    break;
                }
                ancestor = ancestor.superlayer;
            }
            if (isAncestor && matchCount < I27TB_MAX_WATCHED_BARS &&
                [I27TBSystemTabsBridge hasPresentedOverlay:bar]) {
                matchedBars[matchCount] = bar;
                matchedOverlays[matchCount] = [I27TBSystemTabsBridge overlayViewForBar:bar];
                savedBarHidden[matchCount] = bar.layer.hidden;
                savedOverlayHidden[matchCount] = matchedOverlays[matchCount] ? matchedOverlays[matchCount].layer.hidden : YES;
                matchCount++;
            }
            ++i;
        }

        if (matchCount > 0) {
            I27TBInOverlayRender = YES;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            for (NSUInteger k = 0; k < matchCount; ++k) {
                matchedBars[k].layer.hidden = YES;
                if (matchedOverlays[k]) matchedOverlays[k].layer.hidden = YES;
            }
            [CATransaction commit];

            I27TBOrigRenderInContext(layer, cmd, ctx);

            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            for (NSUInteger k = 0; k < matchCount; ++k) {
                matchedBars[k].layer.hidden = savedBarHidden[k];
                if (matchedOverlays[k]) matchedOverlays[k].layer.hidden = savedOverlayHidden[k];
            }
            [CATransaction commit];

            for (NSUInteger k = 0; k < matchCount; ++k) {
                UITabBar *bar = matchedBars[k];
                UIView *overlay = matchedOverlays[k];
                if (!overlay || savedBarHidden[k] || bar.alpha <= 0.01) continue;
                CGRect frameInBar = [I27TBSystemTabsBridge overlayFrameInBar:bar];
                if (CGRectIsEmpty(frameInBar)) continue;
                CGRect rectInLayer = [layer convertRect:frameInBar fromLayer:bar.layer];
                if (!CGRectIsEmpty(rectInLayer)) {
                    I27TBRenderOverlayInContextUnlocked(overlay, rectInLayer, ctx);
                    I27TBSystemTabNote(@"render-ancestor-intercepted", bar);
                }
            }
            I27TBInOverlayRender = NO;
            return;
        }
    }
    I27TBOrigRenderInContext(layer, cmd, ctx);
}

static void I27TBEnsureSubclassSnapshotHooks(Class cls) {
    if (!cls || cls == UITabBar.class) return;
    for (NSUInteger i = 0; i < I27TBCheckedSubclassCount; ++i) {
        if (I27TBCheckedSubclasses[i] == cls) return;
    }
    if (I27TBCheckedSubclassCount < 8) {
        I27TBCheckedSubclasses[I27TBCheckedSubclassCount++] = cls;
    }
    struct {
        SEL sel;
        IMP repl;
        IMP baseOrig;
    } specs[] = {
        { @selector(snapshotViewAfterScreenUpdates:), (IMP)I27TBSnapshotView, (IMP)I27TBOrigSnapshotView },
        { NSSelectorFromString(@"snapshotView"), (IMP)I27TBSnapshotViewZeroArg, (IMP)I27TBOrigSnapshotViewZeroArg },
        { NSSelectorFromString(@"_snapshotViewAfterScreenUpdates:"), (IMP)I27TBPrivateSnapshotView, (IMP)I27TBOrigPrivateSnapshotView },
        { @selector(resizableSnapshotViewFromRect:afterScreenUpdates:withCapInsets:), (IMP)I27TBResizableSnapshotView, (IMP)I27TBOrigResizableSnapshotView },
        { NSSelectorFromString(@"_resizableSnapshotViewFromRect:afterScreenUpdates:withCapInsets:"), (IMP)I27TBPrivateResizableSnapshotView, (IMP)I27TBOrigPrivateResizableSnapshotView },
        { NSSelectorFromString(@"resizableSnapshotFromRect:withCapInsets:"), (IMP)I27TBLegacyResizableSnapshotView, (IMP)I27TBOrigLegacyResizableSnapshotView },
        { @selector(drawViewHierarchyInRect:afterScreenUpdates:), (IMP)I27TBDrawHierarchy, (IMP)I27TBOrigDrawHierarchy },
    };
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    if (!methods) return;
    for (unsigned int mIdx = 0; mIdx < count; ++mIdx) {
        SEL mSel = method_getName(methods[mIdx]);
        for (size_t sIdx = 0; sIdx < sizeof(specs) / sizeof(specs[0]); ++sIdx) {
            if (specs[sIdx].sel && specs[sIdx].baseOrig && mSel == specs[sIdx].sel) {
                IMP cur = method_getImplementation(methods[mIdx]);
                if (cur && cur != specs[sIdx].repl && I27TBSubclassSnapHookCount < I27TB_MAX_SUBCLASS_SNAP_HOOKS) {
                    I27TBSubclassSnapHooks[I27TBSubclassSnapHookCount].cls = cls;
                    I27TBSubclassSnapHooks[I27TBSubclassSnapHookCount].sel = mSel;
                    I27TBSubclassSnapHooks[I27TBSubclassSnapHookCount].orig = method_setImplementation(methods[mIdx], specs[sIdx].repl);
                    I27TBSubclassSnapHookCount++;
                }
            }
        }
    }
    free(methods);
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
        else {
            [I27TBSystemTabsBridge update:bar];
            if ([I27TBSystemTabsBridge hasPresentedOverlay:bar]) [I27TBSystemTabsBridge wakePresentation:bar];
        }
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
    else {
        [I27TBSystemTabsBridge update:bar];
        if ([I27TBSystemTabsBridge hasPresentedOverlay:bar]) [I27TBSystemTabsBridge wakePresentation:bar];
    }
}

static void I27TBCenter(UITabBar *bar, SEL cmd, CGPoint center) {
    BOOL changed = !CGPointEqualToPoint(bar.center, center);
    I27TBOrigCenter(bar, cmd, center);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBBounds(UITabBar *bar, SEL cmd, CGRect bounds) {
    BOOL changed = !CGRectEqualToRect(bar.bounds, bounds);
    I27TBOrigBounds(bar, cmd, bounds);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBHidden(UITabBar *bar, SEL cmd, BOOL hidden) {
    BOOL changed = bar.hidden != hidden;
    I27TBOrigHidden(bar, cmd, hidden);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBAlpha(UITabBar *bar, SEL cmd, CGFloat alpha) {
    BOOL changed = fabs(bar.alpha - alpha) > 0.001;
    I27TBOrigAlpha(bar, cmd, alpha);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBTransform(UITabBar *bar, SEL cmd, CGAffineTransform transform) {
    BOOL changed = !CGAffineTransformEqualToTransform(bar.transform, transform);
    I27TBOrigTransform(bar, cmd, transform);
    if ((changed || bar.layer.animationKeys.count > 0) && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar])
        [I27TBSystemTabsBridge wakePresentation:bar];
}

static void I27TBUserInteraction(UITabBar *bar, SEL cmd, BOOL enabled) {
    BOOL changed = bar.userInteractionEnabled != enabled;
    I27TBOrigUserInteraction(bar, cmd, enabled);
    if (changed && I27TBIsBaseBar(bar) && [I27TBSystemTabsBridge hasPresentedOverlay:bar])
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

static void I27TBInstallSnapshotHooks(Class cls) {
    if (!I27TBOrigSnapshotView) {
        SEL sel = @selector(snapshotViewAfterScreenUpdates:);
        Method m = class_getInstanceMethod(cls, sel);
        if (m && method_getNumberOfArguments(m) == 3) {
            char ret[8] = {0}, arg[16] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, arg, sizeof(arg));
            if (ret[0] == '@' && strcmp(arg, @encode(BOOL)) == 0) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)I27TBSnapshotView) {
                    I27TBOrigSnapshotView = (UIView *(*)(UITabBar *, SEL, BOOL))orig;
                    if (!class_addMethod(cls, sel, (IMP)I27TBSnapshotView, method_getTypeEncoding(m))) {
                        I27TBOrigSnapshotView = (UIView *(*)(UITabBar *, SEL, BOOL))method_setImplementation(m, (IMP)I27TBSnapshotView);
                    }
                }
            }
        }
    }
    if (!I27TBOrigResizableSnapshotView) {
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
                if (orig && orig != (IMP)I27TBResizableSnapshotView) {
                    I27TBOrigResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))orig;
                    if (!class_addMethod(cls, sel, (IMP)I27TBResizableSnapshotView, method_getTypeEncoding(m))) {
                        I27TBOrigResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))method_setImplementation(m, (IMP)I27TBResizableSnapshotView);
                    }
                }
            }
        }
    }
    if (!I27TBOrigSnapshotViewZeroArg) {
        SEL sel = NSSelectorFromString(@"snapshotView");
        Method m = sel ? class_getInstanceMethod(cls, sel) : NULL;
        if (m && method_getNumberOfArguments(m) == 2) {
            char ret[8] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            if (ret[0] == '@') {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)I27TBSnapshotViewZeroArg) {
                    I27TBOrigSnapshotViewZeroArg = (UIView *(*)(UITabBar *, SEL))orig;
                    if (!class_addMethod(cls, sel, (IMP)I27TBSnapshotViewZeroArg, method_getTypeEncoding(m))) {
                        I27TBOrigSnapshotViewZeroArg = (UIView *(*)(UITabBar *, SEL))method_setImplementation(m, (IMP)I27TBSnapshotViewZeroArg);
                    }
                }
            }
        }
    }
    if (!I27TBOrigPrivateSnapshotView) {
        SEL sel = NSSelectorFromString(@"_snapshotViewAfterScreenUpdates:");
        Method m = sel ? class_getInstanceMethod(cls, sel) : NULL;
        if (m && method_getNumberOfArguments(m) == 3) {
            char ret[8] = {0}, arg[16] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, arg, sizeof(arg));
            if (ret[0] == '@' && strcmp(arg, @encode(BOOL)) == 0) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)I27TBPrivateSnapshotView) {
                    I27TBOrigPrivateSnapshotView = (UIView *(*)(UITabBar *, SEL, BOOL))orig;
                    if (!class_addMethod(cls, sel, (IMP)I27TBPrivateSnapshotView, method_getTypeEncoding(m))) {
                        I27TBOrigPrivateSnapshotView = (UIView *(*)(UITabBar *, SEL, BOOL))method_setImplementation(m, (IMP)I27TBPrivateSnapshotView);
                    }
                }
            }
        }
    }
    if (!I27TBOrigPrivateResizableSnapshotView) {
        SEL sel = NSSelectorFromString(@"_resizableSnapshotViewFromRect:afterScreenUpdates:withCapInsets:");
        Method m = sel ? class_getInstanceMethod(cls, sel) : NULL;
        if (m && method_getNumberOfArguments(m) == 5) {
            char ret[8] = {0}, a0[64] = {0}, a1[16] = {0}, a2[64] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, a0, sizeof(a0));
            method_getArgumentType(m, 3, a1, sizeof(a1));
            method_getArgumentType(m, 4, a2, sizeof(a2));
            if (ret[0] == '@' && strcmp(a0, @encode(CGRect)) == 0 &&
                strcmp(a1, @encode(BOOL)) == 0 && strcmp(a2, @encode(UIEdgeInsets)) == 0) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)I27TBPrivateResizableSnapshotView) {
                    I27TBOrigPrivateResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))orig;
                    if (!class_addMethod(cls, sel, (IMP)I27TBPrivateResizableSnapshotView, method_getTypeEncoding(m))) {
                        I27TBOrigPrivateResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, BOOL, UIEdgeInsets))method_setImplementation(m, (IMP)I27TBPrivateResizableSnapshotView);
                    }
                }
            }
        }
    }
    if (!I27TBOrigLegacyResizableSnapshotView) {
        SEL sel = NSSelectorFromString(@"resizableSnapshotFromRect:withCapInsets:");
        Method m = sel ? class_getInstanceMethod(cls, sel) : NULL;
        if (m && method_getNumberOfArguments(m) == 4) {
            char ret[8] = {0}, a0[64] = {0}, a1[64] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, a0, sizeof(a0));
            method_getArgumentType(m, 3, a1, sizeof(a1));
            if (ret[0] == '@' && strcmp(a0, @encode(CGRect)) == 0 && strcmp(a1, @encode(UIEdgeInsets)) == 0) {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)I27TBLegacyResizableSnapshotView) {
                    I27TBOrigLegacyResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, UIEdgeInsets))orig;
                    if (!class_addMethod(cls, sel, (IMP)I27TBLegacyResizableSnapshotView, method_getTypeEncoding(m))) {
                        I27TBOrigLegacyResizableSnapshotView = (UIView *(*)(UITabBar *, SEL, CGRect, UIEdgeInsets))method_setImplementation(m, (IMP)I27TBLegacyResizableSnapshotView);
                    }
                }
            }
        }
    }
    if (!I27TBOrigDrawHierarchy) {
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
                if (orig && orig != (IMP)I27TBDrawHierarchy) {
                    I27TBOrigDrawHierarchy = (BOOL (*)(UITabBar *, SEL, CGRect, BOOL))orig;
                    if (!class_addMethod(cls, sel, (IMP)I27TBDrawHierarchy, method_getTypeEncoding(m))) {
                        I27TBOrigDrawHierarchy = (BOOL (*)(UITabBar *, SEL, CGRect, BOOL))method_setImplementation(m, (IMP)I27TBDrawHierarchy);
                    }
                }
            }
        }
    }
}

static void I27TBInstallLayerHooks(void) {
    Class layerCls = CALayer.class;
    I27TBInstall(layerCls, @selector(setMask:), (IMP)I27TBSetMask, (IMP *)&I27TBOrigSetMask, 3);
    if (!I27TBOrigRenderInContext) {
        SEL sel = @selector(renderInContext:);
        Method m = class_getInstanceMethod(layerCls, sel);
        if (m && method_getNumberOfArguments(m) == 3) {
            char ret[8] = {0}, arg[64] = {0};
            method_getReturnType(m, ret, sizeof(ret));
            method_getArgumentType(m, 2, arg, sizeof(arg));
            if (ret[0] == 'v' && arg[0] == '^') {
                IMP orig = method_getImplementation(m);
                if (orig && orig != (IMP)I27TBRenderInContext) {
                    I27TBOrigRenderInContext = (void (*)(CALayer *, SEL, CGContextRef))orig;
                    if (!class_addMethod(layerCls, sel, (IMP)I27TBRenderInContext, method_getTypeEncoding(m))) {
                        I27TBOrigRenderInContext = (void (*)(CALayer *, SEL, CGContextRef))method_setImplementation(m, (IMP)I27TBRenderInContext);
                    }
                }
            }
        }
    }
}

static void I27TBInstallPortalHooks(void) {
    Class portalLayerCls = NSClassFromString(@"CAPortalLayer");
    if (portalLayerCls) {
        I27TBPortalLayerClass = portalLayerCls;
        SEL sel = NSSelectorFromString(@"setSourceLayer:");
        if (sel) {
            I27TBInstall(portalLayerCls, sel, (IMP)I27TBPortalSetSourceLayer, (IMP *)&I27TBOrigPortalSetSourceLayer, 3);
        }
    }
    Class portalViewCls = NSClassFromString(@"_UIPortalView");
    if (portalViewCls) {
        SEL setSel = NSSelectorFromString(@"setSourceView:");
        if (setSel) {
            I27TBInstall(portalViewCls, setSel, (IMP)I27TBPortalViewSetSourceView, (IMP *)&I27TBOrigPortalViewSetSourceView, 3);
        }
        if (!I27TBOrigPortalViewInitWithSourceView) {
            SEL initSel = NSSelectorFromString(@"initWithSourceView:");
            Method m = initSel ? class_getInstanceMethod(portalViewCls, initSel) : NULL;
            if (m && method_getNumberOfArguments(m) == 3) {
                char ret[8] = {0}, arg[16] = {0};
                method_getReturnType(m, ret, sizeof(ret));
                method_getArgumentType(m, 2, arg, sizeof(arg));
                if (ret[0] == '@' && arg[0] == '@') {
                    IMP orig = method_getImplementation(m);
                    if (orig && orig != (IMP)I27TBPortalViewInitWithSourceView) {
                        I27TBOrigPortalViewInitWithSourceView = (id (*)(UIView *, SEL, UIView *))orig;
                        if (!class_addMethod(portalViewCls, initSel, (IMP)I27TBPortalViewInitWithSourceView, method_getTypeEncoding(m))) {
                            I27TBOrigPortalViewInitWithSourceView = (id (*)(UIView *, SEL, UIView *))method_setImplementation(m, (IMP)I27TBPortalViewInitWithSourceView);
                        }
                    }
                }
            }
        }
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
    I27TBInstallSnapshotHooks(cls);
    I27TBInstallLayerHooks();
    I27TBInstallPortalHooks();
    I27TBSystemTabNote(I27TBOrigLayout ? @"own-replacement-hooks-installed" : @"layout-hook-rejected", nil);
}

void I27TBInstallHostHooks(void) {
    if (!NSThread.isMainThread || !I27TBCanInstallHooks() || I27TBSystemTabIsCapturing()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ I27TBInstallAll(); });
}
