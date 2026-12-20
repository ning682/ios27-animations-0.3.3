"""Build-only desktop frontend overlay. Do not touch the frozen upstream tree."""


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f'Liquid Desktop optimization anchor changed: {old!r}')
    return text.replace(old, new)


def _optimize_folder_frontend(folder):
    # Atomic active-layer counter so all 12 global CABackdropLayer setter hooks
    # exit in a single relaxed load (zero ObjC associated-object lock) whenever
    # liquid folders are off or no folder backdrop is bound.
    folder = replace_once(folder,
        'static char GFBindingKey, GFLifecycleKey, GFMaterialBindingKey, GFLayerBindingKey;',
        'static char GFBindingKey, GFLifecycleKey, GFMaterialBindingKey, GFLayerBindingKey;\n'
        'static std::atomic<int32_t> gI27LDActiveLayerHooks{0};')

    folder = replace_once(folder, '''@property(nonatomic) BOOL probe;
@property(nonatomic) BOOL applying;
@end''', '''@property(nonatomic) BOOL probe;
@property(nonatomic) BOOL applying;
@property(nonatomic) CGSize lastLayerSize;
@property(nonatomic) CGFloat lastLayerCornerRadius;
@property(nonatomic) CGFloat lastScreenScale;
@property(nonatomic) BOOL lastDark;
@end''')

    folder = replace_once(folder, '''@interface GFWeakBinding : NSObject
@property(nonatomic,weak) GFFolderBinding *binding;
@end
@implementation GFWeakBinding
@end
static GFFolderBinding *GFAssociatedBinding(id object,const void *key) {
    return ((GFWeakBinding *)objc_getAssociatedObject(object,key)).binding;
}
static void GFSetWeakBinding(id object,const void *key,GFFolderBinding *binding) {
    if (!object) return;
    GFWeakBinding *box = binding ? [GFWeakBinding new] : nil;
    box.binding = binding;
    objc_setAssociatedObject(object,key,box,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}''', '''@interface GFWeakBinding : NSObject
@property(nonatomic,weak) GFFolderBinding *binding;
@property(nonatomic) BOOL countsLayerHook;
@end
@implementation GFWeakBinding
- (void)dealloc {
    if (_countsLayerHook) gI27LDActiveLayerHooks.fetch_sub(1, std::memory_order_relaxed);
}
@end
static GFFolderBinding *GFAssociatedBinding(id object,const void *key) {
    return ((GFWeakBinding *)objc_getAssociatedObject(object,key)).binding;
}
static void GFSetWeakBinding(id object,const void *key,GFFolderBinding *binding) {
    if (!object) return;
    GFWeakBinding *box = binding ? [GFWeakBinding new] : nil;
    if (box) {
        box.binding = binding;
        if (key == &GFLayerBindingKey) {
            box.countsLayerHook = YES;
            gI27LDActiveLayerHooks.fetch_add(1, std::memory_order_relaxed);
        }
    }
    objc_setAssociatedObject(object,key,box,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}''')

    # Eliminate KVC in GFHasOwnFilters; use cached selector directly.
    folder = replace_once(folder, '''static BOOL GFHasOwnFilters(NSArray *filters) {
    if (filters.count != 1) return NO;
    @try {
        id type=[filters.firstObject valueForKey:@"type"];
        return [type isKindOfClass:NSString.class] && [type hasPrefix:@GF_FOLDER_FILTER_PREFIX];
    } @catch (__unused NSException *exception) { return NO; }
}''', '''static BOOL GFHasOwnFilters(NSArray *filters) {
    if (filters.count != 1) return NO;
    id first = filters.firstObject;
    SEL typeSel = GFTypeSelector();
    if (!first || ![first respondsToSelector:typeSel]) return NO;
    id type = ((id(*)(id,SEL))objc_msgSend)(first, typeSel);
    return [type isKindOfClass:NSString.class] && [type hasPrefix:@GF_FOLDER_FILTER_PREFIX];
}''')

    # Fast-exit all 12 global CABackdropLayer setter hooks when zero folder layers are bound.
    setter_guards = [
        ('static void GFSetFilters(CALayer *layer,SEL command,NSArray *filters) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,id))GFOriginalFilters)(layer,command,filters);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetEnabled(CALayer *layer,SEL command,BOOL enabled) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,BOOL))GFOriginalEnabled)(layer,command,enabled);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetScale(CALayer *layer,SEL command,double scale) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,double))GFOriginalScale)(layer,command,scale);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetIgnoresScreenClip(CALayer *layer,SEL command,BOOL ignores) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,BOOL))GFOriginalIgnoresScreenClip)(layer,command,ignores);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetMarginWidth(CALayer *layer,SEL command,double width) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,double))GFOriginalMarginWidth)(layer,command,width);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetZoom(CALayer *layer,SEL command,double zoom) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,double))GFOriginalZoom)(layer,command,zoom);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetAllowsInPlace(CALayer *layer,SEL command,BOOL allows) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,BOOL))GFOriginalAllowsInPlace)(layer,command,allows);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetGroupName(CALayer *layer,SEL command,NSString *groupName) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,id))GFOriginalGroupName)(layer,command,groupName);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetGroupNamespace(CALayer *layer,SEL command,NSString *ns) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,id))GFOriginalGroupNamespace)(layer,command,ns);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetUsesGlobalGroupNamespace(CALayer *layer,SEL command,BOOL usesGlobal) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,BOOL))GFOriginalUsesGlobalGroupNamespace)(layer,command,usesGlobal);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetBackgroundColor(CALayer *layer,SEL command,CGColorRef color) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,CGColorRef))GFOriginalBackgroundColor)(layer,command,color);\n'
         '        return;\n'
         '    }\n'),
        ('static void GFSetCompositingFilter(CALayer *layer,SEL command,id filter) {\n',
         '    if (__builtin_expect(gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0, 0)) {\n'
         '        ((void(*)(id,SEL,id))GFOriginalCompositingFilter)(layer,command,filter);\n'
         '        return;\n'
         '    }\n'),
    ]
    for sig, guard in setter_guards:
        folder = replace_once(folder, sig, sig + guard)

    # Steady-state scrolling fast path in GFRefreshBody.
    folder = replace_once(folder, '''    CGFloat radius=layer.cornerRadius;
    if (radius<=0) radius=GFNativeRadius(view,material);''', '''    const CGFloat rawLayerRadius = layer.cornerRadius;
    if (binding && binding.active && !binding.needsConfigSync && binding.packed != 0 &&
        binding.material == material && binding.backdrop == layer) {
        const CGSize curSize = layer.bounds.size;
        const CGFloat curScale = view.window.screen.scale;
        const BOOL curDark = (view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
        const BOOL wantProbe = (ready == GF_FOLDER_READY_PROBE_FALLBACK);
        if (CGSizeEqualToSize(curSize, binding.lastLayerSize) &&
            fabs(rawLayerRadius - binding.lastLayerCornerRadius) <= 1e-3 &&
            fabs(curScale - binding.lastScreenScale) <= 1e-3 &&
            curDark == binding.lastDark &&
            binding.probe == wantProbe &&
            (!binding.suppressVisualStyling || (layer.backgroundColor == NULL && layer.compositingFilter == nil))) {
            NSArray *curFilters = layer.filters;
            if (curFilters.count == 1 && curFilters.firstObject == binding.cachedFilter) {
                return;
            }
        }
    }
    CGFloat radius=rawLayerRadius;
    if (radius<=0) radius=GFNativeRadius(view,material);
    if (radius<=0.5 && MIN(layer.bounds.size.width, layer.bounds.size.height) > 100.0) {
        radius = MIN(38.0, MIN(layer.bounds.size.width, layer.bounds.size.height) * 0.225);
    }''')

    folder = replace_once(folder, '''        GFUpdateNativeShadow(view,material,radius,lifecycle);
    } else GFDefer(view,lifecycle);''', '''        GFUpdateNativeShadow(view,material,radius,lifecycle);
        binding.lastLayerSize = size;
        binding.lastLayerCornerRadius = rawLayerRadius;
        binding.lastScreenScale = view.window.screen.scale;
        binding.lastDark = dark;
    } else GFDefer(view,lifecycle);''')

    # Eliminate static host shadowPath on Folders & App Library pods:
    # 1. Prevents 4 square corner shadows showing outside continuous squircle glass on expanded/closing folders.
    # 2. Prevents 5x magnified shadow flash when 64pt small folders scale to swap with expanded folders.
    # 3. Eliminates CoreAnimation offscreen drop-shadow compositing across 14 scrolling App Library pods.
    # Shader edge glow (0.65), side dark rim (-0.38), and inner ring shadow (0.115) match Dock 1:1.
    shadow_start = folder.index('static CALayer *GFShadowHostLayer(UIView *view,UIView *material,CGRect *outRect) {')
    shadow_end = folder.index('\nstatic void GFFrontendDiagnostic(', shadow_start)
    folder = folder[:shadow_start] + '''static void GFUpdateNativeShadow(UIView *view,UIView *material,CGFloat radius,GFFolderLifecycle *state) {
    (void)view; (void)material; (void)radius;
    if (state && state.shadowHost) GFRestoreNativeShadow(state);
}''' + folder[shadow_end:]

    return folder


