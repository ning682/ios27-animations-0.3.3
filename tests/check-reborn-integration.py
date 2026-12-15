#!/usr/bin/env python3
"""Verify the original snapshot and scope of the production integration."""
import hashlib
import json
import plistlib
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
fixture = json.loads((root/'tests/fixtures/reborn-2.2.json').read_text())
upstream = root/'iOS27AnimationsReborn'
app = root/'iOS27Animations'
assert {str(p.relative_to(root)) for p in upstream.rglob('*') if p.is_file()} == {
    name for name in fixture['git_blobs'] if name.startswith('iOS27AnimationsReborn/')
}
for name, expected in fixture['git_blobs'].items():
    raw = (root/name).read_bytes()
    assert hashlib.sha1(f'blob {len(raw)}\0'.encode() + raw).hexdigest() == expected, name
for name in ('GenieEngine.h', 'SpringMath.h', 'CornerResetPolicy.h'):
    assert (app/name).read_bytes() == (upstream/name).read_bytes(), name
raw = (app/'Tweak.x').read_bytes()
assert hashlib.sha256(raw).hexdigest() == fixture['integrated_tweak_sha256']
text = raw.decode()
uptext = (upstream/'Tweak.x').read_text()
# All Reborn hook groups and hooks remain intact, with only the prefs/launch integration adapted.
for pattern in (r'^%hook [^\n]+', r'^%hookf[^\n]+', r'^%group [^\n]+'):
    assert re.findall(pattern, text, re.M) == re.findall(pattern, uptext, re.M)
assert 'iOS27AnimsRebornCornerRadiusReset' in text
for symbol in ('iOS2627AnimsCornerRadiusReset', 'com.bazik1337.ios27animsreborn', '%hookf(float, UIAnimationDragCoefficient)'):
    assert symbol not in text, symbol
assert text.count('com.ning.ios2627anims') == 3
assert '%ctor {\n    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;' in text
assert 'CG27CornerResetSkipsClass(class_getName(v.class))' in text and 'CG27CornerResetFollowsCard(v.bounds.size.width,' in text
makefile = (app/'Makefile').read_text()
assert len(re.findall(r'^iOS2627Anims_FILES = .*\bTweak\.x\b', makefile, re.M)) == 1
assert 'iOS27AnimationsReborn' not in makefile
for file in ('build-arm64-rootless.yml','build-roothide.yml'):
    workflow = (root/'.github/workflows'/file).read_text()
    assert 'make -C iOS27Animations stage ' in workflow
    assert not re.search(r'make -C iOS27AnimationsReborn', workflow)
    assert 'tests/check-reborn-integration.py' in workflow and 'tests/reborn-corner-reset.c' in workflow
prefs = app/'Prefs/Resources'
rows = plistlib.loads((prefs/'AppAnimations.plist').read_bytes())['items']
upstream_rows = plistlib.loads((upstream/'Prefs/Resources/Root.plist').read_bytes())['items']
expected = {row['key']:row['default'] for row in upstream_rows if 'key' in row and row['key'] != 'Enabled'}
assert expected == {row['key']:row['default'] for row in rows if 'key' in row}
assert all(row['cell']=='PSSwitchCell' for row in rows if 'key' in row)
assert not (prefs/'Advanced.plist').exists()
print('PASS: pinned upstream Reborn Beta 2.2, single animation engine, and aligned settings')
