import Foundation
import CoreGraphics
final class UIView {}
final class Glass {
    var superview: UIView?
    var sourceView: UIView?
    func prefetchDrawableIfNeeded() {}
}
final class Layer {
    var frame = CGRect(x: 2, y: 2, width: 37, height: 24)
    func removeAllAnimations() {}
}
struct Motion { var position: CGFloat = 2; var target: CGFloat = 2; var drivesStretch = true }
var testTime: TimeInterval = 1
func CACurrentMediaTime() -> TimeInterval { testTime }
// The following four methods are extracted unchanged from the production
// component. This harness verifies control flow, not UIKit rendering.
final class Fixture {
    var qqCaptureSourceProvider: (() -> UIView?)?
    var qqOwnerIsCurrent: (() -> Bool)?
    var isPressing = false
    var latchedDuringPress = false
    var _isOn = false
    var visuallyOn = false
    var begins = 0, moves = 0, releases = 0, resets = 0
    var eventCount = 0
    var isEnabled = true, isolatesClockCapture = false, prefersReducedMotion = false
    var isLensVisible = false, pendingFlight = false
    var glassLink: Int?, trackColorLink: Int?, pendingThumbX: CGFloat?
    var pressBeginsAt: TimeInterval?, releaseAt: TimeInterval?, flightAt: TimeInterval?, flightStart: TimeInterval?
    var releaseGeneration = 0
    var pressStartX: CGFloat = 0, pressStartThumbX: CGFloat = 2, pressTargetX: CGFloat = 2
    var glassMotion = Motion()
    let thumbLayer = Layer()
    let theseusContainer = UIView(), theseusSourceView = UIView()
    var theseusView: Glass?
    var thumbMinX: CGFloat { 2 }; var thumbMaxX: CGFloat { 24 }
    static let pressDelay: TimeInterval = 0.02
    func traceClockInteraction(_ event: String) { begins += 1 }
    func teardownGlass() { resets += 1; theseusView = nil; isLensVisible = false; glassLink = nil }
    func updateThumbPosition(animated: Bool) { setThumbX(_isOn ? thumbMaxX : thumbMinX) }
    func updateTrackColor(animated: Bool) {}
    func setThumbX(_ x: CGFloat) { thumbLayer.frame.origin.x = x }
    func setupGlassIfNeeded() {
        if theseusView == nil {
            let glass = Glass(); glass.superview = theseusContainer; glass.sourceView = theseusSourceView
            theseusView = glass
        }
    }
    func startGlassLink() { glassLink = 1 }
    func showGlass() { setupGlassIfNeeded(); isLensVisible = true }
    func pressMoved(to point: CGPoint) { moves += 1; visuallyOn = point.x > 20 }
/* PRODUCTION_PRESS_BEGAN */
/* PRODUCTION_BEGIN_PRESS */
    func synchronizeNativeValue(_ value: Bool, force: Bool = false) {
        guard force || _isOn != value else { return }
        resets += 1; _isOn = value; visuallyOn = value; isPressing = false
    }
    func animateRelease(to value: Bool, cancelled: Bool) { releases += 1 }
/* PRODUCTION_QQ_METHODS */
}
let four = (0..<4).map { _ in Fixture() }
var valid = true
for control in four {
    control.qqCaptureSourceProvider = { UIView() }
    control.qqOwnerIsCurrent = { valid }
}
let target = four[3]
for index in 0..<100 {
    let old = target._isOn
    target.qqBeginNativeTouch(at: .zero)
    target.qqMoveNativeTouch(to: CGPoint(x: 40, y: 14))
    precondition(target._isOn == old, "observing touch must not change native logical value")
    let authoritativeNativeValue = index % 2 == 0
    target.qqEndNativeTouch(value: authoritativeNativeValue, cancelled: false)
    precondition(target._isOn == authoritativeNativeValue && !target.isPressing)
    precondition(target.eventCount == 0 && target.releases == index + 1)
    for other in four.prefix(3) {
        precondition(other.begins == 0 && other.releases == 0 && other.eventCount == 0 && !other._isOn)
    }
}
// Rejection/cancellation uses native value without applying another inversion.
target.qqBeginNativeTouch(at: .zero)
target.qqEndNativeTouch(value: false, cancelled: true)
precondition(!target._isOn && target.eventCount == 0)
let releases = target.releases
// Row identity/hiding invalidates only this visual, with no late release.
target.qqBeginNativeTouch(at: .zero); valid = false
target.qqEndNativeTouch(value: true, cancelled: false)
precondition(!target.isPressing && target.releases == releases && !target._isOn)
valid = true
// Default/Clock instances never opt in. QQ entry points are strict no-ops.
let unchanged = Fixture()
unchanged.qqOwnerIsCurrent = { true }
unchanged.qqBeginNativeTouch(at: .zero)
unchanged.qqMoveNativeTouch(to: CGPoint(x: 40, y: 14))
unchanged.qqEndNativeTouch(value: true, cancelled: false)
unchanged.qqCancelNativeVisual()
precondition(!unchanged._isOn && unchanged.begins == 0 && unchanged.moves == 0 && unchanged.releases == 0 && unchanged.resets == 0)
// Rapid re-press keeps the same already visible lens and its in-flight position,
// rather than calling the shared reuse teardown and jumping to the model endpoint.
let rapid = Fixture()
rapid.qqCaptureSourceProvider = { UIView() }; rapid.qqOwnerIsCurrent = { true }
rapid.setupGlassIfNeeded()
let lens = rapid.theseusView!
rapid.isLensVisible = true; rapid.glassLink = 1
rapid._isOn = true; rapid.setThumbX(rapid.thumbMaxX)
rapid.glassMotion.position = 11.25; rapid.glassMotion.target = rapid.thumbMaxX
rapid.pendingThumbX = rapid.thumbMaxX; rapid.pendingFlight = true
rapid.releaseAt = 2; rapid.flightAt = 2; rapid.flightStart = 0.8
let oldGeneration = rapid.releaseGeneration
rapid.qqBeginNativeTouch(at: CGPoint(x: 17, y: 14))
precondition(rapid.theseusView === lens && rapid.isLensVisible && rapid.resets == 0)
precondition(rapid.isPressing && rapid.pressStartThumbX == 11.25 && rapid.glassMotion.position == 11.25)
precondition(rapid.glassMotion.target == 11.25 && rapid.thumbLayer.frame.minX == 11.25)
precondition(!rapid.pendingFlight && rapid.pendingThumbX == nil && rapid.releaseAt == nil && rapid.flightAt == nil)
precondition(rapid.releaseGeneration > oldGeneration && rapid.eventCount == 0 && rapid._isOn)
// A tap before first reveal must not leave an old pending endpoint behind or
// postpone the original display-link reveal deadline on every re-press.
rapid.qqEndNativeTouch(value: false, cancelled: false)
rapid.isLensVisible = false; rapid.pressBeginsAt = 0.99; rapid.pendingFlight = true; rapid.pendingThumbX = 24
rapid.qqBeginNativeTouch(at: .zero)
precondition(rapid.theseusView === lens && rapid.pressBeginsAt == 0.99 && !rapid.pendingFlight && rapid.pendingThumbX == nil)
print("PASS exact QQ visual/press scheduling: rapid re-press lens identity and position continuity, pending first reveal, 100 native-value releases, four-control isolation, owner invalidation and default/Clock no-op (Swift stand-in; not UIKit)")
