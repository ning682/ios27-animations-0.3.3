import UIKit
import QuartzCore

extension Bundle {
    static let I27TBmodule: Bundle = {
        I27TBresourceBundle ?? .main
    }()
    static let I27TBresourceBundle: Bundle? = {
        guard let path = I27TBTabResourceBundlePath() else { return nil }
        return Bundle(path: path)
    }()
    static let I27TBhasTabMetalResources = I27TBresourceBundle?.url(forResource: "default", withExtension: "metallib") != nil
}

private struct I27TBTabData: Equatable {
    let identity: ObjectIdentifier
    let title: String?
    let icon: UIImage?
    let selectedIcon: UIImage?
    let accessibility: String?
    let badge: String?
    let badgeColor: UIColor?
    let enabled: Bool

    @MainActor init(_ item: UITabBarItem, _ control: UIView, selected: Bool, previous: I27TBTabData?) {
        identity = ObjectIdentifier(item)
        // Keep only metadata from this exact item if UIKit is rebuilding its button.
        let native = I27TBTabPresentation.title(item.title) ?? I27TBTabPresentation.title(I27TBSystemTabButtonTitle(control, item.badgeValue))
        title = native ?? previous?.title ?? I27TBTabPresentation.shortLabel(item.accessibilityLabel)
            ?? I27TBTabPresentation.shortLabel((control as? UIControl)?.accessibilityLabel)
        let rendered = item.image != nil && item.selectedImage != nil ? nil : I27TBSystemTabButtonImage(control)
        icon = item.image ?? (selected ? nil : rendered) ?? previous?.icon
            ?? (rendered ?? item.selectedImage)?.withRenderingMode(.alwaysTemplate)
        selectedIcon = item.selectedImage ?? (selected ? rendered : nil) ?? previous?.selectedIcon
        accessibility = item.accessibilityLabel ?? (control as? UIControl)?.accessibilityLabel
        badge = item.badgeValue
        badgeColor = item.badgeColor
        enabled = item.isEnabled && I27TBSystemTabControlEnabled(control)
    }

    func makeItem() -> I27TBTheseusTabBarItem {
        var item = I27TBTheseusTabBarItem(icon: icon, selectedIcon: selectedIcon, title: title)
        item.ngLabel = accessibility
        item.ngBadge = badge
        item.ngBadgeColor = badgeColor
        item.ngEnabled = enabled
        return item
    }
}

@MainActor private final class I27TBSystemTabsPresentationTicker: NSObject {
    weak var state: I27TBSystemTabsState?
    @objc func step() { state?.syncPresentation() }
}

@MainActor private final class I27TBSystemTabsState {
    weak var native: UITabBar?
    let glass = I27TBTheseusTabBar(frame: .zero)
    let nativeMask = CALayer()
    // Snapshot exactly once, before this state ever claims the native layer.
    private let originalNativeMask: CALayer?
    private var isDetached = false
    private var fallbackWork: DispatchWorkItem?
    private var activationWork: DispatchWorkItem?
    var data: [I27TBTabData] = []
    var timer: Timer?
    var scrollSample: [ObjectIdentifier: CGPoint] = [:]
    var activationPending = false
    var refreshTick = 0
    private(set) var isPresented = false
    private var metalPresented = false
    private var generation: UInt64 = 0
    private var presentationLink: CADisplayLink?
    private var presentationTicker: I27TBSystemTabsPresentationTicker?
    private var lastSyncFrame: CGRect = .null

    init(_ bar: UITabBar) {
        native = bar
        originalNativeMask = bar.layer.mask
        nativeMask.backgroundColor = UIColor.clear.cgColor
        glass.autoresizingMask = []
        glass.barHeight = 63
        glass.ngUseHostPosition = true
        glass.ngActivateNative = { [weak self] index in self?.activate(index) }
    }

    deinit {
        timer?.invalidate()
        presentationLink?.invalidate()
        fallbackWork?.cancel()
        activationWork?.cancel()
    }

    private func canUpdate() -> Bool {
        !isDetached && Thread.isMainThread && !I27TBSystemTabIsCapturing() && I27TBIsEnabled()
    }

