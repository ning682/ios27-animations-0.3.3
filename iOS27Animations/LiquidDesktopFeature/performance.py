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
        binding.material == material && binding.backdrop == layer &&
        lifecycle.shadowHost != nil) {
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
    if (radius<=0) radius=GFNativeRadius(view,material);''')

    folder = replace_once(folder, '''        GFUpdateNativeShadow(view,material,radius,lifecycle);
    } else GFDefer(view,lifecycle);''', '''        GFUpdateNativeShadow(view,material,radius,lifecycle);
        binding.lastLayerSize = size;
        binding.lastLayerCornerRadius = rawLayerRadius;
        binding.lastScreenScale = view.window.screen.scale;
        binding.lastDark = dark;
    } else GFDefer(view,lifecycle);''')

    # Synchronize Folder / App Library external shadow with enhanced Dock shadow
    # (shadowRadius=8.0, shadowOffset=(0, 6), opacity=0.25 dark / 0.18 light).
    folder = replace_once(folder, '''    if (state.shadowHost==host &&
        CGRectEqualToRect(state.shadowRect,rect) &&
        fabs(state.shadowCorner-radius)<0.0001 &&
        host.shadowOpacity==0.0156f &&
        fabs(host.shadowRadius-2.8)<=0.0001 &&
        fabs(host.shadowOffset.width)<=0.0001 &&
        fabs(host.shadowOffset.height-8.03)<=0.0001 &&
        host.shadowColor && (host.shadowColor==black || CGColorEqualToColor(host.shadowColor,black)) &&
        host.shadowPath!=NULL) {
        return;
    }''', '''    BOOL isDarkShadow = (view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    float targetOpacity = isDarkShadow ? 0.25f : 0.18f;
    if (state.shadowHost==host &&
        CGRectEqualToRect(state.shadowRect,rect) &&
        fabs(state.shadowCorner-radius)<0.0001 &&
        fabsf(host.shadowOpacity-targetOpacity)<=1e-4f &&
        fabs(host.shadowRadius-8.0)<=0.0001 &&
        fabs(host.shadowOffset.width)<=0.0001 &&
        fabs(host.shadowOffset.height-6.0)<=0.0001 &&
        host.shadowColor && (host.shadowColor==black || CGColorEqualToColor(host.shadowColor,black)) &&
        host.shadowPath!=NULL) {
        return;
    }''')
    folder = replace_once(folder, '''    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (host.shadowOpacity!=0.0156f) host.shadowOpacity=0.0156f;
    if (fabs(host.shadowRadius-2.8)>0.0001) host.shadowRadius=2.8;
    if (fabs(host.shadowOffset.width)>0.0001 || fabs(host.shadowOffset.height-8.03)>0.0001)
        host.shadowOffset=CGSizeMake(0,8.03);''', '''    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (fabsf(host.shadowOpacity-targetOpacity)>1e-4f) host.shadowOpacity=targetOpacity;
    if (fabs(host.shadowRadius-8.0)>0.0001) host.shadowRadius=8.0;
    if (fabs(host.shadowOffset.width)>0.0001 || fabs(host.shadowOffset.height-6.0)>0.0001)
        host.shadowOffset=CGSizeMake(0,6.0);''')

    return folder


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
    # Zero-visual-loss GPU/VRAM/CPU optimization for GFTheseusClearRenderer.mm:
    # 1. Specialize glassRenderFragment with kFolderFastClear (index 0) + half4 subrect blur kernels.
    # 2. Eliminate Pass 0 (EncodeCropPass) & full-res croppedSource VRAM completely.
    # 3. Preserve full 48-slot pool cap (strictly > 16 reserved slots, never deadlocks) +
    #    bucketed scratch reuse + per-commandBuffer triple sharing + memory-pressure-only trim
    #    (NO 4s idle timer -> zero cold-frame re-allocation stutter).
    # 4. Thread-local reusable MTLRenderPassDescriptor + preallocated gZeroMergeBuffer.
    renderer = replace_once(renderer, '#import <os/lock.h>',
        '#import <os/lock.h>\n#import <dispatch/dispatch.h>\n#include <atomic>\n#include <new>\n#include <pthread.h>')

    renderer = replace_once(renderer, '''struct PipelineSet {
    id<MTLRenderPipelineState> blurH;
    id<MTLRenderPipelineState> blurV;
    id<MTLRenderPipelineState> composite;
};''', '''struct PipelineSet {
    id<MTLRenderPipelineState> blurVSubrect;
    id<MTLRenderPipelineState> blurHSubrect;
    id<MTLRenderPipelineState> blurVLinearSubrect;
    id<MTLRenderPipelineState> composite;
};''')

    renderer = replace_once(renderer, '''static id<MTLBuffer> gQuadBuffer = nil;
static id<MTLTexture> gClear1x1 = nil;''', '''static id<MTLBuffer> gQuadBuffer = nil;
static id<MTLBuffer> gZeroMergeBuffer = nil;
static id<MTLTexture> gClear1x1 = nil;
static dispatch_source_t gMemoryPressureSource = nil;''')

    renderer = replace_once(renderer, 'static constexpr size_t kMaxPooledTextures = 48;',
                            'static constexpr size_t kMaxPooledTextures = I27LD::kMaxPooledTexturesCap;')

    renderer = replace_once(renderer, '''    gDevice = device;
    gEmbeddedLibrary = nil;
    gEmbeddedAttempted = false;
    gQuadBuffer = nil;
    gClear1x1 = nil;''', '''    gDevice = device;
    gEmbeddedLibrary = nil;
    gEmbeddedAttempted = false;
    gQuadBuffer = nil;
    gZeroMergeBuffer = nil;
    gClear1x1 = nil;''')

    renderer = replace_once(renderer, '''static id<MTLTexture> EnsureClearTextureLocked(id<MTLDevice> device) {''', '''static id<MTLBuffer> EnsureZeroMergeBufferLocked(id<MTLDevice> device) {
    if (gZeroMergeBuffer) return gZeroMergeBuffer;
    static const GFTheseusMergeShape kZeroMergeShapes[8] = {};
    gZeroMergeBuffer = [device newBufferWithBytes:kZeroMergeShapes
                                           length:sizeof(kZeroMergeShapes)
                                          options:MTLResourceStorageModeShared];
    return gZeroMergeBuffer;
}

static void EnsureMemoryPressureSourceLocked(void) {
    if (gMemoryPressureSource) return;
    static dispatch_queue_t trimQueue = dispatch_queue_create("com.ning.glassfolder.mempressure", DISPATCH_QUEUE_SERIAL);
    dispatch_source_t src = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
        DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL, trimQueue);
    if (!src) return;
    dispatch_source_set_event_handler(src, ^{
        ScopedUnfairLock guard(&gRenderLock);
        if (gTexturePool && !gTexturePool->empty()) {
            I27LD::trimIdleTextures(*gTexturePool, 0);
        }
    });
    gMemoryPressureSource = src;
    dispatch_resume(src);
}

// Thread-local reusable MTLRenderPassDescriptor (eliminates per-pod ObjC allocs).
struct FolderThreadState {
    MTLRenderPassDescriptor *pass = nil;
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
static MTLRenderPassDescriptor *ThreadLocalFolderPassDesc(void) {
    FolderThreadState *s = CurrentFolderThreadState();
    if (!s) return CreateFolderPassDesc();
    if (!s->pass) s->pass = CreateFolderPassDesc();
    return s->pass.colorAttachments[0].texture ? CreateFolderPassDesc() : s->pass;
}

static id<MTLTexture> EnsureClearTextureLocked(id<MTLDevice> device) {''')

    # Upgrade pipeline creation to subrect half-res blur kernels + kFolderFastClear specialized composite.
    pipe_start = renderer.index('    auto getBlur = [&](MTLPixelFormat fmt) -> NSArray * {')
    pipe_end = renderer.index('    outSet->composite = comp;', pipe_start) + len('    outSet->composite = comp;')
    renderer = renderer[:pipe_start] + '''    auto getBlur = [&](MTLPixelFormat fmt) -> NSArray * {
        NSNumber *key = @((uint64_t)fmt | (1ULL << 32));
        NSArray *cached = gPipelinesByFormat[key];
        if (cached.count == 3) return cached;
        id<MTLFunction> vtx = [library newFunctionWithName:@"vertexPassthrough"];
        id<MTLFunction> fvs = [library newFunctionWithName:@"gaussianBlurVerticalSubrect"];
        id<MTLFunction> fhs = [library newFunctionWithName:@"gaussianBlurHorizontalSubrect"];
        id<MTLFunction> fvl = [library newFunctionWithName:@"gaussianBlurVerticalLinearSubrect"];
        if (!fvs) fvs = [library newFunctionWithName:@"gaussianBlurVertical"];
        if (!fhs) fhs = [library newFunctionWithName:@"gaussianBlurHorizontal"];
        if (!fvl) fvl = fvs;
        if (!vtx || !fvs || !fhs || !fvl) return nil;
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = vtx;
        d.colorAttachments[0].pixelFormat = fmt;
        d.colorAttachments[0].blendingEnabled = NO;
        NSError *err = nil;
        d.fragmentFunction = fvs;
        id<MTLRenderPipelineState> pvs = [device newRenderPipelineStateWithDescriptor:d error:&err];
        d.fragmentFunction = fhs;
        id<MTLRenderPipelineState> phs = pvs ? [device newRenderPipelineStateWithDescriptor:d error:&err] : nil;
        d.fragmentFunction = fvl;
        id<MTLRenderPipelineState> pvl = phs ? [device newRenderPipelineStateWithDescriptor:d error:&err] : nil;
        if (!pvs || !phs || !pvl) return nil;
        NSArray *triple = @[pvs, phs, pvl];
        gPipelinesByFormat[key] = triple;
        return triple;
    };

    auto getComposite = [&](MTLPixelFormat fmt) -> id<MTLRenderPipelineState> {
        NSNumber *key = @((uint64_t)fmt | (2ULL << 32));
        NSArray *cached = gPipelinesByFormat[key];
        if (cached.count == 1) return cached[0];
        id<MTLFunction> vtx = [library newFunctionWithName:@"vertexPassthrough"];
        if (!vtx) return nil;
        const bool kFast = true;
        MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
        [cv setConstantValue:&kFast type:MTLDataTypeBool atIndex:0];
        NSError *err = nil;
        id<MTLFunction> frag = [library newFunctionWithName:@"glassRenderFragment"
                                             constantValues:cv
                                                      error:&err];
        if (!frag) frag = [library newFunctionWithName:@"glassRenderFragment"];
        if (!frag) return nil;
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = vtx;
        d.fragmentFunction = frag;
        MTLRenderPipelineColorAttachmentDescriptor *att = d.colorAttachments[0];
        att.pixelFormat = fmt;
        att.blendingEnabled = NO;
        err = nil;
        id<MTLRenderPipelineState> ps = [device newRenderPipelineStateWithDescriptor:d error:&err];
        if (!ps) return nil;
        gPipelinesByFormat[key] = @[ps];
        return ps;
    };

    NSArray *blurTriple = getBlur(scratchFormat);
    id<MTLRenderPipelineState> comp = getComposite(destFormat);
    if (blurTriple.count != 3 || !comp) return false;
    outSet->blurVSubrect = blurTriple[0];
    outSet->blurHSubrect = blurTriple[1];
    outSet->blurVLinearSubrect = blurTriple[2];
    outSet->composite = comp;''' + renderer[pipe_end:]

    # Bucketed reusable scratch checkout with full 48-slot pool capacity.
    renderer = replace_once(renderer, '''                                            MTLPixelFormat format,
                                            bool fullPod) {''', '''                                            MTLPixelFormat format,
                                            bool fullPod,
                                            bool exactSize = false) {''')
    renderer = replace_once(renderer, '''    for (auto &slot : *gTexturePool) {
        if (!slot.inUse && slot.width == width && slot.height == height && slot.format == format) {
            slot.inUse = true;
            slot.lastUsedFrame = seq;
            slot.fullPod |= fullPod;
            return slot.texture;
        }
    }
    if (gTexturePool->size() >= kMaxPooledTextures) {
        const auto victim = I27LD::textureVictim(*gTexturePool, fullPod);
        if (victim != gTexturePool->size()) gTexturePool->erase(gTexturePool->begin() + victim);
    }
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
                                                                                    width:width
                                                                                   height:height
                                                                                mipmapped:NO];''', '''    const auto reused = exactSize
        ? [&]() -> size_t {
              for (size_t i = 0; i < gTexturePool->size(); ++i) {
                  const auto &s = (*gTexturePool)[i];
                  if (!s.inUse && s.width == width && s.height == height && s.format == format) return i;
              }
              return gTexturePool->size();
          }()
        : I27LD::findReusableScratch(*gTexturePool, width, height, format, fullPod);
    if (reused != gTexturePool->size()) {
        auto &slot = (*gTexturePool)[reused];
        slot.inUse = true;
        slot.lastUsedFrame = seq;
        slot.fullPod |= fullPod;
        return slot.texture;
    }
    const auto bucket = exactSize
        ? I27LD::BucketDims{(size_t)width, (size_t)height}
        : I27LD::scratchBucketDims(width, height, fullPod);
    const NSUInteger allocW = (NSUInteger)bucket.width;
    const NSUInteger allocH = (NSUInteger)bucket.height;
    if (gTexturePool->size() >= kMaxPooledTextures) {
        const auto victim = I27LD::textureVictim(*gTexturePool, fullPod);
        if (victim != gTexturePool->size()) gTexturePool->erase(gTexturePool->begin() + victim);
    }
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
                                                                                    width:allocW
                                                                                   height:allocH
                                                                                mipmapped:NO];''')

    renderer = replace_once(renderer,
        'gTexturePool->push_back({tex, width, height, format, true, seq, fullPod});',
        'gTexturePool->push_back({tex, allocW, allocH, format, true, seq, fullPod});')

    # Replace EncodeBlurPass + EncodeCropPass with zero-copy EncodeSubrectBlurPass.
    blur_start = renderer.index('static bool EncodeBlurPass(')
    blur_end = renderer.index('static void ReleaseActiveCmdResources(', blur_start)
    renderer = renderer[:blur_start] + '''static bool EncodeSubrectBlurPass(id<MTLCommandBuffer> commandBuffer,
                                  MTLRenderPassColorAttachmentDescriptor *target,
                                  MTLRenderPassDescriptor *pass,
                                  id<MTLRenderPipelineState> pipeline,
                                  id<MTLBuffer> quadBuffer,
                                  id<MTLTexture> srcTex,
                                  id<MTLTexture> dstTex,
                                  NSUInteger dstW,
                                  NSUInteger dstH,
                                  id<MTLBuffer> weightsBuffer,
                                  int32_t radius,
                                  simd_float2 texelSize,
                                  float u0, float v0, float u1, float v1,
                                  simd_float4 uvBounds) {
    target.texture = dstTex;
    id<MTLRenderCommandEncoder> enc = [commandBuffer renderCommandEncoderWithDescriptor:pass];
    if (!enc) return false;
    MTLViewport vp = { 0.0, 0.0, (double)dstW, (double)dstH, 0.0, 1.0 };
    [enc setViewport:vp];
    GFTheseusBlurParams blurParams;
    blurParams.texelSize = texelSize;
    blurParams.blurRadius = radius;
    blurParams.encodedAverage = 1;
    [enc setRenderPipelineState:pipeline];
    if (u0 == 0.0f && v0 == 0.0f && u1 == 1.0f && v1 == 1.0f) {
        [enc setVertexBuffer:quadBuffer offset:0 atIndex:0];
    } else {
        const GFTheseusQuadVertex verts[4] = {
            { { -1.0f, -1.0f }, { u0, v1 } },
            { {  1.0f, -1.0f }, { u1, v1 } },
            { { -1.0f,  1.0f }, { u0, v0 } },
            { {  1.0f,  1.0f }, { u1, v0 } },
        };
        [enc setVertexBytes:verts length:sizeof(verts) atIndex:0];
    }
    [enc setFragmentTexture:srcTex atIndex:0];
    [enc setFragmentBytes:&blurParams length:sizeof(blurParams) atIndex:0];
    [enc setFragmentBuffer:weightsBuffer offset:0 atIndex:1];
    [enc setFragmentBytes:&uvBounds length:sizeof(uvBounds) atIndex:2];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [enc endEncoding];
    return true;
}

''' + renderer[blur_end:]

    crop_fn_start = renderer.index('// 1-tap sub-rectangle crop')
    crop_fn_end = renderer.index('} // namespace', crop_fn_start)
    renderer = renderer[:crop_fn_start] + renderer[crop_fn_end:]

    # Wire zeroMergeBuffer + memory pressure listener + shared commandBuffer scratch triple.
    renderer = replace_once(renderer, '''    id<MTLBuffer> quadBuffer = nil;
    id<MTLTexture> clearTex = nil;''', '''    id<MTLBuffer> quadBuffer = nil;
    id<MTLBuffer> zeroMergeBuffer = nil;
    id<MTLTexture> clearTex = nil;''')

    renderer = replace_once(renderer, '''    id<MTLTexture> croppedSource = nil;
    id<MTLTexture> scratchA = nil;
    id<MTLTexture> detailTex = nil;
    id<MTLTexture> coarseTex = nil;
    uint64_t ownedTripleId = 0;
    uint64_t ownedCropId = 0;''', '''    id<MTLTexture> scratchA = nil;
    id<MTLTexture> detailTex = nil;
    id<MTLTexture> coarseTex = nil;
    uint64_t ownedTripleId = 0;''')

    renderer = replace_once(renderer, '''        quadBuffer = EnsureQuadBufferLocked(device);
        clearTex = EnsureClearTextureLocked(device);
        if (!quadBuffer || !clearTex) return NO;

        // Metal executes render passes sequentially within one MTLCommandBuffer, and
        // Passes 1-4 overwrite scratch textures with MTLLoadActionDontCare before Pass 5
        // reads them. Reuse the same scratch triple across same-sized folders in the
        // same frame/commandBuffer to cut VRAM churn and completion handlers by ~80-90%.
        if (gActiveCmdScratch) {
            for (const auto &entry : *gActiveCmdScratch) {
                if (entry.cmdKey == cmdKey && entry.width == blurW && entry.height == blurH &&
                    (entry.format == scratchFormat || entry.format == MTLPixelFormatBGRA8Unorm)) {
                    scratchFormat = entry.format;
                    scratchA = entry.scratchA;
                    detailTex = entry.detailTex;
                    coarseTex = entry.coarseTex;
                    break;
                }
            }
        }''', '''        EnsureMemoryPressureSourceLocked();
        quadBuffer = EnsureQuadBufferLocked(device);
        zeroMergeBuffer = EnsureZeroMergeBufferLocked(device);
        clearTex = EnsureClearTextureLocked(device);
        if (!quadBuffer || !zeroMergeBuffer || !clearTex) return NO;

        if (gActiveCmdScratch) {
            const auto hit = I27LD::findActiveCmdScratch(*gActiveCmdScratch, cmdKey, blurW, blurH,
                                                         scratchFormat, MTLPixelFormatBGRA8Unorm);
            if (hit != gActiveCmdScratch->size()) {
                const auto &entry = (*gActiveCmdScratch)[hit];
                scratchFormat = entry.format;
                scratchA = entry.scratchA;
                detailTex = entry.detailTex;
                coarseTex = entry.coarseTex;
            }
        }''')

    crop_co_start = renderer.index('        bool checkedOutCrop = false;')
    crop_co_end = renderer.index('        detailWeights = WeightsBufferLocked(', crop_co_start)
    renderer = renderer[:crop_co_start] + renderer[crop_co_end:]

    renderer = replace_once(renderer, '''        if (checkedOutTriple) {
            detailTex = CheckoutScratchLocked(device, blurW, blurH, scratchFormat, fullPod);
            coarseTex = CheckoutScratchLocked(device, blurW, blurH, scratchFormat, fullPod);
        }''', '''        if (checkedOutTriple) {
            const NSUInteger tripleW = scratchA.width;
            const NSUInteger tripleH = scratchA.height;
            detailTex = CheckoutScratchLocked(device, tripleW, tripleH, scratchFormat, fullPod, true);
            coarseTex = CheckoutScratchLocked(device, tripleW, tripleH, scratchFormat, fullPod, true);
        }''')

    renderer = replace_once(renderer, '''        if (!detailWeights || !coarseWeights || !detailTex || !coarseTex) {
            if (checkedOutTriple || checkedOutCrop) {
                for (auto &slot : *gTexturePool) {
                    if ((checkedOutTriple && (slot.texture == scratchA || slot.texture == detailTex || slot.texture == coarseTex)) ||
                        (checkedOutCrop && croppedSource && slot.texture == croppedSource)) {
                        slot.inUse = false;
                    }
                }
            }
            return NO;
        }
        if (checkedOutTriple) {
            ownedTripleId = ++gCmdScratchSeq;
            if (!gActiveCmdScratch) gActiveCmdScratch = new std::vector<ActiveCmdScratch>();
            if (gActiveCmdScratch->size() < kMaxActiveCmdEntries) {
                gActiveCmdScratch->push_back({cmdKey, ownedTripleId, blurW, blurH, scratchFormat,
                                              scratchA, detailTex, coarseTex});
            }
        }
        if (checkedOutCrop && croppedSource) {
            ownedCropId = ++gCmdScratchSeq;
            if (!gActiveCmdCrop) gActiveCmdCrop = new std::vector<ActiveCmdCrop>();
            if (gActiveCmdCrop->size() < kMaxActiveCmdEntries) {
                gActiveCmdCrop->push_back({cmdKey, ownedCropId, cropW, cropH, scratchFormat, croppedSource});
            }
        }''', '''        if (!detailWeights || !coarseWeights || !detailTex || !coarseTex) {
            if (checkedOutTriple) {
                for (auto &slot : *gTexturePool) {
                    if (slot.texture == scratchA || slot.texture == detailTex || slot.texture == coarseTex) {
                        slot.inUse = false;
                    }
                }
            }
            return NO;
        }
        if (checkedOutTriple) {
            ownedTripleId = ++gCmdScratchSeq;
            if (!gActiveCmdScratch) gActiveCmdScratch = new std::vector<ActiveCmdScratch>();
            if (gActiveCmdScratch->size() < kMaxActiveCmdEntries) {
                gActiveCmdScratch->push_back({cmdKey, ownedTripleId, scratchA.width, scratchA.height, scratchFormat,
                                              scratchA, detailTex, coarseTex});
            }
        }''')

    renderer = replace_once(renderer, '''    if (ownedTripleId || ownedCropId) {
        id<MTLTexture> cbT0 = ownedTripleId ? scratchA : nil;
        id<MTLTexture> cbT1 = ownedTripleId ? detailTex : nil;
        id<MTLTexture> cbT2 = ownedTripleId ? coarseTex : nil;
        id<MTLTexture> cbCrop = ownedCropId ? croppedSource : nil;
        [commandBuffer addCompletedHandler:^(__unused id<MTLCommandBuffer> completed) {
            ReleaseActiveCmdResources(ownedTripleId, cbT0, cbT1, cbT2, ownedCropId, cbCrop);
        }];
    }''', '''    if (ownedTripleId) {
        id<MTLTexture> cbT0 = scratchA;
        id<MTLTexture> cbT1 = detailTex;
        id<MTLTexture> cbT2 = coarseTex;
        [commandBuffer addCompletedHandler:^(__unused id<MTLCommandBuffer> completed) {
            ReleaseActiveCmdResources(ownedTripleId, cbT0, cbT1, cbT2, 0, nil);
        }];
    }''')

    pass_start = renderer.index('    // One descriptor per render invocation')
    pass_end = renderer.index('void GFTheseusRendererShutdown(void)', pass_start)
    renderer = renderer[:pass_start] + '''    const NSUInteger srcCropX = mapping.cropSource ? (NSUInteger)mapping.cropX : 0;
    const NSUInteger srcCropY = mapping.cropSource ? (NSUInteger)mapping.cropY : 0;
    const NSUInteger srcCropW = mapping.cropSource ? cropW : origSrcW;
    const NSUInteger srcCropH = mapping.cropSource ? cropH : origSrcH;
    const float invOrigSrcW = 1.0f / (float)origSrcW;
    const float invOrigSrcH = 1.0f / (float)origSrcH;
    const float srcU0 = (float)srcCropX * invOrigSrcW;
    const float srcV0 = (float)srcCropY * invOrigSrcH;
    const float srcU1 = (float)(srcCropX + srcCropW) * invOrigSrcW;
    const float srcV1 = (float)(srcCropY + srcCropH) * invOrigSrcH;
    const float srcHalfX = 0.5f * invOrigSrcW;
    const float srcHalfY = 0.5f * invOrigSrcH;
    const simd_float4 srcUvBounds = simd_make_float4(
        fminf(srcU0 + srcHalfX, srcU1),
        fminf(srcV0 + srcHalfY, srcV1),
        fmaxf(srcU1 - srcHalfX, srcU0),
        fmaxf(srcV1 - srcHalfY, srcV0));
    const simd_float2 pass1TexelSize = simd_make_float2(
        (srcU1 - srcU0) / (float)blurW,
        (srcV1 - srcV0) / (float)blurH);

    const NSUInteger texW = scratchA.width;
    const NSUInteger texH = scratchA.height;
    const float invTexW = 1.0f / (float)texW;
    const float invTexH = 1.0f / (float)texH;
    const float blurU1 = (float)blurW * invTexW;
    const float blurV1 = (float)blurH * invTexH;
    const float blurHalfX = 0.5f * invTexW;
    const float blurHalfY = 0.5f * invTexH;
    const simd_float4 blurUvBounds = simd_make_float4(
        fminf(blurHalfX, blurU1),
        fminf(blurHalfY, blurV1),
        fmaxf(blurU1 - blurHalfX, 0.0f),
        fmaxf(blurV1 - blurHalfY, 0.0f));
    const simd_float2 blurTexelSize = simd_make_float2(invTexW, invTexH);

    // Pack source sub-rect and bucketed scratch UV scales into unused lens26 fields for kFolderFastClear.
    uniforms.glass.lens26Red0 = simd_make_float4(srcU0, srcV0, srcU1 - srcU0, srcV1 - srcV0);
    uniforms.glass.lens26Blue0 = simd_make_float4(srcHalfX, srcHalfY, 0.0f, 0.0f);
    uniforms.glass.lens26Green0 = simd_make_float4(blurU1, blurV1, blurHalfX, blurHalfY);

    MTLRenderPassDescriptor *pass = ThreadLocalFolderPassDesc();
    MTLRenderPassColorAttachmentDescriptor *target = pass.colorAttachments[0];
    BOOL ok = NO;
    @try {
        target.loadAction = MTLLoadActionDontCare;
        target.storeAction = MTLStoreActionStore;

        // Passes 1-4: clamped sub-rectangle half-res Gaussian blurs (Pass 0 crop eliminated).
        if (!EncodeSubrectBlurPass(commandBuffer, target, pass, pipes.blurVSubrect, quadBuffer,
                                   sourceTexture, scratchA, blurW, blurH, detailWeights,
                                   uniforms.detailRadius, pass1TexelSize,
                                   srcU0, srcV0, srcU1, srcV1, srcUvBounds) ||
            !EncodeSubrectBlurPass(commandBuffer, target, pass, pipes.blurHSubrect, quadBuffer,
                                   scratchA, detailTex, blurW, blurH, detailWeights,
                                   uniforms.detailRadius, blurTexelSize,
                                   0.0f, 0.0f, blurU1, blurV1, blurUvBounds) ||
            !EncodeSubrectBlurPass(commandBuffer, target, pass, pipes.blurVLinearSubrect, quadBuffer,
                                   detailTex, scratchA, blurW, blurH, coarseWeights,
                                   uniforms.coarseRadius, blurTexelSize,
                                   0.0f, 0.0f, blurU1, blurV1, blurUvBounds) ||
            !EncodeSubrectBlurPass(commandBuffer, target, pass, pipes.blurHSubrect, quadBuffer,
                                   scratchA, coarseTex, blurW, blurH, coarseWeights,
                                   uniforms.coarseRadius, blurTexelSize,
                                   0.0f, 0.0f, blurU1, blurV1, blurUvBounds)) {
            return NO;
        }

        // Pass 5: kFolderFastClear specialized glassRenderFragment into QuartzCore destination.
        const GFTheseusGlassParams &params = uniforms.glass;
        target.texture = destinationTexture;
        target.loadAction = mapping.coversFullDestination ? MTLLoadActionDontCare : MTLLoadActionLoad;

        id<MTLRenderCommandEncoder> enc = [commandBuffer renderCommandEncoderWithDescriptor:pass];
        if (!enc) return NO;

        MTLViewport viewport = { (double)mapping.dstX, (double)mapping.dstY, (double)vpW, (double)vpH, 0.0, 1.0 };
        [enc setViewport:viewport];

        [enc setRenderPipelineState:pipes.composite];
        [enc setVertexBuffer:quadBuffer offset:0 atIndex:0];
        id<MTLTexture> textures[5] = { detailTex, sourceTexture, clearTex, coarseTex, clearTex };
        [enc setFragmentTextures:textures withRange:NSMakeRange(0, 5)];
        [enc setFragmentBytes:&params length:sizeof(params) atIndex:0];
        [enc setFragmentBuffer:zeroMergeBuffer offset:0 atIndex:1];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        [enc endEncoding];
        ok = YES;
    } @finally {
        target.texture = nil;
    }
    return ok;
}

