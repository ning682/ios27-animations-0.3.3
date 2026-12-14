#!/usr/bin/env python3
"""QQ-only boundaries; exact baseline comparisons plus production-code stand-ins."""
from pathlib import Path
import hashlib, json, re, subprocess, sys, tempfile
root = Path(__file__).resolve().parents[1]
f = root / 'iOS27Animations/SwitchFeature'
sw = (f/'Vendor/Theseus/Sources/Theseus/Components/TheseusSwitch.swift').read_text()
qq = (f/'src/NGQQSwitch.m').read_text()
bridge = (f/'src/NGQQBridge.swift').read_text()
baseline = json.loads((root/'tests/qq-baseline.json').read_text())
def digest(text): return hashlib.sha256(text.encode()).hexdigest()
for rel, sha in baseline['unchanged'].items():
    data=(root/rel).read_bytes()
    if rel == 'iOS27Animations/Tweak.x':
        # 0.3.57 caches the App animation preference on SpringBoard's main
        # thread. Reverse only these reviewed edits, not arbitrary lines, so
        # the rest of the file still matches the original frozen hash.
        snapshot = b'''// Main-thread snapshot; badge updates never enter the CFPreferences cache lock.
static BOOL gCG27AppAnimationsRequested;
'''
        gate = b'''static void CG27ReloadAppAnimationGate(void) {
    gCG27AppAnimationsRequested = CG27BoolPref(CFSTR("Enabled"), NO) &&
                                  CG27BoolPref(CFSTR("AppAnimations"), YES);
}

static BOOL CG27AppEnabled(void) {
    return NSThread.isMainThread && gCG27RuntimeReady && gCG27AppAnimationsRequested &&
           !UIAccessibilityIsReduceMotionEnabled();
}'''
        original_gate = b'''static BOOL CG27AppEnabled(void) {
    return CG27Enabled() && CG27BoolPref(CFSTR("AppAnimations"), YES);
}'''
        for before, after in (
            (b'static BOOL gCG27RuntimeReady;\n' + snapshot, b'static BOOL gCG27RuntimeReady;\n'),
            (gate, original_gate),
            (b'        os_unfair_lock_unlock(&gCG27PrefsLock);\n        CG27ReloadAppAnimationGate();\n',
             b'        os_unfair_lock_unlock(&gCG27PrefsLock);\n'),
            (b'    CG27ReloadAppAnimationGate();\n    gCG27RuntimeReady = YES;\n',
             b'    gCG27RuntimeReady = YES;\n'),
        ):
            assert data.count(before) == 1, ('unexpected SpringBoard preference gate', rel)
            data = data.replace(before, after, 1)
    if rel == 'iOS27Animations/SwitchFeature/src/Tweak.m':
        # 0.3.23 adds ONLY the shared early extension/keyboard-app exclusion.
        # Preserve the frozen 1.5.7 comparison for every application runtime path.
        scope_import = b'#import "../../KeyboardGlass/ApplicationHookScope.h"\n'
        scope_guard = b'    if(!NGAllowsApplicationHooks())return;\n'
        assert data.count(scope_import) == data.count(scope_guard) == 1
        startup = data[data.index(b'static void NGInitialize(void)'):]
        assert startup.index(scope_guard) < startup.index(b'CFNotificationCenterAddObserver')
        data = data.replace(scope_import, b'').replace(scope_guard, b'')
    if rel == 'iOS27Animations/SwitchFeature/src/TheseusBridge.swift':
        assert b'toggle.isolatesCaptureHierarchy = !ngIsClockHost' in data
    if rel == 'iOS27Animations/SwitchFeature/Vendor/Theseus/Sources/Theseus/Core/TheseusView.swift':
        assert b'renderer?.usesNonblockingDrawableAcquisition = true' in data
    assert hashlib.sha256(data).hexdigest() == sha, ('baseline changed', rel)
