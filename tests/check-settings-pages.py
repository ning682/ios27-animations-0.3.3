#!/usr/bin/env python3
"""Static resource regression; does not claim UIKit device validation."""
import hashlib,json,pathlib,plistlib,re
root=pathlib.Path(__file__).resolve().parents[1]
res=root/'iOS27Animations/Prefs/Resources'
fixture=json.loads((root/'tests/fixtures/settings-before-submenus.json').read_text())
pages={name:plistlib.loads((res/(name+'.plist')).read_bytes()) for name in ('Root','AppAnimations','NotificationCenter','KeyboardGlass','KeyboardShell17','BannerAnimation','NotificationGlass','TabBarHiddenTabs')}
main_all=pages['Root']['items']
cards=[]
for row in main_all:
    if row.get('cell')=='PSGroupCell':
        cards.append([])
    else:
        assert cards, 'row outside card'
        cards[-1].append(row)
assert [[r.get('key') or r.get('plist') or r.get('action') for r in card] for card in cards]==[
    ['Enabled','AppAnimations'], ['LiquidSwitchEnabled'], ['LiquidDesktopEnabled'],
    ['TabBarEnabled','TabBarStandaloneSearchEnabled','TabBarAdaptiveWidthEnabled','TabBarHiddenTabs'],
    ['BannerAnimationEnabled','BannerAnimation'],
    ['NotificationGlassEnabled','NotificationGlass'],
    ['KeyboardGlassEnabled','KeyboardGlass','KeyboardShellEnabled','KeyboardShell17'],
    ['Flashlight27Enabled'],
    ['resetSettings','respring']
], 'card order or independent liquid cards changed'
assert cards[2]==[{'cell':'PSSwitchCell','label':'启用液态桌面','key':'LiquidDesktopEnabled','defaults':'com.ning.ios2627anims','default':False}]
assert cards[3]==[
    {'cell':'PSSwitchCell','label':'启用液态底栏','key':'TabBarEnabled','defaults':'com.ning.ios2627anims','default':False,'PostNotification':'com.ning.ios2627anims/changed'},
    {'cell':'PSSwitchCell','label':'启用独立搜索','key':'TabBarStandaloneSearchEnabled','defaults':'com.ning.ios2627anims','default':False,'PostNotification':'com.ning.ios2627anims/changed'},
    {'cell':'PSSwitchCell','label':'底栏自适应宽度','key':'TabBarAdaptiveWidthEnabled','defaults':'com.ning.ios2627anims','default':False,'PostNotification':'com.ning.ios2627anims/changed'},
    {'cell':'PSLinkCell','detail':'CG27PageController','isController':True,'label':'隐藏底栏冗余按钮','plist':'TabBarHiddenTabs'},
]
assert cards[0][0]['label']=='启用27动画'
assert cards[1][0]['label']=='启用液态开关'
assert cards[6][0]['label']=='启用键盘光影'
assert cards[6][2]=={'cell':'PSSwitchCell','label':'启用27样式键盘','key':'KeyboardShellEnabled','defaults':'com.ning.ios2627anims','default':False,'PostNotification':'com.ning.ios2627anims/changed'}
assert cards[6][3]=={'cell':'PSLinkCell','detail':'CG27KeyboardShell17Controller','isController':True,'label':'KeyboardShell17','plist':'KeyboardShell17'}
assert cards[7]==[{'cell':'PSSwitchCell','label':'启用27样式手电筒','key':'Flashlight27Enabled','defaults':'com.ning.ios2627anims','default':False,'PostNotification':'com.ning.ios2627anims/changed'}]
# Compare the established controls after removing only the new tab-bar, keyboardshell17, and flashlight cards/rows.
main=[]
for index,card in enumerate(cards):
    if index in (2, 3, 7):
        continue
    if index == 6:
        main.extend([{'cell':'PSGroupCell'}, *card[:2]])
    else:
        main.extend([{'cell':'PSGroupCell'},*card])
