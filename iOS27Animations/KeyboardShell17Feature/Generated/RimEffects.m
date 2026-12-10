// Additive contour only: the original keyboard drawing and input paths are untouched.
// Edge-profile math and layered shadow/shade/glow rendering adapted from KeyboardGlass.
#import "KeyboardShell.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import "GlassPlatterEdges.h"
#import "KeyboardContourMath.h"
#import "KeyboardContour.h"

static const CGFloat KSGRadius = 30.0;
static const CGFloat KSGBrightness = 1.0;
static const CGFloat KSGThickness = 0.5;
static const CGFloat KSGCornerShape = 2.0;
static NSMapTable<UIView *, UIView *> *KSGOverlays;

@interface KSGContour : UIView
@property(nonatomic, strong) CALayer *shadowLayer;
@property(nonatomic, strong) CALayer *shadeLayer;
@property(nonatomic, strong) CALayer *glowLayer;
@property(nonatomic, strong) NSArray *key;
@property(nonatomic, strong) NSArray *appliedKey;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSUInteger failures;
@property(nonatomic) BOOL inFlight;
@property(nonatomic) CFTimeInterval retryAfter;
@property(nonatomic) BOOL shadowReady;
@property(nonatomic) CGSize shadowSize;
@property(nonatomic) CGFloat shadowCorner;
@property(nonatomic) BOOL shadowBottom;
@end

@interface KSGEdgeImages : NSObject
@property(nonatomic, strong) UIImage *shade;
@property(nonatomic, strong) UIImage *glow;
@end

@implementation KSGEdgeImages
@end

static KSGEdgeImages *KSGMakeEdgeImages(CGSize size, CGFloat radius, CGFloat scale, BOOL dark,
                                        CGFloat brightness, CGFloat thickness, CGFloat shape);
static void KSGRequestEdges(UIView *layout, KSGContour *view, CGSize size, CGFloat radius,
                            CGFloat scale, BOOL dark, CGFloat brightness, CGFloat thickness, CGFloat shape);

@implementation KSGContour
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.opaque = NO;
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.isAccessibilityElement = NO;
        self.accessibilityElementsHidden = YES;
        self.clipsToBounds = NO;
        self.layer.masksToBounds = NO;

        NSDictionary *noAnim = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"contents": NSNull.null,
            @"shadowPath": NSNull.null,
            @"hidden": NSNull.null
        };
        _shadowLayer = [CALayer layer];
        _shadeLayer = [CALayer layer];
        _glowLayer = [CALayer layer];
        _shadowLayer.actions = noAnim;
        _shadeLayer.actions = noAnim;
        _glowLayer.actions = noAnim;
        [_glowLayer setCompositingFilter:@"plusL"];
        [self.layer addSublayer:_shadowLayer];
        [self.layer addSublayer:_shadeLayer];
        [self.layer addSublayer:_glowLayer];
    }
    return self;
}
@end

