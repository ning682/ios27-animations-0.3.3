// Real production update/attach/scheduler with view stand-ins; no Metal involved.
var mountChecks = 0
func require(_ value: @autoclosure () -> Bool, _ label: String) {
    mountChecks += 1
    if !value() { print("FAIL \(label)"); fflush(stdout); exit(21) }
}
func drain(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
final class MountFixture {
    let win = UIWindow(), parent = UIView(), bar = UITabBar()
    let items = (0..<3).map { _ in UITabBarItem() }
    init() {
        win.window = win;win.bounds = CGRect(x:0,y:0,width:430,height:932)
        parent.window=win;bar.window=win;bar.superview=parent;parent.subviews=[bar]
        bar.frame=CGRect(x:0,y:849,width:430,height:83)
        bar.bounds=CGRect(x:0,y:0,width:430,height:83)
        for (i,item) in items.enumerated() { item.title="Tab\(i)" }
        bar.items=items;bar.selectedItem=items[1]
        bar.controls=(0..<3).map{ _ in UIControl() }
    }
    var mounted: Bool { SystemTabsBridge.usesOverlay(bar) }
}
func clean() {
    testEnabled=true;testCapturing=false;testPrepareHook=nil;testNotes.removeAll()
    UIApplication.shared.applicationState = .active
    SystemTabsBridge.detachAll()
    require(SystemTabsBridge.pendingMounts.count==0,"clean pending work")
}
clean()
do {
    let f=MountFixture();let original=CALayer();f.bar.layer.mask=original
    f.bar.frame.origin.y=700
    SystemTabsBridge.update(f.bar)
    require(!f.mounted && f.bar.layer.mask === original,"incomplete geometry leaves native mask untouched")
    require(SystemTabsBridge.pendingMounts.count==1 || CommandLine.arguments.last=="negative","first mount has independent retry before state exists")
    f.bar.frame.origin.y=849
    drain(0.30) // No update/click/layout call after readiness changes.
    if CommandLine.arguments.last=="negative" {
        require(!f.mounted,"negative control stays native")
        print("NEGATIVE_CONTROL_MISSING_AUTOMOUNT");fflush(stdout);exit(77)
    }
    require(f.mounted && f.bar.layer.mask !== original,"delayed geometry auto mounts without tap")
    require(SystemTabsBridge.pendingMounts.count==0,"successful attach cancels pending work")
    SystemTabsBridge.detachAll()
    require(f.bar.layer.mask === original,"normal teardown restores exact original mask")
}
for missing in ["buttons","selection","content","interaction"] {
    clean();let f=MountFixture()
    if missing=="buttons" { f.bar.controls=nil }
    if missing=="selection" { f.bar.selectedItem=nil }
    if missing=="content" { f.items[2].title=nil }
    if missing=="interaction" { f.bar.isUserInteractionEnabled=false }
    SystemTabsBridge.update(f.bar)
    require(!f.mounted && f.bar.layer.mask==nil,"\(missing) not ready: no native mutation")
    require(SystemTabsBridge.pendingMounts.count==1,"\(missing) independently scheduled")
    if missing=="buttons" { f.bar.controls=(0..<3).map{ _ in UIControl() } }
    if missing=="selection" { f.bar.selectedItem=f.items[1] }
    if missing=="content" { f.items[2].title="Ready" }
    if missing=="interaction" { f.bar.isUserInteractionEnabled=true }
    drain(0.30)
    require(f.mounted,"\(missing) becomes ready: auto mount, no user action")
    require(SystemTabsBridge.pendingMounts.count==0,"\(missing) no leftover first-mount work")
}
clean()
do {
    let a=MountFixture(),b=MountFixture();a.bar.controls=nil;b.bar.selectedItem=nil
    SystemTabsBridge.update(a.bar);SystemTabsBridge.update(b.bar)
    require(SystemTabsBridge.pendingMounts.count==2,"per-bar retries independent")
    a.bar.controls=(0..<3).map{ _ in UIControl() };drain(0.20)
    require(a.mounted && !b.mounted && SystemTabsBridge.pendingMounts.count==1,"one success does not cancel other bar")
    b.bar.selectedItem=b.items[0];drain(0.60)
    require(b.mounted && SystemTabsBridge.pendingMounts.count==0,"second bar independently mounts")
}
for interruption in ["hidden","background","window","disabled","capture"] {
    clean();let f=MountFixture();f.bar.controls=nil;SystemTabsBridge.update(f.bar)
    f.bar.controls=(0..<3).map{ _ in UIControl() }
    if interruption=="hidden" { f.bar.isHidden=true }
    if interruption=="background" { UIApplication.shared.applicationState = .background }
    if interruption=="window" { f.bar.window=nil }
    if interruption=="disabled" { testEnabled=false;SystemTabsBridge.detachAll() }
    if interruption=="capture" { testCapturing=true }
    drain(0.30)
    require(!f.mounted && f.bar.layer.mask==nil,"\(interruption) blocks mount and preserves native UI")
    require(SystemTabsBridge.pendingMounts.count==0,"\(interruption) cancels pending work")
    testEnabled=true;testCapturing=false;f.bar.isHidden=false;f.bar.window=f.win
    UIApplication.shared.applicationState = .active
    SystemTabsBridge.update(f.bar) // actual lifecycle/capture-reconcile entry, not a tap.
    require(f.mounted,"\(interruption) can restart from a genuine lifecycle event")
}
clean()
do {
    let f=MountFixture()
    testPrepareHook = { testPrepareHook=nil;testCapturing=true }
    SystemTabsBridge.update(f.bar)
    require(f.bar.layer.mask==nil && !f.mounted,"capture interrupts attach before mask claimed")
    testCapturing=false
    drain(0.30)
    require(f.mounted,"half-created state must retry attach, not assume it is already mounted")
    let foreign=CALayer();f.bar.layer.mask=foreign
    SystemTabsBridge.update(f.bar);drain(0.20)
    require(!f.mounted && f.bar.layer.mask === foreign,"foreign replacement is never overwritten")
    require(SystemTabsBridge.pendingMounts.count==0,"foreign owner cancels pending work")
    SystemTabsBridge.update(f.bar);require(f.bar.layer.mask === foreign && !f.mounted,"relinquished bar not reclaimed")
}
clean()
do {
    let f=MountFixture();let foreign=CALayer()
    testPrepareHook = { testPrepareHook=nil;f.bar.layer.mask=foreign }
    SystemTabsBridge.update(f.bar)
    require(f.bar.layer.mask === foreign && !f.mounted,"foreign mask can interrupt first attach")
    drain(0.30)
    require(f.bar.layer.mask === foreign && !f.mounted && SystemTabsBridge.pendingMounts.count==0,"half-initialized retry relinquishes instead of snapshotting foreign mask")
}
for accessibility in ["voiceover","reduce-transparency"] {
    clean();let f=MountFixture()
    testPrepareHook = { testPrepareHook=nil;testCapturing=true }
    SystemTabsBridge.update(f.bar);testCapturing=false
    if accessibility=="voiceover" { UIAccessibility.isVoiceOverRunning=true }
    else { UIAccessibility.isReduceTransparencyEnabled=true }
    drain(0.30)
    require(!f.mounted && f.bar.layer.mask==nil && SystemTabsBridge.pendingMounts.count==0,"half-created state does not bypass first-mount accessibility gate")
    UIAccessibility.isVoiceOverRunning=false;UIAccessibility.isReduceTransparencyEnabled=false
}
clean()
do {
    let f=MountFixture();f.bar.controls=nil
    SystemTabsBridge.update(f.bar)
    let retry=SystemTabsBridge.pendingMounts.object(forKey:f.bar)!
    let deadline=retry.deadline
    for _ in 0..<60 { SystemTabsBridge.update(f.bar) }
    require(SystemTabsBridge.pendingMounts.count==1 && SystemTabsBridge.pendingMounts.object(forKey:f.bar) === retry,"repeated native layouts coalesce")
    require(retry.deadline==deadline,"native repeated events do not extend pending deadline")
    drain(7.5)
    require(!f.mounted && SystemTabsBridge.pendingMounts.count==0,"permanently unready bar exhausts bounded retry")
    require(retry.attempts>0 && retry.attempts<=32 && testNotes.contains("first-mount-retry-exhausted"),"retry cap is real and logged")
    f.bar.controls=(0..<3).map{ _ in UIControl() };drain(0.65)
    require(!f.mounted,"expired callback must not resurrect mount or self-rearm")
    SystemTabsBridge.update(f.bar);require(f.mounted,"new real lifecycle event may restart after timeout")
}
clean()
print("PASS production Swift first-mount regressions checks=\(mountChecks), original 6s timing, no UIKit/Metal/device execution")
