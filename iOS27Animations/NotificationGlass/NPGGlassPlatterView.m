#import "NPGGlassPlatterView.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <stdlib.h>
#import <limits.h>
#import <stdint.h>
#import <string.h>

// Same inputs and exact equality as the former NSNumber array, without
// allocating an NSArray and nine boxed values for every layout callback.
typedef struct {
    CGFloat chromeWidth, chromeHeight, imageWidth, imageHeight;
    CGFloat scale, radius, brightness, thickness;
    BOOL dark;
} NPGEdgeRenderKey;

static BOOL NPGEdgeRenderKeysEqual(NPGEdgeRenderKey a, NPGEdgeRenderKey b) {
    return a.chromeWidth == b.chromeWidth && a.chromeHeight == b.chromeHeight &&
           a.imageWidth == b.imageWidth && a.imageHeight == b.imageHeight &&
           a.scale == b.scale && a.radius == b.radius &&
           a.brightness == b.brightness && a.thickness == b.thickness && a.dark == b.dark;
}

@interface NPGGlassPlatterView ()
@property(nonatomic,strong) UIView *platter;
@property(nonatomic,strong) UIVisualEffectView *dynamicBlurView;
@property(nonatomic,strong) UIView *overlapOcclusionView;
@property(nonatomic,strong) UIImageView *fixedMaterialView;
@property(nonatomic,strong) UIView *blurOpacityMaskView;
@property(nonatomic,strong) UIViewPropertyAnimator *blurAnimator;
@property(nonatomic,strong) CALayer *shadowLayer;
@property(nonatomic,strong) CALayer *stackShadeLayer;
@property(nonatomic) BOOL rearGlowUsesAlphaCompositing;
@property(nonatomic,strong) CALayer *edgeShadeLayer;
@property(nonatomic,strong) CALayer *edgeGlowLayer;
@property(nonatomic) NPGEdgeRenderKey edgeRenderKey;
@property(nonatomic) BOOL hasEdgeRenderKey;
@property(nonatomic) CGSize shadowSize;
@property(nonatomic) CGFloat shadowCornerRadius;
@property(nonatomic) CGFloat shadowBrightness;
@property(nonatomic) CGFloat shadowThickness;
- (void)npg_setup;
- (void)npg_updateBlurStyle;
- (void)npg_updateFixedMaterialAppearance;
- (void)npg_updateStackAppearance;
- (void)npg_updateEdgeAppearance;
- (void)npg_updateEdges;
- (void)npg_updateShadow;
- (CGRect)npg_chromeRect;
+ (BOOL)npg_makeEdgeImages:(CGSize)size body:(CGRect)body radius:(CGFloat)cornerRadius scale:(CGFloat)scale dark:(BOOL)dark brightness:(CGFloat)brightness thickness:(CGFloat)thickness antialias:(BOOL)aa shade:(CGImageRef *)shade glow:(CGImageRef *)glow;
@end

static CGFloat NPGCoverage(CGFloat distance, CGFloat nx, CGFloat ny);
static const CGFloat kBodyInset = 2.0/3.0;
static const CGFloat kChromeInset = 1.0/3.0;
static const CGFloat kChromeOutset = 1.0/6.0;
static const CGFloat kShadowSigma = 2.8;
static const CGFloat kShadowOffset = 8.03;
static const CGFloat kShadowOpacity = 0.015;
static const CGFloat kEdgeRimIntensity = 2.00;
static const CGFloat kRimMargin = 1.0;
static CFStringRef const kNPGPreferencesDomain = CFSTR("com.ning.notificationplatterglass");
static CFStringRef const kNPGBlurStyleKey = CFSTR("BlurStyleIndex");
static CFStringRef const kNPGBlurIntensityKey = CFSTR("BlurIntensityPercent");
static CFStringRef const kNPGBlurOpacityKey = CFSTR("BlurOpacityPercent");
static CFStringRef const kNPGEdgeBrightnessKey = CFSTR("EdgeBrightnessPercent");
static CFStringRef const kNPGEdgeThicknessKey = CFSTR("EdgeThicknessPercent");
static CFStringRef const kNPGPreferencesChanged = CFSTR("com.ning.notificationplatterglass.preferences-changed");

static UIBlurEffectStyle NPGBlurStyleForIndex(NSInteger index) {
    static const UIBlurEffectStyle styles[] = {
        UIBlurEffectStyleSystemUltraThinMaterial, UIBlurEffectStyleSystemThinMaterial,
        UIBlurEffectStyleSystemMaterial, UIBlurEffectStyleSystemThickMaterial,
        UIBlurEffectStyleSystemChromeMaterial,
        UIBlurEffectStyleSystemUltraThinMaterialLight, UIBlurEffectStyleSystemThinMaterialLight,
        UIBlurEffectStyleSystemMaterialLight, UIBlurEffectStyleSystemThickMaterialLight,
        UIBlurEffectStyleSystemChromeMaterialLight,
        UIBlurEffectStyleSystemUltraThinMaterialDark, UIBlurEffectStyleSystemThinMaterialDark,
        UIBlurEffectStyleSystemMaterialDark, UIBlurEffectStyleSystemThickMaterialDark,
        UIBlurEffectStyleSystemChromeMaterialDark,
        UIBlurEffectStyleExtraLight, UIBlurEffectStyleLight, UIBlurEffectStyleDark,
        UIBlurEffectStyleRegular, UIBlurEffectStyleProminent
    };
    return (index >= 0 && index < (NSInteger)(sizeof(styles) / sizeof(styles[0]))) ? styles[index] : styles[9];
}

static NSInteger NPGReadBlurStyle(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(kNPGBlurStyleKey, kNPGPreferencesDomain);
    NSInteger index = 9;
    if (value && CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)value, kCFNumberNSIntegerType, &index);
    if (value) CFRelease(value);
    return (index >= 0 && index <= 20) ? index : 9;
}