    func hasExpectedMask(_ bar: UITabBar) -> Bool {
        isPresented ? bar.layer.mask === nativeMask : bar.layer.mask === originalNativeMask
    }

    private func maintainsOwnership(of bar: UITabBar) -> Bool {
        guard canUpdate() else { return false }
        // This also covers ownership changing DURING an interrupted first mount.
        if !hasExpectedMask(bar) {
            I27TBSystemTabsBridge.relinquish(bar)
            return false
        }
        return true
    }

    /// UIKit animates pushes and pops on the bar's presentation layer while the
    /// model frame is already final. Following it per frame keeps the replacement
    /// bar glued to the real bar instead of hanging behind or flashing into view.
    private func startPresentationTracking() {
        guard canUpdate(), presentationLink == nil else { return }
        let ticker = I27TBSystemTabsPresentationTicker()
        ticker.state = self
        let link = CADisplayLink(target: ticker, selector: Selector("step"))
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        presentationTicker = ticker
        presentationLink = link
    }

    private func stopPresentationTracking() {
        presentationLink?.invalidate()
        presentationLink = nil
        presentationTicker = nil
        lastSyncFrame = .null
    }

    fileprivate func syncPresentation() {
        guard canUpdate() else { return }
        guard let bar = native, maintainsOwnership(of: bar), let parent = bar.superview, glass.superview === parent,
              let win = bar.window else {
            stopPresentationTracking()
            glass.isHidden = true
            return
        }
        let model = bar.layer
        let presentation = model.presentation()
        let origin = presentation?.frame.origin ?? model.frame.origin
        let opacity = CGFloat(presentation?.opacity ?? model.opacity)
        let target = glass.ngHostFrame.offsetBy(dx: origin.x - model.frame.minX,
                                                dy: origin.y - model.frame.minY)
        let targetInWindow = parent.convert(target, to: win)
        let hidden = bar.isHidden || bar.isCustomizing || opacity <= 0.005 || !win.bounds.intersects(targetInWindow)
        if glass.isHidden != hidden { glass.isHidden = hidden }
        if !hidden {
            if glass.alpha != opacity { glass.alpha = opacity }
            if lastSyncFrame != target {
                glass.frame = target
                lastSyncFrame = target
            }
        }
        if nativeMask.frame != bar.bounds { nativeMask.frame = bar.bounds }
    }