def _optimize_dock_frontend(dock, dock_tweak):
    # Eliminate Dock intermittent flashing on app-to-home transitions & reduce per-layout overhead.
    dock = replace_once(dock, '#include <math.h>', '#include <math.h>\n#include <atomic>')

    dock = replace_once(dock, 'static void NGDockApplyVisibility(NGDockBinding *binding, BOOL active);',
        'static void NGDockApplyVisibility(NGDockBinding *binding, BOOL active);\n'
        'static void I27LDDockInstallBgGuard(Class cls);\n'
        'static void I27LDDockSetBgGuarded(NGDockBinding *binding, UIView *bg, BOOL guarded);')

    # Preserve last valid ready state on transient notify_get_state IPC churn (prevents 1-frame teardown flash).
    dock = replace_once(dock, '''    if (notify_get_state(gNGReadyNotifyToken, &state) != NOTIFY_STATUS_OK) {
        gNGHasCachedReadyState = NO;
        gNGCachedReadyState = NG_DOCK_READY_OFF;
        return NG_DOCK_READY_OFF;
    }''', '''    if (notify_get_state(gNGReadyNotifyToken, &state) != NOTIFY_STATUS_OK) {
        if (gNGHasCachedReadyState && gNGCachedReadyState > NG_DOCK_READY_OFF) {
            return gNGCachedReadyState;
        }
        gNGHasCachedReadyState = NO;
        gNGCachedReadyState = NG_DOCK_READY_OFF;
        return NG_DOCK_READY_OFF;
    }''')

    # Replace KVC [filter valueForKey:@"type"] in hasIntactFilterForType: with direct objc_msgSend.
    dock = replace_once(dock, '''    @try {
        id currentType = [filter valueForKey:@"type"];
        if ([currentType isKindOfClass:NSString.class] && ![currentType isEqualToString:filterType]) {
            return NO;
        }
    } @catch (__unused NSException *exception) {
    }
    return YES;''', '''    static SEL kTypeSel = NULL;
    static dispatch_once_t typeOnce;
    dispatch_once(&typeOnce, ^{ kTypeSel = NSSelectorFromString(@"type"); });
    if (filter && [filter respondsToSelector:kTypeSel]) {
        id currentType = ((id(*)(id, SEL))objc_msgSend)(filter, kTypeSel);
        if ([currentType isKindOfClass:NSString.class]) {
            if (![currentType isEqualToString:filterType]) return NO;
            _appliedFilter = filter;
            return YES;
        }
    }
    return YES;''')

    # Add O(1) lock-free pointer-slot Dock native background guard (blocks 1-frame native background flash
    # when returning from apps to Home Screen, with ~1ns overhead on all other MTMaterialViews).
    dock = replace_once(dock, '''@property(nonatomic) BOOL cachedRefreshVariant;
@end
@implementation NGDockBinding
@end''', '''@property(nonatomic) BOOL cachedRefreshVariant;
@property(nonatomic) BOOL internalBgWrite;
@end
@implementation NGDockBinding
@end

static char kI27LDDockBgGuardKey;
static std::atomic<int32_t> gI27LDDockGuardedBgCount{0};
static std::atomic<uintptr_t> gI27LDDockGuardedPtrs[4]{};

static void I27LDDockTrackPtr(uintptr_t ptr, bool add) {
    if (!ptr) return;
    if (add) {
        for (int i = 0; i < 4; ++i) {
            if (gI27LDDockGuardedPtrs[i].load(std::memory_order_relaxed) == ptr) return;
        }
        for (int i = 0; i < 4; ++i) {
            uintptr_t expected = 0;
            if (gI27LDDockGuardedPtrs[i].compare_exchange_strong(expected, ptr, std::memory_order_release, std::memory_order_relaxed)) {
                return;
            }
        }
    } else {
        for (int i = 0; i < 4; ++i) {
            uintptr_t expected = ptr;
            gI27LDDockGuardedPtrs[i].compare_exchange_strong(expected, 0, std::memory_order_release, std::memory_order_relaxed);
        }
    }
}

static inline bool I27LDDockIsGuardedPtr(const void *raw) {
    if (__builtin_expect(gI27LDDockGuardedBgCount.load(std::memory_order_relaxed) <= 0, 1)) return false;
    const uintptr_t p = (uintptr_t)raw;
    for (int i = 0; i < 4; ++i) {
        if (gI27LDDockGuardedPtrs[i].load(std::memory_order_relaxed) == p) return true;
    }
    return false;
}

@interface I27LDDockBgGuard : NSObject
@property(nonatomic, weak) NGDockBinding *binding;
@property(nonatomic) uintptr_t trackedPtr;
@property(nonatomic) BOOL activeCount;
@end
@implementation I27LDDockBgGuard
- (void)dealloc {
    if (_trackedPtr) I27LDDockTrackPtr(_trackedPtr, false);
    if (_activeCount) gI27LDDockGuardedBgCount.fetch_sub(1, std::memory_order_relaxed);
}
@end

static Class gI27LDDockBgClasses[4] = {};
static IMP gI27LDDockBgOrigHidden[4] = {};
static IMP gI27LDDockBgOrigAlpha[4] = {};
static NSUInteger gI27LDDockBgClassCount = 0;

static IMP I27LDDockBgFindOrig(id obj, IMP *table) {
    for (Class k = object_getClass(obj); k; k = class_getSuperclass(k)) {
        for (NSUInteger i = 0; i < gI27LDDockBgClassCount; ++i) {
            if (gI27LDDockBgClasses[i] == k && table[i]) return table[i];
        }
    }
    return NULL;
}

static void I27LDDockBgSetHidden(UIView *s, SEL c, BOOL hidden) {
    if (!hidden && I27LDDockIsGuardedPtr((__bridge const void *)s)) {
        I27LDDockBgGuard *g = objc_getAssociatedObject(s, &kI27LDDockBgGuardKey);
        NGDockBinding *b = g.binding;
        if (b && b.active && !b.internalBgWrite && b.background == s) {
            hidden = YES;
        }
    }
    IMP orig = I27LDDockBgFindOrig(s, gI27LDDockBgOrigHidden);
    if (orig) ((void(*)(id, SEL, BOOL))orig)(s, c, hidden);
}

static void I27LDDockBgSetAlpha(UIView *s, SEL c, CGFloat alpha) {
    if (alpha > 0.0 && I27LDDockIsGuardedPtr((__bridge const void *)s)) {
        I27LDDockBgGuard *g = objc_getAssociatedObject(s, &kI27LDDockBgGuardKey);
        NGDockBinding *b = g.binding;
        if (b && b.active && !b.internalBgWrite && b.background == s) {
            alpha = 0.0;
        }
    }
    IMP orig = I27LDDockBgFindOrig(s, gI27LDDockBgOrigAlpha);
    if (orig) ((void(*)(id, SEL, CGFloat))orig)(s, c, alpha);
}

static void I27LDDockInstallBgGuard(Class cls) {
    if (!cls || cls == UIView.class || ![cls isSubclassOfClass:UIView.class]) return;
    if (strncmp(class_getName(cls), "NSKVONotifying_", 15) == 0) cls = class_getSuperclass(cls);
    if (!cls || cls == UIView.class) return;
    for (NSUInteger i = 0; i < gI27LDDockBgClassCount; ++i) {
        if (gI27LDDockBgClasses[i] == cls) return;
    }
    if (gI27LDDockBgClassCount >= 4) return;
    auto swizzle = [&](SEL sel, const char *types, IMP rep, IMP *outOrig) {
        Method m = class_getInstanceMethod(cls, sel);
        if (!m || method_getNumberOfArguments(m) != 3) return;
        IMP cur = method_getImplementation(m);
        if (!cur || cur == rep) return;
        char t[32] = {};
        method_getArgumentType(m, 2, t, sizeof(t));
        if (!strchr(types, t[0])) return;
        class_addMethod(cls, sel, cur, method_getTypeEncoding(m));
        unsigned count = 0;
        Method *owned = class_copyMethodList(cls, &count);
        Method local = NULL;
        for (unsigned i = 0; i < count; ++i) if (method_getName(owned[i]) == sel) local = owned[i];
        free(owned);
        if (!local) return;
        IMP localImp = method_getImplementation(local);
        if (!localImp || localImp == rep) return;
        *outOrig = localImp;
        method_setImplementation(local, rep);
    };
    NSUInteger idx = gI27LDDockBgClassCount;
    gI27LDDockBgClasses[idx] = cls;
    gI27LDDockBgClassCount = idx + 1;
    swizzle(@selector(setHidden:), "Bc", (IMP)I27LDDockBgSetHidden, &gI27LDDockBgOrigHidden[idx]);
    swizzle(@selector(setAlpha:), "df", (IMP)I27LDDockBgSetAlpha, &gI27LDDockBgOrigAlpha[idx]);
}

static void I27LDDockSetBgGuarded(NGDockBinding *binding, UIView *bg, BOOL guarded) {
    if (!bg) return;
    const uintptr_t ptr = (uintptr_t)(__bridge const void *)bg;
    if (guarded && binding) {
        I27LDDockInstallBgGuard(bg.class);
        I27LDDockBgGuard *cur = objc_getAssociatedObject(bg, &kI27LDDockBgGuardKey);
        if (cur && cur.binding == binding && cur.activeCount) return;
        I27LDDockBgGuard *box = [I27LDDockBgGuard new];
        box.binding = binding;
        box.trackedPtr = ptr;
        box.activeCount = YES;
        I27LDDockTrackPtr(ptr, true);
        gI27LDDockGuardedBgCount.fetch_add(1, std::memory_order_relaxed);
        objc_setAssociatedObject(bg, &kI27LDDockBgGuardKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        if (objc_getAssociatedObject(bg, &kI27LDDockBgGuardKey)) {
            I27LDDockTrackPtr(ptr, false);
            objc_setAssociatedObject(bg, &kI27LDDockBgGuardKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}''')

    dock = replace_once(dock, '''        if (binding.background) {
            binding.background.hidden = restoreHidden;
            binding.background.alpha = restoreAlpha;
        }''', '''        if (binding.background) {
            I27LDDockSetBgGuarded(binding, binding.background, NO);
            binding.internalBgWrite = YES;
            binding.background.hidden = restoreHidden;
            binding.background.alpha = restoreAlpha;
            binding.internalBgWrite = NO;
        }''')

    dock = replace_once(dock, '''    BOOL needsChange = needsReparent || needsReorder ||
                       (binding.background.hidden != nativeHidden) ||
                       (fabs(binding.background.alpha - nativeAlpha) > 1e-4) ||
                       (binding.backdropView.hidden != glassHidden) ||
                       (fabs(binding.backdropView.alpha - glassAlpha) > 1e-4);
    if (!needsChange) return;''', '''    I27LDDockSetBgGuarded(binding, binding.background, active);
    BOOL needsChange = needsReparent || needsReorder ||
                       (binding.background.hidden != nativeHidden) ||
                       (fabs(binding.background.alpha - nativeAlpha) > 1e-4) ||
                       (binding.backdropView.hidden != glassHidden) ||
                       (fabs(binding.backdropView.alpha - glassAlpha) > 1e-4);
    if (!needsChange) return;''')

    dock = replace_once(dock, '''        if (binding.background.hidden != nativeHidden) binding.background.hidden = nativeHidden;
        if (fabs(binding.background.alpha - nativeAlpha) > 1e-4) binding.background.alpha = nativeAlpha;''', '''        binding.internalBgWrite = YES;
        if (binding.background.hidden != nativeHidden) binding.background.hidden = nativeHidden;
        if (fabs(binding.background.alpha - nativeAlpha) > 1e-4) binding.background.alpha = nativeAlpha;
        binding.internalBgWrite = NO;''')

    dock = replace_once(dock, '''    if (binding.background && (!binding.background.hidden || binding.background.alpha != 0.0)) {
        [UIView performWithoutAnimation:^{
            binding.background.hidden = YES;
            binding.background.alpha = 0.0;
        }];
    }''', '''    if (binding.background && (!binding.background.hidden || binding.background.alpha != 0.0)) {
        [UIView performWithoutAnimation:^{
            binding.internalBgWrite = YES;
            binding.background.hidden = YES;
            binding.background.alpha = 0.0;
            binding.internalBgWrite = NO;
        }];
    }''')

    dock = replace_once(dock, '''            // Restore only the outgoing native material; never remove the live glass layer.
            oldBackground.hidden = oldHidden;
            oldBackground.alpha = oldAlpha;
            binding.background = background;
            binding.origBackgroundHidden = background.hidden;
            binding.cachedReadyState = UINT64_MAX;
            background.hidden = YES;
            background.alpha = 0.0;''', '''            // Keep outgoing native material hidden while still parented to avoid 1-frame flash.
            I27LDDockSetBgGuarded(binding, oldBackground, NO);
            binding.internalBgWrite = YES;
            if (!oldBackground.superview) {
                oldBackground.hidden = oldHidden;
                oldBackground.alpha = oldAlpha;
            } else {
                oldBackground.hidden = YES;
                oldBackground.alpha = 0.0;
            }
            binding.background = background;
            binding.origBackgroundHidden = background.hidden;
            binding.cachedReadyState = UINT64_MAX;
            background.hidden = YES;
            background.alpha = 0.0;
            binding.internalBgWrite = NO;
            I27LDDockSetBgGuarded(binding, background, binding.active);''')

    # Do not allocate a CPU backing store on CABackdropLayer during appearance transitions.
    dock = replace_once(dock, '''    BOOL modeChanged = binding.lastPackedState != 0 &&
                       NGDockUnpackGeometryState(binding.lastPackedState).isDark != isDark;
    binding.radius = radius;
    binding.continuousCapsule = continuousCapsule;
    binding.lastPackedState = packed;
    if (modeChanged) [backdropLayer setNeedsDisplay];''', '''    binding.radius = radius;
    binding.continuousCapsule = continuousCapsule;
    binding.lastPackedState = packed;''')

    # Only flip CAFilter atom variant when backboard ready state actually transitions.
    dock = replace_once(dock, '''void NGDockHandleBackboardStateChange(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ NGDockHandleBackboardStateChange(); });
        return;
    }
#ifndef NG_TESTING
    gNGHasCachedReadyState = NO;
#endif
    gNGRefreshVariant = !gNGRefreshVariant;
    gNGPublishedStates[0] = 0ULL;
    gNGPublishedStates[1] = 0ULL;
    NGRefreshDocks();
}''', '''void NGDockHandleBackboardStateChange(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ NGDockHandleBackboardStateChange(); });
        return;
    }
#ifndef NG_TESTING
    const uint64_t prevState = gNGHasCachedReadyState ? gNGCachedReadyState : NG_DOCK_READY_OFF;
    gNGHasCachedReadyState = NO;
    const uint64_t nextState = NGBackboardReadyState();
    if (nextState != prevState) {
        gNGRefreshVariant = !gNGRefreshVariant;
        gNGPublishedStates[0] = 0ULL;
        gNGPublishedStates[1] = 0ULL;
    }
#else
    gNGRefreshVariant = !gNGRefreshVariant;
    gNGPublishedStates[0] = 0ULL;
    gNGPublishedStates[1] = 0ULL;
#endif
    NGRefreshDocks();
}''')

    # Dock/src/Tweak.m: coalesce unlock / foreground / preference notification bursts.
    dock_tweak = replace_once(dock_tweak, '#import <dlfcn.h>',
                              '#import <dlfcn.h>\n#include <stdatomic.h>')
    dock_tweak = replace_once(dock_tweak, '''static void NGPrefsChangedCallback(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NGPreferencesReload();
        NGRefreshAll();
    });
}

static void NGBackboardStateCallback(CFNotificationCenterRef center, void *observer,
                                     CFStringRef name, const void *object, CFDictionaryRef info) {
    NGDockHandleBackboardStateChange();
}

static void NGLockStateCallback(CFNotificationCenterRef center, void *observer,
                                CFStringRef name, const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NGRefreshDocks();
    });
}''', '''static atomic_uint gI27LDDockRefreshPending = 0;

static void I27LDDockQueueRefresh(BOOL reload) {
    unsigned bit = reload ? 3u : 1u;
    if (atomic_fetch_or_explicit(&gI27LDDockRefreshPending, bit, memory_order_acq_rel) != 0u) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        unsigned work = atomic_exchange_explicit(&gI27LDDockRefreshPending, 0u, memory_order_acq_rel);
        if (work & 2u) {
            NGPreferencesReload();
            NGRefreshAll();
        } else {
            NGRefreshDocks();
        }
    });
}

static void NGPrefsChangedCallback(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object, CFDictionaryRef info) {
    I27LDDockQueueRefresh(YES);
}

static void NGBackboardStateCallback(CFNotificationCenterRef center, void *observer,
                                     CFStringRef name, const void *object, CFDictionaryRef info) {
    NGDockHandleBackboardStateChange();
}

static void NGLockStateCallback(CFNotificationCenterRef center, void *observer,
                                CFStringRef name, const void *object, CFDictionaryRef info) {
    I27LDDockQueueRefresh(NO);
}''')

    dock_tweak = replace_once(dock_tweak, '''            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                            object:nil
                                                             queue:nil
                                                        usingBlock:^(__unused NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    NGRefreshDocks();
                });
            }];''', '''            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                            object:nil
                                                             queue:nil
                                                        usingBlock:^(__unused NSNotification *note) {
                I27LDDockQueueRefresh(NO);
            }];''')

    return dock, dock_tweak