static CGFloat NPGReadBlurIntensity(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(kNPGBlurIntensityKey, kNPGPreferencesDomain);
    CGFloat percent = 100.0;
    if (value && CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)value, kCFNumberCGFloatType, &percent);
    if (value) CFRelease(value);
    return fmin(fmax(percent, 0.0), 100.0) / 100.0;
}

static CGFloat NPGReadBlurOpacity(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(kNPGBlurOpacityKey, kNPGPreferencesDomain);
    CGFloat percent = 100.0;
    if (value && CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)value, kCFNumberCGFloatType, &percent);
    if (value) CFRelease(value);
    return fmin(fmax(percent, 0.0), 100.0) / 100.0;
}

static CGFloat NPGReadEdgeValue(CFStringRef key, CGFloat fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, kNPGPreferencesDomain);
    CGFloat percent = fallback;
    if (value && CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)value, kCFNumberCGFloatType, &percent);
    if (value) CFRelease(value);
    return fmin(fmax(percent, 0.0), 100.0) / 100.0;
}

static UIImage *NPGCreateFixedRegularImage(BOOL dark, CGFloat intensity) {
    const size_t width = 256, height = 256;
    NSMutableData *data = [NSMutableData dataWithLength:width * height * 4];
    uint8_t *pixels = data.mutableBytes;
    CGFloat strength = fmin(fmax(intensity, 0.0), 1.0);
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            CGFloat u = ((CGFloat)x + 0.5) / width, v = ((CGFloat)y + 0.5) / height;
            CGFloat cloudA = sin((u * 1.7 + v * 1.2) * 2.0 * M_PI);
            CGFloat cloudB = cos((u * 1.1 - v * 1.9) * 2.0 * M_PI);
            CGFloat cloudC = sin((u * 2.4 + v * 0.6) * 2.0 * M_PI);
            CGFloat cloud = 0.48 * cloudA + 0.34 * cloudB + 0.18 * cloudC;
            uint32_t hash = (uint32_t)(x * 374761393u + y * 668265263u);
            hash = (hash ^ (hash >> 13)) * 1274126177u;
            CGFloat grain = ((CGFloat)(hash ^ (hash >> 16)) / 4294967295.0) - 0.5;
            CGFloat topSheen = pow(fmax(0.0, 1.0 - v), 2.0);
            CGFloat sideGlow = exp(-pow((u - 0.12) / 0.20, 2.0));
            CGFloat lowerShade = pow(v, 3.0);
            CGFloat base = dark ? 0.655 : 0.720;
            CGFloat haze = strength * (0.018 * cloud + 0.003 * grain);
            CGFloat sheen = 0.034 * topSheen + 0.014 * sideGlow;
            CGFloat values[3] = {
                base - 0.012 + sheen + haze - 0.010 * lowerShade,
                base + sheen + haze - 0.009 * lowerShade,
                base + 0.018 + 0.90 * sheen + haze - 0.007 * lowerShade
            };
            CGFloat alpha = fmin(fmax(0.84 + 0.09 * topSheen + 0.04 * sideGlow - 0.035 * lowerShade, 0.80), 0.98);
            size_t offset = (y * width + x) * 4;
            for (size_t channel = 0; channel < 3; channel++) {
                CGFloat premultiplied = fmin(fmax(values[channel], 0.0), 1.0) * alpha;
                pixels[offset + channel] = (uint8_t)lrint(premultiplied * 255.0);
            }
            pixels[offset + 3] = (uint8_t)lrint(alpha * 255.0);
        }
    }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = colorSpace ? CGBitmapContextCreate(pixels, width, height, 8, width * 4, colorSpace,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    CGImageRef cgImage = context ? CGBitmapContextCreateImage(context) : NULL;
    UIImage *image = cgImage ? [UIImage imageWithCGImage:cgImage scale:1.0 orientation:UIImageOrientationUp] : nil;
    if (cgImage) CGImageRelease(cgImage);
    if (context) CGContextRelease(context);
    if (colorSpace) CGColorSpaceRelease(colorSpace);
    return image;
}

static UIImage *NPGFixedRegularImage(BOOL dark, CGFloat intensity) {
    static NSCache<NSNumber *, UIImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSCache new]; cache.countLimit = 8; cache.totalCostLimit = 2 * 1024 * 1024;
    });
    NSInteger level = (NSInteger)lrint(fmin(fmax(intensity, 0.0), 1.0) * 20.0);
    NSNumber *key = @(level + (dark ? 21 : 0));
    UIImage *image = [cache objectForKey:key];
    if (image == nil) {
        image = NPGCreateFixedRegularImage(dark, (CGFloat)level / 20.0);
        if (image) [cache setObject:image forKey:key cost:CGImageGetBytesPerRow(image.CGImage) * CGImageGetHeight(image.CGImage)];
    }
    return image;
}

typedef struct {
    NSInteger blurStyleIndex;
    CGFloat blurIntensity;
    CGFloat blurOpacity;
    CGFloat edgeBrightness;
    CGFloat edgeThickness;
    BOOL loaded;
} NPGCachedPrefs;

static NPGCachedPrefs gNPGCachedPrefs;
static NSHashTable<NPGGlassPlatterView *> *gNPGLivePlatters;

static void NPGReloadPreferencesCache(void) {
    gNPGCachedPrefs.blurStyleIndex = NPGReadBlurStyle();
    gNPGCachedPrefs.blurIntensity = NPGReadBlurIntensity();
    gNPGCachedPrefs.blurOpacity = NPGReadBlurOpacity();
    gNPGCachedPrefs.edgeBrightness = NPGReadEdgeValue(kNPGEdgeBrightnessKey, 100.0);
    gNPGCachedPrefs.edgeThickness = NPGReadEdgeValue(kNPGEdgeThicknessKey, 50.0);
    gNPGCachedPrefs.loaded = YES;
}

static void NPGPreferencesDidChange(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                    const void *object, CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        CFPreferencesAppSynchronize(kNPGPreferencesDomain);
        NPGReloadPreferencesCache();
        for (NPGGlassPlatterView *view in gNPGLivePlatters.allObjects) {
            [view npg_updateBlurStyle];
        }
    });
}