''' + renderer[pass_end:]

    renderer = replace_once(renderer, '''    gDevice = nil;
    gEmbeddedLibrary = nil;
    gEmbeddedAttempted = false;
    gQuadBuffer = nil;''', '''    gDevice = nil;
    gEmbeddedLibrary = nil;
    gEmbeddedAttempted = false;
    gQuadBuffer = nil;
    gZeroMergeBuffer = nil;''')

    # Synchronize Folder / App Library edge highlight, inner ring shadow, and side dark rim
    # with the enhanced Dock Clear uniforms (exact 1:1 parity).
    renderer = replace_once(renderer,
        '    outParams->lens26Items = simd_make_float4(11.2f * scale, 0.0f, 0.0f, 0.0f);\n}',
        '    outParams->lens26Items = simd_make_float4(11.2f * scale, 0.0f, 0.0f, 0.0f);\n'
        '    outParams->glassHighlight.x *= 1.6f;\n'
        '    outParams->glassHighlight.y *= 1.6f;\n'
        '    outParams->glassHighlight.z *= 1.6f;\n'
        '    outParams->glassShadow.x = 0.115f;\n'
        '    outParams->glassRim.w = -0.38f;\n'
        '}')

    return renderer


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
    renderer = replace_once(renderer, '''                                           int32_t dstWorldX, int32_t dstWorldY) {''', '''                                           int32_t dstWorldX, int32_t dstWorldY,
                                           const GFTheseusSurfaceMapping *resolved) {''')
    renderer = replace_once(renderer, '''    NSUInteger dstW = destinationTexture.width;
    NSUInteger dstH = destinationTexture.height;
    GFTheseusSurfaceMapping mapping{};
    if (GFTheseusResolveSurfaceRects(srcW, srcH, sourceRect, dstW, dstH, destinationRect,
                                     geometry, &mapping, hasWorldOrigin, dstWorldX, dstWorldY) != GFTheseusSurfaceLocal) return NO;''', '''    GFTheseusSurfaceMapping mapping{};
    if (resolved) {
        mapping = *resolved;
    } else if (GFTheseusResolveSurfaceRects(srcW, srcH, sourceRect,
                                            destinationTexture.width, destinationTexture.height, destinationRect,
                                            geometry, &mapping, hasWorldOrigin, dstWorldX, dstWorldY) != GFTheseusSurfaceLocal) return NO;''')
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

    # Keep frequently used complete-pod scratch sizes from being pushed out
    # by changing edge crops. Preserve the existing 48-entry budget, shape,
    # format, completion lifetime and all passes. No cached frame pixels.
    renderer = replace_once(renderer, '#include "GFExactCache.h"',
                            '#include "GFExactCache.h"\n#include "I27LDTextureAdmission.h"')
    renderer = replace_once(renderer, '''    uint64_t lastUsedFrame;
};''', '''    uint64_t lastUsedFrame;
    bool fullPod;
};''')
    renderer = replace_once(renderer, '''                                            MTLPixelFormat format) {
    if (!gTexturePool)''', '''                                            MTLPixelFormat format,
                                            bool fullPod) {
    if (!gTexturePool)''')
    renderer = replace_once(renderer, '''            slot.lastUsedFrame = seq;
            return slot.texture;''', '''            slot.lastUsedFrame = seq;
            slot.fullPod |= fullPod;
            return slot.texture;''')
    start = renderer.index('    // Only evict the least-recently-used idle texture')
    end = renderer.index('    MTLTextureDescriptor *desc =', start)
    renderer = renderer[:start] + '''    if (gTexturePool->size() >= kMaxPooledTextures) {
        const auto victim = I27LD::textureVictim(*gTexturePool, fullPod);
        if (victim != gTexturePool->size()) gTexturePool->erase(gTexturePool->begin() + victim);
    }
''' + renderer[end:]
    renderer = replace_once(renderer, 'gTexturePool->push_back({tex, width, height, format, true, seq});',
                            'gTexturePool->push_back({tex, width, height, format, true, seq, fullPod});')
    renderer = replace_once(renderer, '''    const uintptr_t cmdKey = (uintptr_t)(__bridge void *)commandBuffer;

    {''', '''    const uintptr_t cmdKey = (uintptr_t)(__bridge void *)commandBuffer;
    const bool fullPod = geometry && geometry->valid &&
        geometry->widthPt >= 140.0f && geometry->widthPt <= 220.0f &&
        fabsf(geometry->widthPt - geometry->heightPt) <= 4.0f &&
        mapping.fullWidthPx == vpW && mapping.fullHeightPx == vpH &&
        fabsf(geometry->widthPt * geometry->screenScale - vpW) <= 2.0f &&
        fabsf(geometry->heightPt * geometry->screenScale - vpH) <= 2.0f;

    {''')
    for args, count in (('blurW, blurH', 4), ('cropW, cropH', 1)):
        old = f'CheckoutScratchLocked(device, {args}, scratchFormat)'
        assert renderer.count(old) == count
        renderer = renderer.replace(old, f'CheckoutScratchLocked(device, {args}, scratchFormat, fullPod)')
    # Only metadata, never frame pixels. Do not grow the fixed-capacity
    # vectors during the scrolling working set warm-up.
    renderer = replace_once(renderer, '    gActiveCmdCrop->clear();\n}', '''    gActiveCmdCrop->clear();
    gTexturePool->reserve(kMaxPooledTextures);
    gActiveCmdScratch->reserve(kMaxActiveCmdEntries);
    gActiveCmdCrop->reserve(kMaxActiveCmdEntries);
    gWeightsCache->reserve(16);
}''')
    # Completion previously acquired the same lock a second time to scan
    # three textures after returning the crop. Retire all four together.
    start = renderer.index('static void CheckinScratchTriple(')
    end = renderer.index('static bool EncodeBlurPass(', start)
    renderer = renderer[:start] + renderer[end:]
    start = renderer.index('        if (cropTex && gTexturePool) {')
    end = renderer.index('// 1-tap sub-rectangle crop', start)
    assert renderer[start:end].count('CheckinScratchTriple(') == 1
    renderer = renderer[:start] + """        if (gTexturePool) I27LD::releaseCompleted(*gTexturePool, t0, t1, t2, cropTex);
    }
}

""" + renderer[end:]
    # Every blur destination comes from an exact or bucketed subrect match.
    for role in ('source', 'destination'):
        obj = role + 'Texture.usage'
        assert renderer.count(obj) == 2
        renderer = renderer.replace(obj, role + 'Usage')
        guard = '    if (' + role + 'Usage != MTLTextureUsageUnknown'
        renderer = replace_once(renderer, guard, '    const MTLTextureUsage ' + role + 'Usage = ' + obj + ';\n' + guard)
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
    folder = _optimize_folder_frontend(folder)
    router = _optimize_folder_backboard_ipc(router)
    renderer = _optimize_folder_renderer(renderer)
    folder, dock = runtime.frontend(folder, dock, replace_once)
    gf_header, router = runtime.backboard(upstream, router, 'GF', profile, replace_once)
    ng_header, ng_router = runtime.backboard(upstream,
        (upstream / 'Upstream/Dock/backboard/NGBackboardRender.mm').read_text(),
        'NG', profile, replace_once)
    extras = {'GFBackboardRender.h': gf_header, 'NGBackboardRender.h': ng_header,
              'NGBackboardRender.mm': ng_router, 'NGTheseusClearRenderer.mm': ng_renderer,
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
    renderer = replace_once(renderer, '''    id<MTLTexture> tex = [device newTextureWithDescriptor:desc];
    if (!tex) return nil;
    if (gTexturePool->size() < kMaxPooledTextures)''', '''    id<MTLTexture> tex;
    {
        I27LD_PROFILE_SCOPE("Folder scratch allocation", true);
        tex = [device newTextureWithDescriptor:desc];
    }
    if (!tex) return nil;
    if (gTexturePool->size() < kMaxPooledTextures)''')
    return {'I27LD_GFFolder.mm': folder, 'I27LD_NGDock.mm': dock,
            'GFTheseusClearRenderer.h': header, 'GFBackboardRender.mm': router,
            'GFTheseusClearRenderer.mm': renderer, **extras}
