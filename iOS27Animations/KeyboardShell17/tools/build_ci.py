#!/usr/bin/env python3
"""Compile two independently signed iOS dylibs + Prefs bundle and deterministic Debian archives on macOS."""
import hashlib
import io
import os
import pathlib
import struct
import subprocess
import sys
import tarfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
ARCH, DEB_ARCH = sys.argv[1:]
assert (ARCH, DEB_ARCH) in [('arm64', 'iphoneos-arm64'), ('arm64e', 'iphoneos-arm64e')]
assert sys.platform == 'darwin'
run = lambda *cmd: subprocess.run(cmd, check=True)
sdk = subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()
version = '0.9.14'
output = ROOT / 'out'
output.mkdir(exist_ok=True)

dylib = output / f'KeyboardShell17-{ARCH}.dylib'
sources = ['Tweak.m', 'KeyboardViews.m', 'Keyplane.m', 'KeyplaneImages.m',
           'KeyPreview.m', 'Dock.m', 'CandidateBar.m', 'Snapshots.m', 'RimEffects.m']
run('xcrun', '--sdk', 'iphoneos', 'clang', '-target', f'{ARCH}-apple-ios17.0', '-isysroot', sdk,
    '-fobjc-arc', '-fblocks', '-O2', '-fvisibility=hidden', '-Wall', '-Wextra', '-Wno-deprecated-declarations',
    '-dynamiclib', '-Wl,-install_name,@rpath/KeyboardShell17.dylib',
    '-framework', 'UIKit', '-framework', 'QuartzCore', '-framework', 'CoreGraphics',
    '-o', str(dylib), *(str(ROOT / source) for source in sources))
run('codesign', '--force', '--sign', '-', '--timestamp=none', str(dylib))
run('codesign', '--verify', '--strict', '--verbose=2', str(dylib))

prefs_bin = output / f'KeyboardShell17Prefs-{ARCH}'
prefs_interface = ROOT / 'packaging' / 'stubs'
assert (prefs_interface / 'Preferences.framework' / 'Preferences.tbd').is_file()
run('xcrun', '--sdk', 'iphoneos', 'clang', '-target', f'{ARCH}-apple-ios17.0', '-isysroot', sdk,
    '-fobjc-arc', '-fblocks', '-O2', '-fvisibility=hidden', '-Wall', '-Wextra', '-Werror',
    '-Wno-deprecated-declarations',
    '-I', str(ROOT / 'packaging' / 'include'),
    '-bundle', '-F', str(prefs_interface),
    '-framework', 'UIKit', '-framework', 'Foundation', '-framework', 'CoreGraphics', '-framework', 'Preferences',
    '-o', str(prefs_bin), str(ROOT / 'Prefs' / 'KS17RootListController.m'))
run('codesign', '--force', '--sign', '-', '--timestamp=none', str(prefs_bin))
run('codesign', '--verify', '--strict', '--verbose=2', str(prefs_bin))

def verify_macho(path, expected_kind):
    raw = path.read_bytes()
    assert raw[:4] == bytes.fromhex('cffaedfe'), f'{path.name}: not a thin 64-bit Mach-O'
    cpu, subtype, filetype = struct.unpack_from('<III', raw, 4)
    assert cpu == 0x0100000c and subtype == (0x80000002 if ARCH == 'arm64e' else 0), (hex(cpu), hex(subtype))
    assert filetype == expected_kind, (path.name, filetype)
    print('Mach-O arch:', ARCH, path.name, 'subtype:', hex(subtype), 'kind:', filetype)
    run('xcrun', 'otool', '-L', str(path))
    run('codesign', '-dv', '--verbose=4', str(path))
    return raw

data = verify_macho(dylib, 6)
prefs_data = verify_macho(prefs_bin, 8)

root_prefix = 'var/jb/' if ARCH == 'arm64' else ''
dyn_dir = root_prefix + 'Library/MobileSubstrate/DynamicLibraries'
pb_dir = root_prefix + 'Library/PreferenceBundles/KeyboardShell17Prefs.bundle'
pl_dir = root_prefix + 'Library/PreferenceLoader/Preferences'

files = [
    (dyn_dir + '/KeyboardShell17.dylib', data, 0o755),
    (dyn_dir + '/KeyboardShell17.plist', (ROOT / 'KeyboardShell17.plist').read_bytes(), 0o644),
    (pb_dir + '/KeyboardShell17Prefs', prefs_data, 0o755),
    (pb_dir + '/Info.plist', (ROOT / 'Prefs' / 'Resources' / 'Info.plist').read_bytes(), 0o644),
    (pb_dir + '/Root.plist', (ROOT / 'Prefs' / 'Resources' / 'Root.plist').read_bytes(), 0o644),
    (pl_dir + '/KeyboardShell17.plist', (ROOT / 'Prefs' / 'entry.plist').read_bytes(), 0o644),
]

dir_set = set()
for file_path, _, _ in files:
    parts = file_path.split('/')[:-1]
    for i in range(1, len(parts) + 1):
        dir_set.add('/'.join(parts[:i]) + '/')
dirs = [(d, None, 0o755) for d in sorted(dir_set, key=lambda s: (s.count('/'), s))]

def tar_bytes(entries):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w:gz', format=tarfile.GNU_FORMAT) as tf:
        for path, content, mode in entries:
            info = tarfile.TarInfo(path)
            info.uid = info.gid = 0
            info.uname = info.gname = 'root'
            info.mtime = 0
            info.mode = mode
            if content is None:
                info.type = tarfile.DIRTYPE
                info.size = 0
                tf.addfile(info)
            else:
                info.size = len(content)
                tf.addfile(info, io.BytesIO(content))
    return buf.getvalue()

payload = tar_bytes(dirs + files)
installed_kb = (sum(len(c) for _, c, _ in files) + 1023) // 1024
control = (
    f'Package: com.keyboardshell17.theme\nName: KeyboardShell17\nVersion: {version}\n'
    f'Architecture: {DEB_ARCH}\nDescription: Native keyboard glass rim with customizable base and keycap colors\n'
    f'Maintainer: Ning&半生年华\nAuthor: Ning&半生年华\nSection: Tweaks\n'
    f'Depends: firmware (>= 17.0), preferenceloader\nInstalled-Size: {installed_kb}\n'
).encode()
control_tar = tar_bytes([('control', control, 0o644)])

def ar_part(name, contents):
    encoded = f'{name}/'.ljust(16) + f'{0:<12}{0:<6}{0:<6}{100644:<8}{len(contents):<10}' + '`\n'
    assert len(encoded) == 60
    return encoded.encode('ascii') + contents + (b'\n' if len(contents) % 2 else b'')

pkg = output / f'com.keyboardshell17.theme_{version}_{DEB_ARCH}.deb'
pkg.write_bytes(b'!<arch>\n'+ar_part('debian-binary', b'2.0\n')+ar_part('control.tar.gz', control_tar)+ar_part('data.tar.gz', payload))
print(pkg, pkg.stat().st_size, hashlib.sha256(pkg.read_bytes()).hexdigest())
run('ar', 't', str(pkg))