static void NPGEnsurePreferencesObserver(NPGGlassPlatterView *view) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gNPGLivePlatters = [NSHashTable weakObjectsHashTable];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), &gNPGCachedPrefs,
            NPGPreferencesDidChange, kNPGPreferencesChanged, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    });
    if (!gNPGCachedPrefs.loaded) NPGReloadPreferencesCache();
    if (view) [gNPGLivePlatters addObject:view];
}

static CGFloat NPGCoverage(CGFloat distance, CGFloat nx, CGFloat ny) {
    CGFloat major = MAX(fabs(nx), fabs(ny)), minor = MIN(fabs(nx), fabs(ny));
    CGFloat outer = (major + minor) / 2.0, off = fabs(distance);
    if (off >= outer) return distance < 0 ? 1 : 0;
    if (off <= (major - minor) / 2.0 || minor < 0.0001) return MIN(MAX(0.5 - distance / major, 0), 1);
    CGFloat tail = outer - off, area = tail * tail / (2.0 * major * minor);
    return distance < 0 ? 1 - area : area;
}

typedef struct {
    uint8_t shadeAlpha;
    uint8_t glowValue;
} NPGEdgePixel;

static CGPathRef NPGCreateRoundedRectPath(CGRect rect, CGFloat radius) {
    return CGPathCreateWithRoundedRect(rect, radius, radius, NULL);
}

static void NPGWriteEdgePixel(NPGEdgePixel pixel, uint8_t *shadeBytes, uint8_t *glowBytes, NSUInteger offset) {
    shadeBytes[offset + 3] = pixel.shadeAlpha;
    glowBytes[offset] = pixel.glowValue;
    glowBytes[offset + 1] = pixel.glowValue;
    glowBytes[offset + 2] = pixel.glowValue;
    glowBytes[offset + 3] = pixel.glowValue;
}

static void NPGFillFlatEdgeSpan(NPGEdgePixel pixel, uint8_t *shadeBytes, uint8_t *glowBytes,
                                int width, int y, int startX, int endX) {
    if (startX >= endX) return;
    NSUInteger first = ((NSUInteger)y * (NSUInteger)width + (NSUInteger)startX) * 4;
    for (int x = startX; x < endX; x++)
        shadeBytes[first + (NSUInteger)(x - startX) * 4 + 3] = pixel.shadeAlpha;
    memset(glowBytes + first, pixel.glowValue, (NSUInteger)(endX - startX) * 4);
}

static NPGEdgePixel NPGMakeEdgePixel(CGFloat dx, CGFloat dy, CGFloat qx, CGFloat qy,
                                     CGFloat radius, CGFloat widthScale, CGFloat lightScale,
                                     BOOL dark, BOOL antialias, const CGFloat *profile,
                                     NSInteger profileCount) {
    CGFloat ox = MAX(qx, 0), oy = MAX(qy, 0), len = sqrt(ox * ox + oy * oy);
    CGFloat dist = len + MIN(MAX(qx, qy), 0) - radius;
    CGFloat nx = 0, ny = dy < 0 ? -1 : 1;
    if (len > 0.0001) { nx = (dx < 0 ? -1 : 1) * ox / len; ny = (dy < 0 ? -1 : 1) * oy / len; }
    else if (qx > qy) { nx = dx < 0 ? -1 : 1; ny = 0; }
    CGFloat side = pow(nx * nx, 3), vertical = pow(ny * ny, 0.8), shade = 0, glow = 0;
    if (antialias) {
        CGFloat inside = NPGCoverage(dist, nx, ny);
        CGFloat near = NPGCoverage(dist - widthScale, nx, ny);
        CGFloat far = NPGCoverage(dist - 2.0 * widthScale, nx, ny);
        CGFloat firstBand = dark ? (0.70 * side) : (0.12 + 0.23 * side);
        CGFloat secondBand = dark ? (0.34 * side) : (0.06 + 0.11 * side);
        shade = (near - inside) * firstBand + (far - near) * secondBand;
        if (inside > 0) {
            CGFloat depth = MAX(-dist, 0), p = depth / MAX(widthScale, 0.1) - 0.5, gl = 0;
            if (p < profileCount - 1) {
                if (p <= 0) gl = profile[0];
                else { NSInteger i = (NSInteger)p; CGFloat f = p - i; gl = profile[i] + (profile[i + 1] - profile[i]) * f; }
            }
            glow = gl * vertical * inside * lightScale * kEdgeRimIntensity;
            if (ny < 0) shade += 0.016 * exp(-pow((depth - 33 * widthScale) / (18 * widthScale), 2)) * ny * ny * inside;
            shade += 0.021 * exp(-pow(depth / (35 * widthScale), 2)) * nx * nx * inside;
        }
    }
    NPGEdgePixel pixel;
    pixel.shadeAlpha = (uint8_t)(MIN(MAX(shade * lightScale * 1.15, 0), 1) * 255);
    pixel.glowValue = (uint8_t)(MIN(MAX(glow, 0), 255));
    return pixel;
}

typedef struct {
    NPGEdgePixel pixel;
    BOOL valid;
} NPGColumnEdgeSample;

// On a vertical straight side, qx > 0 and qy <= 0 make the signed distance
// and normal independent of y. Cache the exact existing result per column;
// all corner/diagonal/other pixels still use the unchanged full equation.
static NPGEdgePixel NPGMakeColumnEdgePixel(NPGColumnEdgeSample *columns, int x,
                                            CGFloat dx, CGFloat dy, CGFloat qx, CGFloat qy,
                                            CGFloat radius, CGFloat widthScale, CGFloat lightScale,
                                            BOOL dark, BOOL antialias, const CGFloat *profile,
                                            NSInteger profileCount) {
    if (columns && qy <= 0 && qx > 0) {
        if (!columns[x].valid) {
            columns[x].pixel = NPGMakeEdgePixel(dx, dy, qx, qy, radius, widthScale,
                                                lightScale, dark, antialias, profile, profileCount);
            columns[x].valid = YES;
        }
        return columns[x].pixel;
    }
    return NPGMakeEdgePixel(dx, dy, qx, qy, radius, widthScale,
                            lightScale, dark, antialias, profile, profileCount);
}

