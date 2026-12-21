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
assert 'addCompletedHandler:' not in release['GFTheseusClearRenderer.mm'], 'single-pass zero-scratch renderer needs zero GPU completion callbacks'
assert 'struct FolderThreadState' in release['GFTheseusClearRenderer.mm']
assert 'I27LDDockIsGuardedPtr' in release['I27LD_NGDock.mm']
assert 'I27LDDockQueueRefresh' in release['I27LD_NGDockTweak.m']
assert 'I27LDIsNotifView' in release['I27LD_GFFolder.mm']
assert 'I27LDNotifEnabled' in release['I27LD_GFFolder.mm']
assert 'CSQuickActionsButton' in release['I27LD_GFFolder.mm']
assert 'notif.shared' not in release['I27LD_GFFolder.mm']
assert 'I27LDNotifIsSubdued' in release['I27LD_GFFolder.mm']
assert 'I27LDNotifReconcileDimming' in release['I27LD_GFFolder.mm']
assert 'disablesOccludedBackdropBlurs' in release['I27LD_GFFolder.mm']
assert 'I27LDNotifCellDimTransform' in release['I27LD_GFFolder.mm']
assert 'I27LDNotifCellPrepareReuse' in release['I27LD_GFFolder.mm']
assert 'gActiveRenderSubdued' in release['GFTheseusClearRenderer.mm']
assert 'I27LDNotifSyncBuriedTail' not in release['I27LD_GFFolder.mm']
assert 'I27LDSyncLargeFolderTint' in release['I27LD_GFFolder.mm']
assert 'isReplaceableBg' in release['I27LD_GFFolder.mm']
assert 'I27LDNotifSetBuriedContentHidden' not in release['I27LD_GFFolder.mm']
assert 'gI27LDOwnBgSwap' in release['I27LD_GFFolder.mm']
assert 'uniformPodZoom' in release['GFTheseusClearRenderer.h']
assert 'GFTheseusSetActiveSlot' in release['GFBackboardRender.mm']
assert 'GFTheseusSetActiveSlot' in release['GFTheseusClearRenderer.mm']
assert b'cutBlend' not in shaders['GF'], 'Folder/Notif shader must stay pure without cross-process cutY hacks'
assert b'fragment half4 glassQuarterDown4x4(' in shaders['NG'], 'Dock shader must include full-coverage 4x4 downsample kernel'
assert b'fragment half4 glassQuarterBlurH(' in shaders['NG'], 'Dock shader must include isotropic 1/4-res Gaussian horizontal kernel'
assert b'fragment half4 glassQuarterBlurV(' in shaders['NG'], 'Dock shader must include isotropic 1/4-res Gaussian vertical kernel'
assert b'fragment half4 glassQuarterDown4x4(' in shaders['GF'], 'Folder/AppLibrary/Notif shader must include full-coverage 4x4 downsample kernel'
assert b'fragment half4 glassQuarterBlurH(' in shaders['GF'], 'Folder/AppLibrary/Notif shader must include isotropic 1/4-res Gaussian horizontal kernel'
assert b'fragment half4 glassQuarterBlurV(' in shaders['GF'], 'Folder/AppLibrary/Notif shader must include isotropic 1/4-res Gaussian vertical kernel'

for name, count in [('I27LD_GFFolder.mm', 2), ('GFBackboardRender.mm', 4), ('GFTheseusClearRenderer.mm', 1)]:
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
print('PASS: generated Dock/Folder routing, refresh, diagnostics, and shared animation gate')