assert main[0]=={'cell':'PSGroupCell'}
assert main[1]['key']=='Enabled' and main[2]['plist']=='AppAnimations'
assert main[3]=={'cell':'PSGroupCell'} and main[4]['key']=='LiquidSwitchEnabled'
assert main[5]=={'cell':'PSGroupCell'}
assert main[6]['key']=='BannerAnimationEnabled' and main[6]['default'] is False
assert main[7]=={'cell':'PSLinkCell','detail':'CG27PageController','isController':True,'label':'通知横幅动画','plist':'BannerAnimation'}
assert main[8]=={'cell':'PSGroupCell'}
assert main[9]['key']=='NotificationGlassEnabled' and main[9]['default'] is False
assert main[9]['defaults']=='com.ning.notificationplatterglass'
assert main[10]=={'cell':'PSLinkCell','detail':'CG27PageController','isController':True,'label':'通知卡片玻璃','plist':'NotificationGlass'}
assert main[11]=={'cell':'PSGroupCell'}
assert main[12]['key']=='KeyboardGlassEnabled' and main[12]['label']=='启用键盘光影' and main[12]['default'] is True
assert main[13]['cell']=='PSLinkCell' and main[13]['plist']=='KeyboardGlass'
assert main[14:]==[{'cell':'PSGroupCell'}, {'action':'resetSettings','cell':'PSButtonCell','label':'Reset settings'}, {'action':'respring','cell':'PSButtonCell','label':'Respring'}]
links=[x for x in main if x.get('cell')=='PSLinkCell']
assert [(x['label'],x['plist']) for x in links]==[('ios27动画','AppAnimations'),('通知横幅动画','BannerAnimation'),('通知卡片玻璃','NotificationGlass'),('Keyboard edge glow','KeyboardGlass')]
assert [x['key'] for x in pages['BannerAnimation']['items'] if 'key' in x]==['BannerElasticity','BannerTransitionScale','BannerDwellScale']
app_rows=pages['AppAnimations']['items']
assert not any(x.get('cell')=='PSLinkCell' for x in app_rows), 'nested third-level links remain'
assert [x.get('label') for x in app_rows if x.get('cell')=='PSGroupCell']==[None,'Notification Center']
assert [x['key'] for x in app_rows if 'key' in x]==['AppAnimations','NativeWallpaperZoom','IconFlyIn','ClearSheet']
assert {x['key'] for x in main if 'key' in x}=={'Enabled','LiquidSwitchEnabled','BannerAnimationEnabled','KeyboardGlassEnabled','NotificationGlassEnabled'}
assert sum(x.get('cell')=='PSSwitchCell' and x.get('key')=='BannerAnimationEnabled' for x in main)==1
assert (root/'iOS27Animations/Makefile').read_text().count('$(BANNER_DIR)/NB27Banner.m')==1
# Every settings page posts the slash notification; the banner must listen to
# that exact name or slider changes only apply after a respring.
banner_src=(root/'iOS27Animations/BannerFeature/NB27Banner.m').read_text()
assert 'notify_register_dispatch("com.ning.ios2627anims/changed"' in banner_src
for page in pages.values():
    for item in page['items']:
        if item.get('PostNotification'):
            assert item['PostNotification'] in ('com.ning.ios2627anims/changed','com.ning.keyboardglass/ReloadPrefs','com.ning.notificationplatterglass.preferences-changed')