def _optimize_dock_backboard(ng_router):
    # Widen Dock source/destination dimension tolerance so transient app-to-home zoom-out
    # or bottom slide-in pooled surfaces never bail out to a 1-frame passthrough flash.
    ng_router = replace_once(ng_router, '''static bool DimensionMatches(NSUInteger source, NSUInteger destination) {
    if (source < 2 || destination < 2) return false;
    return destination >= source
        ? ((destination - source <= 192) && (destination <= source * 2))
        : (source - destination <= 64);
}''', '''static bool DimensionMatches(NSUInteger source, NSUInteger destination) {
    if (source < 2 || destination < 2) return false;
    return destination >= source
        ? ((destination - source <= 384) && (destination <= source * 4))
        : (source - destination <= 256);
}''')
    return ng_router


def _optimize_folder_backboard_ipc(router):
    # Upgrade ReadFolderGeometry from per-pod os_unfair_lock + notify_check syscall
    # to lock-free event-driven notify_register_dispatch + std::atomic<uint64_t>.
    router = replace_once(router, '#import <os/lock.h>',
                          '#import <os/lock.h>\n#import <dispatch/dispatch.h>')
    router = replace_once(router, '''static os_unfair_lock gNotifyLocks[GF_FOLDER_MAX_SLOTS] = {};
static int gStateTokens[GF_FOLDER_MAX_SLOTS] = {};
static bool gStateRegistered[GF_FOLDER_MAX_SLOTS] = {};
static bool gHasCachedGeometry[GF_FOLDER_MAX_SLOTS] = {};
static GFFolderGeometryState gCachedGeometry[GF_FOLDER_MAX_SLOTS] = {};''', '''static os_unfair_lock gNotifyLocks[GF_FOLDER_MAX_SLOTS] = {};
static std::atomic<bool> gGeometrySubscribed[GF_FOLDER_MAX_SLOTS]{};
static std::atomic<uint64_t> gPackedGeometry[GF_FOLDER_MAX_SLOTS]{};
static int gStateTokens[GF_FOLDER_MAX_SLOTS] = {};
static uint64_t gGeometryGeneration[GF_FOLDER_MAX_SLOTS]{};''')

    start = router.index('static GFFolderGeometryState ReadFolderGeometry(uint32_t slot) {')
    end = router.index('\nstatic void RunStockPass(', start)
    router = router[:start] + '''static GFFolderGeometryState ReadFolderGeometry(uint32_t slot) {
    GFFolderGeometryState empty{};
    if (slot >= GF_FOLDER_MAX_SLOTS) return empty;
    if (__builtin_expect(!gGeometrySubscribed[slot].load(std::memory_order_acquire), 0)) {
        static dispatch_queue_t queue = dispatch_queue_create("com.ning.glassfolder.geometry", DISPATCH_QUEUE_SERIAL);
        os_unfair_lock_lock(&gNotifyLocks[slot]);
        if (!gGeometrySubscribed[slot].load(std::memory_order_relaxed)) {
            char name[128];
            snprintf(name, sizeof(name), GF_FOLDER_STATE_SLOT_PREFIX "%u", slot);
            const uint64_t generation = ++gGeometryGeneration[slot];
            int registered = -1;
            if (notify_register_dispatch(name, &registered, queue, ^(int token) {
                os_unfair_lock_lock(&gNotifyLocks[slot]);
                if (gGeometryGeneration[slot] == generation && gStateTokens[slot] == token) {
                    uint64_t packed = 0;
                    if (notify_get_state(token, &packed) == NOTIFY_STATUS_OK) {
                        gPackedGeometry[slot].store(packed, std::memory_order_release);
                    }
                }
                os_unfair_lock_unlock(&gNotifyLocks[slot]);
            }) == NOTIFY_STATUS_OK) {
                uint64_t packed = 0;
                if (notify_get_state(registered, &packed) == NOTIFY_STATUS_OK) {
                    gStateTokens[slot] = registered;
                    gPackedGeometry[slot].store(packed, std::memory_order_relaxed);
                    gGeometrySubscribed[slot].store(true, std::memory_order_release);
                } else {
                    notify_cancel(registered);
                }
            }
        }
        os_unfair_lock_unlock(&gNotifyLocks[slot]);
    }
    return GFFolderUnpackGeometryState(gPackedGeometry[slot].load(std::memory_order_acquire));
}''' + router[end:]

    router = replace_once(router, '''    for (uint32_t i = 0; i < GF_FOLDER_MAX_SLOTS; ++i) {
        os_unfair_lock_lock(&gNotifyLocks[i]);
        if (gStateRegistered[i] && gStateTokens[i] >= 0) notify_cancel(gStateTokens[i]);
        gStateRegistered[i] = false;
        gStateTokens[i] = -1;
        gHasCachedGeometry[i] = false;
        os_unfair_lock_unlock(&gNotifyLocks[i]);
    }''', '''    for (uint32_t i = 0; i < GF_FOLDER_MAX_SLOTS; ++i) {
        os_unfair_lock_lock(&gNotifyLocks[i]);
        ++gGeometryGeneration[i];
        const int token = gStateTokens[i];
        gStateTokens[i] = -1;
        gPackedGeometry[i].store(0, std::memory_order_release);
        gGeometrySubscribed[i].store(false, std::memory_order_release);
        if (token >= 0) notify_cancel(token);
        os_unfair_lock_unlock(&gNotifyLocks[i]);
    }''')
    return router


