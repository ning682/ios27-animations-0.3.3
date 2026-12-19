#!/usr/bin/env python3
import pathlib,plistlib,re,hashlib,subprocess
root=pathlib.Path(__file__).resolve().parents[1]
prefs=root/'iOS27Animations/Prefs'
original=root/'iOS27Animations'
import os
expected_scheme = os.environ.get('PACKAGE_SCHEME', 'roothide')
assert f'THEOS_PACKAGE_SCHEME = {expected_scheme}' in (original/'Makefile').read_text()
expected_arch_line = 'ARCHS = arm64' if expected_scheme == 'rootless' else 'ARCHS = arm64e'
assert expected_arch_line in (original/'Makefile').read_text()
assert expected_arch_line in (prefs/'Makefile').read_text()
assert sorted(p.name for p in (prefs/'Resources').glob('*.lproj')) == ['zh-Hans.lproj']
assert '-F$(THEOS_PROJECT_DIR)/Prefs/linker' in (prefs/'Makefile').read_text()
stub=prefs/'linker/Preferences.framework/Preferences.tbd'
assert 'PSListController._specifiers' in stub.read_text()
assert 'PSTableCell' in stub.read_text()
assert 'PSSpecifier' in stub.read_text()
assert '/System/Library/PrivateFrameworks/Preferences.framework/Preferences' in stub.read_text()
for page in ('Root','AppAnimations','NotificationCenter','KeyboardGlass','KeyboardShell17','BannerAnimation','NotificationGlass','TabBarHiddenTabs','Glass3D','PopupGlass','SystemGlass'):
    r=prefs/'Resources'
    data=plistlib.loads((r/(page+'.plist')).read_bytes())
    s=(r/'zh-Hans.lproj'/(page+'.strings')).read_text()
    translations=dict(re.findall(r'^"([^"\n]+)"\s*=\s*"([^"\n]*)";',s,re.M))
    keys={item.get('label') for item in data['items'] if item.get('label')}
    keys.add(data['title'])
    assert not (keys-set(translations)-{'@bazik1337','GitHub'}),keys-set(translations)
    if page=='Root': assert translations.get('Enabled')=='启用'
    if page=='Root': assert translations.get('Keyboard edge glow')=='键盘边缘光影'
    assert all(translations.values())
    print(page,len(data['items']),len(translations))
for p in root.rglob('*.plist'):
    if p.name in ('iOS2627Anims.plist','iOS27AnimsReborn.plist'):
        assert 'com.apple.springboard' in p.read_text()
        if p.name=='iOS2627Anims.plist': assert 'com.apple.Preferences' in p.read_text()
    elif p.name == 'KeyboardShell17.plist' and 'KeyboardShell17' in p.parts:
        assert 'InputUI' in p.read_text()
    else:
        plistlib.loads(p.read_bytes())
entry=plistlib.loads((prefs/'layout/Library/PreferenceLoader/Preferences/iOS2627AnimsPrefs.plist').read_bytes())['entry']
assert entry['label']=='iOS27features' and entry['icon']=='icon.png'
main=plistlib.loads((prefs/'Resources/Root.plist').read_bytes())['items']
links=[x for x in main if x.get('cell')=='PSLinkCell']
assert sum(x.get('label')=='Keyboard edge glow' and x.get('plist')=='KeyboardGlass' for x in links)==1
assert sum(x.get('label')=='KeyboardShell17' and x.get('plist')=='KeyboardShell17' for x in links)==1
assert not (prefs/'KeyboardGlassEntry.plist').exists()
control=dict(line.split(': ',1) for line in (original/'control').read_text().splitlines() if ': ' in line)
assert control['Version']==os.environ.get('PACKAGE_VERSION','0.3') and control['Architecture']==os.environ.get('PACKAGE_ARCH','iphoneos-arm64e')
assert control['Package']=='com.ning.ios2627anims'
assert control['Name']=='iOS27features' and 'Icon' not in control
assert control['Author']=='Ning' and control['Maintainer']=='Ning'
assert (root/'iOS27Animations/Tweak.x').is_file() and (root/'iOS27Animations/GenieEngine.h').is_file()
assert (root/'iOS27AnimationsReborn/Tweak.x').is_file()
wf=(root/'.github/workflows/build-roothide.yml').read_text()
assert 'workflow_dispatch:' in wf and not re.search(r'^\s+(push|pull_request|schedule):',wf,re.M)
print('PASS complete upstream source and localized resources (static only)')
