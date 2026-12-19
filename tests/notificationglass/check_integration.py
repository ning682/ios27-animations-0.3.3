#!/usr/bin/env python3
"""Source integration contracts only; not an iOS runtime/lifecycle test."""
import hashlib
import json
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODULE = ROOT / 'iOS27Animations/NotificationGlass'
RES = ROOT / 'iOS27Animations/Prefs/Resources'
origin = json.loads((ROOT / 'tests/fixtures/notificationglass-source-023.json').read_text())
assert origin['commit'] == '4ce3b2e288456b3af8c9e23757aa8e2bbb65c12e'
assert hashlib.sha256((MODULE/'NPGStackGeometry.h').read_bytes()).hexdigest() == origin['files']['NPGStackGeometry.h'], 'NPGStackGeometry.h'
view_src = (MODULE/'NPGGlassPlatterView.m').read_text()
# Renderer visual math is locked by performance_equivalence.py; verify zero-loss performance contracts.
for item in ('NPGEnsurePreferencesObserver', 'NPGReloadPreferencesCache', 'gNPGLivePlatters',
             'if (maskAlpha >= 0.999)', 'if (nextIntensity >= 0.999)', '_fixedMaterialView = [UIImageView new];'):
    assert item in view_src, item
make = (ROOT/'iOS27Animations/Makefile').read_text()
units = ['NotificationGlass.m','NPGGlassPlatterView.m','NPGActionGlass.m','NotificationGlassIntegration.m']
for name in units:
    assert make.count('NotificationGlass/'+name) == 1, name
assert 'TWEAK_NAME = iOS2627Anims' in make
assert 'NotificationPlatterGlass.dylib' not in make
integration = (MODULE/'NotificationGlassIntegration.m').read_text()
platter = (MODULE/'NotificationGlass.m').read_text()
action = (MODULE/'NPGActionGlass.m').read_text()
namespace = (MODULE/'NotificationGlassNamespace.h').read_text()
for name in ('NPGGlassPlatterView','NPGStackRegistration','NPGStackListState','NPGActionGlassState','NPGEdgeImagePair'):
    assert re.search(r'^#define '+name+r' I27NG', namespace, re.M), name
assert sum((MODULE/name).read_text().count('__attribute__((constructor))') for name in units) == 1
for item in ('@available(iOS 17.0, *)','@"com.apple.springboard"','@"SpringBoard"',
             'objc_lookUpClass("NPGGlassPlatterView")','I27NGRestoreAllMaterials();',
             'I27NGRestoreAllActionGlass();','CFBooleanGetTypeID()',
             'CFSTR("NotificationGlassEnabled")','CFSTR("com.ning.notificationplatterglass.preferences-changed")',
             '0.0, 0.20, 0.60','kMaxNodes = 4096','kMaxDepth = 48',
             'generation != I27NGScanGeneration','atomic_store(&I27NGEnabled, enabled)'):
    assert item in integration, item
assert 'com.ning.ios2627anims' not in integration
assert 'dispatch_once' in platter and 'class_addMethod' in platter
assert 'dispatch_once' in action and 'class_addMethod' in action
assert 'I27NGIsEnabled()' in platter and 'I27NGIsEnabled()' in action
assert 'I27NGRestoreAllMaterials(void)' in platter
assert 'I27NGRestoreAllActionGlass(void)' in action
assert 'originalMask' in action and 'transparentMask' in action
root = plistlib.loads((RES/'Root.plist').read_bytes())['items']
toggles = [row for row in root if row.get('key') == 'NotificationGlassEnabled']
assert len(toggles) == 1 and toggles[0]['default'] is False
assert toggles[0]['defaults'] == 'com.ning.notificationplatterglass'
assert sum(row.get('plist') == 'NotificationGlass' for row in root) == 1
rows = plistlib.loads((RES/'NotificationGlass.plist').read_bytes())['items']
keys = [row for row in rows if 'key' in row]
assert [row['key'] for row in keys] == ['BlurStyleIndex','BlurIntensityPercent','BlurOpacityPercent','EdgeBrightnessPercent','EdgeThicknessPercent']
assert [row['default'] for row in keys] == [9,100,100,100,50]
for row in keys:
    assert row['defaults'] == 'com.ning.notificationplatterglass'
    assert row['PostNotification'] == 'com.ning.notificationplatterglass.preferences-changed'
controller = (ROOT/'iOS27Animations/Prefs/CG27RootListController.m').read_text()
assert 'kCG27NotificationGlassDomain' in controller and 'CG27NotifyNotificationGlass();' in controller
# Every manual build entry must run the contracts and include no push trigger.
for path in (ROOT/'.github/workflows').glob('build*.yml'):
    workflow = path.read_text()
    assert not re.search(r'^  (push|pull_request):',workflow,re.M), path.name
for name in ('build-roothide.yml','build-arm64-rootless.yml'):
    workflow = (ROOT/'.github/workflows'/name).read_text()
    assert 'python3 tests/notificationglass/check_integration.py' in workflow
    assert 'python3 tests/check-slider-captions.py' in workflow
    version = next(line.split(': ',1)[1] for line in (ROOT/'iOS27Animations/control').read_text().splitlines() if line.startswith('Version: '))
    assert (('PACKAGE_VERSION: '+version) in workflow) or (('PACKAGE_VERSION: "'+version+'"') in workflow)
    assert 'hierarchy_scope.py' not in workflow  # Linux-only stand-ins are tested locally.
print('PASS source integration: four TU, original renderer/geometry hashes, namespace, independent off-by-default switch, restore/scan/hook contracts, five original controls; runtime not tested.')
