#!/usr/bin/env python3
"""Verify a real rootless arm64/arm64e fat package and signed binaries."""
import hashlib
import json
import pathlib
import plistlib
import struct
import subprocess
import sys
import tarfile
import tempfile
import io

root = pathlib.Path(__file__).resolve().parents[1]
pkgs = pathlib.Path(sys.argv[1])
debs = list(pkgs.glob("*.deb"))
assert len(debs) == 1, debs
package = debs[0]
def run(*args):
    result = subprocess.run(args, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError(f"{args[0]} exited {result.returncode}: {result.stderr[-2500:]}")
    return result.stdout

with tempfile.TemporaryDirectory(prefix="ios27-arm64-verify-") as tmp:
    dest = pathlib.Path(tmp)
    control = run("dpkg-deb", "-f", str(package))
    fields = dict(line.split(": ", 1) for line in control.splitlines() if ": " in line)
    assert fields["Package"] == "com.ning.ios2627anims", fields
    source_fields = dict(line.split(": ", 1) for line in (root / "iOS27Animations/control").read_text().splitlines() if ": " in line)
    assert fields["Version"] == source_fields["Version"] and fields["Architecture"] == "iphoneos-arm64", fields
    assert fields["Author"] == "Ning&bazik1337" and fields["Maintainer"] == "Ning", fields
    assert fields["Name"] == "iOS 27 动画" and "Icon" not in fields, fields
    assert package.name == f"{fields['Package']}_{fields['Version']}_{fields['Architecture']}.deb"
    assert "com.opa334.libsandy" in fields["Depends"]
    run("dpkg-deb", "-x", str(package), str(dest))
    raw = subprocess.check_output(["dpkg-deb", "--fsys-tarfile", str(package)])
    def _no_pax(buf, lbl):
        o = 0
        while o + 512 <= len(buf):
            b = buf[o:o + 512]
            if b == b"\x00" * 512:
                break
            assert chr(b[156]) not in ("x", "g"), f"{lbl}: unsupported PAX header {chr(b[156])!r}"
            s = b[124:136].rstrip(b"\x00 ").decode("ascii", "replace")
            o += 512 + (((int(s, 8) if s else 0) + 511) // 512) * 512
    _no_pax(raw, "data.tar")
    with tarfile.open(fileobj=io.BytesIO(raw)) as archive:
        members = {m.name.lstrip("./"): m for m in archive.getmembers()}
    files = [p.relative_to(dest).as_posix() for p in dest.rglob("*") if p.is_file()]
    assert not any(p.startswith("Library/") for p in files), files
    assert all(p.startswith("var/jb/") or p.startswith("usr/") or p.startswith("DEBIAN/") for p in files), files
    profile_expectations = {
        "iOS27Animations_SwitchReadConfig.plist": "/var/mobile/Library/Accessibility/iOS27Animations-switch.plist",
        "KeyboardGlass_ReadConfig.plist": "/var/mobile/Library/Accessibility/KeyboardGlass-preferences.plist",
        "TabBar_ReadConfig.plist": "/var/mobile/Library/Accessibility/iOS27Animations-tabbar.plist",
        "iOS27Animations_KeyboardShellReadConfig.plist": "/var/mobile/Library/Accessibility/iOS27Animations-keyboardshell.plist",
        "KeyboardShell17_ReadConfig.plist": "/var/mobile/Library/Accessibility/KeyboardShell17-preferences.plist",
    }
    ctrl_raw = subprocess.check_output(["dpkg-deb", "--ctrl-tarfile", str(package)])
    _no_pax(ctrl_raw, "control.tar")
    with tarfile.open(fileobj=io.BytesIO(ctrl_raw)) as ctrl_archive:
        ctrl_members = {m.name.lstrip("./"): m for m in ctrl_archive.getmembers()}
    assert "postinst" in ctrl_members and (ctrl_members["postinst"].mode & 0o111) == 0o111
    for name, allowed in profile_expectations.items():
        profile = dest / "var/jb/Library/libSandy" / name
        assert plistlib.loads(profile.read_bytes()) == {
            "AllowedProcesses": ["*"],
            "Extensions": [{"type": "file", "extension_class": "com.apple.app-sandbox.read", "path": allowed}],
        }
        member = members["var/jb/Library/libSandy/" + name]
        assert member.uid == member.gid == 0 and member.mode == 0o644
    prefs = dest / "var/jb/Library/PreferenceBundles/iOS2627AnimsPrefs.bundle"
    main = dest / "var/jb/Library/MobileSubstrate/DynamicLibraries/iOS2627Anims.dylib"
    media_lib = dest / "var/jb/Library/MobileSubstrate/DynamicLibraries/LiquidFlashlight27Media.dylib"
    desktop_bins = tuple(dest / ("var/jb/Library/MobileSubstrate/DynamicLibraries/" + name + ".dylib") for name in ("LiquidDesktop", "LiquidDesktopBackboard"))
    app = prefs / "iOS2627AnimsPrefs"
    assert b"iOS27AnimsRebornCornerRadiusReset" in main.read_bytes(), "missing Reborn runtime"
    assert b"iOS2627AnimsCornerRadiusReset" not in main.read_bytes(), "legacy animation runtime present"
    assert plistlib.loads((prefs/'AppAnimations.plist').read_bytes()) == plistlib.loads((root/'iOS27Animations/Prefs/Resources/AppAnimations.plist').read_bytes())
    assert not (prefs/'Advanced.plist').exists()
    resource = dest / "var/jb/Library/Application Support/iOS27Animations/TheseusSwitchResources.bundle"
    lf_bundle = dest / "var/jb/Library/Application Support/iOS27Animations/LiquidFlashlight27.bundle"
    assert main.is_file() and media_lib.is_file() and app.is_file() and (resource / "default.metallib").stat().st_size > 1000
    assert (lf_bundle / "Flashlight-Dynamic.ca/main.caml").is_file()
    assert plistlib.loads((dest / "var/jb/Library/MobileSubstrate/DynamicLibraries/LiquidFlashlight27Media.plist").read_bytes()) == {"Filter": {"Executables": ["mediaserverd", "cameracaptured"]}}
    assert plistlib.loads((resource / "Info.plist").read_bytes())["CFBundleVersion"] == "0.3"
    assert sorted(p.relative_to(dest).as_posix() for p in dest.rglob("*.dylib")) == [
        *(path.relative_to(dest).as_posix() for path in desktop_bins),
        "var/jb/Library/MobileSubstrate/DynamicLibraries/LiquidFlashlight27Media.dylib",
        "var/jb/Library/MobileSubstrate/DynamicLibraries/iOS2627Anims.dylib",
    ]
    prefs_info = plistlib.loads((prefs / "Info.plist").read_bytes())
    assert prefs_info["CFBundleShortVersionString"] == prefs_info["CFBundleVersion"] == fields["Version"]
    entry = plistlib.loads((dest / "var/jb/Library/PreferenceLoader/Preferences/iOS2627AnimsPrefs.plist").read_bytes())["entry"]
    assert entry["label"] == "iOS 27 动画" and entry["icon"] == "icon.png" and entry["isController"] is True
    rows = plistlib.loads((prefs / "Root.plist").read_bytes())["items"]
    assert rows[8]['key']=='TabBarEnabled' and rows[8]['default'] is False
    assert rows[9]['key']=='TabBarStandaloneSearchEnabled' and rows[9]['label']=='启用独立搜索' and rows[9]['default'] is False
    assert rows[10]['key']=='TabBarAdaptiveWidthEnabled' and rows[10]['label']=='底栏自适应宽度' and rows[10]['default'] is False
    assert rows[13]['key']=='BannerAnimationEnabled' and rows[14]['plist']=='BannerAnimation'
    assert rows[16]['key']=='NotificationGlassEnabled'
    assert rows[19]['key']=='KeyboardGlassEnabled' and rows[19]['label']=='启用键盘光影'
    assert rows[21]['key']=='KeyboardShellEnabled' and rows[21]['label']=='启用27样式键盘' and rows[21]['default'] is False
    assert rows[22]['plist']=='KeyboardShell17'
    assert rows[24]['key']=='Flashlight27Enabled' and rows[24]['label']=='启用27样式手电筒' and rows[24]['default'] is False
    assert rows[1]['label']=='启用27动画' and rows[4]['label']=='启用液态开关'
    assert rows[5]==rows[7]==rows[12]=={'cell':'PSGroupCell'}
    assert rows[11].get('plist')=='TabBarHiddenTabs'
    assert rows[6].get('key')=='LiquidDesktopEnabled' and rows[6].get('default') is False
    assert (prefs/'TabBarHiddenTabs.plist').read_bytes()==(root/'iOS27Animations/Prefs/Resources/TabBarHiddenTabs.plist').read_bytes()
    assert (prefs/'zh-Hans.lproj/TabBarHiddenTabs.strings').is_file()
    assert rows==plistlib.loads((root/'iOS27Animations/Prefs/Resources/Root.plist').read_bytes())['items']
    subprocess.run([sys.executable, str(root / "iOS27Animations/LiquidDesktopFeature/build.py"),
                    "--verify-extracted", str(dest), "--scheme", "rootless",
                    "--receipt", str(pkgs / "liquid-desktop-payload.json")], check=True)
    tabbar_resource=dest/'var/jb/Library/Application Support/iOS27Animations/TabBarResources.bundle'
    assert (tabbar_resource/'default.metallib').read_bytes().startswith(b'MTLB')
    tabbar_info=plistlib.loads((tabbar_resource/'Info.plist').read_bytes())
    assert tabbar_info['CFBundleVersion']=='0.6.7' and tabbar_info['CFBundleIdentifier']=='com.ning.ios2627anims.tabbarresources'
    receipt=json.loads((tabbar_resource/'resource-build-manifest.json').read_text())
    for name,digest in receipt['outputs'].items():
        assert hashlib.sha256((tabbar_resource/name).read_bytes()).hexdigest()==digest
    assert receipt['original_shader_unchanged'] is True
    for name in ('LICENSE','NOTICE'):
        assert (tabbar_resource/name).read_bytes()==(root/'iOS27Animations/TabBarFeature/Upstream/Vendor/Theseus'/name).read_bytes()
    banner_rows = plistlib.loads((prefs / "BannerAnimation.plist").read_bytes())["items"]
    assert [x["key"] for x in banner_rows if "key" in x] == ["BannerElasticity", "BannerTransitionScale", "BannerDwellScale"]
    assert (prefs / "zh-Hans.lproj" / "BannerAnimation.strings").is_file()
    notification_switches=[row for row in rows if row.get('key')=='NotificationGlassEnabled']
    assert len(notification_switches)==1 and notification_switches[0]['default'] is False
    assert notification_switches[0]['defaults']=='com.ning.notificationplatterglass'
    assert sum(row.get('plist')=='NotificationGlass' for row in rows)==1
    notification_rows=plistlib.loads((prefs/'NotificationGlass.plist').read_bytes())['items']
    assert [row['key'] for row in notification_rows if 'key' in row]==['BlurStyleIndex','BlurIntensityPercent','BlurOpacityPercent','EdgeBrightnessPercent','EdgeThicknessPercent']
    assert (prefs/'zh-Hans.lproj/NotificationGlass.strings').is_file()
    assert (prefs / "KeyboardShell17.plist").is_file() and (prefs / "zh-Hans.lproj" / "KeyboardShell17.strings").is_file()
    for doc in ("KeyboardShell17/LICENSE", "KeyboardShell17/NOTICE",
                "LiquidFlashlight27/README.md", "LiquidFlashlight27/NOTICE.md",
                "LiquidFlashlight27/firmware-manifest.json"):
        assert (dest / "var/jb/usr/share/doc/com.ning.ios2627anims" / doc).is_file(), doc
    if sys.platform == "darwin":
        media_deps = run("xcrun", "otool", "-L", str(media_lib))
        assert "/Frameworks/" not in media_deps, media_deps
    for page in prefs.glob('*.plist'):
        controls=plistlib.loads(page.read_bytes()).get('items',[])
        for index,row in enumerate(controls):
            if row.get('cell')=='PSSliderCell':
                assert index and controls[index-1].get('cell')=='PSStaticTextCell' and controls[index-1].get('label')
    def slices(binary, expected_subs=(0,)):
        data = binary.read_bytes()
        if data[:4] == b"\xcf\xfa\xed\xfe":
            cpu, subtype = struct.unpack_from("<II", data, 4)
            assert cpu == 0x100000c and subtype in expected_subs, (binary, hex(cpu), hex(subtype))
            return {str(subtype): {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}}
        assert data[:4] == b"\xca\xfe\xba\xbe", binary
        _, count = struct.unpack_from(">II", data)
        found = {}
        for i in range(count):
            cpu, subtype, offset, size, align = struct.unpack_from(">IIIII", data, 8 + 20 * i)
            assert cpu == 0x100000c and subtype in expected_subs, (binary, hex(cpu), hex(subtype))
            thin = data[offset:offset + size]
            assert thin[:4] == b"\xcf\xfa\xed\xfe"
            found[subtype] = {"bytes": size, "sha256": hashlib.sha256(thin).hexdigest()}
        assert set(found) == set(expected_subs), (binary, found)
        return found
    binaries = []
    for binary, expected_subs in ((main, (0,)), (media_lib, (0, 0x80000002)), (app, (0,)), *((p, (0,)) for p in desktop_bins)):
        binaries.append({"path": binary.relative_to(dest).as_posix(), "slices": slices(binary, expected_subs)})
        run("codesign", "--verify", "--strict", "--verbose=4", str(binary))
    report = {
        "status": "passed", "filename": package.name, "bytes": package.stat().st_size,
        "sha256": hashlib.sha256(package.read_bytes()).hexdigest(), "control": fields,
        "mach_o": binaries, "file_count": len(files), "rootless_layout": "var/jb/",
        "libSandy_profiles": "native /var/mobile paths",
    }
    (pkgs / "verification-arm64.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(report, ensure_ascii=False, indent=2))
