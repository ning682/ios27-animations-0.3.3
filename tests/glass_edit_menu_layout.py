from pathlib import Path
import plistlib

ROOT = Path(__file__).resolve().parents[1]
MENU = ROOT / 'iOS27Animations/GlassEditMenu'


def verify_menu_payload(base, rows, main):
    groups = []
    for row in rows:
        if row.get('cell') == 'PSGroupCell':
            groups.append([])
        else:
            groups[-1].append(row.get('key') or row.get('plist') or row.get('action'))
    assert groups == [
        ['Enabled', 'AppAnimations'],
        ['LiquidSwitchEnabled', 'LiquidDesktopEnabled', 'TabBarEnabled', 'TabBarStandaloneSearchEnabled',
         'TabBarAdaptiveWidthEnabled', 'TabBarHiddenTabs'],
        ['BannerAnimationEnabled', 'BannerAnimation', 'NotificationGlassEnabled', 'NotificationGlass'],
        ['KeyboardGlassEnabled', 'KeyboardGlass', 'KeyboardShellEnabled', 'KeyboardShell17'],
        ['Flashlight27Enabled', 'GlassEditMenuEnabled'],
        ['resetSettings', 'respring'],
    ], groups
    by_key = {row['key']:row for row in rows if 'key' in row}
    assert by_key['GlassEditMenuEnabled'] == {'cell':'PSSwitchCell','label':'启用玻璃编辑菜单',
        'key':'GlassEditMenuEnabled','defaults':'com.ning.ios2627anims','default':False}
    assert by_key['Flashlight27Enabled']['label'] == '启用27手电筒'
    assert by_key['Flashlight27Enabled']['default'] is False
    assert b'OBJC_CLASS_$_I27EMMenuBridge' in main.read_bytes()
    assert not any('theseusmenu' in p.name.lower() or 'glasseditmenu' in p.name.lower()
                   for p in main.parent.glob('*.dylib'))
    profile = base/'Library/libSandy/GlassEditMenu_ReadConfig.plist'
    prefix = '' if base.as_posix().endswith('/var/jb') else '/rootfs'
    assert plistlib.loads(profile.read_bytes()) == {'AllowedProcesses':['*'], 'Extensions':[
        {'type':'file','extension_class':'com.apple.app-sandbox.read',
         'path':prefix+'/var/mobile/Library/Accessibility/iOS27Animations-editmenu.plist'}]}
    notices = base/'usr/share/doc/com.ning.ios2627anims/GlassEditMenu'
    for path in (MENU/'Upstream/licenses').iterdir():
        assert (notices/path.name).read_bytes() == path.read_bytes(), path.name