@interface NPGEdgeImagePair : NSObject
@property(nonatomic,strong) UIImage *shade;
@property(nonatomic,strong) UIImage *glow;
@end
@implementation NPGEdgeImagePair
@end

static NPGEdgeImagePair *NPGCachedEdgeImages(CGSize size, CGRect body, CGFloat radius, CGFloat scale,
                                              BOOL dark, CGFloat brightness, CGFloat thickness) {
    static NSCache<NSString *, NPGEdgeImagePair *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSCache new]; cache.countLimit = 24; cache.totalCostLimit = 24 * 1024 * 1024; });
    NSString *key = [NSString stringWithFormat:@"%.17g:%.17g:%.17g:%.17g:%.17g:%.17g:%.17g:%.17g:%d:%.17g:%.17g",
        size.width, size.height, body.origin.x, body.origin.y, body.size.width, body.size.height,
        radius, scale, dark, brightness, thickness];
    NPGEdgeImagePair *cached = [cache objectForKey:key];
    if (cached.shade.CGImage && cached.glow.CGImage) return cached;

    CGImageRef shade = NULL, glow = NULL;
    if (![NPGGlassPlatterView npg_makeEdgeImages:size body:body radius:radius scale:scale
        dark:dark brightness:brightness thickness:thickness antialias:YES shade:&shade glow:&glow]) return nil;
    cached = [NPGEdgeImagePair new];
    cached.shade = [UIImage imageWithCGImage:shade scale:scale orientation:UIImageOrientationUp];
    cached.glow = [UIImage imageWithCGImage:glow scale:scale orientation:UIImageOrientationUp];
    NSUInteger cost = (NSUInteger)CGImageGetBytesPerRow(shade) * CGImageGetHeight(shade) +
                      (NSUInteger)CGImageGetBytesPerRow(glow) * CGImageGetHeight(glow);
    CGImageRelease(shade);
    CGImageRelease(glow);
    if (cached.shade.CGImage && cached.glow.CGImage) [cache setObject:cached forKey:key cost:cost];
    return cached;
}

@implementation NPGGlassPlatterView

+ (NSArray<NSNumber *> *)darkGlow { return @[@53,@38,@25,@10,@8,@7,@6,@5,@4,@4,@3,@3,@2,@2,@2,@1,@1]; }
+ (NSArray<NSNumber *> *)lightGlow { return @[@43,@30,@17,@6,@4,@3,@2,@2,@1,@1]; }

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) [self npg_setup];
    return self;
}

- (void)npg_setup {
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.userInteractionEnabled = NO;
    NPGEnsurePreferencesObserver(self);
    self.blurStyleIndex = -1;
    self.blurIntensity = gNPGCachedPrefs.blurIntensity;
    self.blurOpacity = gNPGCachedPrefs.blurOpacity;
    self.edgeBrightness = gNPGCachedPrefs.edgeBrightness;
    self.edgeThickness = gNPGCachedPrefs.edgeThickness;
    self.shadowBrightness = self.edgeBrightness;
    self.shadowThickness = self.edgeThickness;
    _platter = [UIView new];
    _platter.userInteractionEnabled = NO;
    _platter.clipsToBounds = YES;
    _dynamicBlurView = [[UIVisualEffectView alloc] initWithEffect:nil];
    _dynamicBlurView.userInteractionEnabled = NO;
    _dynamicBlurView.clipsToBounds = YES;
    _blurOpacityMaskView = [UIView new];
    _blurOpacityMaskView.backgroundColor = UIColor.whiteColor;
    [_platter addSubview:_dynamicBlurView];
    _overlapOcclusionView = [UIView new];
    _overlapOcclusionView.userInteractionEnabled = NO;
    _overlapOcclusionView.backgroundColor = [UIColor colorWithWhite:0.72 alpha:0.78];
    if (@available(iOS 13.0, *)) {
        _overlapOcclusionView.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithWhite:0.42 alpha:0.78]
                : [UIColor colorWithWhite:0.72 alpha:0.78];
        }];
    }
    [_platter addSubview:_overlapOcclusionView];
    _fixedMaterialView = [UIImageView new];
    _fixedMaterialView.userInteractionEnabled = NO;
    _fixedMaterialView.contentMode = UIViewContentModeScaleToFill;
    _fixedMaterialView.hidden = YES;
    [_platter addSubview:_fixedMaterialView];
    _overlapOcclusionView.hidden = YES;
    [self addSubview:_platter];
    _shadowLayer = [CALayer layer];
    _shadowLayer.actions = @{ @"bounds": [NSNull null], @"position": [NSNull null], @"contents": [NSNull null] };
    [self.layer addSublayer:_shadowLayer];
    _edgeShadeLayer = [CALayer layer];
    _edgeGlowLayer = [CALayer layer];
    NSDictionary *actions = @{ @"bounds": [NSNull null], @"position": [NSNull null], @"contents": [NSNull null] };
    _edgeShadeLayer.actions = actions; _edgeGlowLayer.actions = actions;
    [_edgeGlowLayer setCompositingFilter:@"plusL"];
    [self.layer addSublayer:_edgeShadeLayer];
    [self.layer addSublayer:_edgeGlowLayer];
    [self npg_updateBlurStyle];
    [self npg_updateEdgeAppearance];
}

- (void)setNotificationStackDepth:(NSUInteger)depth {
    depth = MIN(depth, (NSUInteger)2);
    if (_notificationStackDepth == depth) return;
    _notificationStackDepth = depth;
    [self npg_updateStackAppearance];
}