static KSGEdgeImages *KSGMakeEdgeImages(CGSize size, CGFloat radius, CGFloat scale, BOOL dark,
                                        CGFloat brightness, CGFloat thickness, CGFloat shape) {
    const CGFloat margin = 3.0;
    CGSize pixels = CGSizeMake(round((size.width + 2.0 * margin) * scale),
                               round((size.height + 2.0 * margin) * scale));
    if (!isfinite(pixels.width) || !isfinite(pixels.height) ||
        pixels.width < 1 || pixels.height < 1 ||
        pixels.width > 8192 || pixels.height > 8192 ||
        pixels.width * pixels.height > 8.0 * 1024.0 * 1024.0) {
        return nil;
    }
    int w = (int)pixels.width;
    int h = (int)pixels.height;
    size_t length = (size_t)w * (size_t)h * 4;
    uint8_t *shade = calloc(1, length);
    uint8_t *glow = calloc(1, length);
    if (!shade || !glow) {
        free(shade);
        free(glow);
        return nil;
    }
    const CGFloat inset = MIN(2.0, MIN(size.width, size.height) / 4.0) * scale;
    BOOL ok = NGKeyboardRenderEdges(w, h,
                                    (margin + size.width / 2.0) * scale,
                                    (margin + size.height / 2.0) * scale,
                                    size.width * scale / 2.0 - inset,
                                    size.height * scale / 2.0 - inset,
                                    MAX(0, radius * scale - inset),
                                    0.50 + thickness, brightness, dark, shade, glow, shape);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef a = (ok && space) ? CGBitmapContextCreate(
        shade, w, h, 8, (size_t)w * 4, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst) : NULL;
    CGContextRef b = (ok && space) ? CGBitmapContextCreate(
        glow, w, h, 8, (size_t)w * 4, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst) : NULL;
    CGImageRef ai = a ? CGBitmapContextCreateImage(a) : NULL;
    CGImageRef bi = b ? CGBitmapContextCreateImage(b) : NULL;
    KSGEdgeImages *pair = nil;
    if (ai && bi) {
        pair = [KSGEdgeImages new];
        pair.shade = [UIImage imageWithCGImage:ai scale:scale orientation:UIImageOrientationUp];
        pair.glow = [UIImage imageWithCGImage:bi scale:scale orientation:UIImageOrientationUp];
    }
    if (ai) CGImageRelease(ai);
    if (bi) CGImageRelease(bi);
    if (a) CGContextRelease(a);
    if (b) CGContextRelease(b);
    if (space) CGColorSpaceRelease(space);
    free(shade);
    free(glow);
    return pair;
}

static void KSGRequestEdges(UIView *layout, KSGContour *view, CGSize size, CGFloat radius,
                            CGFloat scale, BOOL dark, CGFloat brightness, CGFloat thickness, CGFloat shape) {
    NSArray *key = @[@(size.width), @(size.height), @(radius), @(scale),
                     @(dark), @(brightness), @(thickness), @(shape)];
    if (![view.key isEqual:key]) {
        view.key = key;
        view.generation++;
        view.failures = 0;
        view.retryAfter = 0;
    }
    if ([view.appliedKey isEqual:key] || view.inFlight) return;
    if (view.failures >= 3) {
        if (CACurrentMediaTime() < view.retryAfter) return;
        view.failures = 0;
    }
    static dispatch_queue_t queue;
    static NSCache<NSArray *, KSGEdgeImages *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.keyboardshell17.edges", DISPATCH_QUEUE_SERIAL);
        cache = [NSCache new];
        cache.countLimit = 6;
        cache.totalCostLimit = 24 * 1024 * 1024;
    });
    KSGEdgeImages *cached = [cache objectForKey:key];
    if (cached.shade.CGImage && cached.glow.CGImage) {
        view.shadeLayer.contents = (__bridge id)cached.shade.CGImage;
        view.glowLayer.contents = (__bridge id)cached.glow.CGImage;
        view.shadeLayer.contentsScale = scale;
        view.glowLayer.contentsScale = scale;
        view.shadeLayer.hidden = NO;
        view.glowLayer.hidden = NO;
        view.appliedKey = key;
        view.failures = 0;
        view.retryAfter = 0;
        return;
    }
    NSUInteger generation = view.generation;
    view.inFlight = YES;
    __weak UIView *weakLayout = layout;
    __weak KSGContour *weakView = view;
    dispatch_async(queue, ^{
        @autoreleasepool {
            KSGEdgeImages *images = [cache objectForKey:key];
            if (!images) {
                images = KSGMakeEdgeImages(size, radius, scale, dark, brightness, thickness, shape);
                if (images) {
                    NSUInteger cost = (NSUInteger)(images.shade.size.width * scale *
                                                   images.shade.size.height * scale * 8.0);
                    [cache setObject:images forKey:key cost:cost];
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                UIView *currentLayout = weakLayout;
                KSGContour *active = weakView;
                if (!currentLayout || !active) return;
                if ([KSGOverlays objectForKey:currentLayout] != active || !active.superview ||
                    !Visible(active.superview) || !Visible(currentLayout)) {
                    active.inFlight = NO;
                    return;
                }
                active.inFlight = NO;
                if (active.generation != generation) {
                    QueueRefresh();
                    return;
                }
                if (!images.shade.CGImage || !images.glow.CGImage) {
                    active.failures++;
                    active.retryAfter = CACurrentMediaTime() + 1.0;
                    if (active.failures < 3) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            UIView *retryLayout = weakLayout;
                            KSGContour *retryView = weakView;
                            if (retryLayout && retryView && retryView.generation == generation &&
                                [KSGOverlays objectForKey:retryLayout] == retryView) {
                                QueueRefresh();
                            }
                        });
                    }
                    return;
                }
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                active.shadeLayer.contents = (__bridge id)images.shade.CGImage;
                active.glowLayer.contents = (__bridge id)images.glow.CGImage;
                active.shadeLayer.contentsScale = scale;
                active.glowLayer.contentsScale = scale;
                active.shadeLayer.hidden = NO;
                active.glowLayer.hidden = NO;
                active.appliedKey = key;
                active.failures = 0;
                active.retryAfter = 0;
                [CATransaction commit];
            });
        }
    });
}

