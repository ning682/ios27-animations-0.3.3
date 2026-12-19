"""Build-only desktop frontend overlay. Do not touch the frozen upstream tree."""


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f'Liquid Desktop optimization anchor changed: {old!r}')
    return text.replace(old, new)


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
    # Every blur destination comes from an exact width/height match.
    # Compute the identical float pair once for all four encoders.
    renderer = replace_once(renderer, '                           int32_t radius) {\n    target.texture = dstTex;',
        '                           int32_t radius, simd_float2 texelSize) {\n    target.texture = dstTex;')
    renderer = replace_once(renderer, 'blurParams.texelSize = simd_make_float2(1.0f / (float)dstTex.width, 1.0f / (float)dstTex.height);',
        'blurParams.texelSize = texelSize;')
    marker = '    // Preserve all four passes and their ordering; stop on encoder failure.'
    renderer = replace_once(renderer, marker, marker + '\n    const simd_float2 texelSize = simd_make_float2(1.0f / (float)blurW, 1.0f / (float)blurH);')
    for key in ('detailRadius', 'coarseRadius'):
        old = 'uniforms.' + key + ')'
        assert renderer.count(old) == 2
        renderer = renderer.replace(old, old[:-1] + ', texelSize)')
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
    folder, dock = runtime.frontend(folder, dock, replace_once)
    gf_header, router = runtime.backboard(upstream, router, 'GF', profile, replace_once)
    ng_header, ng_router = runtime.backboard(upstream,
        (upstream / 'Upstream/Dock/backboard/NGBackboardRender.mm').read_text(),
        'NG', profile, replace_once)
    extras = {'GFBackboardRender.h': gf_header, 'NGBackboardRender.h': ng_header,
              'NGBackboardRender.mm': ng_router, 'I27LD_Backboard.mm': runtime.dispatcher(upstream)}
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