- (void)npg_updateStackAppearance {
    if (!_edgeGlowLayer) return;
    BOOL darkRearCard = self.notificationStackDepth > 0 &&
        self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    BOOL firstRearCard = self.notificationStackDepth == 1;
    float shadeOpacity = darkRearCard
        ? (float)((firstRearCard ? 0.24 : 0.32) * self.blurOpacity) : 0.0f;
    float glowOpacity = darkRearCard ? (firstRearCard ? 0.56f : 0.40f) : 1.0f;
    BOOL blendChanged = _rearGlowUsesAlphaCompositing != darkRearCard;
    if (!blendChanged && fabsf(_stackShadeLayer.opacity - shadeOpacity) < 0.001f &&
        fabsf(_edgeGlowLayer.opacity - glowOpacity) < 0.001f) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (shadeOpacity > 0.0f && !_stackShadeLayer) {
        _stackShadeLayer = [CALayer layer];
        _stackShadeLayer.backgroundColor = UIColor.blackColor.CGColor;
        _stackShadeLayer.frame = _platter.bounds;
        [_platter.layer addSublayer:_stackShadeLayer];
    }
    _stackShadeLayer.opacity = shadeOpacity;
    if (blendChanged) {
        [_edgeGlowLayer setCompositingFilter:darkRearCard ? nil : @"plusL"];
        _rearGlowUsesAlphaCompositing = darkRearCard;
    }
    _edgeGlowLayer.opacity = glowOpacity;
    [CATransaction commit];
}

- (void)setGlassCornerRadius:(CGFloat)glassCornerRadius {
    if (fabs(_glassCornerRadius - glassCornerRadius) < 0.001) return;
    _glassCornerRadius = glassCornerRadius;
    self.hasEdgeRenderKey = NO;
    self.shadowCornerRadius = 0;
    [self setNeedsLayout];
}

- (CGRect)npg_chromeRect { return CGRectInset(self.bounds, kChromeInset, -kChromeOutset); }

- (void)layoutSubviews {
    [super layoutSubviews];
    if (CGRectGetHeight(self.bounds) <= 2 || CGRectGetWidth(self.bounds) <= 2) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    CGRect body = CGRectInset([self npg_chromeRect], kBodyInset, kBodyInset);
    if (!CGRectEqualToRect(_platter.frame, body)) _platter.frame = body;
    CGFloat radius = self.glassCornerRadius > 0 ? self.glassCornerRadius : MIN(CGRectGetWidth(body), CGRectGetHeight(body)) / 2.0;
    if (fabs(_platter.layer.cornerRadius - radius) > 0.001) _platter.layer.cornerRadius = radius;
    if (![_platter.layer.cornerCurve isEqualToString:kCACornerCurveContinuous]) _platter.layer.cornerCurve = kCACornerCurveContinuous;
    CGRect materialBounds = _platter.bounds;
    if (_stackShadeLayer && !CGRectEqualToRect(_stackShadeLayer.frame, materialBounds))
        _stackShadeLayer.frame = materialBounds;
    if (!CGRectEqualToRect(_dynamicBlurView.frame, materialBounds)) _dynamicBlurView.frame = materialBounds;
    if (fabs(_dynamicBlurView.layer.cornerRadius - radius) > 0.001) _dynamicBlurView.layer.cornerRadius = radius;
    if (!CGRectEqualToRect(_overlapOcclusionView.frame, materialBounds)) _overlapOcclusionView.frame = materialBounds;
    if (fabs(_overlapOcclusionView.layer.cornerRadius - radius) > 0.001) _overlapOcclusionView.layer.cornerRadius = radius;
    if (![_overlapOcclusionView.layer.cornerCurve isEqualToString:kCACornerCurveContinuous]) _overlapOcclusionView.layer.cornerCurve = kCACornerCurveContinuous;
    if (![_dynamicBlurView.layer.cornerCurve isEqualToString:kCACornerCurveContinuous]) _dynamicBlurView.layer.cornerCurve = kCACornerCurveContinuous;
    if (!CGRectEqualToRect(_fixedMaterialView.frame, materialBounds)) _fixedMaterialView.frame = materialBounds;
    if (fabs(_fixedMaterialView.layer.cornerRadius - radius) > 0.001) _fixedMaterialView.layer.cornerRadius = radius;
    if (![_fixedMaterialView.layer.cornerCurve isEqualToString:kCACornerCurveContinuous]) _fixedMaterialView.layer.cornerCurve = kCACornerCurveContinuous;
    [self npg_applyBlurOpacity];
    [self npg_updateEdges];
    [self npg_updateShadow];
    [CATransaction commit];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) {
        [self npg_applyBlurOpacity];
        [self npg_updateEdgeAppearance];
        if (self.blurStyleIndex == 20) [self npg_updateFixedMaterialAppearance];
    }
}

- (void)npg_applyBlurOpacity {
    CGFloat maskAlpha = self.blurOpacity;
    if (fabs(_dynamicBlurView.alpha - 1.0) > 0.001) _dynamicBlurView.alpha = 1.0;
    // At 100% opacity (default), an opaque full-bounds maskView is a mathematical
    // identity that still forces an offscreen render pass per card in backboardd.
    if (maskAlpha >= 0.999) {
        if (_dynamicBlurView.maskView != nil) _dynamicBlurView.maskView = nil;
    } else {
        CGRect maskFrame = _dynamicBlurView.bounds;
        if (!CGRectEqualToRect(_blurOpacityMaskView.frame, maskFrame)) _blurOpacityMaskView.frame = maskFrame;
        if (fabs(_blurOpacityMaskView.alpha - maskAlpha) > 0.001) _blurOpacityMaskView.alpha = maskAlpha;
        if (_dynamicBlurView.maskView != _blurOpacityMaskView) _dynamicBlurView.maskView = _blurOpacityMaskView;
    }
    CGFloat veilAlpha = 0.65;
    if (fabs(_overlapOcclusionView.alpha - veilAlpha) > 0.001) _overlapOcclusionView.alpha = veilAlpha;
    if (fabs(_fixedMaterialView.alpha - self.blurOpacity) > 0.001) _fixedMaterialView.alpha = self.blurOpacity;
    if (_notificationStackDepth) [self npg_updateStackAppearance];
}

- (void)setBlurOpacity:(CGFloat)blurOpacity {
    _blurOpacity = fmin(fmax(blurOpacity, 0.0), 1.0);
    if (_blurOpacityMaskView) [self npg_applyBlurOpacity];
}