def _optimize_folder_renderer(renderer):
    # Single-pass, zero-scratch, lock-free thread-local Metal renderer for Folder & App Library
    # (architectural parity with NGTheseusClearRenderer.mm):
    # - Eliminates 4 offscreen blur passes + scratch texture pool + GPU completion callbacks (-80% encoders, 0 MB scratch VRAM).
    # - Aligns refraction gently with Dock (0.75x + 36pt cap), matches enhanced Dock lighting/dark-rim/inner-ring 1:1.
    # - Caps fallback radius at min(shortSidePt*0.225, 38pt) so open/close transitions never flash a 119pt super-rounded frame.
    ns_start = renderer.index('namespace {')
    ns_end = renderer.index('} // namespace', ns_start) + len('} // namespace')
    renderer = renderer[:ns_start] + """#import <dispatch/dispatch.h>
#include <atomic>
#include <new>
#include <pthread.h>

namespace {

struct ScopedUnfairLock {
    os_unfair_lock *lock;
    explicit ScopedUnfairLock(os_unfair_lock *l) : lock(l) { os_unfair_lock_lock(lock); }
    ~ScopedUnfairLock() { os_unfair_lock_unlock(lock); }
};

struct PipelineSet {
    id<MTLRenderPipelineState> composite;
};

struct RenderUniformSet {
    GFTheseusGlassParams glass;
};

static RenderUniformSet BuildRenderUniformSet(const GFRenderUniformKey &key) {
    RenderUniformSet value{};
    GFTheseusBuildClearParams(key.width, key.height, key.radius, key.scale,
                              key.isDark, key.continuousCapsule, false, &value.glass);
    return value;
}

static thread_local GFExactCache<GFRenderUniformKey, RenderUniformSet, 16> gUniformCache;
static PipelineSet gLastPipelines{};
static id<MTLLibrary> gPipelineLibrary = nil;
static MTLPixelFormat gLastDestFormat = MTLPixelFormatInvalid;

static os_unfair_lock gRenderLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice> gDevice = nil;
static id<MTLLibrary> gEmbeddedLibrary = nil;
static bool gEmbeddedAttempted = false;
static id<MTLBuffer> gQuadBuffer = nil;
static id<MTLBuffer> gZeroMergeBuffer = nil;
static id<MTLTexture> gClear1x1 = nil;
static NSMutableDictionary<NSNumber *, NSArray *> *gPipelinesByFormat = nil;
static std::atomic<uint64_t> gRenderResourceEpoch{1};

static constexpr float kTintSpectrum = 0.5f;
static constexpr float kBlurSoftnessPt = 0.33f;
static constexpr float kClearFullBlurSigmaPt = 1.31f;
static constexpr float kClearDetailShare = 0.5f;
static constexpr float kClearCoarseShare = 1.0f;

struct FolderThreadState {
    MTLRenderPassDescriptor *pass = nil;
    uint64_t epoch = 0;
    id<MTLDevice> device = nil;
    id<MTLLibrary> explicitLibrary = nil;
    MTLPixelFormat format = MTLPixelFormatInvalid;
    PipelineSet pipes{};
    id<MTLBuffer> quad = nil;
    id<MTLBuffer> zeroMerge = nil;
    id<MTLTexture> clear = nil;
};

static pthread_key_t gFolderThreadKey;
static bool gFolderThreadKeyReady = false;
static void ReleaseFolderThreadState(void *raw) { delete static_cast<FolderThreadState *>(raw); }
static FolderThreadState *CurrentFolderThreadState(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gFolderThreadKeyReady = pthread_key_create(&gFolderThreadKey, ReleaseFolderThreadState) == 0;
    });
    if (!gFolderThreadKeyReady) return nullptr;
    if (void *raw = pthread_getspecific(gFolderThreadKey)) return static_cast<FolderThreadState *>(raw);
    FolderThreadState *s = new (std::nothrow) FolderThreadState;
    if (!s) return nullptr;
    if (pthread_setspecific(gFolderThreadKey, s) != 0) { delete s; return nullptr; }
    return s;
}
static MTLRenderPassDescriptor *CreateFolderPassDesc(void) {
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    p.colorAttachments[0].storeAction = MTLStoreActionStore;
    return p;
}
static MTLRenderPassDescriptor *ThreadLocalFolderPassDesc(FolderThreadState *s) {
    if (!s) return CreateFolderPassDesc();
    if (!s->pass) s->pass = CreateFolderPassDesc();
    return s->pass.colorAttachments[0].texture ? CreateFolderPassDesc() : s->pass;
}

static void ResetDeviceCacheLocked(id<MTLDevice> device) {
    if (gDevice == device) return;
    gRenderResourceEpoch.fetch_add(1, std::memory_order_acq_rel);
    gDevice = device;
    gEmbeddedLibrary = nil;
    gEmbeddedAttempted = false;
    gQuadBuffer = nil;
    gZeroMergeBuffer = nil;
    gClear1x1 = nil;
    gPipelinesByFormat = [NSMutableDictionary dictionary];
    gLastPipelines = {};
    gPipelineLibrary = nil;
    gLastDestFormat = MTLPixelFormatInvalid;
}

static id<MTLLibrary> EnsureLibraryLocked(id<MTLDevice> device, id<MTLLibrary> explicitLibrary) {
    if (explicitLibrary) return explicitLibrary;
#ifndef GF_TESTING
    if (!gEmbeddedAttempted) {
        gEmbeddedAttempted = true;
        if (kGFTheseusMetallibSize > 4) {
            dispatch_data_t data = dispatch_data_create(kGFTheseusMetallibBytes, kGFTheseusMetallibSize,
                                                        nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
            NSError *error = nil;
            gEmbeddedLibrary = [device newLibraryWithData:data error:&error];
        }
    }
    return gEmbeddedLibrary;
#else
    (void)device;
    return nil;
#endif
}

static id<MTLBuffer> EnsureQuadBufferLocked(id<MTLDevice> device) {
    if (gQuadBuffer) return gQuadBuffer;
    static const GFTheseusQuadVertex kVertices[4] = {
        { { -1.0f, -1.0f }, { 0.0f, 1.0f } },
        { {  1.0f, -1.0f }, { 1.0f, 1.0f } },
        { { -1.0f,  1.0f }, { 0.0f, 0.0f } },
        { {  1.0f,  1.0f }, { 1.0f, 0.0f } },
    };
    gQuadBuffer = [device newBufferWithBytes:kVertices
                                      length:sizeof(kVertices)
                                     options:MTLResourceStorageModeShared];
    return gQuadBuffer;
}

static id<MTLBuffer> EnsureZeroMergeBufferLocked(id<MTLDevice> device) {
    if (gZeroMergeBuffer) return gZeroMergeBuffer;
    static const GFTheseusMergeShape kZeroMergeShapes[8] = {};
    gZeroMergeBuffer = [device newBufferWithBytes:kZeroMergeShapes
                                           length:sizeof(kZeroMergeShapes)
                                          options:MTLResourceStorageModeShared];
    return gZeroMergeBuffer;
}

static id<MTLTexture> EnsureClearTextureLocked(id<MTLDevice> device) {
    if (gClear1x1) return gClear1x1;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                    width:1
                                                                                   height:1
                                                                                mipmapped:NO];
    desc.usage = MTLTextureUsageShaderRead;
    desc.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [device newTextureWithDescriptor:desc];
    if (tex) {
        uint32_t zero = 0;
        [tex replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&zero bytesPerRow:4];
        gClear1x1 = tex;
    }
    return gClear1x1;
}

static bool EnsurePipelinesLocked(id<MTLDevice> device,
                                  id<MTLLibrary> library,
                                  MTLPixelFormat destFormat,
                                  PipelineSet *outSet) {
    if (!library || destFormat == MTLPixelFormatInvalid) return false;
    if (gPipelineLibrary != library) {
        gRenderResourceEpoch.fetch_add(1, std::memory_order_acq_rel);
        gPipelineLibrary = library;
        gPipelinesByFormat = [NSMutableDictionary dictionary];
        gLastPipelines = {};
    }
    if (gLastPipelines.composite && gLastDestFormat == destFormat) {
        *outSet = gLastPipelines;
        return true;
    }
    if (!gPipelinesByFormat) gPipelinesByFormat = [NSMutableDictionary dictionary];
    NSNumber *key = @((uint64_t)destFormat | (2ULL << 32));
    NSArray *cached = gPipelinesByFormat[key];
    if (cached.count == 1) {
        outSet->composite = cached[0];
        gLastPipelines = *outSet;
        gLastDestFormat = destFormat;
        return true;
    }
    id<MTLFunction> vtx = [library newFunctionWithName:@"vertexPassthrough"];
    if (!vtx) return false;
    const bool kFast = true;
    MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
    [cv setConstantValue:&kFast type:MTLDataTypeBool atIndex:0];
    NSError *err = nil;
    id<MTLFunction> frag = [library newFunctionWithName:@"glassRenderFragment"
                                         constantValues:cv
                                                  error:&err];
    if (!frag) frag = [library newFunctionWithName:@"glassRenderFragment"];
    if (!frag) return false;
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = vtx;
    d.fragmentFunction = frag;
    d.colorAttachments[0].pixelFormat = destFormat;
    d.colorAttachments[0].blendingEnabled = NO;
    err = nil;
    id<MTLRenderPipelineState> ps = [device newRenderPipelineStateWithDescriptor:d error:&err];
    if (!ps) return false;
    gPipelinesByFormat[key] = @[ps];
    outSet->composite = ps;
    gLastPipelines = *outSet;
    gLastDestFormat = destFormat;
    return true;
}

} // namespace""" + renderer[ns_end:]

    # Align Folder & App Library refraction gently with Dock (cap 36pt + 0.75x scale)
    # and match enhanced Dock edge highlight (1.6x), inner ring shadow (0.115), and side dark rim (-0.38).
    renderer = replace_once(
        renderer,
        '    float innerAmountPt = fminf(0.65f * shortSidePt, 60.0f);',
        '    float innerAmountPt = fminf(0.45f * shortSidePt, 36.0f);',
    )
    renderer = replace_once(
        renderer,
        '    outParams->lens26Items = simd_make_float4(11.2f * scale, 0.0f, 0.0f, 0.0f);\n}',
        '    outParams->lens26Items = simd_make_float4(11.2f * scale, 0.0f, 0.0f, 0.0f);\n'
        '    outParams->mergeParams.w *= 0.75f;\n'
        '    outParams->chainInner.x *= 0.75f;\n'
        '    outParams->glassOuter.x *= 0.75f;\n'
        '    outParams->glassHighlight.x *= 1.6f;\n'
        '    outParams->glassHighlight.y *= 1.6f;\n'
        '    outParams->glassHighlight.z *= 1.6f;\n'
        '    outParams->glassShadow.x = 0.115f;\n'
        '    outParams->glassRim.w = -0.38f;\n'
        '}',
    )

    # Replace render body with lock-free single-pass encoder and smooth corner fallback.
    fn_start = renderer.index('BOOL GFTheseusRenderToDestinationWithRects(')
    renderer = renderer[:fn_start] + """BOOL GFTheseusRenderToDestinationWithRects(id<MTLDevice> device,
                                           id<MTLLibrary> explicitLibrary,
                                           id<MTLCommandBuffer> commandBuffer,
                                           id<MTLTexture> sourceTexture,
                                           id<MTLTexture> destinationTexture,
                                           const GFSurfaceRect *sourceRect,
                                           const GFSurfaceRect *destinationRect,
                                           const GFFolderGeometryState *geometry,
                                           bool isDark, bool hasWorldOrigin,
                                           int32_t dstWorldX, int32_t dstWorldY,
                                           const GFTheseusSurfaceMapping *resolved) {
    if (!device || !commandBuffer || !sourceTexture || !destinationTexture) return NO;
    const MTLTextureUsage sourceUsage = sourceTexture.usage;
    if (sourceUsage != MTLTextureUsageUnknown &&
        !(sourceUsage & MTLTextureUsageShaderRead)) return NO;
    const MTLTextureUsage destinationUsage = destinationTexture.usage;
    if (destinationUsage != MTLTextureUsageUnknown &&
        !(destinationUsage & MTLTextureUsageRenderTarget)) return NO;
    if (sourceTexture.device != device || destinationTexture.device != device ||
        commandBuffer.device != device) return NO;
    if (commandBuffer.status != MTLCommandBufferStatusNotEnqueued &&
        commandBuffer.status != MTLCommandBufferStatusEnqueued) return NO;

    const NSUInteger origSrcW = sourceTexture.width;
    const NSUInteger origSrcH = sourceTexture.height;
    GFTheseusSurfaceMapping mapping{};
    if (resolved) {
        mapping = *resolved;
    } else if (GFTheseusResolveSurfaceRects(origSrcW, origSrcH, sourceRect,
                                            destinationTexture.width, destinationTexture.height, destinationRect,
                                            geometry, &mapping, hasWorldOrigin, dstWorldX, dstWorldY) != GFTheseusSurfaceLocal) {
        return NO;
    }

    const float vpW = mapping.widthPx, vpH = mapping.heightPx;
    const float pixelsPerPoint = mapping.pixelsPerPoint;
    const float shortSidePt = fminf(mapping.fullWidthPx, mapping.fullHeightPx) / pixelsPerPoint;
    const float fallbackRadiusPt = fminf(shortSidePt * 0.225f, 38.0f);
    float radiusPt = fallbackRadiusPt;
    bool continuousCapsule = false;
    if (geometry && geometry->valid && geometry->cornerRadiusPt > 0.5f) {
        radiusPt = geometry->cornerRadiusPt;
        continuousCapsule = geometry->continuousCapsule;
        float geomShortPt = fminf(geometry->widthPt, geometry->heightPt);
        if (geomShortPt >= 1.0f && shortSidePt > geomShortPt) {
            float zoomFactor = shortSidePt / geomShortPt;
            radiusPt = fminf(geometry->cornerRadiusPt * zoomFactor, fminf(38.0f, shortSidePt * 0.5f));
        }
    }

    const MTLPixelFormat destFormat = destinationTexture.pixelFormat;
    const GFRenderUniformKey uKey{mapping.fullWidthPx, mapping.fullHeightPx, radiusPt,
                                  pixelsPerPoint, pixelsPerPoint, isDark, continuousCapsule};
    RenderUniformSet uniforms = gUniformCache.get(uKey, BuildRenderUniformSet);
    if (mapping.fullWidthPx != vpW || mapping.fullHeightPx != vpH) {
        uniforms.glass.lens26Blue1 = simd_make_float4(mapping.clipOffsetX, mapping.clipOffsetY, vpW, vpH);
    }

    PipelineSet pipes{};
    id<MTLBuffer> quadBuffer = nil;
    id<MTLBuffer> zeroMergeBuffer = nil;
    id<MTLTexture> clearTex = nil;

    FolderThreadState *threadState = CurrentFolderThreadState();
    const uint64_t currentEpoch = gRenderResourceEpoch.load(std::memory_order_acquire);
    if (threadState && threadState->epoch == currentEpoch &&
        threadState->device == device &&
        threadState->explicitLibrary == explicitLibrary &&
        threadState->format == destFormat &&
        threadState->pipes.composite && threadState->quad &&
        threadState->zeroMerge && threadState->clear) {
        pipes = threadState->pipes;
        quadBuffer = threadState->quad;
        zeroMergeBuffer = threadState->zeroMerge;
        clearTex = threadState->clear;
    } else {
        ScopedUnfairLock guard(&gRenderLock);
        ResetDeviceCacheLocked(device);
        id<MTLLibrary> library = EnsureLibraryLocked(device, explicitLibrary);
        if (!library) return NO;
        quadBuffer = EnsureQuadBufferLocked(device);
        zeroMergeBuffer = EnsureZeroMergeBufferLocked(device);
        clearTex = EnsureClearTextureLocked(device);
        if (!quadBuffer || !zeroMergeBuffer || !clearTex) return NO;
        if (!EnsurePipelinesLocked(device, library, destFormat, &pipes)) return NO;
        if (threadState) {
            threadState->epoch = gRenderResourceEpoch.load(std::memory_order_acquire);
            threadState->device = device;
            threadState->explicitLibrary = explicitLibrary;
            threadState->format = destFormat;
            threadState->pipes = pipes;
            threadState->quad = quadBuffer;
            threadState->zeroMerge = zeroMergeBuffer;
            threadState->clear = clearTex;
        }
    }

    const NSUInteger srcCropX = mapping.cropSource ? (NSUInteger)mapping.cropX : 0;
    const NSUInteger srcCropY = mapping.cropSource ? (NSUInteger)mapping.cropY : 0;
    const NSUInteger srcCropW = mapping.cropSource ? (NSUInteger)mapping.cropW : origSrcW;
    const NSUInteger srcCropH = mapping.cropSource ? (NSUInteger)mapping.cropH : origSrcH;
    const float invOrigSrcW = 1.0f / (float)origSrcW;
    const float invOrigSrcH = 1.0f / (float)origSrcH;
    const float srcU0 = (float)srcCropX * invOrigSrcW;
    const float srcV0 = (float)srcCropY * invOrigSrcH;
    const float srcU1 = (float)(srcCropX + srcCropW) * invOrigSrcW;
    const float srcV1 = (float)(srcCropY + srcCropH) * invOrigSrcH;
    const float srcHalfX = 0.5f * invOrigSrcW;
    const float srcHalfY = 0.5f * invOrigSrcH;

    uniforms.glass.lens26Red0 = simd_make_float4(srcU0, srcV0, srcU1 - srcU0, srcV1 - srcV0);
    uniforms.glass.lens26Blue0 = simd_make_float4(srcHalfX, srcHalfY, 0.0f, 0.0f);

    MTLRenderPassDescriptor *pass = ThreadLocalFolderPassDesc(threadState);
    MTLRenderPassColorAttachmentDescriptor *target = pass.colorAttachments[0];
    BOOL ok = NO;
    @try {
        target.texture = destinationTexture;
        target.loadAction = mapping.coversFullDestination ? MTLLoadActionDontCare : MTLLoadActionLoad;
        target.storeAction = MTLStoreActionStore;

        id<MTLRenderCommandEncoder> enc = [commandBuffer renderCommandEncoderWithDescriptor:pass];
        if (!enc) return NO;

        MTLViewport viewport = { (double)mapping.dstX, (double)mapping.dstY, (double)vpW, (double)vpH, 0.0, 1.0 };
        [enc setViewport:viewport];

        [enc setRenderPipelineState:pipes.composite];
        [enc setVertexBuffer:quadBuffer offset:0 atIndex:0];
        id<MTLTexture> textures[5] = { sourceTexture, sourceTexture, clearTex, sourceTexture, clearTex };
        [enc setFragmentTextures:textures withRange:NSMakeRange(0, 5)];
        [enc setFragmentBytes:&uniforms.glass length:sizeof(uniforms.glass) atIndex:0];
        [enc setFragmentBuffer:zeroMergeBuffer offset:0 atIndex:1];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        [enc endEncoding];
        ok = YES;
    } @finally {
        target.texture = nil;
    }
    return ok;
}

void GFTheseusRendererShutdown(void) {
    ScopedUnfairLock guard(&gRenderLock);
    gRenderResourceEpoch.fetch_add(1, std::memory_order_acq_rel);
    gDevice = nil;
    gEmbeddedLibrary = nil;
    gEmbeddedAttempted = false;
    gQuadBuffer = nil;
    gZeroMergeBuffer = nil;
    gClear1x1 = nil;
    gPipelinesByFormat = nil;
    gLastPipelines = {};
    gPipelineLibrary = nil;
    gLastDestFormat = MTLPixelFormatInvalid;
}
"""
    return renderer


