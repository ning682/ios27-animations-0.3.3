#!/usr/bin/env python3
"""Exercise the production Preferences drawable gate with delayed fake Metal."""
from pathlib import Path
import shutil, subprocess, tempfile, sys
ROOT = Path(__file__).resolve().parents[1]
renderer = (ROOT/'iOS27Animations/SwitchFeature/Vendor/Theseus/Sources/Theseus/Rendering/TheseusRenderer.swift').read_text()
view = (ROOT/'iOS27Animations/SwitchFeature/Vendor/Theseus/Sources/Theseus/Core/TheseusView.swift').read_text()
bridge = (ROOT/'iOS27Animations/SwitchFeature/src/TheseusBridge.swift').read_text()
assert 'renderer?.usesNonblockingDrawableAcquisition = true' in view
assert 'metalLayer?.presentsWithTransaction = continuousUpdate && !usesNonblockingDrawableAcquisition' in renderer
assert 'if usesNonblockingDrawableAcquisition { metalLayer?.allowsNextDrawableTimeout = true }' in renderer
assert 'guard self.drawableAcquisitionEpoch == epoch, (self.isRendering || allowWhileIdle),' in renderer
assert 'self.metalLayer === layer' in renderer
assert 'requestPrefetchedDrawable(for: layer)' in renderer
assert 'self.onPrefetchedDrawableReady()' in renderer
render = renderer.split('    private func render() {',1)[1].split('    private func shouldRender()',1)[0]
assert 'takePrefetchedDrawable(for: metalLayer)' in render
assert 'nextDrawable()' not in render
assert 'commandBuffer.waitUntilScheduled()' in renderer # still exists only for transaction-rendering non-Preferences hosts
assert 'continuousUpdate && !usesNonblockingDrawableAcquisition' in renderer
start = renderer.index('    private func invalidatePrefetchedDrawable() {')
end = renderer.index('    func stopRendering(scheduleCleanup: Bool = true) {', start)
production = renderer[start:end]
swift = r'''import Foundation
import CoreGraphics
final class FakeTexture { let width: Int; let height: Int; init(_ s: CGSize) { width=Int(s.width); height=Int(s.height) } }
final class CAMetalDrawable { let texture: FakeTexture; init(_ s: CGSize) { texture=FakeTexture(s) } }
final class CAMetalLayer {
    var drawableSize: CGSize
    let began = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var _mainThread = false
    var calledOnMain: Bool { lock.lock(); defer { lock.unlock() }; return _mainThread }
    init(_ s: CGSize) { drawableSize=s }
    func nextDrawable() -> CAMetalDrawable? {
        lock.lock(); _mainThread=Thread.isMainThread; lock.unlock()
        began.signal()
        Thread.sleep(forTimeInterval: 0.25) // emulate compositor starvation
        return CAMetalDrawable(drawableSize)
    }
}
final class Renderer {
    weak var metalLayer: CAMetalLayer?
    let drawableAcquisitionQueue = DispatchQueue(label: "test.drawable", qos: .userInitiated)
    var drawableAcquisitionEpoch: UInt64 = 0
    var drawableAcquisitionPending = false
    var prefetchedDrawable: CAMetalDrawable?
    var usesNonblockingDrawableAcquisition = true
    var isRendering = true
    var needsRender = true
    var readyCallbacks = 0
    init(_ layer: CAMetalLayer) { metalLayer=layer }
    private func onPrefetchedDrawableReady() { readyCallbacks += 1 }
'''+production+r'''
    func take() -> CAMetalDrawable? { guard let layer=metalLayer else { return nil }; return takePrefetchedDrawable(for: layer) }
    func invalidateForTest() { invalidatePrefetchedDrawable() }
}
let layer = CAMetalLayer(CGSize(width: 63, height: 28))
let renderer = Renderer(layer)
let t0 = Date()
precondition(renderer.take() == nil)
let mainLatency = Date().timeIntervalSince(t0)
precondition(mainLatency < 0.10, "Main thread blocked \(mainLatency)s awaiting drawable")
precondition(layer.began.wait(timeout: .now()+1) == .success)
precondition(!layer.calledOnMain, "nextDrawable executed on main")
Thread.sleep(forTimeInterval: 0.35) // let deliberately slow compositor request finish
RunLoop.main.run(until: Date().addingTimeInterval(0.05))
precondition(renderer.prefetchedDrawable != nil, "ready drawable not published on main")
precondition(renderer.readyCallbacks == 1, "ready callback did not trigger immediate render")
renderer.isRendering = false
precondition(renderer.take() != nil, "ready drawable not consumed")
let staleLayer = CAMetalLayer(CGSize(width: 63, height: 28))
let stale = Renderer(staleLayer)
precondition(stale.take() == nil)
precondition(staleLayer.began.wait(timeout: .now()+1) == .success)
stale.invalidateForTest()
stale.isRendering = false
Thread.sleep(forTimeInterval: 0.35)
RunLoop.main.run(until: Date().addingTimeInterval(0.05))
precondition(stale.prefetchedDrawable == nil, "stale post-stop drawable was retained")
precondition(!stale.drawableAcquisitionPending, "stale pending request did not settle")
precondition(stale.readyCallbacks == 0, "stale stop unexpectedly fired ready callback")
print("PASS production nonblocking drawable gate: main returned in \(mainLatency)s, delayed acquisition stayed off-main, immediate render callback fired, stale stop result discarded")
'''
print('PASS renderer contracts: global nonblocking acquisition with immediate ready callback; no synchronous fallback in render()')
swiftc = shutil.which('swift')
if not swiftc:
    if '--require-swift' in sys.argv: raise SystemExit('Swift required')
    print('SKIP production gate execution: Swift unavailable')
    raise SystemExit(0)
with tempfile.TemporaryDirectory() as td:
    source=Path(td)/'main.swift'; source.write_text(swift)
    subprocess.run([swiftc,str(source)],check=True,timeout=60)
