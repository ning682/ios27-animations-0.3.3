#!/usr/bin/env python3
"""Validate the code staged into the merged package, not only pinned upstream."""
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FEATURE = ROOT / 'iOS27Animations' / 'LiquidDesktopFeature'
spec = importlib.util.spec_from_file_location('desktop_build', FEATURE / 'build.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)
_, shaders = build.check()
assert set(shaders) == {'NG', 'GF', 'default'}
release = build.performance_sources()
profile = build.performance_sources(profile=True)
assert release.keys() == profile.keys()
for name, text in release.items():
    assert 'I27LD_PROFILE_SCOPE' not in text, name
    assert 'gf-frontend-state.json' not in text, name
    assert 'GFRenderDiagnostic(' not in text and 'GFReserveRenderDiagnostic(' not in text, name
assert 'gf-frontend-state.json' in profile['I27LD_GFFolder.mm']
assert 'GFRenderDiagnostic(' in profile['GFBackboardRender.mm']
assert 'addCompletedHandler:' not in release['GFBackboardRender.mm']
assert 'addCompletedHandler:' in release['GFTheseusClearRenderer.mm'], 'scratch pool still needs GPU completion'

for name, count in [('I27LD_GFFolder.mm', 2), ('GFBackboardRender.mm', 4), ('GFTheseusClearRenderer.mm', 2)]:
    assert profile[name].count('I27LD_PROFILE_SCOPE(') == count
stock = release['I27LD_Backboard.mm']
for prefix, name, fields in [('NG', 'dock', 'isFloating'), ('GF', 'folder', 'slot')]:
    assert f'{name} ? &{name}->{fields} : nullptr' in stock
    for rev, tail in [('13', 'flags'), ('14', 'd')]:
        assert f'{prefix}BackboardRender{rev}(s, f, o, c, a, surf, scale, {tail}, x, y, z, {name})' in stock
    for generated in (release, profile):
        src = generated[f'{prefix}BackboardRender.mm']
        assert 'lookupRoute(atom, &route)' not in src
        assert f'ExecuteRender(const RenderCall &a, {prefix}BackboardRoute route)' in src
        assert 'RunStockPass(a);' in src
assert 'next(s, f, o, c, a, surf, scale, flags, x, y, z)' in stock
assert 'next(s, f, o, c, a, surf, scale, d, x, y, z)' in stock

folder = release['I27LD_GFFolder.mm']
assert folder.index('static void I27LDFolderQueueRefresh(BOOL reload);') < folder.index('static void I27LDFolderQueueRefresh(BOOL reload) {')
assert 'if (!state && !GFEnabled()) return;' in folder
assert 'if (!wasEnabled && GFEnabled()) I27LDFolderScanWindows();' in folder
assert 'requests.fetch_or(reload ? 3u : 1u' in folder and 'requests.exchange(0,' in folder
assert 'if (!cached' not in folder[folder.index('static uint64_t GFReadyState(void) {'):folder.index('static UIView *GFMaterial(')]
dock = release['I27LD_NGDock.mm']
assert 'if (gNGHasCachedReadyState) {' in dock
assert 'if (!binding && !objc_getAssociatedObject(dock, &kI27LDSeenDockKey)) {' in dock
animation = (ROOT / 'iOS27Animations/Tweak.x').read_text()
first = animation.index('static BOOL CG27AppEnabled(void) {')
assert 'CG27BoolPref' not in animation[first:animation.index('\n}', first)]
assert animation.count('CG27ReloadAppAnimationGate();') == 2

# Verify new GF shader fast path + subrect blur kernels.
gf_shader = shaders['GF'].decode('utf-8')
for token in ('kFolderFastClear', 'GF_FAST_CLEAR', 'gaussianBlurVerticalSubrect',
              'gaussianBlurHorizontalSubrect', 'gaussianBlurVerticalLinearSubrect',
              'gfFolderEdgeAmplitude', 'gfClipped', 'lens26Red0', 'lens26Green0', 'lens26Blue0'):
    assert token in gf_shader, f'Missing GF shader optimization token: {token}'

# Verify Folder renderer zero-crop / bucketed scratch / idle VRAM reclamation / thread-local pass.
gf_ren = release['GFTheseusClearRenderer.mm']
assert 'EncodeCropPass' not in gf_ren
for token in ('kFolderFastClear', 'EncodeSubrectBlurPass', 'ThreadLocalFolderPassDesc',
              'gZeroMergeBuffer', 'ScheduleIdleTrimIfNeeded', 'findActiveCmdScratch',
              'findReusableScratch', 'scratchBucketDims', 'trimIdleTextures',
              'I27LD::kMaxFastPooledTextures'):
    assert token in gf_ren, f'Missing GF renderer optimization token: {token}'
assert 'croppedSource' not in gf_ren and 'ownedCropId' not in gf_ren

# Verify Folder backboard lock-free event-driven geometry IPC (no per-pod notify_check).
gf_bb = release['GFBackboardRender.mm']
assert 'notify_register_dispatch' in gf_bb and 'gPackedGeometry' in gf_bb
assert 'notify_check(' not in gf_bb

# Verify Folder frontend atomic layer-hook gate + steady-state scroll fast path + KVC-free filter check.
assert folder.count('gI27LDActiveLayerHooks.load(std::memory_order_relaxed) <= 0') == 12
assert 'binding.lastLayerSize' in folder and 'binding.lastLayerCornerRadius' in folder
assert 'valueForKey:@"type"' not in folder[folder.index('static BOOL GFHasOwnFilters('):folder.index('static void GFSetFilters(')]

# Verify Dock anti-flash & coalescing protections.
assert 'I27LDDockBgGuard' in dock and 'I27LDDockSetBgGuarded' in dock
assert 'nextState != prevState' in dock
assert 'if (gNGHasCachedReadyState && gNGCachedReadyState != NG_DOCK_READY_OFF)' in dock
assert '[backdropLayer setNeedsDisplay]' not in dock
dock_tweak = release['I27LD_DockTweak.m']
assert 'I27LDDockQueueRefresh' in dock_tweak and 'atomic_fetch_or_explicit' in dock_tweak
assert 'destination - source <= 256' in release['NGBackboardRender.mm']

print('PASS: generated Dock/Folder routing, refresh, diagnostics, anti-flash, shader fast-path, zero-alloc scroll, and shared animation gate')