void KSGInitializeContours(void) {
    KSGOverlays = [NSMapTable weakToStrongObjectsMapTable];
}

void KSGRemoveContourForLayout(UIView *layout) {
    if (!layout || !KSGOverlays) return;
    KSGContour *view = (KSGContour *)[KSGOverlays objectForKey:layout];
    if (!view) return;
    view.generation++;
    view.inFlight = NO;
    [view removeFromSuperview];
    [KSGOverlays removeObjectForKey:layout];
}

void KSGClearAllContours(void) {
    if (!KSGOverlays) return;
    for (UIView *layout in KSGOverlays.keyEnumerator.allObjects) {
        KSGRemoveContourForLayout(layout);
    }
}

static UIView *KSGContourHost(UIView *layout, UIView *plane, UIWindow *window) {
    UIView *host = Ancestor(layout, @"UIInputSetHostView");
    if (!host) {
        UIView *outlineHost = KeyboardOutlineHost(plane);
        if (outlineHost && outlineHost.superview && outlineHost.superview != window) {
            host = outlineHost.superview;
        }
    }
    if (!host) host = Ancestor(layout, @"UIKeyboardImpl") ?: layout;
    return (host && host != window && Visible(host)) ? host : nil;
}

void KSGRefreshContours(NSMapTable<UIWindow *, UIView *> *frontLayouts,
                        NSMapTable<UIWindow *, UIView *> *frontPlanes) {
    NSMutableSet<UIView *> *seen = [NSMutableSet set];
    for (UIWindow *window in frontLayouts.keyEnumerator.allObjects) {
        UIView *layout = [frontLayouts objectForKey:window];
        UIView *plane = [frontPlanes objectForKey:window];
        KSKThemeState *state = [states objectForKey:window];
        if (!layout || !plane || !Current(state) || IsSecure(layout, KeyboardImpl(layout)) ||
            PreparingSnapshot(window) || window.hidden || window.alpha <= 0.02 ||
            Flag(layout, @selector(isTrackpadMode)) ||
            Flag(KeyboardImpl(layout), @selector(isTrackpadMode))) continue;

        CGRect surfaceInWindow = KeyboardSurfaceBounds(plane, window);
        if (CGRectIsNull(surfaceInWindow) || CGRectIsEmpty(surfaceInWindow) ||
            surfaceInWindow.size.width < 210 || surfaceInWindow.size.height < 80 ||
            CGRectGetMinY(surfaceInWindow) >= CGRectGetMaxY(window.bounds) - 2.0 ||
            !CGRectIntersectsRect(window.bounds, surfaceInWindow)) continue;

        UIView *host = KSGContourHost(layout, plane, window);
        if (!host) continue;

        CGRect surface = KeyboardSurfaceBounds(plane, host);
        if (CGRectIsNull(surface) || CGRectIsEmpty(surface) ||
            surface.size.width < 210 || surface.size.height < 80) continue;

        CGFloat scale = window.screen.scale > 0 ? window.screen.scale : UIScreen.mainScreen.scale;
        if (isfinite(scale) && scale > 0) {
            CGFloat x0 = round(surface.origin.x * scale) / scale;
            CGFloat y0 = round(surface.origin.y * scale) / scale;
            CGFloat w0 = round(surface.size.width * scale) / scale;
            CGFloat h0 = round(surface.size.height * scale) / scale;
            if (w0 > 0 && h0 > 0) surface = CGRectMake(x0, y0, w0, h0);
        } else {
            scale = 1.0;
        }

        [seen addObject:layout];
        KSGContour *view = (KSGContour *)[KSGOverlays objectForKey:layout];
        if (!view) {
            view = [[KSGContour alloc] initWithFrame:surface];
            view.layer.zPosition = 98;
            [KSGOverlays setObject:view forKey:layout];
            NSLog(@"[KeyboardShell17] contour attached %@ -> %@",
                  NSStringFromClass(layout.class), NSStringFromClass(host.class));
        }
        if (view.superview != host) {
            [view removeFromSuperview];
            [host addSubview:view];
        }
        if (view.layer.zPosition != 98) view.layer.zPosition = 98;

        BOOL dark = KSGIsDark(plane);
        BOOL bottom = CGRectGetMaxY(surfaceInWindow) < CGRectGetMaxY(window.bounds) - 10.0;
        CGRect bounds = CGRectMake(0, 0, surface.size.width, surface.size.height);
        CGRect insetBounds = CGRectInset(bounds, -3.0, -3.0);
        CGFloat radius = MIN(KSGRadius, MIN(bounds.size.width, bounds.size.height) / 2.0);

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!CGRectEqualToRect(view.frame, surface)) view.frame = surface;
        if (!CGRectEqualToRect(view.shadeLayer.frame, insetBounds)) view.shadeLayer.frame = insetBounds;
        if (!CGRectEqualToRect(view.glowLayer.frame, insetBounds)) view.glowLayer.frame = insetBounds;
        if (!CGRectEqualToRect(view.shadowLayer.frame, bounds)) view.shadowLayer.frame = bounds;

        if (!view.shadowReady || !CGSizeEqualToSize(view.shadowSize, bounds.size) ||
            fabs(view.shadowCorner - radius) > 0.01 || view.shadowBottom != bottom) {
            CGPathRef path = NULL;
            if (bottom) {
                path = NGCreateKeyboardContour(bounds, radius, KSGCornerShape);
            } else {
                UIBezierPath *topOnly = [UIBezierPath bezierPathWithRoundedRect:bounds
                                                              byRoundingCorners:(UIRectCornerTopLeft | UIRectCornerTopRight)
                                                                    cornerRadii:CGSizeMake(radius, radius)];
                path = CGPathRetain(topOnly.CGPath);
            }
            view.shadowLayer.shadowPath = path;
            if (path) CGPathRelease(path);
            view.shadowSize = bounds.size;
            view.shadowCorner = radius;
            view.shadowBottom = bottom;
        }
        if (!view.shadowReady) {
            view.shadowLayer.shadowColor = UIColor.blackColor.CGColor;
            view.shadowLayer.shadowOffset = CGSizeMake(0, 8.03);
            view.shadowLayer.shadowRadius = 2.8 * (0.5 + KSGThickness);
            view.shadowLayer.shadowOpacity = (float)(0.015 * KSGBrightness);
            view.shadowReady = YES;
        }
        KSGRequestEdges(layout, view, bounds.size, radius, scale, dark,
                        KSGBrightness, KSGThickness, KSGCornerShape);
        [CATransaction commit];
    }

    for (UIView *layout in KSGOverlays.keyEnumerator.allObjects) {
        if ([seen containsObject:layout]) continue;
        KSGContour *view = (KSGContour *)[KSGOverlays objectForKey:layout];
        view.generation++;
        view.inFlight = NO;
        [view removeFromSuperview];
        [KSGOverlays removeObjectForKey:layout];
    }
}