- (void)npg_updateBlurStyle {
    if (!gNPGCachedPrefs.loaded) NPGReloadPreferencesCache();
    NSInteger nextStyle = gNPGCachedPrefs.blurStyleIndex;
    CGFloat nextIntensity = fmin(fmax(gNPGCachedPrefs.blurIntensity, 0.0), 1.0);
    BOOL changedStyle = nextStyle != self.blurStyleIndex;
    BOOL changedIntensity = fabs(nextIntensity - self.blurIntensity) > 0.0001;
    self.blurStyleIndex = nextStyle;
    _blurIntensity = nextIntensity;
    self.blurOpacity = gNPGCachedPrefs.blurOpacity;
    self.edgeBrightness = gNPGCachedPrefs.edgeBrightness;
    self.edgeThickness = gNPGCachedPrefs.edgeThickness;
    BOOL fixed = nextStyle == 20;
    _fixedMaterialView.hidden = !fixed;
    _dynamicBlurView.hidden = fixed;
    _overlapOcclusionView.hidden = fixed;
    if (fixed) {
        if (self.blurAnimator) {
            [self.blurAnimator stopAnimation:YES];
            self.blurAnimator = nil;
        }
        _dynamicBlurView.effect = nil;
        if (changedStyle || changedIntensity || _fixedMaterialView.image == nil)
            [self npg_updateFixedMaterialAppearance];
        return;
    }
    if (_fixedMaterialView.image != nil) _fixedMaterialView.image = nil;
    // At 100% intensity (default), apply UIBlurEffect directly without keeping a
    // permanently paused UIViewPropertyAnimator alive per notification card.
    if (nextIntensity >= 0.999) {
        if (self.blurAnimator) {
            [self.blurAnimator stopAnimation:YES];
            self.blurAnimator = nil;
            _dynamicBlurView.effect = nil;
        }
        if (changedStyle || _dynamicBlurView.effect == nil) {
            _dynamicBlurView.effect = [UIBlurEffect effectWithStyle:NPGBlurStyleForIndex(nextStyle)];
        }
        return;
    }
    if (changedStyle || self.blurAnimator == nil) {
        if (self.blurAnimator) [self.blurAnimator stopAnimation:YES];
        _dynamicBlurView.effect = nil;
        UIBlurEffect *effect = [UIBlurEffect effectWithStyle:NPGBlurStyleForIndex(nextStyle)];
        __weak NPGGlassPlatterView *weakSelf = self;
        self.blurAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:1.0 curve:UIViewAnimationCurveLinear animations:^{
            weakSelf.dynamicBlurView.effect = effect;
        }];
        [self.blurAnimator startAnimation];
        [self.blurAnimator pauseAnimation];
    }
    self.blurAnimator.fractionComplete = nextIntensity;
}

- (void)npg_updateFixedMaterialAppearance {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    _fixedMaterialView.image = NPGFixedRegularImage(dark, self.blurIntensity);
}

- (void)setBlurIntensity:(CGFloat)blurIntensity {
    CGFloat clamped = fmin(fmax(blurIntensity, 0.0), 1.0);
    BOOL changed = fabs(_blurIntensity - clamped) > 0.0001;
    _blurIntensity = clamped;
    if (self.blurStyleIndex == 20) {
        if (changed || _fixedMaterialView.image == nil) [self npg_updateFixedMaterialAppearance];
    } else if (_dynamicBlurView && self.blurStyleIndex >= 0) {
        if (_blurIntensity >= 0.999) {
            if (self.blurAnimator) {
                [self.blurAnimator stopAnimation:YES];
                self.blurAnimator = nil;
                _dynamicBlurView.effect = nil;
                _dynamicBlurView.effect = [UIBlurEffect effectWithStyle:NPGBlurStyleForIndex(self.blurStyleIndex)];
            } else if (_dynamicBlurView.effect == nil) {
                _dynamicBlurView.effect = [UIBlurEffect effectWithStyle:NPGBlurStyleForIndex(self.blurStyleIndex)];
            }
        } else {
            if (!self.blurAnimator) {
                _dynamicBlurView.effect = nil;
                UIBlurEffect *effect = [UIBlurEffect effectWithStyle:NPGBlurStyleForIndex(self.blurStyleIndex)];
                __weak NPGGlassPlatterView *weakSelf = self;
                self.blurAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:1.0 curve:UIViewAnimationCurveLinear animations:^{
                    weakSelf.dynamicBlurView.effect = effect;
                }];
                [self.blurAnimator startAnimation];
                [self.blurAnimator pauseAnimation];
            }
            self.blurAnimator.fractionComplete = _blurIntensity;
        }
    }
}

- (void)npg_updateEdgeAppearance {
    self.hasEdgeRenderKey = NO;
    [self setNeedsLayout];
}

- (void)dealloc {
    // Swipe-to-dismiss can release this view while its blur animator is paused.
    // Stop it synchronously before releasing the animator to avoid UIKit's
    // active animator assertion during teardown.
    UIViewPropertyAnimator *animator = _blurAnimator;
    if (animator && animator.state != UIViewAnimatingStateStopped)
        [animator stopAnimation:YES];
    _blurAnimator = nil;
}

