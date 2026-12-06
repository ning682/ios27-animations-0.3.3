#!/usr/bin/env python3
"""Extract production drain methods into a fake-GPU Swift lifecycle harness.
This verifies Metal ordering and frame accounting, not iOS UI responsiveness.
"""
from pathlib import Path
import shutil, subprocess, tempfile, sys
ROOT = Path(__file__).resolve().parents[1]
paths = [ROOT/'iOS27Animations/SwitchFeature/Vendor/Theseus/Sources/Theseus/Rendering/TheseusRenderer.swift',
         ROOT/'iOS27Animations/TabBarFeature/Generated/I27TB_TheseusRenderer.swift']
def extract(text):
    start = text.index('    private func drainGPUWithoutBlocking() {')
    pos = text.index('{', start); depth = 1; end = pos+1
    while depth:
        depth += (text[end]=='{')-(text[end]=='}'); end += 1
    return text[start:end].replace('private func', 'func', 1)
methods = [extract(p.read_text()) for p in paths]
for p, m in zip(paths, methods):
    assert m.index('addCompletedHandler') < m.index('flushBuffer.commit()'), p
    assert 'self?.lastCompletedFrame = drainedThroughFrame' in m, p
    assert 'self?.markAllFramesCompleted()' not in m, p
print('PASS drain source contracts: both renderers register before commit and capture a fixed watermark')
header = r'''
import Foundation
final class Buffer {
    var committed = false
    var handler: ((Buffer)->Void)?
    func addCompletedHandler(_ body: @escaping (Buffer)->Void) {
        precondition(!committed, "Metal forbids handlers after commit")
        handler = body
    }
    func commit() { precondition(handler != nil); committed = true }
    func complete() { precondition(committed); handler?(self) }
}
final class Queue {
    var buffers: [Buffer] = []
    var fail = false
    func makeCommandBuffer() -> Buffer? {
        if fail { return nil }
        let b = Buffer(); buffers.append(b); return b
    }
}
final class Context { let commandQueue = Queue() }
final class Renderer {
    let context = Context()
    var frameCounter: UInt64 = 0
    private var completed: UInt64 = 0
    var lastCompletedFrame: UInt64 {
        get { completed }
        set { completed = max(completed, newValue) }
    }
'''
tail = r'''
}
func check() {
    let r = Renderer()
    r.drainGPUWithoutBlocking()
    precondition(r.context.commandQueue.buffers.isEmpty)
    r.frameCounter = 3
    r.drainGPUWithoutBlocking()
    let old = r.context.commandQueue.buffers[0]
    precondition(old.committed && r.lastCompletedFrame == 0)
    // Resume and submit new work before the old stop completion is delivered.
    r.frameCounter = 6
    old.complete()
    precondition(r.lastCompletedFrame == 3, "old drain must not free new in-flight resources")
    r.drainGPUWithoutBlocking()
    let newer = r.context.commandQueue.buffers[1]
    newer.complete(); old.complete()
    precondition(r.lastCompletedFrame == 6, "completion watermark never regresses")
    r.drainGPUWithoutBlocking()
    precondition(r.context.commandQueue.buffers.count == 2)
    r.frameCounter = 7; r.context.commandQueue.fail = true
    r.drainGPUWithoutBlocking()
    precondition(r.lastCompletedFrame == 6)
    r.context.commandQueue.fail = false
    r.drainGPUWithoutBlocking()
    r.context.commandQueue.buffers.last!.complete()
    precondition(r.lastCompletedFrame == 7)
    // Deallocation before completion must not retain or dereference the owner.
    var doomed: Renderer? = Renderer(); weak var weakOwner = doomed
    doomed!.frameCounter = 1; doomed!.drainGPUWithoutBlocking()
    let orphan = doomed!.context.commandQueue.buffers[0]
    doomed = nil; precondition(weakOwner == nil); orphan.complete()
}
for _ in 0..<1000 { check() }
print("PASS production GPU drain: 1000 stop/start, delayed/reordered callbacks, allocation failure and owner deallocation scenarios")
'''
swift = shutil.which('swift')
if not swift:
    if '--require-swift' in sys.argv: raise SystemExit('Swift required but unavailable')
    print('SKIP production Swift execution: Swift unavailable on this host'); raise SystemExit(0)
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)/'main.swift'
    for method in methods:
        p.write_text(header+method+tail)
        subprocess.run([swift, str(p)], check=True)
    # Old register-after-commit is rejected by the exact same fake GPU.
    old = methods[0].replace('        flushBuffer.commit()', '')
    old = old.replace('        flushBuffer.addCompletedHandler', '        flushBuffer.commit()\n        flushBuffer.addCompletedHandler')
    p.write_text(header+old+tail)
    bad = subprocess.run([swift, str(p)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert bad.returncode != 0, 'negative control failed to catch original Metal violation'
    assert b'Precondition failed' in bad.stderr
print('PASS negative control reproduces original post-commit registration failure')