    func attach(to bar: UITabBar, in parent: UIView, at frame: CGRect) {
        guard canUpdate(), !isPresented, bar.layer.mask === originalNativeMask else { return }
        generation &+= 1
        let mount = generation
        glass.ngExcludedBar = bar
        glass.ngApplyHostFrame(frame)
        glass.ngPrepareReplacement()
        guard canUpdate(), bar.layer.mask === originalNativeMask else { return }
        glass.ngGlassDidPresent = { [weak self] in
            guard let self, self.canUpdate(), self.generation == mount else { return }
            self.metalPresented = true
            self.glass.ngGlassDidPresent = nil
            I27TBSystemTabNote("replacement-metal-ready", self.native)
        }
        UIView.performWithoutAnimation {
            guard canUpdate(), bar.layer.mask === originalNativeMask else { return }
            parent.insertSubview(glass, aboveSubview: bar)
            reveal(in: bar)
        }
        guard canUpdate(), isPresented, glass.superview === parent else {
            if !I27TBSystemTabIsCapturing() { glass.removeFromSuperview() }
            return
        }
        timer = Timer(timeInterval: 1.0 / 12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.canUpdate(), self.generation == mount,
                      let bar = self.native, !self.glass.ngHostIsInteracting else { return }
                I27TBSystemTabsBridge.update(bar)
            }
        }
        if let timer {
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
        }
        startPresentationTracking()
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.canUpdate(), self.generation == mount, !self.metalPresented else { return }
            I27TBSystemTabNote("replacement-using-own-material", self.native)
            // Preserve 0.5's material fallback; never switch renderers on timeout.
            self.fallbackWork = nil
        }
        fallbackWork = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: fallback)
    }

    func reveal(in bar: UITabBar) {
        guard canUpdate(), !isPresented, bar.layer.mask === originalNativeMask else { return }
        isPresented = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        nativeMask.frame = bar.bounds
        bar.layer.mask = nativeMask
        glass.alpha = 1
        CATransaction.commit()
        glass.isUserInteractionEnabled = true
        glass.accessibilityElementsHidden = false
    }

    private func syncAppearance(from bar: UITabBar) {
        guard canUpdate() else { return }
        // A transient mismatch of inherited traits is not a native override.
        let style = bar.overrideUserInterfaceStyle
        if glass.overrideUserInterfaceStyle != style { glass.overrideUserInterfaceStyle = style }
    }

    func preserveReplacement(_ bar: UITabBar) {
        guard maintainsOwnership(of: bar), isPresented, glass.superview != nil else { return }
        syncAppearance(from: bar)
        if let parent = bar.superview, glass.superview === parent,
           let originalIndex = parent.subviews.firstIndex(where: { $0 === bar }),
           let replacementIndex = parent.subviews.firstIndex(where: { $0 === glass }),
           replacementIndex <= originalIndex {
            parent.insertSubview(glass, aboveSubview: bar)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        nativeMask.frame = bar.bounds
        let presentedAlpha = CGFloat(bar.layer.presentation()?.opacity ?? Float(bar.alpha))
        glass.isHidden = bar.isHidden || bar.isCustomizing || presentedAlpha <= 0.005
        glass.alpha = presentedAlpha
        CATransaction.commit()
        glass.isUserInteractionEnabled = !glass.isHidden && bar.isUserInteractionEnabled
        if bar.window != nil { startPresentationTracking() } else { stopPresentationTracking() }
    }

    func suspend() {
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        stopPresentationTracking()
        glass.isHidden = true
        glass.isUserInteractionEnabled = false
    }

    private func stopOwnedRendering() {
        // Only this state's subtree: never pause native/other-module surfaces.
        var queue: [UIView] = [glass]
        var cursor = 0
        while cursor < queue.count, cursor < 4096 {
            let view = queue[cursor]
            cursor += 1
            view.layer.removeAllAnimations()
            for gesture in view.gestureRecognizers ?? [] { gesture.isEnabled = false }
            if let surface = view as? I27TBTheseusView {
                surface.continuousUpdate = false
                surface.pauseRendering()
            }
            for child in view.subviews.prefix(128) {
                guard queue.count < 4096 else { break }
                queue.append(child)
            }
        }
    }

    func detach() {
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        guard !isDetached else { return }
        isDetached = true
        generation &+= 1
        isPresented = false
        metalPresented = false
        activationPending = false
        fallbackWork?.cancel()
        fallbackWork = nil
        activationWork?.cancel()
        activationWork = nil
        timer?.invalidate()
        timer = nil
        stopPresentationTracking()
        glass.ngGlassDidPresent = nil
        glass.ngActivateNative = nil
        glass.isUserInteractionEnabled = false
        glass.accessibilityElementsHidden = true
        glass.isHidden = true
        stopOwnedRendering()
        if let bar = native, bar.layer.mask === nativeMask {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bar.layer.mask = originalNativeMask
            CATransaction.commit()
        }
        // Removing the owned subtree stops the original Metal surfaces' window links
        // and ends the hosted lens interaction; no upstream renderer is replaced.
        glass.removeFromSuperview()
        glass.ngExcludedBar = nil
        data.removeAll()
        scrollSample.removeAll()
    }

    func apply(_ tabs: [I27TBTabData], index: Int, bar: UITabBar, frame: CGRect) {
        guard maintainsOwnership(of: bar) else { return }
        // Do not write geometry during Theseus's press / stretch transform.
        if glass.ngHostFrame != frame { glass.ngApplyHostFrame(frame) }
        if nativeMask.frame != bar.bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            nativeMask.frame = bar.bounds
            CATransaction.commit()
        }
        if glass.effectiveUserInterfaceLayoutDirection != bar.effectiveUserInterfaceLayoutDirection {
            glass.semanticContentAttribute = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
        }
        syncAppearance(from: bar)
        if glass.selectedTintColor != bar.tintColor { glass.selectedTintColor = bar.tintColor }
        let unselected = bar.unselectedItemTintColor ?? I27TBTheseusTabBar.nativeUnselectedTint
        if glass.unselectedTintColor != unselected { glass.unselectedTintColor = unselected }
        if tabs != data {
            if data.map(\.identity) == tabs.map(\.identity) {
                glass.ngRefreshItems(tabs.map { $0.makeItem() }, changed: tabs.indices.filter { tabs[$0] != data[$0] })
            } else {
                glass.items = tabs.map { $0.makeItem() }
            }
            data = tabs
        }
        if !activationPending { glass.ngApplySelection(index) }
        // Sample while a scroll view behind the bar is moving. Update stable
        // content at a slower cadence (e.g. badges, asynchronously loaded cells).
        guard !glass.ngHostIsInteracting else { return }
        refreshTick = (refreshTick + 1) % 8
        let scroll = sampleScroll(in: bar)
        if scroll != scrollSample || refreshTick == 0 {
            scrollSample = scroll
            glass.invalidateBackground()
        }
    }

    private func sampleScroll(in bar: UITabBar) -> [ObjectIdentifier: CGPoint] {
        guard let win = bar.window, let root = win.rootViewController?.viewIfLoaded else { return [:] }
        let box = glass.convert(glass.bounds, to: win).insetBy(dx: -20, dy: -60)
        var queue: [UIView] = [root]
        var visited = 0
        var result: [ObjectIdentifier: CGPoint] = [:]
        while let view = queue.popLast(), visited < 128 {
            visited += 1
            guard view !== bar, view !== glass, !view.isHidden, view.alpha > 0.02,
                  view.convert(view.bounds, to: win).intersects(box) else { continue }
            if let scroll = view as? UIScrollView { result[ObjectIdentifier(scroll)] = scroll.contentOffset }
            queue.append(contentsOf: view.subviews.prefix(32))
        }
        return result
    }

    private func activate(_ index: Int) -> Int? {
        guard canUpdate(), let bar = native, maintainsOwnership(of: bar), isPresented,
              !activationPending, let items = bar.items, items.indices.contains(index),
              data.indices.contains(index),
              let buttons = I27TBSystemTabControls(bar, items.count), buttons.indices.contains(index),
              ObjectIdentifier(items[index]) == data[index].identity else { return nil }
        activationPending = true
        let mount = generation
        defer {
            let readback = DispatchWorkItem { [weak self] in
                guard let self, self.canUpdate(), self.generation == mount,
                      let bar = self.native else { return }
                self.activationWork = nil
                self.activationPending = false
                I27TBSystemTabsBridge.update(bar)
            }
            activationWork?.cancel()
            activationWork = readback
            DispatchQueue.main.async(execute: readback)
        }
        guard items[index].isEnabled, I27TBSystemTabControlEnabled(buttons[index]) else { return nil }
        guard I27TBActivateSystemTabControl(bar, buttons[index], index) else {
            I27TBSystemTabNote("native-action-rejected", bar)
            return nil
        }
        let selected = I27TBSystemTabSelectedIndex(bar, buttons)
        return selected >= 0 ? selected : index
    }
}