# Remove ONLY the new early QQ returns. Non-QQ/Clock runtime is then byte-identical.
core = (f/'src/NGSwitch.m').read_text()
core, count = re.subn(r'^    if \(NGIsQQSwitchHost\(\)\).*\n', '', core, flags=re.M)
assert count == 6 and digest(core) == baseline['normalized_core']
original = sw
original = original.replace('    // A host may opt into row-scoped capture/lens ownership without Clock input rules.\n    var isolatesCaptureHierarchy = false\n', '')
original = original.replace('isolatesClockCapture || isolatesCaptureHierarchy', 'isolatesClockCapture')
original = re.sub(r'    // QQ-only visual adapter:.*?(?=    var clockTouchActive:)', '', original, flags=re.S)
original = original.replace('        if let provider = qqCaptureSourceProvider { return provider() }\n', '')
original = original.replace('if isolatesClockCapture || qqCaptureSourceProvider != nil {', 'if isolatesClockCapture {')
original = original.replace('if clockReplayInFlight || qqCaptureSourceProvider != nil {', 'if clockReplayInFlight {')
original = re.sub(r'        if qqCaptureSourceProvider != nil \{\n            // A transparent.*?(?=        \} else if isolatesCaptureHierarchy)', '', original, flags=re.S)
original = original.replace('        if let owner = qqOwnerIsCurrent, !owner() { return }\n', '')
original = original.replace('        if let owner = qqOwnerIsCurrent, !owner() {\n            qqCancelNativeVisual()\n            return\n        }\n', '')
original = original.replace('        if qqCaptureSourceProvider == nil { hapticFeedback.impact(.light) }', '        hapticFeedback.impact(.light)')
original = re.sub(r'    // QQ visuals observe native UISwitch input\..*?(?=    @objc private func handlePress)', '', original, flags=re.S)
assert digest(original) == baseline['normalized_switch'], 'non-QQ component logic diverged from 1.5.7'
assert '[NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.tencent.mqq"]' in qq
assert not re.search(r'sendActions|\[source setOn:|source\.on\s*=|source\.alpha\s*=|hitTest:', qq)
assert 'cancelsTouchesInView = NO' in qq and 'delaysTouchesBegan = NO' in qq and 'delaysTouchesEnded = NO' in qq
assert 'return NO;' in qq.split('canPreventGestureRecognizer:')[1].split('}')[0]
assert 'return NO;' in qq.split('canBePreventedByGestureRecognizer:')[1].split('}')[0]
assert 'self.parent != source.superview' in qq and 'path isEqual:self.path' in qq
assert 'binding.generation != generation' in qq and 'self.source.isOn cancelled:self.endingCancelled' in qq
begin = qq.split('- (void)begin:(CGPoint)point {', 1)[1].split('- (void)move:', 1)[0]
assert '[self completeEnding]' in begin and 'NGQQSources()' not in begin and 'cancelNativeVisual' not in begin
refresh = qq.split('void NGQQRefreshSwitch(UISwitch *source) {', 1)[1].split('void NGQQSyncSwitch', 1)[0]
assert refresh.index('binding.refreshing = YES') < refresh.index('BOOL identityChanged')
assert refresh.index('setNativeValue:source.isOn') < refresh.index('@finally')
assert 'if clockReplayInFlight || qqCaptureSourceProvider != nil { setThumbX(glassMotion.position) }' in sw
assert 'if (!binding.touching && !binding.ending)' in qq
assert 'toggle.isUserInteractionEnabled = false' in bridge and 'toggle.removeGestureRecognizer' in bridge
assert 'return localRow ?? native.window?.rootViewController?.view' in bridge
assert 'return localRow ?? native' not in bridge.replace('return localRow ?? native.window', '')
assert 'color.cgColor.alpha >= 0.99' in bridge and 'UIColor.systemBackground.resolvedColor' in bridge
assert 'source.layer.insertSublayer(backing, at: 0)' in sw and 'backing.removeFromSuperlayer()' in sw
assert 'qqOwnerIsCurrent?() == true' in sw
mk = (root/'iOS27Animations/Makefile').read_text()
assert 'src/NGQQSwitch.m' in mk and 'src/NGQQBridge.swift' in mk
print('PASS QQ-only scope: explicit startup/hierarchy isolation opt-ins normalized; default/Clock switch paths byte-for-byte 1.5.7; approved renderer baseline, shader/configuration exact')
# Compile the exact production QQ binding/mask/lifecycle code against native
# Foundation/QuartzCore with minimal UIKit substitutes. This is not a device test.
source = qq[qq.index('BOOL NGIsQQSwitchHost(void)'):]
a = source.index('@implementation NGQQTouchObserver\n')
b = source.index('\n@end', a) + len('\n@end')
source = source[:a] + '@implementation NGQQTouchObserver @end' + source[b:]
source = source.replace('return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.tencent.mqq"];', 'return YES;')
fixture = (root/'tests/qq-native-owner.m').read_text().replace('/* PRODUCTION_QQ */', source)
with tempfile.TemporaryDirectory() as tmp:
    d = Path(tmp); p = d/'qq.m'; p.write_text(fixture)
    if sys.platform == 'darwin':
        exe = d/'qq'
        subprocess.run(['xcrun','clang','-fobjc-arc','-fblocks','-Wall','-Wextra','-Werror',str(p),
                        '-framework','Foundation','-framework','CoreGraphics','-framework','QuartzCore','-o',str(exe)], check=True)
        subprocess.run([str(exe)], check=True)
        swift = (root/'tests/qq-native-visual.swift').read_text()
        a = sw.index('    func qqBeginNativeTouch('); b = sw.index('\n    @objc private func handlePress', a)
        swift = swift.replace('/* PRODUCTION_QQ_METHODS */', sw[a:b])
        a = sw.index('    private func pressBegan('); b = sw.index('\n    private func pressMoved', a)
        swift = swift.replace('/* PRODUCTION_PRESS_BEGAN */', sw[a:b])
        a = sw.index('    private func beginPress()'); b = sw.index('\n    private func showGlass()', a)
        swift = swift.replace('/* PRODUCTION_BEGIN_PRESS */', sw[a:b])
        p = d/'qq.swift'; p.write_text(swift)
        subprocess.run(['swift', str(p)], check=True)
    else:
        import os
        expected_target = 'arm64-apple-ios15.0' if os.environ.get('PACKAGE_SCHEME') == 'rootless' else 'arm64e-apple-ios15.0'
        subprocess.run(['clang','-fsyntax-only','-target',expected_target,'-isysroot',
                        '/var/minis/shared/sdks/iPhoneOS16.5.sdk','-fobjc-arc','-fblocks','-Wall','-Wextra','-Werror',str(p)], check=True)
        print('PASS extracted QQ production strict syntax; native execution is macOS-only')
