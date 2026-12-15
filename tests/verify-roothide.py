#!/usr/bin/env python3
import pathlib,sys,tempfile,subprocess,struct,json,hashlib,plistlib,tarfile,io
root=pathlib.Path(__file__).resolve().parents[1]
pkgs=pathlib.Path(sys.argv[1]); debs=list(pkgs.glob('*.deb'))
assert len(debs)==1,debs
p=debs[0]
def run(*args):
    result=subprocess.run(args,text=True,capture_output=True)
    if result.returncode:
        raise RuntimeError(f'{args[0]} exited {result.returncode}: {result.stderr.strip()[-3000:]}')
    return result.stdout
with tempfile.TemporaryDirectory() as tmp:
    d=pathlib.Path(tmp)
    control=run('dpkg-deb','-f',str(p))
    fields=dict(x.split(': ',1) for x in control.splitlines() if ': ' in x)
    assert fields['Architecture']=='iphoneos-arm64e',fields
    source_control=dict(x.split(': ',1) for x in (root/'iOS27Animations/control').read_text().splitlines() if ': ' in x)
    assert fields['Version']==source_control['Version'],fields
    assert fields['Author']=='Ning&bazik1337',fields
    assert fields['Maintainer']=='Ning',fields
    assert fields['Package']=='com.ning.ios2627anims',fields
    assert fields['Name']=='iOS 27 动画' and 'Icon' not in fields,fields
    assert p.name==f"{fields['Package']}_{fields['Version']}_{fields['Architecture']}.deb",p.name
    assert 'com.bazik1337.ios2627anims' in fields['Conflicts'].split(', '),fields
    assert 'com.bazik1337.ios2627anims' in fields['Replaces'].split(', '),fields
    assert 'com.opa334.libsandy' in fields['Depends'],fields
    run('dpkg-deb','-x',str(p),str(d))
    archive=subprocess.check_output(['dpkg-deb','--fsys-tarfile',str(p)])
    def _no_pax(buf,lbl):
        o=0
        while o+512<=len(buf):
            b=buf[o:o+512]
            if b==b'\x00'*512:break
            assert chr(b[156]) not in ('x','g'),f'{lbl}: unsupported PAX header {chr(b[156])!r}'
            s=b[124:136].rstrip(b'\x00 ').decode('ascii','replace')
            o+=512+((int(s,8) if s else 0)+511)//512*512
    _no_pax(archive,'data.tar')
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        members={x.name.lstrip('./'):x for x in tar.getmembers()}
    profile=d/'Library/libSandy/iOS27Animations_SwitchReadConfig.plist'
    assert plistlib.loads(profile.read_bytes())=={'AllowedProcesses':['*'],'Extensions':[{'type':'file','extension_class':'com.apple.app-sandbox.read','path':'/rootfs/var/mobile/Library/Accessibility/iOS27Animations-switch.plist'}]}
    kgread=d/'Library/libSandy/KeyboardGlass_ReadConfig.plist'
    assert plistlib.loads(kgread.read_bytes())=={'AllowedProcesses':['*'],'Extensions':[{'type':'file','extension_class':'com.apple.app-sandbox.read','path':'/rootfs/var/mobile/Library/Accessibility/KeyboardGlass-preferences.plist'}]}
    tabbar_read=d/'Library/libSandy/TabBar_ReadConfig.plist'
    assert plistlib.loads(tabbar_read.read_bytes())=={'AllowedProcesses':['*'],'Extensions':[{'type':'file','extension_class':'com.apple.app-sandbox.read','path':'/rootfs/var/mobile/Library/Accessibility/iOS27Animations-tabbar.plist'}]}
    for item in (profile,kgread,tabbar_read):
        assert item.stat().st_mode & 0o777 == 0o644
    assert plistlib.loads((d/'Library/PreferenceBundles/iOS2627AnimsPrefs.bundle/KeyboardGlass.plist').read_bytes())['items']
    assert (d/f'Library/PreferenceBundles/iOS2627AnimsPrefs.bundle/zh-Hans.lproj/KeyboardGlass.strings').is_file()
    for profile_name in ('iOS27Animations_SwitchReadConfig.plist','KeyboardGlass_ReadConfig.plist','TabBar_ReadConfig.plist','iOS27Animations_KeyboardShellReadConfig.plist','KeyboardShell17_ReadConfig.plist'):
        member=members.get('Library/libSandy/'+profile_name)
        assert member is not None,profile_name
        assert member.uid==member.gid==0 and member.mode==0o644,(member.name,member.uid,member.gid,member.mode)
    ctrl_archive=subprocess.check_output(['dpkg-deb','--ctrl-tarfile',str(p)])
    _no_pax(ctrl_archive,'control.tar')
    with tarfile.open(fileobj=io.BytesIO(ctrl_archive)) as ctrl_tar:
        ctrl_members={x.name.lstrip('./'):x for x in ctrl_tar.getmembers()}
    assert 'postinst' in ctrl_members and (ctrl_members['postinst'].mode & 0o111) == 0o111
    ks_read=d/'Library/libSandy/iOS27Animations_KeyboardShellReadConfig.plist'
    assert plistlib.loads(ks_read.read_bytes())=={'AllowedProcesses':['*'],'Extensions':[{'type':'file','extension_class':'com.apple.app-sandbox.read','path':'/rootfs/var/mobile/Library/Accessibility/iOS27Animations-keyboardshell.plist'}]}
    ks17_read=d/'Library/libSandy/KeyboardShell17_ReadConfig.plist'
    assert plistlib.loads(ks17_read.read_bytes())=={'AllowedProcesses':['*'],'Extensions':[{'type':'file','extension_class':'com.apple.app-sandbox.read','path':'/rootfs/var/mobile/Library/Accessibility/KeyboardShell17-preferences.plist'}]}
    assert plistlib.loads((d/'Library/PreferenceBundles/iOS2627AnimsPrefs.bundle/KeyboardShell17.plist').read_bytes())['items']
    assert (d/f'Library/PreferenceBundles/iOS2627AnimsPrefs.bundle/zh-Hans.lproj/KeyboardShell17.strings').is_file()
    files=[x.relative_to(d).as_posix() for x in d.rglob('*') if x.is_file()]
    assert not any(x.startswith('var/jb/') for x in files),files
    lib=d/'Library/MobileSubstrate/DynamicLibraries/iOS2627Anims.dylib'
    media_lib=d/'Library/MobileSubstrate/DynamicLibraries/LiquidFlashlight27Media.dylib'
    desktop_bins = tuple(d / ("Library/MobileSubstrate/DynamicLibraries/" + name + ".dylib") for name in ("LiquidDesktop", "LiquidDesktopBackboard"))
    prefs=d/'Library/PreferenceBundles/iOS2627AnimsPrefs.bundle'
    app=prefs/'iOS2627AnimsPrefs'
    assert lib.is_file() and media_lib.is_file() and app.is_file()
    assert plistlib.loads((d/'Library/MobileSubstrate/DynamicLibraries/LiquidFlashlight27Media.plist').read_bytes())=={'Filter':{'Executables':['mediaserverd','cameracaptured']}}
    media_deps=run('xcrun','otool','-L',str(media_lib)) if sys.platform=='darwin' else ''
    assert '/Frameworks/' not in media_deps, media_deps
    lf_bundle=d/'Library/Application Support/iOS27Animations/LiquidFlashlight27.bundle'
    assert (lf_bundle/'Flashlight-Dynamic.ca/main.caml').is_file()
    resource=d/'Library/Application Support/iOS27Animations/TheseusSwitchResources.bundle'
    assert (resource/'default.metallib').stat().st_size>1000
    assert plistlib.loads((resource/'Info.plist').read_bytes())['CFBundleVersion']=='0.3'
    assert sorted(x.relative_to(d).as_posix() for x in d.rglob('*.dylib'))==[*(path.relative_to(d).as_posix() for path in desktop_bins), 'Library/MobileSubstrate/DynamicLibraries/LiquidFlashlight27Media.dylib','Library/MobileSubstrate/DynamicLibraries/iOS2627Anims.dylib']
    switch_rows=plistlib.loads((prefs/'Root.plist').read_bytes())['items']
    assert sum(x.get('key')=='LiquidSwitchEnabled' for x in switch_rows)==1
    assert switch_rows[8].get('key')=='TabBarEnabled' and switch_rows[8].get('default') is False
    assert switch_rows[9].get('key')=='TabBarStandaloneSearchEnabled' and switch_rows[9].get('label')=='启用独立搜索' and switch_rows[9].get('default') is False
    assert switch_rows[10].get('key')=='TabBarAdaptiveWidthEnabled' and switch_rows[10].get('label')=='底栏自适应宽度' and switch_rows[10].get('default') is False
    assert switch_rows[13].get('key')=='BannerAnimationEnabled'
    assert switch_rows[14].get('plist')=='BannerAnimation'
    assert switch_rows[16].get('key')=='NotificationGlassEnabled'
    assert switch_rows[19].get('key')=='KeyboardGlassEnabled' and switch_rows[19].get('label')=='启用键盘光影'
    assert switch_rows[19].get('defaults')=='com.ning.keyboardglass'
    assert switch_rows[21].get('key')=='KeyboardShellEnabled' and switch_rows[21].get('label')=='启用27样式键盘' and switch_rows[21].get('default') is False
    assert switch_rows[22].get('plist')=='KeyboardShell17'
    assert switch_rows[24].get('key')=='Flashlight27Enabled' and switch_rows[24].get('label')=='启用27样式手电筒' and switch_rows[24].get('default') is False
    assert switch_rows[1]['label']=='启用27动画' and switch_rows[4]['label']=='启用液态开关'
    assert switch_rows[5]==switch_rows[7]==switch_rows[12]=={'cell':'PSGroupCell'}
    assert switch_rows[11].get('plist')=='TabBarHiddenTabs'
    assert switch_rows[6].get('key')=='LiquidDesktopEnabled' and switch_rows[6].get('default') is False
    assert (prefs/'TabBarHiddenTabs.plist').read_bytes()==(root/'iOS27Animations/Prefs/Resources/TabBarHiddenTabs.plist').read_bytes()
    assert (prefs/'zh-Hans.lproj/TabBarHiddenTabs.strings').is_file()
    subprocess.run([sys.executable, str(root / "iOS27Animations/LiquidDesktopFeature/build.py"),
                    "--verify-extracted", str(d), "--scheme", "roothide",
                    "--receipt", str(pkgs / "liquid-desktop-payload.json")], check=True)
    tabbar_resource=d/'Library/Application Support/iOS27Animations/TabBarResources.bundle'
    assert (tabbar_resource/'default.metallib').read_bytes().startswith(b'MTLB')
    tabbar_info=plistlib.loads((tabbar_resource/'Info.plist').read_bytes())
    assert tabbar_info['CFBundleVersion']=='0.6.7' and tabbar_info['CFBundleIdentifier']=='com.ning.ios2627anims.tabbarresources'
    receipt=json.loads((tabbar_resource/'resource-build-manifest.json').read_text())
    for name,digest in receipt['outputs'].items():
        assert hashlib.sha256((tabbar_resource/name).read_bytes()).hexdigest()==digest
    assert receipt['original_shader_unchanged'] is True
    for name in ('LICENSE','NOTICE'):
        original=root/'iOS27Animations/TabBarFeature/Upstream/Vendor/Theseus'/name
        assert (tabbar_resource/name).read_bytes()==original.read_bytes()
    notification_switches=[row for row in switch_rows if row.get('key')=='NotificationGlassEnabled']
    assert len(notification_switches)==1 and notification_switches[0]['default'] is False
    assert notification_switches[0]['defaults']=='com.ning.notificationplatterglass'
    assert sum(row.get('plist')=='NotificationGlass' for row in switch_rows)==1
    notification_rows=plistlib.loads((prefs/'NotificationGlass.plist').read_bytes())['items']
    assert [row['key'] for row in notification_rows if 'key' in row]==['BlurStyleIndex','BlurIntensityPercent','BlurOpacityPercent','EdgeBrightnessPercent','EdgeThicknessPercent']
    for page in prefs.glob('*.plist'):
        rows=plistlib.loads(page.read_bytes()).get('items',[])
        for index,row in enumerate(rows):
            if row.get('cell')=='PSSliderCell':
                assert index and rows[index-1].get('cell')=='PSStaticTextCell' and rows[index-1].get('label')
    for name in ('LICENSE','NOTICE','vendor-manifest.json'):
        assert (d/'usr/share/doc/com.ning.ios2627anims/Theseus'/name).is_file()
    for name in ('LICENSE','NOTICE'):
        assert (d/'usr/share/doc/com.ning.ios2627anims/KeyboardShell17'/name).is_file()
    for name in ('README.md','NOTICE.md','firmware-manifest.json'):
        assert (d/'usr/share/doc/com.ning.ios2627anims/LiquidFlashlight27'/name).is_file()
    entry=plistlib.loads((d/'Library/PreferenceLoader/Preferences/iOS2627AnimsPrefs.plist').read_bytes())['entry']
    assert entry['icon']=='icon.png' and entry['isController'] is True
    icon_manifest=json.loads((root/'tests/fixtures/settings-icon.json').read_text())
    for name,expected in icon_manifest['exports'].items():
        raw=(prefs/name).read_bytes()
        assert raw[:8]==b'\x89PNG\r\n\x1a\n' and raw[24:26]==bytes([8,6])
        assert list(struct.unpack('>II',raw[16:24]))==expected['pixels']
        assert hashlib.sha256(raw).hexdigest()==expected['sha256'],name
    assert not any(x.startswith('usr/share/icons/') for x in files),'unexpected Sileo package artwork'
    assert switch_rows==plistlib.loads((root/'iOS27Animations/Prefs/Resources/Root.plist').read_bytes())['items']
    for page in ('Root','AppAnimations','NotificationCenter','BannerAnimation','NotificationGlass','KeyboardShell17'):
        assert (prefs/'zh-Hans.lproj'/(page+'.strings')).is_file()
    assert (prefs/'AppAnimations.plist').is_file() and (prefs/'NotificationCenter.plist').is_file()
    assert (prefs/'BannerAnimation.plist').is_file()
    app_rows=plistlib.loads((prefs/'AppAnimations.plist').read_bytes())['items']
    assert b"iOS27AnimsRebornCornerRadiusReset" in lib.read_bytes(), "missing Reborn runtime"
    assert b"iOS2627AnimsCornerRadiusReset" not in lib.read_bytes(), "legacy animation runtime present"
    assert plistlib.loads((prefs/'AppAnimations.plist').read_bytes()) == plistlib.loads((root/'iOS27Animations/Prefs/Resources/AppAnimations.plist').read_bytes())
    assert not (prefs/'Advanced.plist').exists()
    assert [x.get('label') for x in app_rows if x.get('cell')=='PSGroupCell']==[None,'Notification Center']
    assert not any(x.get('cell')=='PSLinkCell' for x in app_rows)
    assert [x['key'] for x in app_rows if 'key' in x]==['AppAnimations','NativeWallpaperZoom','IconFlyIn','ClearSheet']
    prefs_info=plistlib.loads((prefs/'Info.plist').read_bytes())
    assert prefs_info['CFBundleShortVersionString']==prefs_info['CFBundleVersion']==fields['Version']
    out=[]
    for f in (lib,media_lib,app,*desktop_bins):
        data=f.read_bytes()
        assert data[:4]==b'\xcf\xfa\xed\xfe',(str(f),data[:4])
        cpu,sub=struct.unpack_from('<II',data,4)
        assert cpu==0x100000c and sub==0x80000002,(f,hex(cpu),hex(sub))
        signed=run('codesign','--verify','--strict','--verbose=4',str(f))
        out.append({'path':f.relative_to(d).as_posix(),'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest(),'subtype':hex(sub),'signature':'strict-pass'})
    report={'status':'passed','filename':p.name,'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest(),'control':fields,'mach_o':out,'file_count':len(files)}
    (pkgs/'verification.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(report,ensure_ascii=False,indent=2))