@MainActor private final class I27TBSystemTabsMountRetry {
    weak var bar: UITabBar?
    let deadline = ProcessInfo.processInfo.systemUptime + 6.0
    var attempts = 0
    var work: DispatchWorkItem?

    init(_ bar: UITabBar) { self.bar = bar }
    deinit { work?.cancel() }
}

@MainActor @objc(I27TBSystemTabsBridge) final class I27TBSystemTabsBridge: NSObject {
    // Independent of SystemTabsState: a failed FIRST mount has no refresh timer.
    private static let pendingMounts = NSMapTable<UITabBar, I27TBSystemTabsMountRetry>.weakToStrongObjects()
    private static let states = NSMapTable<UITabBar, I27TBSystemTabsState>.weakToStrongObjects()
    private static let observed = NSHashTable<UITabBar>.weakObjects()
    private static let relinquished = NSHashTable<UITabBar>.weakObjects()
    private static var refreshGeneration: UInt64 = 0
    private static let lifecycle: [NSObjectProtocol] = [UIApplication.didBecomeActiveNotification,
        UIApplication.didEnterBackgroundNotification, UIApplication.protectedDataDidBecomeAvailableNotification,
        UIAccessibility.voiceOverStatusDidChangeNotification,
        UIAccessibility.reduceTransparencyStatusDidChangeNotification].map { name in
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
            // Foundation delivers this observer on .main; preserve actor isolation
            // even with Swift 6's @Sendable notification closure checking.
            MainActor.assumeIsolated {
                let generation = refreshGeneration
                DispatchQueue.main.async {
                    guard generation == refreshGeneration, I27TBIsEnabled() else { return }
                    guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
                    for bar in observed.allObjects.prefix(128) { update(bar) }
                }
            }
        }
    }

    private static func cancelMountRetry(_ bar: UITabBar) {
        let retry = pendingMounts.object(forKey: bar)
        pendingMounts.removeObject(forKey: bar)
        retry?.work?.cancel()
        retry?.work = nil
    }

    private static func cancelAllMountRetries() {
        let retries = pendingMounts.objectEnumerator()?.allObjects as? [I27TBSystemTabsMountRetry] ?? []
        pendingMounts.removeAllObjects()
        for retry in retries { retry.work?.cancel(); retry.work = nil }
    }

    private static func requestMountRetry(_ bar: UITabBar) {
        guard pendingMounts.object(forKey: bar) == nil, pendingMounts.count < 16 else { return }
        let retry = I27TBSystemTabsMountRetry(bar)
        pendingMounts.setObject(retry, forKey: bar)
        I27TBSystemTabNote("first-mount-retry-start", bar)
        scheduleMountRetry(retry)
    }

    private static func scheduleMountRetry(_ retry: I27TBSystemTabsMountRetry) {
        guard let bar = retry.bar, pendingMounts.object(forKey: bar) === retry else { return }
        guard retry.attempts < 32, ProcessInfo.processInfo.systemUptime < retry.deadline else {
            I27TBSystemTabNote("first-mount-retry-exhausted", bar)
            cancelMountRetry(bar)
            return
        }
        let delays = [0.05, 0.10, 0.20, 0.35, 0.50]
        let delay = delays[min(retry.attempts, delays.count - 1)]
        let work = DispatchWorkItem { [weak retry] in
            MainActor.assumeIsolated {
                guard let retry, let bar = retry.bar,
                      pendingMounts.object(forKey: bar) === retry else { return }
                retry.work = nil
                guard retry.attempts < 32, ProcessInfo.processInfo.systemUptime < retry.deadline else {
                    I27TBSystemTabNote("first-mount-retry-exhausted", bar)
                    cancelMountRetry(bar)
                    return
                }
                guard I27TBIsEnabled(), !relinquished.contains(bar),
                      UIApplication.shared.applicationState != .background,
                      bar.window != nil, bar.superview != nil,
                      !bar.isHidden, !bar.isCustomizing else {
                    cancelMountRetry(bar)
                    return
                }
                guard !I27TBSystemTabIsCapturing() else {
                    cancelMountRetry(bar)
                    I27TBDeferUntilCaptureEnds()
                    return
                }
                retry.attempts += 1
                // Re-evaluate final UIKit layout; do not force layout from inside
                // its own hook, and do not restart this attempt's deadline.
                update(bar, allowMountRetry: false)
                guard pendingMounts.object(forKey: bar) === retry else { return }
                if states.object(forKey: bar)?.isPresented == true {
                    I27TBSystemTabNote("first-mount-retry-ready", bar)
                    cancelMountRetry(bar)
                } else {
                    scheduleMountRetry(retry)
                }
            }
        }
        retry.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @objc(suspend:) static func suspend(_ bar: UITabBar) {
        guard Thread.isMainThread else { return }
        cancelMountRetry(bar)
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        states.object(forKey: bar)?.suspend()
    }

    @objc(detach:) static func detach(_ bar: UITabBar) {
        guard Thread.isMainThread else { return }
        cancelMountRetry(bar)
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        let state = states.object(forKey: bar)
        states.removeObject(forKey: bar)
        state?.detach()
    }

    fileprivate static func relinquish(_ bar: UITabBar) {
        relinquished.add(bar)
        detach(bar)
    }

    @objc static func detachAll() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { detachAll() }
            return
        }
        cancelAllMountRetries()
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        refreshGeneration &+= 1
        let owned = states.objectEnumerator()?.allObjects as? [I27TBSystemTabsState] ?? []
        // Clear before callbacks from didMoveToWindow can reenter the bridge.
        states.removeAllObjects()
        observed.removeAllObjects()
        relinquished.removeAllObjects()
        for state in owned { state.detach() }
    }

    // Called directly by ObjC after enable, not dependent on a future layout.
    @objc static func refreshVisible() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { refreshVisible() }
            return
        }
        guard I27TBIsEnabled() else { detachAll(); return }
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        let generation = refreshGeneration
        let app = UIApplication.shared
        guard app.applicationState != .background else { return }
        let maxScenes = 16, maxCandidates = 128, maxWindows = 32
        let maxNodes = 4096, maxDepth = 48, maxChildren = 128
        var windows: [UIWindow] = []
        var seen = Set<ObjectIdentifier>()
        var candidates = 0
        func append(_ window: UIWindow) {
            guard windows.count < maxWindows, !window.isHidden, window.alpha > 0.01,
                  window.traitCollection.userInterfaceIdiom == .phone,
                  seen.insert(ObjectIdentifier(window)).inserted else { return }
            windows.append(window)
        }
        for scene in app.connectedScenes.prefix(maxScenes) {
            guard let scene = scene as? UIWindowScene,
                  scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive else { continue }
            for window in scene.windows.prefix(maxCandidates) {
                guard candidates < maxCandidates, windows.count < maxWindows else { break }
                candidates += 1
                append(window)
            }
        }
        // UIKit's legacy list is a separate bounded fallback for non-scene apps.
        for window in app.windows.prefix(maxCandidates) {
            guard windows.count < maxWindows else { break }
            append(window)
        }
        var queue = windows.map { ($0 as UIView, 0) }
        var cursor = 0
        while cursor < queue.count, cursor < maxNodes {
            guard generation == refreshGeneration, I27TBIsEnabled() else { return }
            guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
            let (view, depth) = queue[cursor]
            cursor += 1
            guard view.window != nil, !view.isHidden, !view.layer.isHidden, view.alpha > 0.01,
                  !(view is I27TBTheseusTabBar) else { continue }
            if let bar = view as? UITabBar {
                update(bar)
                continue
            }
            guard depth < maxDepth else { continue }
            for child in view.subviews.prefix(maxChildren) {
                guard queue.count < maxNodes else { break }
                queue.append((child, depth + 1))
            }
        }
    }

    private static func layoutFrame(for bar: UITabBar, in win: UIWindow, parent: UIView) -> CGRect? {
        let box = bar.convert(bar.bounds, to: win)
        let visibleBottom = win.bounds.maxY
        guard win.traitCollection.userInterfaceIdiom == .phone,
              box.width.isFinite, box.height.isFinite, box.minX.isFinite, box.minY.isFinite,
              box.width >= 260, box.width >= win.bounds.width * 0.90,
              box.height >= 40, box.height <= 112,
              box.intersects(win.bounds), abs(box.maxY - visibleBottom) <= 12 else { return nil }
        let y = min(box.maxY, visibleBottom) - win.safeAreaInsets.bottom + 5 - 63
        let rect = CGRect(x: box.minX + 14, y: y, width: box.width - 28, height: 63)
        let result = parent.convert(rect, from: win)
        return result.width > 0 && result.height > 0 ? result : nil
    }

    @objc(update:) static func update(_ bar: UITabBar) {
        update(bar, allowMountRetry: true)
    }

    private static func update(_ bar: UITabBar, allowMountRetry: Bool) {
        guard Thread.isMainThread else { return }
        guard I27TBIsEnabled() else { detachAll(); return }
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        guard !relinquished.contains(bar) else { cancelMountRetry(bar); return }
        observed.add(bar)
        _ = lifecycle
        let previous = states.object(forKey: bar)
        if let previous, !previous.hasExpectedMask(bar) {
            relinquish(bar)
            return
        }
        if previous?.glass.ngHostIsInteracting == true {
            previous?.preserveReplacement(bar)
            return
        }
        guard let win = bar.window, let parent = bar.superview else {
            cancelMountRetry(bar)
            previous?.suspend(); return
        }
        if let previous, previous.isPresented, previous.glass.superview !== parent {
            previous.glass.removeFromSuperview()
            parent.insertSubview(previous.glass, aboveSubview: bar)
        }
        previous?.preserveReplacement(bar)
        guard I27TBIsEnabled() else { detachAll(); return }
        // Native selection can synchronously trigger layout. Reassert the mask,
        // but leave content/selection work to the already queued readback.
        if previous?.activationPending == true { return }
        // These conditions suppress updates, not the claimed replacement. Model
        // or presentation alpha during a tab transition never restores native UI.
        guard UIApplication.shared.applicationState != .background,
              !bar.isHidden, !bar.isCustomizing else { cancelMountRetry(bar); return }
        guard previous?.isPresented == true || (!UIAccessibility.isVoiceOverRunning && !UIAccessibility.isReduceTransparencyEnabled) else {
            cancelMountRetry(bar); return
        }
        // Register BEFORE readiness gates. Neither incomplete geometry/buttons nor
        // selection/content metadata can strand an unmounted bar without a timer.
        if previous?.isPresented == true {
            cancelMountRetry(bar)
        } else if allowMountRetry {
            requestMountRetry(bar)
        }
        guard bar.isUserInteractionEnabled else { return }
        guard let frame = layoutFrame(for: bar, in: win, parent: parent) else {
            I27TBSystemTabNote("geometry-update-deferred", bar); return
        }
        guard let items = bar.items, let buttons = I27TBSystemTabControls(bar, items.count) else {
            I27TBSystemTabNote("native-buttons-update-deferred", bar); return
        }
        var index = I27TBSystemTabSelectedIndex(bar, buttons)
        if index < 0 || index >= items.count, let selected = bar.selectedItem,
           let found = items.firstIndex(where: { $0 === selected }) {
            index = found
        }
        if index < 0 || index >= items.count {
            I27TBSystemTabNote("selected-item-update-deferred", bar); return
        }
        if !I27TBSystemTabControlSelected(buttons[index]) { I27TBSystemTabNote("native-selected-mismatch", bar) }
        guard previous != nil || Bundle.I27TBhasTabMetalResources else {
            I27TBSystemTabNote("resources-unavailable", bar); return
        }
        let oldData = previous?.data ?? []
        let tabs = items.indices.map { i in
            let item = items[i]
            return I27TBTabData(item, buttons[i], selected: i == index,
                           previous: oldData.first { $0.identity == ObjectIdentifier(item) }
                               ?? (oldData.indices.contains(i) ? oldData[i] : nil))
        }
        guard tabs.allSatisfy({ $0.title != nil || $0.icon != nil || $0.selectedIcon != nil }) else {
            I27TBSystemTabNote("tab-content-update-deferred", bar); return
        }
        let state: I27TBSystemTabsState
        if let previous, previous.isPresented, previous.glass.superview === parent {
            state = previous
        } else {
            // A state allocation is NOT a successful mount. A capture or ownership
            // change may have interrupted attach before it claimed native UI.
            states.removeObject(forKey: bar)
            previous?.detach()
            state = I27TBSystemTabsState(bar)
            guard I27TBIsEnabled(), !I27TBSystemTabIsCapturing() else { return }
            states.setObject(state, forKey: bar)
            state.glass.selectedIndex = index
            state.glass.preferredItemWidth = 66
            state.glass.ngHostFrame = frame
            state.apply(tabs, index: index, bar: bar, frame: frame)
            state.attach(to: bar, in: parent, at: frame)
            if state.isPresented {
                if pendingMounts.object(forKey: bar) != nil { I27TBSystemTabNote("first-mount-retry-ready", bar) }
                cancelMountRetry(bar)
            }
            return
        }
        state.apply(tabs, index: index, bar: bar, frame: frame)
    }

    @objc(usesOverlay:) static func usesOverlay(_ bar: UITabBar) -> Bool {
        guard Thread.isMainThread, I27TBIsEnabled(), !I27TBSystemTabIsCapturing(),
              let state = states.object(forKey: bar), state.isPresented else { return false }
        return state.glass.superview != nil && !state.glass.isHidden &&
            state.glass.isUserInteractionEnabled && bar.layer.mask === state.nativeMask
    }
}