+ (BOOL)npg_makeEdgeImages:(CGSize)size body:(CGRect)body radius:(CGFloat)cornerRadius scale:(CGFloat)scale dark:(BOOL)dark brightness:(CGFloat)brightness thickness:(CGFloat)thickness antialias:(BOOL)aa shade:(CGImageRef *)outShade glow:(CGImageRef *)outGlow {
    if (outShade) *outShade = NULL;
    if (outGlow) *outGlow = NULL;
    if (!outShade || !outGlow || !isfinite(scale) || scale <= 0) return NO;
    CGFloat widthScale = 0.50 + thickness;
    CGFloat lightScale = brightness;
    CGFloat pixelWidth = round(size.width * scale), pixelHeight = round(size.height * scale);
    if (!isfinite(pixelWidth) || !isfinite(pixelHeight) || pixelWidth <= 0 || pixelHeight <= 0 ||
        pixelWidth > INT_MAX || pixelHeight > INT_MAX || pixelWidth > (CGFloat)(SIZE_MAX / 4) / pixelHeight) return NO;
    int w = (int)pixelWidth, h = (int)pixelHeight;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) return NO;
    NSUInteger length = (NSUInteger)w * (NSUInteger)h * 4;
    NSMutableData *shadeData = [NSMutableData dataWithLength:length];
    NSMutableData *glowData = [NSMutableData dataWithLength:length];
    uint8_t *shadeBytes = shadeData.mutableBytes;
    uint8_t *glowBytes = glowData.mutableBytes;
    NPGColumnEdgeSample *columnSamples = (size_t)w <= SIZE_MAX / sizeof(*columnSamples)
        ? calloc((size_t)w, sizeof(*columnSamples)) : NULL; // Allocation failure keeps the original exact formula.
    static const CGFloat darkProfile[] = {53,38,25,10,8,7,6,5,4,4,3,3,2,2,2,1,1};
    static const CGFloat lightProfile[] = {43,30,17,6,4,3,2,2,1,1};
    const CGFloat *profile = dark ? darkProfile : lightProfile;
    NSInteger profileCount = dark ? (NSInteger)(sizeof(darkProfile) / sizeof(darkProfile[0]))
                                  : (NSInteger)(sizeof(lightProfile) / sizeof(lightProfile[0]));
    CGFloat radius = MIN(cornerRadius, MIN(body.size.width, body.size.height) / 2) * scale;
    CGFloat cx = CGRectGetMidX(body) * scale, cy = CGRectGetMidY(body) * scale;
    CGFloat halfW = body.size.width * scale / 2, halfH = body.size.height * scale / 2;
    CGFloat straightHalfWidth = halfW - radius;
    // Rounded-rectangle edge equations are exactly symmetric in X. Reuse the
    // opposite-side result only when the pixel-center grid is exactly aligned
    // with the shape center; otherwise fall back to rendering both sides.
    CGFloat doubledCenterX = 2.0 * cx;
    BOOL horizontalPixelSymmetry = doubledCenterX == (CGFloat)w;
    NSInteger mirrorBase = horizontalPixelSymmetry ? (NSInteger)w - 1 : -1;
    // At 60 edge-band widths, both original shade Gaussians truncate below
    // one 8-bit output unit and the glow profile is already exactly zero.
    // The strict inner rectangle therefore consists entirely of transparent
    // pixels; its zero-initialized buffer bytes can safely remain untouched.
    CGFloat zeroCoreDepth = 60.0 * widthScale;
    CGFloat zeroCoreHalfWidth = halfW - radius - zeroCoreDepth;
    CGFloat zeroCoreHalfHeight = halfH - radius - zeroCoreDepth;
    for (int y = 0; y < h; y++) {
        CGFloat dy = y + 0.5 - cy;
        CGFloat qy = fabs(dy) - (halfH - radius);
        int zeroStart = 0, zeroEnd = 0;
        if (zeroCoreHalfWidth > 0 && zeroCoreHalfHeight > 0 && fabs(dy) < zeroCoreHalfHeight) {
            CGFloat rawStart = ceil(cx - zeroCoreHalfWidth - 0.5);
            CGFloat rawEnd = floor(cx + zeroCoreHalfWidth - 0.5) + 1.0;
            zeroStart = (int)fmin(fmax(rawStart, 0.0), (CGFloat)w);
            zeroEnd = (int)fmin(fmax(rawEnd, 0.0), (CGFloat)w);
        }
        int centerStart = 0, centerEnd = 0;
        CGFloat centerSpan = straightHalfWidth + MIN(qy, 0);
        // Across this exact interval the rounded-rect SDF and normal are
        // constant in x (both outside and inside the straight section).
        if (centerSpan >= 0) {
            CGFloat rawStart = ceil(cx - centerSpan - 0.5);
            CGFloat rawEnd = floor(cx + centerSpan - 0.5) + 1.0;
            centerStart = (int)fmin(fmax(rawStart, 0.0), (CGFloat)w);
            centerEnd = (int)fmin(fmax(rawEnd, 0.0), (CGFloat)w);
            if (centerEnd > centerStart) {
                // In this interval qx <= min(qy, 0): distance and normal are
                // independent of x. Evaluate that exact common sample once.
                NPGEdgePixel pixel = NPGMakeEdgePixel(0, dy, MIN(qy, 0) - 1.0, qy,
                    radius, widthScale, lightScale, dark, aa, profile, profileCount);
                int leftEnd = MIN(centerEnd, MAX(centerStart, zeroStart));
                int rightStart = MAX(centerStart, MIN(centerEnd, zeroEnd));
                NPGFillFlatEdgeSpan(pixel, shadeBytes, glowBytes, w, y, centerStart, leftEnd);
                NPGFillFlatEdgeSpan(pixel, shadeBytes, glowBytes, w, y, rightStart, centerEnd);
            }
        }
        int leftPixelEnd = centerStart;
        if (horizontalPixelSymmetry) {
            int canonicalEnd = (int)ceil((CGFloat)(mirrorBase + 1) * 0.5);
            leftPixelEnd = centerEnd > centerStart ? MIN(centerStart, canonicalEnd) : canonicalEnd;
        }
        for (int x = 0; x < leftPixelEnd; x++) {
            if (x >= zeroStart && x < zeroEnd) continue;
            CGFloat dx = x + 0.5 - cx;
            CGFloat qx = fabs(dx) - straightHalfWidth;
            NPGEdgePixel pixel = NPGMakeColumnEdgePixel(columnSamples, x, dx, dy, qx, qy,
                radius, widthScale, lightScale, dark, aa, profile, profileCount);
            NSUInteger off = ((NSUInteger)y * (NSUInteger)w + (NSUInteger)x) * 4;
            NPGWriteEdgePixel(pixel, shadeBytes, glowBytes, off);
            NSInteger mirrorX = horizontalPixelSymmetry ? mirrorBase - x : -1;
            if (mirrorX >= 0 && mirrorX < w && mirrorX != x &&
                !(mirrorX >= zeroStart && mirrorX < zeroEnd)) {
                NSUInteger mirrorOff = ((NSUInteger)y * (NSUInteger)w + (NSUInteger)mirrorX) * 4;
                NPGWriteEdgePixel(pixel, shadeBytes, glowBytes, mirrorOff);
            }
        }
        {
            int rightPixelStart = centerEnd;
            if (horizontalPixelSymmetry)
                rightPixelStart = MAX(rightPixelStart, (int)ceil((CGFloat)(mirrorBase + 1) * 0.5));
            for (int x = rightPixelStart; x < w; x++) {
                if (x >= zeroStart && x < zeroEnd) continue;
                CGFloat dx = x + 0.5 - cx;
                CGFloat qx = fabs(dx) - straightHalfWidth;
                NPGEdgePixel pixel = NPGMakeColumnEdgePixel(columnSamples, x, dx, dy, qx, qy,
                    radius, widthScale, lightScale, dark, aa, profile, profileCount);
                NSUInteger off = ((NSUInteger)y * (NSUInteger)w + (NSUInteger)x) * 4;
                NPGWriteEdgePixel(pixel, shadeBytes, glowBytes, off);
            }
        }
    }
    free(columnSamples);
    size_t bytesPerRow = (size_t)w * 4;
    CGContextRef shadeContext = CGBitmapContextCreate(shadeBytes, w, h, 8, bytesPerRow, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGContextRef glowContext = CGBitmapContextCreate(glowBytes, w, h, 8, bytesPerRow, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGImageRef shadeImage = shadeContext ? CGBitmapContextCreateImage(shadeContext) : NULL;
    CGImageRef glowImage = glowContext ? CGBitmapContextCreateImage(glowContext) : NULL;
    if (shadeContext) CGContextRelease(shadeContext);
    if (glowContext) CGContextRelease(glowContext);
    CGColorSpaceRelease(space);
    if (!shadeImage || !glowImage) {
        if (shadeImage) CGImageRelease(shadeImage);
        if (glowImage) CGImageRelease(glowImage);
        return NO;
    }
    *outShade = shadeImage;
    *outGlow = glowImage;
    return YES;
}

- (void)npg_updateEdges {
    CGFloat scale = self.traitCollection.displayScale > 0 ? self.traitCollection.displayScale : UIScreen.mainScreen.scale;
    CGFloat radius = self.glassCornerRadius > 0 ? self.glassCornerRadius : MIN(self.bounds.size.width, self.bounds.size.height) / 2.0;
    CGRect chrome = [self npg_chromeRect], frame = CGRectInset(chrome, -kRimMargin, -kRimMargin);
    if (!CGRectEqualToRect(self.edgeShadeLayer.frame, frame)) self.edgeShadeLayer.frame = frame;
    if (!CGRectEqualToRect(self.edgeGlowLayer.frame, frame)) self.edgeGlowLayer.frame = frame;
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    CGFloat brightness = self.edgeBrightness, thickness = self.edgeThickness;
    NPGEdgeRenderKey key = {chrome.size.width, chrome.size.height, frame.size.width, frame.size.height,
                            scale, radius, brightness, thickness, dark};
    if (self.hasEdgeRenderKey && NPGEdgeRenderKeysEqual(key, self.edgeRenderKey)) return;
    CGRect body = CGRectOffset(CGRectInset(chrome, kBodyInset, kBodyInset), -frame.origin.x, -frame.origin.y);
    NPGEdgeImagePair *images = NPGCachedEdgeImages(frame.size, body, radius, scale, dark, brightness, thickness);
    if (!images.shade.CGImage || !images.glow.CGImage) return;
    self.edgeShadeLayer.contentsScale = scale; self.edgeGlowLayer.contentsScale = scale;
    self.edgeShadeLayer.contents = (__bridge id)images.shade.CGImage;
    self.edgeGlowLayer.contents = (__bridge id)images.glow.CGImage;
    self.edgeRenderKey = key;
    self.hasEdgeRenderKey = YES;
}

- (void)npg_updateShadow {
    CGSize size = self.bounds.size;
    CGFloat radius = self.glassCornerRadius > 0 ? self.glassCornerRadius : size.height * 0.24;
    if (CGSizeEqualToSize(size, self.shadowSize) && fabs(radius - self.shadowCornerRadius) < 0.001 &&
        fabs(self.shadowBrightness - self.edgeBrightness) < 0.001 && fabs(self.shadowThickness - self.edgeThickness) < 0.001) return;
    self.shadowSize = size;
    self.shadowCornerRadius = radius;
    self.shadowBrightness = self.edgeBrightness;
    self.shadowThickness = self.edgeThickness;
    self.shadowLayer.frame = self.bounds;
    CGPathRef shadowPath = NPGCreateRoundedRectPath(self.bounds, radius);
    self.shadowLayer.shadowPath = shadowPath;
    CGPathRelease(shadowPath);
    self.shadowLayer.shadowColor = UIColor.blackColor.CGColor;
    self.shadowLayer.shadowOffset = CGSizeMake(0, kShadowOffset);
    self.shadowLayer.shadowRadius = kShadowSigma * (0.5 + self.edgeThickness);
    self.shadowLayer.shadowOpacity = (float)(kShadowOpacity * self.edgeBrightness);
}

- (void)setEdgeBrightness:(CGFloat)value {
    CGFloat next = fmin(fmax(value, 0.0), 1.0);
    if (fabs(_edgeBrightness - next) < 0.0001) return;
    _edgeBrightness = next;
    if (_edgeShadeLayer) [self setNeedsLayout];
}

- (void)setEdgeThickness:(CGFloat)value {
    CGFloat next = fmin(fmax(value, 0.0), 1.0);
    if (fabs(_edgeThickness - next) < 0.0001) return;
    _edgeThickness = next;
    if (_edgeShadeLayer) [self setNeedsLayout];
}
@end
