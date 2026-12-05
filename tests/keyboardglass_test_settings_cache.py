"""Keyboard Glass settings regression test.

Always runs source/plist checks; on macOS it also compiles a Foundation harness
against the production preference functions and exercises separate processes.
"""
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import uuid

prefs = Path(__file__).resolve().parents[1] / 'iOS27Animations' / 'Prefs'
resources = prefs / 'Resources'
page = plistlib.loads((resources / 'KeyboardGlass.plist').read_bytes())
root = plistlib.loads((resources / 'Root.plist').read_bytes())
assert [row.get('plist') for row in root['items']
        if row.get('detail') == 'CG27KeyboardGlassController'] == ['KeyboardGlass']

rows = page['items']
assert len(rows) == 13  # Nine existing controls/groups and four visible slider captions.
assert [row.get('key', row.get('label')) for row in rows if row['cell'] != 'PSStaticTextCell'] == [
    'Native keyboard material', 'EdgeBrightnessPercent', 'EdgeThicknessPercent',
    'Candidate bar', 'HideCandidateControls', 'HideCandidateHighlight',
    'Contour', 'CornerRadius', 'CornerShape',
]
assert [row['label'] for row in rows if row['cell'] == 'PSGroupCell'] == [
    'Native keyboard material', 'Candidate bar', 'Contour',
]
assert [row['key'] for row in rows if row['cell'] == 'PSSwitchCell'] == [
    'HideCandidateControls', 'HideCandidateHighlight',
]
for index, row in enumerate(rows):
    if row['cell'] == 'PSStaticTextCell':
        assert row['label']
        continue
    if row['cell'] == 'PSSliderCell':
        assert rows[index - 1]['cell'] == 'PSStaticTextCell'
        assert rows[index - 1]['label'] == row['label']
    if row['cell'] == 'PSGroupCell':
        continue
    assert row['defaults'] == 'com.ning.keyboardglass'
    assert row['get'] == 'readPreferenceValue:'
    assert row['set'] == 'setPreferenceValue:specifier:'
    if row['cell'] == 'PSSwitchCell':
        assert row['default'] is False

slider_ranges = {}
for row in rows:
    if row['cell'] != 'PSSliderCell':
        continue
    assert not {'cellClass', 'height'} & row.keys(), row['key']
    assert row['showValue'] is True
    slider_ranges[row['key']] = (row['min'], row['max'], row['default'])
assert slider_ranges == {
    'EdgeBrightnessPercent': (0, 100, 100),
    'EdgeThicknessPercent': (0, 100, 50),
    'CornerRadius': (0, 40, 14),
    'CornerShape': (2, 5, 2),
}

strings = (resources / 'zh-Hans.lproj' / 'KeyboardGlass.strings').read_text(encoding='utf-8')
pairs = re.findall(r'^"([^"\n]+)"\s*=\s*"([^"\n]+)";', strings, re.M)
translations = dict(pairs)
assert len(translations) == len(pairs)
assert {page['title'], *(row[k] for row in rows for k in ('label', 'footerText') if k in row)} <= translations.keys()

header = (prefs / 'KeyboardGlassPageController.h').read_text()
controller = (prefs / 'KeyboardGlassController.m').read_text()
assert '@interface CG27KeyboardGlassController : CG27PageController' in header
assert not re.search(r'\b(?:setSpecifiers|loadSpecifiersFromPlistName):|-\s*\([^)]*\)\s*specifiers\b', controller)
assert not re.search(r'UIApplicationDidBecomeActiveNotification|reloadData|ngSpecifiers', controller + header)
appearance = re.search(r'- \(void\)viewWillAppear:[^}]+}', controller).group()
assert '[self changed]' in appearance and 'reload' not in appearance

getter = re.search(r'- \(id\)readPreferenceValue:[\s\S]*?\n}', controller).group()
setter = re.search(r'- \(void\)setPreferenceValue:[\s\S]*?\n}', controller).group()
changed = re.search(r'- \(void\)changed\s*\{[\s\S]*?\n}', controller).group()
assert 'NGEffectiveValues(NGSelectedSkin())[key]' in getter
assert re.search(r'NGSetSharedOverride\(key,value\)\)\s*\{\s*\[self changed\];\s*return;', setter)
assert 'NGPublishGlobalSnapshot(&error)' in changed
assert 'CFNotificationCenterPostNotification' in changed

root_dir = Path(__file__).resolve().parents[1]
glass = (root_dir / 'iOS27Animations' / 'KeyboardGlass' / 'GlassPreferences.h').read_text()
renderer = (root_dir / 'iOS27Animations' / 'KeyboardGlass' / 'KeyboardBackground.m').read_text()
read_prefs = re.search(r'static void NGReadPrefs\(void\)\s*\{[\s\S]*?\n}', renderer).group()
assert 'NGSetSharedOverride' in glass and 'all[@"*"]=shared' in glass
assert read_prefs.index('NGLoadGlobalSnapshot();') < read_prefs.index('NGEffectiveValues(NGSelectedSkin())')
assert 'NGCornerRadius=NGNumber(contour[@"CornerRadius"]' in read_prefs
assert 'NGCornerShape=NGNumber(contour[@"CornerShape"]' in read_prefs
print('PASS: settings cache source, save/publish path, renderer snapshot path.')

if shutil.which('xcrun'):
    with tempfile.TemporaryDirectory(prefix='keyboardglass-cache-') as temp:
        temp_dir = Path(temp)
        domain = 'com.ning.keyboardglass.test.' + uuid.uuid4().hex
        snapshot = temp_dir / 'snapshot.plist'
        isolated = glass.replace(
            'static NSString *const NGDomain = @"com.ning.keyboardglass";',
            f'static NSString *const NGDomain = @"{domain}";')
        isolated = isolated.replace(
            'static NSString *const NGSnapshotPath = @"/var/mobile/Library/Accessibility/KeyboardGlass-preferences.plist";',
            f'static NSString *const NGSnapshotPath = @"{snapshot}";')
        assert isolated != glass and str(snapshot) in isolated
        (temp_dir / 'GlassPreferences.h').write_text(isolated)
        executable = temp_dir / 'settings-cache'
        subprocess.run([
            'xcrun', 'clang', '-DNG_TESTING', '-fobjc-arc', '-Wall', '-Wextra',
            '-Werror', '-Wno-deprecated-declarations', '-framework', 'Foundation',
            '-I', str(temp_dir), str(root_dir / 'tests' / 'keyboardglass-settings-cache.m'),
            '-o', str(executable),
        ], check=True)
        try:
            subprocess.run([str(executable), 'produce'], check=True)
            subprocess.run([str(executable), 'consume'], check=True)
        finally:
            subprocess.run([str(executable), 'cleanup'], check=False)
    print('PASS: Foundation producer/consumer save, recreation, snapshot round-trip.')
else:
    print('SKIP: Foundation producer/consumer requires macOS xcrun; source checks passed.')
