#!/usr/bin/env python3
"""Verify production Settings capture getters without pretending to run UIKit."""
from pathlib import Path
import shutil, subprocess, tempfile, sys
r=Path(__file__).resolve().parents[1]
s=(r/'iOS27Animations/SwitchFeature/Vendor/Theseus/Sources/Theseus/Components/TheseusSwitch.swift').read_text()
b=(r/'iOS27Animations/SwitchFeature/src/TheseusBridge.swift').read_text()
assert 'toggle.isolatesClockCapture = ngIsClockHost' in b
assert 'toggle.isolatesCaptureHierarchy = Bundle.main.bundleIdentifier == "com.apple.Preferences"' in b
start=s.index('    private var theseusSourceView: UIView? {')
end=s.index('    private func convertToTheseusContainer',start)
methods=s[start:end].replace('private var','var')
assert 'if isolatesClockCapture || isolatesCaptureHierarchy {' in methods
assert 'if isolatesClockCapture || isolatesCaptureHierarchy || qqCaptureSourceProvider != nil { return self }' in methods
source='''import Foundation
import CoreGraphics
class UIView {
 var superview: UIView?; var next: AnyObject?
 var frame = CGRect(x: 0, y: 0, width: 63, height: 28)
 var window: UIWindow?
 func isDescendant(of root: UIView) -> Bool {
  var item: UIView? = self
  while let v = item { if v === root { return true }; item = v.superview }
  return false
 }
}
class UITableViewCell: UIView {}
class UICollectionViewCell: UIView {}
class UIViewController { var view = UIView() }
class UIWindow: UIView { var rootViewController: UIViewController? }
class Toggle: UIView {
 var isolatesClockCapture = false
 var isolatesCaptureHierarchy = false
 var qqCaptureSourceProvider: (() -> UIView?)?
'''+methods+'''
}
let win = UIWindow(), controller = UIViewController(), row = UITableViewCell(), overlay = UIView(), t = Toggle()
win.rootViewController = controller
controller.view.superview = win
row.superview = controller.view; overlay.superview = row; t.superview = overlay; t.window = win
// Ordinary hosts retain the original source and container.
precondition(t.theseusSourceView === controller.view && t.theseusContainer === win)
t.isolatesCaptureHierarchy = true
precondition(t.theseusSourceView === row && t.theseusContainer === t)
// A replaced navigation tree does not change this owner's source/host.
let pushed = UIViewController(); win.rootViewController = pushed
precondition(t.theseusSourceView === row && t.theseusContainer === t)
let reused = UICollectionViewCell(); overlay.superview = reused
precondition(t.theseusSourceView === reused && t.theseusContainer === t)
overlay.superview = nil
precondition(t.theseusSourceView === overlay)
t.superview = nil
precondition(t.theseusSourceView === t)
// Clock strategy remains separate; QQ explicit source still wins.
t.isolatesCaptureHierarchy = false; t.isolatesClockCapture = true; t.superview = overlay
precondition(t.theseusSourceView === overlay && t.theseusContainer === t)
let qqRow = UIView(); t.qqCaptureSourceProvider = { qqRow }
precondition(t.theseusSourceView === qqRow && t.theseusContainer === t)
print("PASS production Settings capture getters: local table/collection rows, navigation replacement, reparent, detach, Clock and QQ isolation")
'''
print('PASS Settings capture source contracts (no material, curve or Clock touch-policy changes)')
swift=shutil.which('swift')
if not swift:
 if '--require-swift' in sys.argv: raise SystemExit('Swift required')
 print('SKIP getter execution: Swift unavailable');raise SystemExit(0)
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp)/'main.swift';p.write_text(source)
 subprocess.run([swift,str(p)],check=True)