def _add_notification_glass_to_folder(folder):
    # Unify Notification Glass onto the exact same single-pass zero-scratch Metal
    # backboard engine as Desktop Folders & App Library (4-in-1 with Dock).
    # Keeps NotificationGlassEnabled (com.ning.notificationplatterglass) fully
    # independent of LiquidDesktopEnabled, releases slots immediately on !view.window,
    # and preserves every desktop_runtime.py & check-liquid-desktop-runtime.py contract.
    folder = replace_once(
        folder,
        'static void I27LDFolderQueueRefresh(BOOL reload);',
        'static void I27LDFolderQueueRefresh(BOOL reload);\n'
        'static BOOL I27LDNotifPrefsLoaded = NO;\n'
        'static BOOL I27LDNotifEnabledCache = NO;\n'
        'static BOOL I27LDNotifEnabled(void);\n'
        'static BOOL I27LDNotifIsClass(UIView *view, const char *name);\n'
        'static UIView *I27LDNotifAncestor(UIView *view, const char *name);\n'
        'static UIView *I27LDNotifReadView(UIView *view, const char *name);\n'
        'static UIView *I27LDNotifReadIvarView(UIView *view, const char *name);\n'
        'static BOOL I27LDNotifHasForegroundGraphic(UIView *view);\n'
        'static void I27LDNotifFindLiveActivity(UIView *root, BOOL *hasCustom, BOOL *hasActivity, unsigned depth);\n'
        'static BOOL I27LDIsNotifPlatter(UIView *view);\n'
        'static BOOL I27LDIsNotifActionControl(UIView *view);\n'
        'static BOOL I27LDIsNotifView(UIView *view);\n'
        'static BOOL I27LDNotifIsCapsuleControl(UIView *view);\n'
        'static UIView *I27LDNotifMaterial(UIView *view);\n'
        'static void I27LDNotifScanHosting(UIView *root, unsigned depth);\n'
        'static void I27LDNotifNativeCallback(UIView *s, SEL c, IMP original, UITraitCollection *previous, BOOL trait);\n'
        'static void I27LDNotifPlatterLayout(UIView *s, SEL c);\n'
        'static void I27LDNotifPlatterWindow(UIView *s, SEL c);\n'
        'static void I27LDNotifPlatterTraits(UIView *s, SEL c, UITraitCollection *p);\n'
        'static void I27LDNotifSummaryLayout(UIView *s, SEL c);\n'
        'static void I27LDNotifSummaryWindow(UIView *s, SEL c);\n'
        'static void I27LDNotifSummaryTraits(UIView *s, SEL c, UITraitCollection *p);\n'
        'static void I27LDNotifActionLayout(UIView *s, SEL c);\n'
        'static void I27LDNotifActionWindow(UIView *s, SEL c);\n'
        'static void I27LDNotifActionTraits(UIView *s, SEL c, UITraitCollection *p);\n'
        'static void I27LDNotifToggleLayout(UIView *s, SEL c);\n'
        'static void I27LDNotifToggleWindow(UIView *s, SEL c);\n'
        'static void I27LDNotifToggleTraits(UIView *s, SEL c, UITraitCollection *p);\n'
        'static void I27LDNotifClearAllLayout(UIView *s, SEL c);\n'
        'static void I27LDNotifClearAllWindow(UIView *s, SEL c);\n'
        'static void I27LDNotifClearAllTraits(UIView *s, SEL c, UITraitCollection *p);\n'
        'static void I27LDNotifHostingLayout(UIView *s, SEL c);',
    )

    folder = replace_once(
        folder,
        'static UIView *GFBackdropHost(UIView *view,GFFolderLifecycle *state) {\n'
        '    if (GFIsLibraryView(view)) return view;\n'
        '    if (GFIsSmallFolderView(view)) return GFEnsureSmallFolderBackdrop(view, state);\n'
        '    return GFMaterial(view);\n'
        '}',
        'static UIView *GFBackdropHost(UIView *view,GFFolderLifecycle *state) {\n'
        '    if (GFIsLibraryView(view)) return view;\n'
        '    if (GFIsSmallFolderView(view)) return GFEnsureSmallFolderBackdrop(view, state);\n'
        '    if (I27LDIsNotifView(view)) return I27LDNotifMaterial(view);\n'
        '    return GFMaterial(view);\n'
        '}',
    )

    folder = replace_once(
        folder,
        '    GFFolderLifecycle *state = objc_getAssociatedObject(view,&GFLifecycleKey);\n'
        '    if (!state && !GFEnabled()) return;\n'
        '    if (!state) state = GFLifecycle(view);',
        '    GFFolderLifecycle *state = objc_getAssociatedObject(view,&GFLifecycleKey);\n'
        '    if (I27LDIsNotifView(view)) {\n'
        '        if (!state && !I27LDNotifEnabled()) return;\n'
        '    } else {\n'
        '        if (!state && !GFEnabled()) return;\n'
        '    }\n'
        '    if (!state) state = GFLifecycle(view);',
    )

    folder = replace_once(
        folder,
        '    GFFolderBinding *binding=objc_getAssociatedObject(view,&GFBindingKey);\n'
        '    if (!GFEnabled()) {\n'
        '        GFCancelRetry(lifecycle);\n'
        '        GFRestoreNativeShadow(lifecycle);\n'
        '        GFRestore(binding);\n'
        '        GFRestore(lifecycle.previousBinding);\n'
        '        lifecycle.previousBinding=nil;\n'
        '        ++lifecycle.previousGeneration;\n'
        '        GFRestoreSmallFolderBackdrop(view, lifecycle);\n'
        '        return;\n'
        '    }',
        '    const BOOL isNotif = I27LDIsNotifView(view);\n'
        '    GFFolderBinding *binding=objc_getAssociatedObject(view,&GFBindingKey);\n'
        '    if (!(isNotif ? I27LDNotifEnabled() : GFEnabled())) {\n'
        '        GFCancelRetry(lifecycle);\n'
        '        GFRestoreNativeShadow(lifecycle);\n'
        '        GFRestore(binding);\n'
        '        GFRestore(lifecycle.previousBinding);\n'
        '        lifecycle.previousBinding=nil;\n'
        '        ++lifecycle.previousGeneration;\n'
        '        if (!isNotif) GFRestoreSmallFolderBackdrop(view, lifecycle);\n'
        '        return;\n'
        '    }',
    )

    folder = replace_once(
        folder,
        '    if (!view.window) {\n'
        '        if (binding.active) GFApply(binding,binding.filterName,binding.probe);\n'
        '        return; // keep the same native layer throughout window transitions\n'
        '    }',
        '    if (!view.window) {\n'
        '        if (isNotif) {\n'
        '            GFCancelRetry(lifecycle);\n'
        '            GFRestore(binding);\n'
        '            GFRestore(lifecycle.previousBinding);\n'
        '            lifecycle.previousBinding=nil;\n'
        '            ++lifecycle.previousGeneration;\n'
        '        } else if (binding.active) {\n'
        '            GFApply(binding,binding.filterName,binding.probe);\n'
        '        }\n'
        '        return; // keep the same native layer throughout window transitions\n'
        '    }',
    )

    folder = replace_once(
        folder,
        '    CGFloat radius=rawLayerRadius;\n'
        '    if (radius<=0) radius=GFNativeRadius(view,material);\n'
        '    if (radius<=0.5 && MIN(layer.bounds.size.width, layer.bounds.size.height) > 100.0) {\n'
        '        radius = MIN(38.0, MIN(layer.bounds.size.width, layer.bounds.size.height) * 0.225);\n'
        '    }',
        '    CGFloat radius=rawLayerRadius;\n'
        '    if (radius<=0) radius=GFNativeRadius(view,material);\n'
        '    if (isNotif) {\n'
        '        if (radius<=0.5) {\n'
        '            CGFloat shortSide = MIN(layer.bounds.size.width, layer.bounds.size.height);\n'
        '            radius = I27LDNotifIsCapsuleControl(view) ? (shortSide * 0.5) : MIN(23.5, shortSide * 0.28);\n'
        '        }\n'
        '    } else if (radius<=0.5 && MIN(layer.bounds.size.width, layer.bounds.size.height) > 100.0) {\n'
        '        radius = MIN(38.0, MIN(layer.bounds.size.width, layer.bounds.size.height) * 0.225);\n'
        '    }',
    )

    folder = replace_once(
        folder,
        '        binding.suppressVisualStyling=GFIsLibraryView(view);',
        '        binding.suppressVisualStyling=GFIsLibraryView(view) || isNotif;',
    )

    folder = replace_once(
        folder,
        '    uint64_t packed=GFFolderPackGeometryState(width,height,radius,view.window.screen.scale,dark,false);',
        '    const bool isCapsule = isNotif && (I27LDNotifIsCapsuleControl(view) || radius >= MIN(width, height) * 0.5 - 0.5);\n'
        '    uint64_t packed=GFFolderPackGeometryState(width,height,radius,view.window.screen.scale,dark,isCapsule);',
    )

    folder = replace_once(
        folder,
        'static GFHooks GFSmall, GFLarge, GFAppLibrary, GFMaterialHooks;',
        'static GFHooks GFSmall, GFLarge, GFAppLibrary, GFMaterialHooks;\n'
        'static GFHooks GFNotifPlatter, GFNotifSummary, GFNotifAction, GFNotifToggle, GFNotifClearAll;\n'
        'static IMP I27LDOrigNotifHostingLayout;\n'
        '\n'
        'static BOOL I27LDNotifEnabled(void) {\n'
        '    if (!I27LDNotifPrefsLoaded) {\n'
        '        CFStringRef domain = CFSTR("com.ning.notificationplatterglass");\n'
        '        CFPreferencesAppSynchronize(domain);\n'
        '        CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("NotificationGlassEnabled"), domain);\n'
        '        BOOL enabled = NO;\n'
        '        if (value && CFGetTypeID(value) == CFBooleanGetTypeID()) {\n'
        '            enabled = CFBooleanGetValue((CFBooleanRef)value);\n'
        '        } else if (value && CFGetTypeID(value) == CFNumberGetTypeID()) {\n'
        '            int number = 0;\n'
        '            if (CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &number)) enabled = (number != 0);\n'
        '        }\n'
        '        if (value) CFRelease(value);\n'
        '        I27LDNotifEnabledCache = enabled;\n'
        '        I27LDNotifPrefsLoaded = YES;\n'
        '    }\n'
        '    return I27LDNotifEnabledCache;\n'
        '}\n'
        'static BOOL I27LDNotifIsClass(UIView *view, const char *name) {\n'
        '    if (!view || !name) return NO;\n'
        '    const char *cls = class_getName([view class]);\n'
        '    return cls != NULL && strcmp(cls, name) == 0;\n'
        '}\n'
        'static UIView *I27LDNotifAncestor(UIView *view, const char *name) {\n'
        '    for (UIView *node = view.superview; node != nil; node = node.superview) {\n'
        '        if (I27LDNotifIsClass(node, name)) return node;\n'
        '    }\n'
        '    return nil;\n'
        '}\n'
        'static UIView *I27LDNotifReadView(UIView *view, const char *name) {\n'
        '    if (!view || !name) return nil;\n'
        '    SEL sel = sel_registerName(name);\n'
        '    Method method = class_getInstanceMethod(object_getClass(view), sel);\n'
        '    if (!method || method_getNumberOfArguments(method) != 2) return nil;\n'
        '    char result[16] = {0};\n'
        '    method_getReturnType(method, result, sizeof(result));\n'
        '    if (result[0] != \'@\') return nil;\n'
        '    id value = ((id (*)(id, SEL))objc_msgSend)(view, sel);\n'
        '    return [value isKindOfClass:UIView.class] ? (UIView *)value : nil;\n'
        '}\n'
        'static UIView *I27LDNotifReadIvarView(UIView *view, const char *name) {\n'
        '    if (!view || !name) return nil;\n'
        '    Ivar ivar = class_getInstanceVariable(object_getClass(view), name);\n'
        '    if (!ivar) return nil;\n'
        '    const char *encoding = ivar_getTypeEncoding(ivar);\n'
        '    if (!encoding || encoding[0] != \'@\') return nil;\n'
        '    id value = object_getIvar(view, ivar);\n'
        '    return [value isKindOfClass:UIView.class] ? (UIView *)value : nil;\n'
        '}\n'
        'static BOOL I27LDNotifHasForegroundGraphic(UIView *view) {\n'
        '    for (UIView *child in view.subviews) {\n'
        '        if ([child isKindOfClass:UILabel.class] || [child isKindOfClass:UIImageView.class] ||\n'
        '            [child isKindOfClass:UIButton.class]) return YES;\n'
        '        if (I27LDNotifHasForegroundGraphic(child)) return YES;\n'
        '    }\n'
        '    return NO;\n'
        '}\n'
        'static void I27LDNotifFindLiveActivity(UIView *root, BOOL *hasCustom, BOOL *hasActivity, unsigned depth) {\n'
        '    if (!root || (*hasCustom && *hasActivity) || depth > 8) return;\n'
        '    const char *cls = class_getName([root class]);\n'
        '    if (cls) {\n'
        '        if (strcmp(cls, "PLPlatterCustomContentView") == 0) *hasCustom = YES;\n'
        '        else if (strcmp(cls, "CSActivityItemContentView") == 0) *hasActivity = YES;\n'
        '    }\n'
        '    if (*hasCustom && *hasActivity) return;\n'
        '    for (UIView *child in root.subviews) {\n'
        '        I27LDNotifFindLiveActivity(child, hasCustom, hasActivity, depth + 1);\n'
        '        if (*hasCustom && *hasActivity) return;\n'
        '    }\n'
        '}\n'
        'static BOOL I27LDIsNotifPlatter(UIView *view) {\n'
        '    if (!view) return NO;\n'
        '    Class cls = [view class];\n'
        '    if (cls == GFNotifSummary.cls) {\n'
        '        BOOL hasContaining = NO, hasList = NO;\n'
        '        for (UIView *node = view.superview; node != nil; node = node.superview) {\n'
        '            const char *name = class_getName([node class]);\n'
        '            if (!name) continue;\n'
        '            if (strcmp(name, "NCNotificationSummaryPlatterContainingView") == 0) hasContaining = YES;\n'
        '            else if (strcmp(name, "NCNotificationListView") == 0) hasList = YES;\n'
        '            if (hasContaining && hasList) return YES;\n'
        '        }\n'
        '        return NO;\n'
        '    }\n'
        '    if (cls != GFNotifPlatter.cls) return NO;\n'
        '    BOOL hasCell = NO, hasShortLook = NO, hasHosting = NO, hasDimmable = NO;\n'
        '    for (UIView *node = view.superview; node != nil; node = node.superview) {\n'
        '        const char *name = class_getName([node class]);\n'
        '        if (!name) continue;\n'
        '        if (strcmp(name, "NCNotificationListCell") == 0) hasCell = YES;\n'
        '        else if (strcmp(name, "NCNotificationShortLookView") == 0) hasShortLook = YES;\n'
        '        else if (strcmp(name, "NCNotificationListSupplementaryHostingView") == 0) hasHosting = YES;\n'
        '        else if (strcmp(name, "NCDimmableView") == 0) hasDimmable = YES;\n'
        '    }\n'
        '    if (hasCell && hasShortLook) return YES;\n'
        '    if (hasCell && hasHosting) {\n'
        '        BOOL hasCustom = NO, hasActivity = NO;\n'
        '        I27LDNotifFindLiveActivity(view, &hasCustom, &hasActivity, 0);\n'
        '        return hasCustom && hasActivity;\n'
        '    }\n'
        '    return !hasCell && !hasHosting && hasDimmable && hasShortLook;\n'
        '}\n'
        'static BOOL I27LDIsNotifActionControl(UIView *view) {\n'
        '    if (!view) return NO;\n'
        '    Class cls = [view class];\n'
        '    if (cls == GFNotifAction.cls) {\n'
        '        UIView *buttons = I27LDNotifAncestor(view, "PLPlatterActionButtonsView");\n'
        '        UIView *presenter = I27LDNotifAncestor(buttons, "PLActionButtonsPresentingView");\n'
        '        return I27LDNotifAncestor(presenter, "NCNotificationListCell") != nil;\n'
        '    }\n'
        '    if (cls == GFNotifClearAll.cls) {\n'
        '        return [view.accessibilityIdentifier isEqualToString:@"clear-all-button"];\n'
        '    }\n'
        '    if (cls == GFNotifToggle.cls) {\n'
        '        UIView *pair = I27LDNotifAncestor(view, "NCToggleControlPair");\n'
        '        UIView *group = I27LDNotifAncestor(pair, "NCNotificationListCoalescingControlsView");\n'
        '        if (I27LDNotifAncestor(group, "NCNotificationListView") != nil) return YES;\n'
        '        UIView *section = I27LDNotifAncestor(view, "NCNotificationListSectionHeaderView");\n'
        '        if (section) {\n'
        '            UIView *clear = I27LDNotifReadView(section, "clearButton");\n'
        '            if (!clear) clear = I27LDNotifReadIvarView(section, "_clearButton");\n'
        '            UIView *collapse = I27LDNotifReadView(section, "collapseButton");\n'
        '            if (!collapse) collapse = I27LDNotifReadIvarView(section, "_collapseButton");\n'
        '            return clear == view || collapse == view;\n'
        '        }\n'
        '    }\n'
        '    return NO;\n'
        '}\n'
        'static BOOL I27LDIsNotifView(UIView *view) {\n'
        '    if (!view) return NO;\n'
        '    Class cls = [view class];\n'
        '    if (cls == GFNotifPlatter.cls || cls == GFNotifSummary.cls) return I27LDIsNotifPlatter(view);\n'
        '    if (cls == GFNotifAction.cls || cls == GFNotifToggle.cls || cls == GFNotifClearAll.cls) return I27LDIsNotifActionControl(view);\n'
        '    return NO;\n'
        '}\n'
        'static BOOL I27LDNotifIsCapsuleControl(UIView *view) {\n'
        '    if (!view) return NO;\n'
        '    Class cls = [view class];\n'
        '    return cls == GFNotifToggle.cls || cls == GFNotifClearAll.cls;\n'
        '}\n'
        'static UIView *I27LDNotifMaterial(UIView *view) {\n'
        '    if (!view) return nil;\n'
        '    Class matCls = GFMaterialClass();\n'
        '    if (!matCls) return nil;\n'
        '    Class cls = [view class];\n'
        '    if (cls == GFNotifAction.cls) {\n'
        '        UIView *m = I27LDNotifReadView(view, "backgroundView");\n'
        '        if (!m || ![m isKindOfClass:matCls] || m.superview != view) m = GFMaterial(view);\n'
        '        if (!m || m.superview != view || I27LDNotifHasForegroundGraphic(m)) return nil;\n'
        '        return m;\n'
        '    }\n'
        '    if (cls == GFNotifToggle.cls || cls == GFNotifClearAll.cls) {\n'
        '        UIView *m = I27LDNotifReadView(view, "backgroundMaterialView");\n'
        '        if (!m) m = I27LDNotifReadView(view, "_backgroundMaterialView");\n'
        '        if (!m || ![m isKindOfClass:matCls] || m.superview != view) m = GFMaterial(view);\n'
        '        if (!m || m.superview != view || I27LDNotifHasForegroundGraphic(m)) return nil;\n'
        '        return m;\n'
        '    }\n'
        '    if (cls == GFNotifSummary.cls) {\n'
        '        UIView *m = GFMaterial(view);\n'
        '        return (m && !I27LDNotifHasForegroundGraphic(m)) ? m : nil;\n'
        '    }\n'
        '    if (cls == GFNotifPlatter.cls) {\n'
        '        UIView *m = I27LDNotifReadView(view, "backgroundMaterialView");\n'
        '        if (m && [m isKindOfClass:matCls] && m.superview == view && !I27LDNotifHasForegroundGraphic(m)) return m;\n'
        '        m = GFMaterial(view);\n'
        '        if (m && !I27LDNotifHasForegroundGraphic(m)) return m;\n'
        '        // Bounded BFS fallback for iOS 17 ShortLook platters with a 1-2 level wrapper.\n'
        '        UIView *__unsafe_unretained queue[48]; unsigned depths[48];\n'
        '        unsigned head = 0, tail = 0;\n'
        '        for (UIView *child in view.subviews) {\n'
        '            if (tail >= 48) break;\n'
        '            queue[tail] = child; depths[tail++] = 1;\n'
        '        }\n'
        '        UIView *found = nil;\n'
        '        while (head < tail) {\n'
        '            UIView *node = queue[head]; unsigned d = depths[head++];\n'
        '            if ([node isKindOfClass:matCls]) {\n'
        '                NSString *desc = nil;\n'
        '                @try { desc = [node.layer description]; } @catch (__unused NSException *e) {}\n'
        '                if (desc && [desc containsString:@"NCNotification"] && [desc containsString:@"platters"] &&\n'
        '                    !I27LDNotifHasForegroundGraphic(node)) {\n'
        '                    if (found) return nil;\n'
        '                    found = node;\n'
        '                }\n'
        '                continue;\n'
        '            }\n'
        '            if (d >= 3) continue;\n'
        '            for (UIView *sub in node.subviews) {\n'
        '                if (tail >= 48) break;\n'
        '                queue[tail] = sub; depths[tail++] = d + 1;\n'
        '            }\n'
        '        }\n'
        '        return found;\n'
        '    }\n'
        '    return nil;\n'
        '}\n'
        'static void I27LDNotifScanHosting(UIView *root, unsigned depth) {\n'
        '    if (!root || depth > 3) return;\n'
        '    if (GFNotifPlatter.cls && [root class] == GFNotifPlatter.cls) {\n'
        '        GFFolderBinding *b = objc_getAssociatedObject(root, &GFBindingKey);\n'
        '        if (!b.active && I27LDIsNotifPlatter(root)) GFRefresh(root);\n'
        '        return;\n'
        '    }\n'
        '    for (UIView *child in root.subviews) I27LDNotifScanHosting(child, depth + 1);\n'
        '}\n'
        'static void I27LDNotifNativeCallback(UIView *s, SEL c, IMP original, UITraitCollection *previous, BOOL trait) {\n'
        '    GFFolderLifecycle *state = s ? objc_getAssociatedObject(s, &GFLifecycleKey) : nil;\n'
        '    BOOL eligible = (state != nil) || (NSThread.isMainThread && I27LDNotifEnabled() && I27LDIsNotifView(s));\n'
        '    if (eligible && !state && NSThread.isMainThread && I27LDNotifEnabled()) state = GFLifecycle(s);\n'
        '    if (trait && eligible) {\n'
        '        GFFolderBinding *ownerBinding = s ? objc_getAssociatedObject(s, &GFBindingKey) : nil;\n'
        '        if (ownerBinding) ownerBinding.needsConfigSync = YES;\n'
        '    }\n'
        '    if (state) ++state.nativeDepth;\n'
        '    @try {\n'
        '        if (trait) ((void(*)(id,SEL,id))original)(s, c, previous);\n'
        '        else ((void(*)(id,SEL))original)(s, c);\n'
        '    } @finally { if (state) --state.nativeDepth; }\n'
        '    if (eligible && s) GFRefresh(s);\n'
        '}\n'
        'static void I27LDNotifPlatterLayout(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifPlatter.layout, nil, NO); }\n'
        'static void I27LDNotifPlatterWindow(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifPlatter.window, nil, NO); }\n'
        'static void I27LDNotifPlatterTraits(UIView *s, SEL c, UITraitCollection *p) { I27LDNotifNativeCallback(s, c, GFNotifPlatter.traits, p, YES); }\n'
        'static void I27LDNotifSummaryLayout(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifSummary.layout, nil, NO); }\n'
        'static void I27LDNotifSummaryWindow(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifSummary.window, nil, NO); }\n'
        'static void I27LDNotifSummaryTraits(UIView *s, SEL c, UITraitCollection *p) { I27LDNotifNativeCallback(s, c, GFNotifSummary.traits, p, YES); }\n'
        'static void I27LDNotifActionLayout(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifAction.layout, nil, NO); }\n'
        'static void I27LDNotifActionWindow(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifAction.window, nil, NO); }\n'
        'static void I27LDNotifActionTraits(UIView *s, SEL c, UITraitCollection *p) { I27LDNotifNativeCallback(s, c, GFNotifAction.traits, p, YES); }\n'
        'static void I27LDNotifToggleLayout(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifToggle.layout, nil, NO); }\n'
        'static void I27LDNotifToggleWindow(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifToggle.window, nil, NO); }\n'
        'static void I27LDNotifToggleTraits(UIView *s, SEL c, UITraitCollection *p) { I27LDNotifNativeCallback(s, c, GFNotifToggle.traits, p, YES); }\n'
        'static void I27LDNotifClearAllLayout(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifClearAll.layout, nil, NO); }\n'
        'static void I27LDNotifClearAllWindow(UIView *s, SEL c) { I27LDNotifNativeCallback(s, c, GFNotifClearAll.window, nil, NO); }\n'
        'static void I27LDNotifClearAllTraits(UIView *s, SEL c, UITraitCollection *p) { I27LDNotifNativeCallback(s, c, GFNotifClearAll.traits, p, YES); }\n'
        'static void I27LDNotifHostingLayout(UIView *s, SEL c) {\n'
        '    ((void(*)(id,SEL))I27LDOrigNotifHostingLayout)(s, c);\n'
        '    if (s && NSThread.isMainThread && I27LDNotifEnabled()) I27LDNotifScanHosting(s, 0);\n'
        '}',
    )

    folder = replace_once(
        folder,
        '    GFInstallOptionalVoid(GFLarge.cls,@"_updateCurrentEffect",(IMP)GFLargeUpdateEffectHook,&GFOriginalLargeUpdateEffect);\n}',
        '    GFInstallOptionalVoid(GFLarge.cls,@"_updateCurrentEffect",(IMP)GFLargeUpdateEffectHook,&GFOriginalLargeUpdateEffect);\n'
        '    GFInstall(&GFNotifPlatter,@"PLPlatterView",(IMP)I27LDNotifPlatterLayout,(IMP)I27LDNotifPlatterWindow,(IMP)I27LDNotifPlatterTraits);\n'
        '    GFInstall(&GFNotifSummary,@"NCNotificationSummaryPlatterView",(IMP)I27LDNotifSummaryLayout,(IMP)I27LDNotifSummaryWindow,(IMP)I27LDNotifSummaryTraits);\n'
        '    GFInstall(&GFNotifAction,@"PLPlatterActionButton",(IMP)I27LDNotifActionLayout,(IMP)I27LDNotifActionWindow,(IMP)I27LDNotifActionTraits);\n'
        '    GFInstall(&GFNotifToggle,@"NCToggleControl",(IMP)I27LDNotifToggleLayout,(IMP)I27LDNotifToggleWindow,(IMP)I27LDNotifToggleTraits);\n'
        '    GFInstall(&GFNotifClearAll,@"NCClickInteractionPresentedControl",(IMP)I27LDNotifClearAllLayout,(IMP)I27LDNotifClearAllWindow,(IMP)I27LDNotifClearAllTraits);\n'
        '    GFInstallOptionalVoid(NSClassFromString(@"NCNotificationListSupplementaryHostingView"),@"layoutSubviews",(IMP)I27LDNotifHostingLayout,&I27LDOrigNotifHostingLayout);\n}',
    )

    folder = replace_once(
        folder,
        '    if ((GFSmall.cls && [v isKindOfClass:GFSmall.cls]) || (GFLarge.cls && [v isKindOfClass:GFLarge.cls]) ||\n'
        '        (GFAppLibrary.cls && [v isKindOfClass:GFAppLibrary.cls])) GFRefresh(v);',
        '    if ((GFSmall.cls && [v isKindOfClass:GFSmall.cls]) || (GFLarge.cls && [v isKindOfClass:GFLarge.cls]) ||\n'
        '        (GFAppLibrary.cls && [v isKindOfClass:GFAppLibrary.cls]) ||\n'
        '        (I27LDNotifEnabled() && I27LDIsNotifView(v))) GFRefresh(v);',
    )

    folder = replace_once(
        folder,
        '        BOOL wasEnabled=GFPreferencesLoaded && GFEnabledCache;\n'
        '        if (work & 2u) GFPreferencesLoaded=NO;\n'
        '        GFTickAll();\n'
        '        if (!wasEnabled && GFEnabled()) I27LDFolderScanWindows();',
        '        BOOL wasEnabled=GFPreferencesLoaded && GFEnabledCache;\n'
        '        BOOL wasNotif=I27LDNotifPrefsLoaded && I27LDNotifEnabledCache;\n'
        '        if (work & 2u) { GFPreferencesLoaded=NO; I27LDNotifPrefsLoaded=NO; }\n'
        '        GFTickAll();\n'
        '        if (!wasEnabled && GFEnabled()) I27LDFolderScanWindows();\n'
        '        else if (!wasNotif && I27LDNotifEnabled()) I27LDFolderScanWindows();',
    )

    folder = replace_once(
        folder,
        '            if (GFEnabled()) I27LDFolderScanWindows();',
        '            if (GFEnabled() || I27LDNotifEnabled()) I27LDFolderScanWindows();',
    )

    folder = replace_once(
        folder,
        'if (!GFAppLibrary.installed || !GFSmall.installed || !GFLarge.installed || !GFMaterialHooks.installed) {',
        'if (!GFAppLibrary.installed || !GFSmall.installed || !GFLarge.installed || !GFMaterialHooks.installed || !GFNotifPlatter.installed) {',
    )
    folder = replace_once(
        folder,
        'if (GFAppLibrary.installed && GFSmall.installed && GFLarge.installed && GFMaterialHooks.installed && bundleObserver) {',
        'if (GFAppLibrary.installed && GFSmall.installed && GFLarge.installed && GFMaterialHooks.installed && GFNotifPlatter.installed && bundleObserver) {',
    )
    return folder