assert not list((root/'iOS27Animations').glob('**/NB27*.dylib'))
assert not (res/'en.lproj').exists() and not (res/'ru.lproj').exists()
assert sum(x.get('label')=='Keyboard edge glow' and x.get('plist')=='KeyboardGlass' for x in links)==1
assert sum(bool(x.get('entry')) for x in main)==0
assert (root/'iOS27Animations/Makefile').read_text().count('KeyboardGlass/KeyboardBackground.m')==1
assert 'KeyboardGlassController.m' in (root/'iOS27Animations/Prefs/Makefile').read_text()
base_header=(root/'iOS27Animations/Prefs/CG27PageController.h').read_text()
kg_header=(root/'iOS27Animations/Prefs/KeyboardGlassPageController.h').read_text()
assert 'readPreferenceValue:' not in base_header and 'readPreferenceValue:' in kg_header
kgcontroller=(root/'iOS27Animations/Prefs/KeyboardGlassController.m').read_text()
assert '@interface CG27KeyboardGlassController : CG27PageController' in kg_header
assert not any(x in kgcontroller for x in ('reloadData','UIApplicationDidBecomeActiveNotification','ngSpecifiers','loadSpecifiersFromPlistName:'))
assert [x['key'] for x in pages['KeyboardGlass']['items'] if x.get('cell')=='PSSwitchCell']==['HideCandidateControls','HideCandidateHighlight']
assert [x['key'] for x in main if x.get('defaults')=='com.ning.keyboardglass']==['KeyboardGlassEnabled']
assert [x['key'] for x in pages['KeyboardGlass']['items'] if x.get('cell')=='PSSliderCell']==['EdgeBrightnessPercent','EdgeThicknessPercent','CornerRadius','CornerShape']
assert sum(x.get('cell')=='PSGroupCell' for x in pages['KeyboardGlass']['items'])==3
assert all('cellClass' not in x and 'height' not in x for x in pages['KeyboardGlass']['items'] if x.get('cell')=='PSSliderCell')
for lang in ('zh-Hans',):
    pairs=re.findall(r'^"([^"\n]+)"\s*=\s*"([^"\n]*)";', (res/(lang+'.lproj')/'KeyboardGlass.strings').read_text(),re.M)
    trans=dict(pairs)
    assert len(trans)==len(pairs)
    labels={x['label'] for x in pages['KeyboardGlass']['items'] if x.get('label')}|{pages['KeyboardGlass']['title']}
    assert labels<=set(trans),(lang,labels-set(trans))
kgsource=(root/'iOS27Animations/KeyboardGlass/KeyboardBackground.m').read_text()
mk=(root/'iOS27Animations/Makefile').read_text()
assert 'KeyboardGlass/KeyboardBackground.m' in mk
assert 'NGInstallBackdropHook();' in kgsource
assert 'NGInstallCandidateHooks();' in kgsource and '#import "CandidateFeatures.h"' in kgsource
features=(root/'iOS27Animations/KeyboardGlass/CandidateFeatures.h').read_text()
assert '#import "CandidateControls.h"' in features and '#import "CandidateHighlight.h"' in features
assert 'NGInstallCandidateHighlightHooks();' in features
assert 'com.apple.Preferences' not in kgsource[kgsource.index('__attribute__((constructor)) static void NGInstall(void)'):]
filter_text=(root/'iOS27Animations/iOS2627Anims.plist').read_text()
assert 'com.apple.Preferences' in filter_text
assert not (root/'iOS27Animations/Prefs/Resources/KeyboardGlassEntry.plist').exists()
assert not list((root/'iOS27Animations/Prefs').glob('KeyboardGlass*.dylib'))

expected={'AppAnimations':['AppAnimations','NativeWallpaperZoom','IconFlyIn','ClearSheet']}
controls={x['key']:x for name,page in pages.items() if name not in ('KeyboardGlass','KeyboardShell17','BannerAnimation','NotificationGlass','TabBarHiddenTabs') for x in page['items'] if 'key' in x and x['key'] not in ('KeyboardGlassEnabled','KeyboardShellEnabled','BannerAnimationEnabled','NotificationGlassEnabled','TabBarEnabled','TabBarStandaloneSearchEnabled','TabBarAdaptiveWidthEnabled','Flashlight27Enabled','LiquidDesktopEnabled')}
legacy_controls={key:dict(value) for key,value in fixture['controls'].items()}
for value in legacy_controls.values():
    value['defaults']='com.ning.ios2627anims'
    value['PostNotification']='com.ning.ios2627anims/changed'
# These two visible labels were explicitly renamed; all preference semantics stay fixed.
legacy_controls['Enabled']['label']='启用27动画'
legacy_controls['LiquidSwitchEnabled']['label']='启用液态开关'
# Only animation-specific controls changed. Other preferences still match the frozen fixture.
for key in ('OpenSpeed', 'CloseSpeed', 'Intensity', 'GestureBounce', 'FlyStrength', 'GlobalSlow'):
    del legacy_controls[key]
legacy_controls['NativeWallpaperZoom'] = dict(legacy_controls['AppAnimations'], key='NativeWallpaperZoom',
                                            label='System wallpaper zoom', default=False)
