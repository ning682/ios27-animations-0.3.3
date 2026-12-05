#!/usr/bin/env python3
"""Execute actual production Bridge.swift with Foundation/UIKit stand-ins on macOS.
Only actor/ObjC annotations, framework imports and test visibility are adapted;
production retry budgets/timing and update/attach implementations are unchanged.
Not a real UIKit, Metal, device visual or touch test.
"""
import os, pathlib, re, shutil, subprocess, tempfile, plistlib, sys
ROOT=pathlib.Path(__file__).resolve().parents[1]
FEATURE=ROOT/'iOS27Animations/TabBarFeature'
B=(FEATURE/'Sources/Bridge.swift').read_text()
assert 'pendingMounts = NSMapTable<UITabBar, SystemTabsMountRetry>.weakToStrongObjects()' in B
body=B.split('private static func update(_ bar: UITabBar, allowMountRetry: Bool)',1)[1]
assert body.index('requestMountRetry(bar)') < body.index('guard let frame = layoutFrame')
assert body.index('requestMountRetry(bar)') < body.index('guard bar.isUserInteractionEnabled')
assert 'update(bar, allowMountRetry: false)' in B
assert 'retry.attempts < 32' in B and 'systemUptime + 6.0' in B
assert 'pendingMounts.object(forKey: bar) === retry' in B
assert 'previous.isPresented, previous.glass.superview === parent' in B
assert 'cancelAllMountRetries()' in B and '[weak retry]' in B
assert 'layoutIfNeeded()' not in B
for path in ['.github/workflows/build-roothide.yml','.github/workflows/build-arm64-rootless.yml']:
    assert 'tests/tabbar-mount-regression.py' in (ROOT/path).read_text()
print('PASS production first-mount scheduling/identity/budget/cancellation/CI source gates',flush=True)
if not shutil.which('xcrun'):
    print('SKIP actual production Swift/Foundation mount regression: requires macOS xcrun; NOT executed locally')
    sys.exit(0)
S=(FEATURE/'Upstream/tests/ReplacementStandins.swift').read_text()
S=S.replace('var opacity: Float = 1','var opacity: Float = 1\n    var isHidden = false\n    func removeAllAnimations() {}')
S=S.replace('var layer = CALayer()','var layer = CALayer()\n    var gestureRecognizers: [UIGestureRecognizer]?')
S=S.replace('class TheseusTabBar: UIView {','class UIGestureRecognizer { var isEnabled = true }\nclass TheseusView: UIView { var continuousUpdate = false; func pauseRendering() {} }\nclass TheseusTabBar: TheseusView {')
S=S.replace('enum State { case active, background }','enum State { case active, background }\n    var connectedScenes: [UIScene] = []\n    var windows: [UIWindow] = []')
S=S.replace('func NGSystemTabIsCapturing() -> Bool { false }','var testCapturing = false\nvar testEnabled = true\nvar testDeferred = 0\nfunc I27TBIsEnabled() -> Bool { testEnabled }\nfunc I27TBDeferUntilCaptureEnds() { testDeferred += 1 }\nfunc NGSystemTabIsCapturing() -> Bool { testCapturing }')
S=S.replace('func NGSystemTabNote(_ reason: String, _ bar: UITabBar?) {}','var testNotes: [String] = []\nfunc NGSystemTabNote(_ reason: String, _ bar: UITabBar?) { testNotes.append(reason) }')
S=S.replace('func NGSystemTabControls(_ bar: UITabBar, _ count: Int) -> [UIView]? { bar.controls }','func NGSystemTabControls(_ bar: UITabBar, _ count: Int) -> [UIView]? {\n guard let controls = bar.controls, controls.count == count else { return nil }; return controls\n}')
S=S.replace('func ngPrepareReplacement() { prepared += 1 }','func ngPrepareReplacement() { prepared += 1; testPrepareHook?() }')
S+='''
var testPrepareHook: (() -> Void)?
class UIScene: NSObject { enum Activation { case foregroundActive, foregroundInactive, background }; var activationState = Activation.foregroundActive }
class UIWindowScene: UIScene { var windows: [UIWindow] = [] }
'''
# Compile the full actual Bridge, not a reimplementation of its state machine.
B=B.replace('import UIKit','').replace('import QuartzCore','')
B=re.sub(r'@objc(?:\([^)]*\))?\s*','',B).replace('@MainActor ','')
B=B.replace('private static let pendingMounts','fileprivate static let pendingMounts')
T=(ROOT/'tests/tabbar-mount-cases.swift').read_text()
with tempfile.TemporaryDirectory(prefix='tabbar-first-mount-') as tmp:
    D=pathlib.Path(tmp);bundle=D/'Resources.bundle';bundle.mkdir()
    (bundle/'default.metallib').write_bytes(b'fixture-only')
    (bundle/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'com.ning.tests.mount','CFBundlePackageType':'BNDL'}))
    for negative in [False,True]:
        code=B.replace('            requestMountRetry(bar)','            // negative control: old first-mount retry gap') if negative else B
        source=D/'main.swift';source.write_text(S+'\n'+(FEATURE/'Sources/TabPresentation.swift').read_text()+'\n'+code+'\n'+T)
        exe=D/'mount-test'
        subprocess.run(['xcrun','swiftc','-swift-version','5',str(source),'-o',str(exe)],check=True)
        env=dict(os.environ,MTL_HUD_ENABLED='0');result=subprocess.run([str(exe),str(bundle),'negative' if negative else 'positive'],env=env,capture_output=True,text=True,timeout=50)
        if negative:
            assert result.returncode != 0 and 'NEGATIVE_CONTROL_MISSING_AUTOMOUNT' in result.stdout+result.stderr,(result.returncode,result.stdout,result.stderr)
            print('PASS negative control reproduces original missing-first-mount behavior',flush=True)
        else:
            print(result.stdout,flush=True)
            if result.returncode: print(result.stderr);raise SystemExit(result.returncode)
