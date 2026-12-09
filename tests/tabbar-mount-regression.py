#!/usr/bin/env python3
"""Execute actual production Bridge.swift with Foundation/UIKit stand-ins on macOS.
Verifies standalone 27TabBar 0.5 parity (mask reassertion on UIKit reset, no relinquish
blacklisting, synchronous constructor hook contract, ON/OFF/ON hot toggle, refreshVisible).
Not a real UIKit, Metal, device visual or touch test.
"""
import os, pathlib, re, shutil, subprocess, tempfile, plistlib, sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
FEATURE = ROOT / 'iOS27Animations/TabBarFeature'
B = (FEATURE / 'Sources/Bridge.swift').read_text()
INTG = (FEATURE / 'Sources/TabBarIntegration.m').read_text()
HOST = (FEATURE / 'Sources/Host.m').read_text()

assert 'if bar.layer.mask !== nativeMask { bar.layer.mask = nativeMask }' in B
assert 'relinquished' not in B and 'pendingMounts' not in B
assert '(view is UIWindow || view.window != nil)' in B
assert 'if (NSThread.isMainThread) I27TBInstallHostHooks();' in INTG
assert 'UIWindowDidBecomeVisibleNotification' not in INTG
assert 'UISceneDidActivateNotification' not in INTG
assert 'I27TBCanInstallHooks()' in HOST.split('void I27TBInstallHostHooks', 1)[1]
assert 'NGInstallSnapshotHooks(cls);' in HOST and 'NGInstallLayerHooks();' in HOST
assert 'NGSetMask' in HOST and 'NGRenderInContext' in HOST
assert 'NGSystemTabWatchBarLayer' in HOST and 'NGSystemTabUnwatchBarLayer' in HOST
assert 'NGIsWatchedLayerPtrFast' in HOST and 'NGActivePortalCountAtomic' in HOST
_is_enabled_body = INTG.split('BOOL I27TBIsEnabled(void)', 1)[1].split('\n}', 1)[0]
assert 'objc_lookUpClass' not in _is_enabled_body and 'I27TBCanInstallHooks' not in _is_enabled_body
assert 'RunLoop.main.add(next, forMode: hosted ? .default : .common)' in B
for path in ['.github/workflows/build-roothide.yml', '.github/workflows/build-arm64-rootless.yml']:
    assert 'tests/tabbar-mount-regression.py' in (ROOT / path).read_text()
print('PASS standalone-0.5 parity source gates (sync constructor hooks, mask reassert, no relinquish/noisy reloads)', flush=True)

if not shutil.which('xcrun'):
    print('SKIP actual production Swift/Foundation parity regression: requires macOS xcrun; NOT executed locally')
    sys.exit(0)