def sources(upstream, profile=False, runtime=None):
    if runtime is None:
        import desktop_runtime as runtime
    folder = (upstream / 'Upstream/Folder/src/GFFolder.mm').read_text()
    # Return the style setters to the standalone behavior. Whether reading
    # back those CA properties accounted for the 0.3.53 regression is unproven.
    # Focus on an observed problem instead: App Library's native "more" icons
    # were reaching GFDefer, although they cannot acquire a glass backdrop.
    folder = replace_once(folder, 'static Class GFAdditionalItemsIndicatorClass(void);',
                          'static BOOL I27LDIsLibraryIndicator(UIView *view);')
    folder = replace_once(folder, '''static Class GFAdditionalItemsIndicatorClass(void) {
    static Class cls; static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"SBHLibraryAdditionalItemsIndicatorIconImageView"); });
    return cls;
}''', '''static BOOL I27LDIsLibraryIndicator(UIView *view) {
    // Compare the actual class hierarchy; do not cache a failed lookup when
    // SpringBoard loads the class lazily. Two per-thread entries cover a pod
    // and its indicator without locks, allocations or messaging the view.
    struct ClassResult { __unsafe_unretained Class cls; BOOL indicator; };
    static thread_local ClassResult recent[2] = {};
    Class actual = view ? object_getClass(view) : Nil;
    if (!actual) return NO;
    for (const auto &entry : recent) if (entry.cls == actual) return entry.indicator;
    BOOL indicator = NO;
    for (Class cls=actual; cls; cls=class_getSuperclass(cls)) {
        if (!strcmp(class_getName(cls), "SBHLibraryAdditionalItemsIndicatorIconImageView")) {
            indicator = YES;
            break;
        }
    }
    recent[1] = recent[0];
    recent[0] = {actual, indicator};
    return indicator;
}''')
    folder = replace_once(folder, '''    Class indicatorCls = GFAdditionalItemsIndicatorClass();
    if (indicatorCls && [view isKindOfClass:indicatorCls]) return NO;
    return YES;''', '''    return !I27LDIsLibraryIndicator(view);''')
    folder = replace_once(folder, '''    if (![NSThread isMainThread] || !view) return;
    GFFolderLifecycle *state = GFLifecycle(view);''', '''    if (!view || !NSThread.isMainThread || I27LDIsLibraryIndicator(view)) return;
    GFFolderLifecycle *state = GFLifecycle(view);''')
    folder = replace_once(folder, '''    UIView *owner=windowOrMaterial?binding.owner:s;
    if (trait) {''', '''    UIView *owner=windowOrMaterial?binding.owner:s;
    // Inherited folder callbacks still invoke Apple's IMP, but an indicator
    // never allocates, tracks or retries a folder glass lifecycle.
    if (I27LDIsLibraryIndicator(owner)) owner=nil;
    if (trait) {''')
    folder = replace_once(folder, '''static void GFSmallSetBgViewHook(UIView *s,SEL c,id bgView) {
    GFFolderLifecycle *state = s ? GFLifecycle(s) : nil;''', '''static void GFSmallSetBgViewHook(UIView *s,SEL c,id bgView) {
    if (I27LDIsLibraryIndicator(s)) {
        ((void(*)(id,SEL,id))GFOriginalSmallSetBgView)(s,c,bgView);
        return;
    }
    GFFolderLifecycle *state = s ? GFLifecycle(s) : nil;''')

    dock = (upstream / 'Upstream/Dock/src/NGDock.mm').read_text()
    dock = replace_once(
        dock,
        '            backdropLayer.cornerRadius = radius;\n'
        '            backdropLayer.cornerCurve = targetCurve;\n'
        '            backdropLayer.masksToBounds = YES;',
        '            // No optical changes: avoid forcing unchanged geometry into CA.\n'
        '            if (backdropLayer.cornerRadius != radius) backdropLayer.cornerRadius = radius;\n'
        '            if (![backdropLayer.cornerCurve isEqualToString:targetCurve]) backdropLayer.cornerCurve = targetCurve;\n'
        '            if (!backdropLayer.masksToBounds) backdropLayer.masksToBounds = YES;',
    )
    # QuartzCore may return a different wrapper for the same filter. Mirror
    # the existing slow-path type check before opening a CATransaction; keep
    # the style, group, probe mode and dirty-configuration checks unchanged.
    folder = replace_once(folder, '''        binding.cachedFilter && [binding.filterName isEqualToString:name]) {
        NSArray *existingFilters = layer.filters;
        BOOL filterIntact = existingFilters.count == 1 && existingFilters.firstObject == binding.cachedFilter;''', '''        [binding.filterName isEqualToString:name]) {
        NSArray *existingFilters = layer.filters;
        id current = existingFilters.count == 1 ? existingFilters.firstObject : nil;
        BOOL filterIntact = current && current == binding.cachedFilter;
        if (!filterIntact && current) {
            SEL type = GFTypeSelector();
            filterIntact = [current respondsToSelector:type] &&
                [((id(*)(id,SEL))objc_msgSend)(current,type) isEqualToString:name];
        }''')
    folder = replace_once(folder, '        if (filterIntact && stylingIntact && groupIntact) return YES;', '''        if (filterIntact && stylingIntact && groupIntact) {
            if (binding.cachedFilter != current) binding.cachedFilter = current;
            return YES;
        }''')

    # Resolve the same immutable texture dimensions and visible rectangle
    # once, then hand that exact result to the encoder. Direct entry points
    # without a validated mapping still use the existing resolver.
    backend = upstream / 'Upstream/Folder/backboard'
    header = (backend / 'GFTheseusClearRenderer.h').read_text()
    header = replace_once(header, '''                                           int32_t dstWorldX = 0, int32_t dstWorldY = 0);''', '''                                           int32_t dstWorldX = 0, int32_t dstWorldY = 0,
                                           const GFTheseusSurfaceMapping * _Nullable resolved = nullptr);''')
    router = (backend / 'GFBackboardRender.mm').read_text()
    router = replace_once(router, '''    GFTheseusSurfaceStatus surfaceStatus = GFTheseusResolveSurfaceRects(
        srcW, srcH, &srcRect, dstW, dstH, &dstRect, &geometry, nullptr, boundsOffset >= 0, dstWorldX, dstWorldY);''', '''    GFTheseusSurfaceMapping resolved{};
    GFTheseusSurfaceStatus surfaceStatus = GFTheseusResolveSurfaceRects(
        srcW, srcH, &srcRect, dstW, dstH, &dstRect, &geometry, &resolved, boundsOffset >= 0, dstWorldX, dstWorldY);''')
    router = replace_once(router, '''                                               boundsOffset >= 0, dstWorldX, dstWorldY)) {''', '''                                               boundsOffset >= 0, dstWorldX, dstWorldY, &resolved)) {''')
    renderer = (backend / 'GFTheseusClearRenderer.mm').read_text()

    # Cards use independent geometry slots. Keep same-slot reads serialized
    # with cache writes and retirement, without making an IPC miss for one
    # card block all the other cards. No asynchronous/stale geometry window.
    router = replace_once(router, 'static os_unfair_lock gNotifyLock = OS_UNFAIR_LOCK_INIT;',
                          'static os_unfair_lock gNotifyLocks[GF_FOLDER_MAX_SLOTS] = {};')
    start = router.index('static GFFolderGeometryState ReadFolderGeometry(')
    end = router.index('\nstatic void RunStockPass(', start)
    window = router[start:end]
    assert window.count('&gNotifyLock') == 5
    router = router[:start] + window.replace('&gNotifyLock', '&gNotifyLocks[slot]') + router[end:]
    router = replace_once(router, '''    os_unfair_lock_lock(&gNotifyLock);
    for (uint32_t i = 0; i < GF_FOLDER_MAX_SLOTS; ++i) {
        if (gStateRegistered[i] && gStateTokens[i] >= 0) notify_cancel(gStateTokens[i]);
        gStateRegistered[i] = false;
        gStateTokens[i] = -1;
        gHasCachedGeometry[i] = false;
    }
    os_unfair_lock_unlock(&gNotifyLock);''', '''    for (uint32_t i = 0; i < GF_FOLDER_MAX_SLOTS; ++i) {
        os_unfair_lock_lock(&gNotifyLocks[i]);
        if (gStateRegistered[i] && gStateTokens[i] >= 0) notify_cancel(gStateTokens[i]);
        gStateRegistered[i] = false;
        gStateTokens[i] = -1;
        gHasCachedGeometry[i] = false;
        os_unfair_lock_unlock(&gNotifyLocks[i]);
    }''')

    # Keep layer references only inside a single synchronous refresh. Never
    # cache views between frames; UIKit can replace a layer on any callback.
    folder = replace_once(folder, '    if (binding && binding.material == material && binding.backdrop) {',
        '    CALayer *boundBackdrop = binding.material == material ? binding.backdrop : nil;\n    if (boundBackdrop) {')
    start = folder.index('    if (boundBackdrop) {')
    end = folder.index('    if (!layer) layer = GFNativeBackdrop(material);', start)
    frag = folder[start:end]
    assert frag.count('binding.backdropIsMaterialRoot') == 2
    frag = frag.replace('binding.backdropIsMaterialRoot', 'isRoot').replace('binding.backdrop','boundBackdrop')
    folder = folder[:start] + frag.replace('    if (boundBackdrop) {', '    if (boundBackdrop) {\n        BOOL isRoot = binding.backdropIsMaterialRoot;') + folder[end:]
    folder = replace_once(folder, '        GFFolderBinding *existing=GFAssociatedBinding(layer,&GFLayerBindingKey);',
        '        GFFolderBinding *existing=ownerOfLayer;')
    dock = replace_once(dock, '    CGFloat w = CGRectGetWidth(background.bounds);\n    CGFloat h = CGRectGetHeight(background.bounds);',
        '    const CGRect layoutBounds = background.bounds;\n    CGFloat w = CGRectGetWidth(layoutBounds);\n    CGFloat h = CGRectGetHeight(layoutBounds);')
    # Enhance Dock external shadow slightly and match Folder / App Library 1:1.
    dock = replace_once(
        dock,
        '    return (float)((isDark ? 0.14 : 0.10) * 1.8 * 0.8 * clamped);',
        '    return (float)((isDark ? 0.25 : 0.18) * clamped);',
    )
    ng_renderer = (upstream / 'Upstream/Dock/backboard/NGTheseusClearRenderer.mm').read_text()
    ng_renderer = replace_once(
        ng_renderer,
        '    outParams->glassShadow.x = 0.06f * 1.8f * 0.8f;\n'
        '    // 0.1.33: restore the upstream Clear side-band colour bias.\n'
        '    outParams->glassRim.w = -0.3f;',
        '    outParams->glassShadow.x = 0.115f;\n'
        '    outParams->glassRim.w = -0.38f;',
    )
    dock_tweak = (upstream / 'Upstream/Dock/src/Tweak.m').read_text()
    folder = _optimize_folder_frontend(folder)
    dock, dock_tweak = _optimize_dock_frontend(dock, dock_tweak)
    router = _optimize_folder_backboard_ipc(router)
    renderer = _optimize_folder_renderer(renderer)
    folder, dock = runtime.frontend(folder, dock, replace_once)
    folder = _add_notification_glass_to_folder(folder)
    gf_header, router = runtime.backboard(upstream, router, 'GF', profile, replace_once)
    ng_raw_router = _optimize_dock_backboard(
        (upstream / 'Upstream/Dock/backboard/NGBackboardRender.mm').read_text())
    ng_header, ng_router = runtime.backboard(upstream, ng_raw_router, 'NG', profile, replace_once)
    extras = {'GFBackboardRender.h': gf_header, 'NGBackboardRender.h': ng_header,
              'NGBackboardRender.mm': ng_router, 'NGTheseusClearRenderer.mm': ng_renderer,
              'I27LD_NGDockTweak.m': dock_tweak,
              'I27LD_Backboard.mm': runtime.dispatcher(upstream)}
    if not profile:
        folder = runtime.strip_frontend_diagnostics(folder, replace_once)
        return {'I27LD_GFFolder.mm': folder, 'I27LD_NGDock.mm': dock,
                'GFTheseusClearRenderer.h': header, 'GFBackboardRender.mm': router,
                'GFTheseusClearRenderer.mm': renderer, **extras}

    # Add signposts only when generating a diagnostic build.
    folder = replace_once(folder, '#include "GFFolderSlots.h"',
                          '#include "GFFolderSlots.h"\n#include "AppLibraryProfile.h"')
    folder = replace_once(folder, '    @try { GFRefreshBody(view,state); }', '''    @try {
        I27LD_PROFILE_SCOPE("Pod plugin refresh", GFIsLibraryView(view));
        GFRefreshBody(view,state);
    }''')
    folder = replace_once(folder, '''        if (trait) ((void(*)(id,SEL,id))original)(s,c,previous);
        else ((void(*)(id,SEL))original)(s,c);''', '''        I27LD_PROFILE_SCOPE("Pod native callback", GFIsLibraryView(owner));
        if (trait) ((void(*)(id,SEL,id))original)(s,c,previous);
        else ((void(*)(id,SEL))original)(s,c);''')
    router = replace_once(router, '#import "GFTheseusClearRenderer.h"',
                          '#import "GFTheseusClearRenderer.h"\n#include "AppLibraryProfile.h"')
    router = replace_once(router, '''    GFFolderGeometryState geometry = ReadFolderGeometry(route.slot);''', '''    I27LD_PROFILE_SCOPE("Folder backend total", true);
    GFFolderGeometryState geometry;
    {
        I27LD_PROFILE_SCOPE("Folder geometry IPC", true);
        geometry = ReadFolderGeometry(route.slot);
    }''')
    router = replace_once(router, '''    // Run stock pass at scale=0 to let QuartzCore allocate and bind the destination surface.
    RunStockPass(a);''', '''    // Run stock pass at scale=0 to let QuartzCore allocate and bind the destination surface.
    {
        I27LD_PROFILE_SCOPE("Folder stock surface", true);
        RunStockPass(a);
    }''')
    router = replace_once(router, '    gBindings.stopEncoders(a.context);', '''    {
        I27LD_PROFILE_SCOPE("Folder prior encoder stop", true);
        gBindings.stopEncoders(a.context);
    }''')
    renderer = replace_once(renderer, '#include "GFExactCache.h"',
                            '#include "GFExactCache.h"\n#include "AppLibraryProfile.h"')
    renderer = replace_once(renderer, '''    if (!device || !commandBuffer || !sourceTexture || !destinationTexture) return NO;''', '''    if (!device || !commandBuffer || !sourceTexture || !destinationTexture) return NO;
    I27LD_PROFILE_SCOPE("Folder encode CPU", true);''')

    return {'I27LD_GFFolder.mm': folder, 'I27LD_NGDock.mm': dock,
            'GFTheseusClearRenderer.h': header, 'GFBackboardRender.mm': router,
            'GFTheseusClearRenderer.mm': renderer, **extras}