assert controls==legacy_controls, 'preference controls, defaults, domains or ranges changed'
assert {x['key'] for x in pages['BannerAnimation']['items'] if 'key' in x}=={'BannerElasticity','BannerTransitionScale','BannerDwellScale'}
for name,keys in expected.items():
    rows=pages[name]['items']
    assert rows[0]=={'cell':'PSGroupCell'}
    if name=='AppAnimations':
        assert [x.get('label') for x in rows if x.get('cell')=='PSGroupCell']==[None,'Notification Center']
    else:
        assert sum(x.get('cell')=='PSGroupCell' for x in rows)==1, name+' split into cards'
    assert [x['key'] for x in rows if 'key' in x]==keys
    assert all(x['cell'] in ('PSGroupCell','PSStaticTextCell','PSSwitchCell','PSSliderCell') for x in rows)
    for index,row in enumerate(rows):
        if row.get('cell')=='PSSliderCell':
            assert rows[index-1]['cell']=='PSStaticTextCell' and rows[index-1]['label'], 'slider label missing'
    for lang in ('zh-Hans',):
        strings=res/(lang+'.lproj')/(name+'.strings')
        pairs=re.findall(r'^"([^"\n]+)"\s*=\s*"([^"\n]*)";',strings.read_text(),re.M)
        trans=dict(pairs); assert len(trans)==len(pairs), 'duplicate translation'
        labels={x['label'] for x in rows if x.get('label')}|{pages[name]['title']}
        assert labels<=set(trans), (name,lang,labels-set(trans))
controller_path='iOS27Animations/Prefs/CG27RootListController.m'
for path,digest in fixture['immutable'].items():
    if path not in (controller_path, 'iOS27Animations/GenieEngine.h'):
        assert hashlib.sha256((root/path).read_bytes()).hexdigest()==digest, 'unrelated code changed: '+path
baseline=json.loads((root/'tests/fixtures/settings-controller-before-switch-fix.json').read_text())
source=(root/controller_path).read_text()
starts=list(re.finditer(r'^[-+] \([^\n]+\).*?\{',source,re.M)); methods={}
for i,m in enumerate(starts):
    end=starts[i+1].start() if i+1<len(starts) else len(source)
    text=source[m.start():end].split('\n@end',1)[0].strip()
    cls=re.findall(r'^@implementation (\w+)',source[:m.start()],re.M)[-1]
    key=cls+' '+m.group().rsplit('{',1)[0].strip()
    assert key not in methods,key
    methods[key]=hashlib.sha256(text.encode()).hexdigest()
removed={
    'CG27RootListController - (void)'+name for name in
    ('dealloc','viewDidAppear:(BOOL)animated','showPrompt','open:(NSString *)url',
     'openTelegram','openChannel','openGitHub')
}
appearance_changed={
    'CG27PageController - (NSArray *)specifiers',
    'CG27PageController - (void)viewDidLoad',
    'CG27PageController - (void)viewWillAppear:(BOOL)animated',
    'CG27PageController - (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier',
    'CG27PageController - (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath',
    'CG27RootListController - (void)viewDidLoad',
}
added={
    'CG27PageController - (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath',
    'CG27PageController - (id)readPreferenceValue:(PSSpecifier *)specifier',
}
assert set(methods)==(set(baseline['methods'])-removed)|set(baseline['added_methods'])|added
for key,digest in baseline['methods'].items():
    if key not in set(baseline['changed_methods'])|appearance_changed|removed:
        assert methods[key]==digest,key
ks17_ctl=(root/'iOS27Animations/Prefs/KeyboardShell17Controller.m').read_text()
assert '@interface CG27KeyboardShell17Controller : KS17RootListController' in ks17_ctl
assert 'loadSpecifiersFromPlistName:@"KeyboardShell17"' in ks17_ctl
assert 'CG27KeyboardShell17Controller' in (root/'iOS27Animations/Prefs/Makefile').read_text() or 'KeyboardShell17Controller.m' in (root/'iOS27Animations/Prefs/Makefile').read_text()
assert 'KeyboardShell17/Prefs/KS17RootListController.m' in (root/'iOS27Animations/Prefs/Makefile').read_text()
print('PASS: Reborn controls and localization, independent feature cards, and existing settings controller contracts')