S = (FEATURE / 'Upstream/tests/ReplacementStandins.swift').read_text()
S = S.replace('var opacity: Float = 1', 'var opacity: Float = 1\n    var isHidden = false\n    weak var superlayer: CALayer?\n    var testAnimationKeys: [String]? = nil\n    func animationKeys() -> [String]? { testAnimationKeys }\n    func removeAllAnimations() {}')
S = S.replace('final class CADisplayLink {\n    var preferredFramesPerSecond = 60\n    init(target: Any, selector: Selector) {}\n    func add(to: RunLoop, forMode: RunLoop.Mode) {}\n    func invalidate() {}\n}', '''struct CAFrameRateRange { var minimum: Float; var maximum: Float; var preferred: Float }
final class CADisplayLink {
    static var activeLinks: [CADisplayLink] = []
    weak var targetObj: AnyObject?
    var selector: Selector
    var preferredFramesPerSecond = 60
    var preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
    var invalidated = false
    init(target: Any, selector: Selector) { self.targetObj = target as AnyObject; self.selector = selector }
    func add(to: RunLoop, forMode: RunLoop.Mode) { CADisplayLink.activeLinks.append(self) }
    func invalidate() { invalidated = true; CADisplayLink.activeLinks.removeAll { $0 === self } }
    func fire() { guard !invalidated, let ticker = targetObj as? SystemTabsPresentationTicker else { return }; ticker.step() }
}''')
S = S.replace('var bounds = CGRect.zero', 'var bounds = CGRect.zero\n    var transform = CGAffineTransform.identity')
S = S.replace('var layer = CALayer()', 'var layer = CALayer()\n    var gestureRecognizers: [UIGestureRecognizer]?')
S = S.replace('class TheseusTabBar: UIView {', 'class UIGestureRecognizer { var isEnabled = true }\nclass TheseusView: UIView { var continuousUpdate = false; var pauseCount = 0; func pauseRendering() { pauseCount += 1 } }\nclass TheseusTabBar: TheseusView {\n    var cancelInteractionCount = 0\n    var healInteractionCount = 0\n    func ngCancelInteractionIfNeeded() { cancelInteractionCount += 1; ngHostIsInteracting = false }\n    func ngHealStuckInteraction() { healInteractionCount += 1 }')
S = S.replace('enum State { case active, background }', 'enum State { case active, background }\n    var connectedScenes: [UIScene] = []\n    var windows: [UIWindow] = []')
S = S.replace('func NGSystemTabIsCapturing() -> Bool { false }', 'var testCapturing = false\nvar testEnabled = true\nvar testDeferred = 0\nfunc I27TBIsEnabled() -> Bool { testEnabled }\nfunc I27TBDeferUntilCaptureEnds() { testDeferred += 1 }\nfunc NGSystemTabIsCapturing() -> Bool { testCapturing }')
S = S.replace('func NGSystemTabNote(_ reason: String, _ bar: UITabBar?) {}', '''var testNotes: [String] = []
var testWatchedBarLayers: [ObjectIdentifier: CALayer] = [:]
func NGSystemTabNote(_ reason: String, _ bar: UITabBar?) { testNotes.append(reason) }
func NGSystemTabWatchBarLayer(_ bar: UITabBar, _ mask: CALayer) { testWatchedBarLayers[ObjectIdentifier(bar.layer)] = mask }
func NGSystemTabUnwatchBarLayer(_ bar: UITabBar) { testWatchedBarLayers.removeValue(forKey: ObjectIdentifier(bar.layer)) }''')
S = S.replace('class UIImage: NSObject { enum Mode { case alwaysTemplate }; func withRenderingMode(_ mode: Mode) -> UIImage { self } }', 'class UIImage: NSObject { var isVisiblyEmpty = false; enum Mode { case alwaysTemplate }; func withRenderingMode(_ mode: Mode) -> UIImage { self } }')
S = S.replace('func NGSystemTabButtonImage(_ control: UIView) -> UIImage? { (control as? UIControl)?.nativeImage }', '''var testBarColumnIcons: [Int: UIImage] = [:]
func NGSystemTabImageIsVisible(_ image: UIImage?) -> Bool { guard let image else { return false }; return !image.isVisiblyEmpty }
func NGSystemTabButtonImage(_ control: UIView) -> UIImage? { (control as? UIControl)?.nativeImage }
func NGSystemTabBarIconForTab(_ bar: UITabBar, _ control: UIView, _ index: Int, _ count: Int) -> UIImage? {
    if let img = NGSystemTabButtonImage(control), NGSystemTabImageIsVisible(img) { return img }
    return testBarColumnIcons[index]
}''')
S = S.replace('func NGSystemTabControls(_ bar: UITabBar, _ count: Int) -> [UIView]? { bar.controls }', 'func NGSystemTabControls(_ bar: UITabBar, _ count: Int) -> [UIView]? {\n guard let controls = bar.controls, controls.count == count else { return nil }; return controls\n}')
S += '''
class UIScene: NSObject { enum Activation { case foregroundActive, foregroundInactive, background }; var activationState = Activation.foregroundActive }
class UIWindowScene: UIScene { var windows: [UIWindow] = [] }
'''
B = B.replace('import UIKit', '').replace('import QuartzCore', '')
B = re.sub(r'@objc(?:\([^)]*\))?\s*', '', B).replace('@MainActor ', '')
T = (ROOT / 'tests/tabbar-mount-cases.swift').read_text()

with tempfile.TemporaryDirectory(prefix='tabbar-standalone-parity-') as tmp:
    D = pathlib.Path(tmp)
    bundle = D / 'Resources.bundle'
    bundle.mkdir()
    (bundle / 'default.metallib').write_bytes(b'fixture-only')
    (bundle / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'com.ning.tests.parity', 'CFBundlePackageType': 'BNDL'}))
    source = D / 'main.swift'
    source.write_text(S + '\n' + (FEATURE / 'Sources/TabPresentation.swift').read_text() + '\n' + B + '\n' + T)
    exe = D / 'parity-test'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', str(source), '-o', str(exe)], check=True)
    env = dict(os.environ, MTL_HUD_ENABLED='0')
    result = subprocess.run([str(exe), str(bundle)], env=env, capture_output=True, text=True, timeout=30)
    print(result.stdout, flush=True)
    if result.returncode:
        print(result.stderr, flush=True)
        raise SystemExit(result.returncode)
