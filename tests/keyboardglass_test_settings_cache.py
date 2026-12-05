"""Static Keyboard Glass settings regression test (Python 3, no Apple SDK).

Checks the plist and the page's reliance on CG27PageController. It cannot
validate native cell rendering or Settings lifecycle behavior on device.
"""
from pathlib import Path
import plistlib
import re

prefs = Path(__file__).resolve().parents[1] / 'iOS27Animations' / 'Prefs'
resources = prefs / 'Resources'
page = plistlib.loads((resources / 'KeyboardGlass.plist').read_bytes())
root = plistlib.loads((resources / 'Root.plist').read_bytes())
assert [row.get('plist') for row in root['items']
        if row.get('detail') == 'CG27KeyboardGlassController'] == ['KeyboardGlass']

rows = page['items']
assert len(rows) == 9  # Native material, two edge sliders, candidate controls, contour.
assert [row.get('key', row.get('label')) for row in rows] == [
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
for row in rows:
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
print('PASS: native keyboard material note, two edge sliders, common specifier loader; no foreground rebuild.')
