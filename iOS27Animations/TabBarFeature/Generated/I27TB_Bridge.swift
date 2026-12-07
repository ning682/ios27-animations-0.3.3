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
    let isDark: Bool

    @MainActor init(_ item: UITabBarItem, _ control: UIView, in bar: UITabBar, index: Int, count: Int, selected: Bool, previous: I27TBTabData?) {
        identity = ObjectIdentifier(item)
        let dark = bar.traitCollection.userInterfaceStyle == .dark
        isDark = dark
        let prev = previous?.isDark == dark ? previous : nil
        // Keep only metadata from this exact item if UIKit is rebuilding its button.
        let native = I27TBTabPresentation.title(item.title) ?? I27TBTabPresentation.title(I27TBSystemTabButtonTitle(control, item.badgeValue))
        title = native ?? previous?.title ?? I27TBTabPresentation.shortLabel(item.accessibilityLabel)
            ?? I27TBTabPresentation.shortLabel((control as? UIControl)?.accessibilityLabel)
        let itemImage = I27TBSystemTabImageIsVisible(item.image) ? item.image : nil
        let itemSelectedImage = I27TBSystemTabImageIsVisible(item.selectedImage) ? item.selectedImage : nil
        let needsRendered = (selected && itemSelectedImage == nil) || (!selected && itemImage == nil)
        let rendered = needsRendered ? I27TBSystemTabBarIconForTab(bar, control, index, count) : nil
        icon = itemImage ?? (selected ? nil : rendered) ?? prev?.icon
            ?? (rendered ?? itemSelectedImage)?.withRenderingMode(.alwaysTemplate)
        selectedIcon = itemSelectedImage ?? (selected ? rendered : nil) ?? prev?.selectedIcon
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
    private var idlePresentationFrames = 0
    private var isBackgrounded = false
    private var lastPeriodicBounds: CGRect = .null
    private var lastPeriodicFrame: CGRect = .null
    private var lastPeriodicTransform: CGAffineTransform = .identity
    private var lastPeriodicHidden = false
    private var lastPeriodicAlpha: CGFloat = -1
    private var lastPeriodicCustomizing = false
    private var lastPeriodicUserInteraction = true
    private var lastPeriodicSelected: ObjectIdentifier?
    private var lastPeriodicTint: UIColor?
    private var lastPeriodicUnselectedTint: UIColor?
    private var lastPeriodicDark = false
    private var lastPeriodicItemSnapshot: [(id: ObjectIdentifier, title: String?, badge: String?, badgeColor: UIColor?, accessibility: String?, enabled: Bool, image: ObjectIdentifier?, selectedImage: ObjectIdentifier?)] = []

    init(_ bar: UITabBar) {
        native = bar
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

    private func hasActiveAnimation(on bar: UITabBar, upTo win: UIWindow) -> Bool {
        var layer: CALayer? = bar.layer
        var depth = 0
        while let current = layer, depth < 2 {
            if let keys = current.animationKeys(), !keys.isEmpty { return true }
            if current === win.layer { break }
            layer = current.superlayer
            depth += 1
        }
        return false
    }

    /// UIKit animates pushes and pops on the bar's presentation layer while the
    /// model frame is already final. Following it per frame keeps the replacement
    /// bar glued to the real bar instead of hanging behind or flashing into view.
    /// Automatically pauses once settled so idle pages and backgrounded apps do
    /// not run a 60 Hz display link.
    private func startPresentationTracking() {
        guard canUpdate(), !isBackgrounded, UIApplication.shared.applicationState != .background else { return }
        idlePresentationFrames = 0
        guard presentationLink == nil else { return }
        let ticker = I27TBSystemTabsPresentationTicker()
        ticker.state = self
        let link = CADisplayLink(target: ticker, selector: Selector("step"))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        } else {
            link.preferredFramesPerSecond = 60
        }
        link.add(to: .main, forMode: .common)
        presentationTicker = ticker
        presentationLink = link
    }

    private func stopPresentationTracking() {
        presentationLink?.invalidate()
        presentationLink = nil
        presentationTicker = nil
        lastSyncFrame = .null
        idlePresentationFrames = 0
    }

    func wakePresentation() {
        guard canUpdate(), isPresented, !isBackgrounded,
              UIApplication.shared.applicationState != .background else { return }
        syncPresentation()
        startPresentationTracking()
    }

    var isPresentationTrackingActive: Bool { presentationLink != nil }

    fileprivate func syncPresentation() {
        guard canUpdate(), !isBackgrounded, UIApplication.shared.applicationState != .background else {
            stopPresentationTracking()
            return
        }
        guard let bar = native, let parent = bar.superview, glass.superview === parent,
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
        var changed = false
        if glass.isHidden != hidden { glass.isHidden = hidden; changed = true }
        if !hidden {
            if glass.alpha != opacity { glass.alpha = opacity; changed = true }
            if lastSyncFrame != target {
                glass.frame = target
                lastSyncFrame = target
                changed = true
            }
        }
        // Match standalone 27TabBar 0.5: reassert nativeMask whenever UIKit resets it.
        if bar.layer.mask !== nativeMask { bar.layer.mask = nativeMask; changed = true }
        if nativeMask.frame != bar.bounds { nativeMask.frame = bar.bounds; changed = true }

        let presentationMatchesModel = origin == model.frame.origin
            && abs(opacity - CGFloat(model.opacity)) <= 0.001
        if changed || !presentationMatchesModel || hasActiveAnimation(on: bar, upTo: win) {
            idlePresentationFrames = 0
        } else {
            idlePresentationFrames += 1
            if idlePresentationFrames >= 4 {
                stopPresentationTracking()
            }
        }
    }

    private func startMetadataTimer(mount: UInt64) {
        guard timer == nil, canUpdate(), isPresented, !isBackgrounded,
              UIApplication.shared.applicationState != .background else { return }
        let hosted = glass.ngUseHostPosition
        let interval: TimeInterval = hosted ? 0.5 : (1.0 / 12)
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.canUpdate(), !self.isBackgrounded, self.generation == mount,
                      let bar = self.native, !self.glass.ngHostIsInteracting else { return }
                if hosted && !self.needsPeriodicUpdate(for: bar) { return }
                I27TBSystemTabsBridge.update(bar)
            }
        }
        next.tolerance = hosted ? 0.15 : 0.02
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func recordPeriodicSnapshot(for bar: UITabBar) {
        lastPeriodicBounds = bar.bounds
        lastPeriodicFrame = bar.frame
        lastPeriodicTransform = bar.transform
        lastPeriodicHidden = bar.isHidden
        lastPeriodicAlpha = bar.alpha
        lastPeriodicCustomizing = bar.isCustomizing
        lastPeriodicUserInteraction = bar.isUserInteractionEnabled
        lastPeriodicSelected = bar.selectedItem.map(ObjectIdentifier.init)
        lastPeriodicTint = bar.tintColor
        lastPeriodicUnselectedTint = bar.unselectedItemTintColor
        lastPeriodicDark = bar.traitCollection.userInterfaceStyle == .dark
        lastPeriodicItemSnapshot = (bar.items ?? []).map {
            (ObjectIdentifier($0), $0.title, $0.badgeValue, $0.badgeColor, $0.accessibilityLabel, $0.isEnabled,
             $0.image.map(ObjectIdentifier.init), $0.selectedImage.map(ObjectIdentifier.init))
        }
    }

    func needsPeriodicUpdate(for bar: UITabBar) -> Bool {
        guard let win = bar.window, let parent = bar.superview, glass.superview === parent else { return true }
        if bar.layer.mask !== nativeMask || nativeMask.frame != bar.bounds { return true }
        if bar.bounds != lastPeriodicBounds || bar.frame != lastPeriodicFrame ||
           bar.transform != lastPeriodicTransform ||
           bar.isHidden != lastPeriodicHidden || bar.alpha != lastPeriodicAlpha ||
           bar.isCustomizing != lastPeriodicCustomizing ||
           bar.isUserInteractionEnabled != lastPeriodicUserInteraction { return true }
        if let pres = bar.layer.presentation(),
           pres.frame.origin != bar.layer.frame.origin || abs(pres.opacity - bar.layer.opacity) > 0.001 {
            startPresentationTracking()
        }
        if bar.tintColor !== lastPeriodicTint || bar.unselectedItemTintColor !== lastPeriodicUnselectedTint { return true }
        if (bar.traitCollection.userInterfaceStyle == .dark) != lastPeriodicDark { return true }
        if glass.overrideUserInterfaceStyle != bar.overrideUserInterfaceStyle { return true }
        if glass.effectiveUserInterfaceLayoutDirection != bar.effectiveUserInterfaceLayoutDirection { return true }
        if bar.selectedItem.map(ObjectIdentifier.init) != lastPeriodicSelected { return true }
        let items = bar.items ?? []
        if items.count != lastPeriodicItemSnapshot.count { return true }
        for (i, item) in items.enumerated() {
            let snap = lastPeriodicItemSnapshot[i]
            if snap.id != ObjectIdentifier(item) || snap.title != item.title ||
               snap.badge != item.badgeValue || snap.badgeColor !== item.badgeColor ||
               snap.accessibility != item.accessibilityLabel || snap.enabled != item.isEnabled ||
               snap.image != item.image.map(ObjectIdentifier.init) ||
               snap.selectedImage != item.selectedImage.map(ObjectIdentifier.init) { return true }
        }
        if hasActiveAnimation(on: bar, upTo: win) { startPresentationTracking() }
        return false
    }

    func attach(to bar: UITabBar, in parent: UIView, at frame: CGRect) {
        guard canUpdate(), !isPresented else { return }
        generation &+= 1
        let mount = generation
        isBackgrounded = UIApplication.shared.applicationState == .background
        glass.ngExcludedBar = bar
        glass.ngApplyHostFrame(frame)
        glass.ngPrepareReplacement()
        guard canUpdate() else { return }
        glass.ngGlassDidPresent = { [weak self] in
            guard let self, self.canUpdate(), self.generation == mount else { return }
            self.metalPresented = true
            self.glass.ngGlassDidPresent = nil
            I27TBSystemTabNote("replacement-metal-ready", self.native)
        }
        UIView.performWithoutAnimation {
            guard canUpdate() else { return }
            parent.insertSubview(glass, aboveSubview: bar)
            reveal(in: bar)
        }
        guard canUpdate(), isPresented, glass.superview === parent else {
            if !I27TBSystemTabIsCapturing() { glass.removeFromSuperview() }
            return
        }
        startMetadataTimer(mount: mount)
        startPresentationTracking()
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.canUpdate(), self.generation == mount, !self.metalPresented else { return }
            I27TBSystemTabNote("replacement-using-own-material", self.native)
            // Keep our own bar and its library fallback. A slow GPU frame must
            // never remove the replacement and reveal the system bar.
            self.fallbackWork = nil
        }
        fallbackWork = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: fallback)
    }

    func reveal(in bar: UITabBar) {
        guard canUpdate(), !isPresented else { return }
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
        guard canUpdate(), isPresented, glass.superview != nil else { return }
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
        // Match standalone 27TabBar 0.5: restore nativeMask if UIKit clears it during layout.
        if bar.layer.mask !== nativeMask { bar.layer.mask = nativeMask }
        let presentedAlpha = CGFloat(bar.layer.presentation()?.opacity ?? Float(bar.alpha))
        glass.isHidden = bar.isHidden || bar.isCustomizing || presentedAlpha <= 0.005
        glass.alpha = presentedAlpha
        CATransaction.commit()
        glass.isUserInteractionEnabled = !glass.isHidden && bar.isUserInteractionEnabled
        if let win = bar.window, !isBackgrounded, UIApplication.shared.applicationState != .background {
            startMetadataTimer(mount: generation)
            let pres = bar.layer.presentation()
            let animating = hasActiveAnimation(on: bar, upTo: win)
                || (pres != nil && (pres!.frame.origin != bar.layer.frame.origin || abs(pres!.opacity - bar.layer.opacity) > 0.001))
            if animating {
                startPresentationTracking()
            }
        } else {
            timer?.invalidate()
            timer = nil
            stopPresentationTracking()
        }
    }

    func suspend() {
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        timer?.invalidate()
        timer = nil
        stopPresentationTracking()
        glass.isHidden = true
        glass.isUserInteractionEnabled = false
    }

    func pauseForBackground() {
        guard !isDetached else { return }
        isBackgrounded = true
        timer?.invalidate()
        timer = nil
        stopPresentationTracking()
        var queue: [UIView] = [glass]
        var cursor = 0
        while cursor < queue.count, cursor < 4096 {
            let view = queue[cursor]
            cursor += 1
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

    func resumeFromBackground() {
        guard !isDetached else { return }
        isBackgrounded = false
        if isPresented, native?.window != nil {
            startMetadataTimer(mount: generation)
            startPresentationTracking()
        }
    }

    private func stopOwnedRendering() {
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
            bar.layer.mask = nil
            CATransaction.commit()
        }
        glass.removeFromSuperview()
        glass.ngExcludedBar = nil
        data.removeAll()
        scrollSample.removeAll()
        lastPeriodicItemSnapshot.removeAll()
        isBackgrounded = false
    }

    func apply(_ tabs: [I27TBTabData], index: Int, bar: UITabBar, frame: CGRect) {
        guard canUpdate() else { return }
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
        recordPeriodicSnapshot(for: bar)
        // Hosted platter uses native UIVisualEffectView blur and ignores
        // invalidateBackground(); skip the 128-view scroll-tree BFS in hosted mode.
        guard !glass.ngHostIsInteracting, !glass.ngUseHostPosition else { return }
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
        guard canUpdate(), let bar = native, !activationPending, let items = bar.items, items.indices.contains(index),
              data.indices.contains(index),
              let buttons = I27TBSystemTabControls(bar, items.count), buttons.indices.contains(index),
              ObjectIdentifier(items[index]) == data[index].identity else { return nil }
        let mount = generation
        activationPending = true
        defer {
            activationWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.generation == mount else { return }
                self.activationWork = nil
                self.activationPending = false
                guard self.canUpdate(), let bar = self.native else { return }
                I27TBSystemTabsBridge.update(bar)
            }
            activationWork = work
            DispatchQueue.main.async(execute: work)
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

@MainActor @objc(I27TBSystemTabsBridge) final class I27TBSystemTabsBridge: NSObject {
    private static let states = NSMapTable<UITabBar, I27TBSystemTabsState>.weakToStrongObjects()
    private static let observed = NSHashTable<UITabBar>.weakObjects()
    private static var refreshGeneration: UInt64 = 0
    private static let lifecycle: [NSObjectProtocol] = [UIApplication.didBecomeActiveNotification,
        UIApplication.didEnterBackgroundNotification, UIApplication.protectedDataDidBecomeAvailableNotification,
        UIAccessibility.voiceOverStatusDidChangeNotification,
        UIAccessibility.reduceTransparencyStatusDidChangeNotification].map { name in
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
            let isBackground = note.name == UIApplication.didEnterBackgroundNotification
            let isForeground = note.name == UIApplication.didBecomeActiveNotification
                || note.name == UIApplication.protectedDataDidBecomeAvailableNotification
            MainActor.assumeIsolated {
                let generation = refreshGeneration
                DispatchQueue.main.async {
                    guard generation == refreshGeneration, I27TBIsEnabled() else { return }
                    guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
                    if isBackground {
                        let owned = states.objectEnumerator()?.allObjects as? [I27TBSystemTabsState] ?? []
                        for state in owned { state.pauseForBackground() }
                        return
                    }
                    if isForeground {
                        let owned = states.objectEnumerator()?.allObjects as? [I27TBSystemTabsState] ?? []
                        for state in owned { state.resumeFromBackground() }
                    }
                    for bar in observed.allObjects.prefix(128) { update(bar) }
                }
            }
        }
    }

    @objc(wakePresentation:) static func wakePresentation(_ bar: UITabBar) {
        guard Thread.isMainThread, I27TBIsEnabled(), !I27TBSystemTabIsCapturing() else { return }
        states.object(forKey: bar)?.wakePresentation()
    }

    @objc(suspend:) static func suspend(_ bar: UITabBar) {
        guard Thread.isMainThread else { return }
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        states.object(forKey: bar)?.suspend()
    }

    @objc(detach:) static func detach(_ bar: UITabBar) {
        guard Thread.isMainThread else { return }
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        let state = states.object(forKey: bar)
        states.removeObject(forKey: bar)
        state?.detach()
    }

    @objc static func detachAll() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { detachAll() }
            return
        }
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        refreshGeneration &+= 1
        let owned = states.objectEnumerator()?.allObjects as? [I27TBSystemTabsState] ?? []
        states.removeAllObjects()
        observed.removeAllObjects()
        for state in owned { state.detach() }
    }

    // Called directly when the switch turns ON while an app is already open.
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
            guard (view is UIWindow || view.window != nil), !view.isHidden, !view.layer.isHidden, view.alpha > 0.01,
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
        guard Thread.isMainThread else { return }
        guard I27TBIsEnabled() else { detachAll(); return }
        guard !I27TBSystemTabIsCapturing() else { I27TBDeferUntilCaptureEnds(); return }
        observed.add(bar)
        _ = lifecycle
        let previous = states.object(forKey: bar)
        if previous?.glass.ngHostIsInteracting == true {
            previous?.preserveReplacement(bar)
            return
        }
        guard let win = bar.window, let parent = bar.superview else { previous?.suspend(); return }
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
              !bar.isHidden, !bar.isCustomizing,
              bar.isUserInteractionEnabled else { return }
        if let previous, previous.isPresented,
           !previous.data.isEmpty,
           previous.data.allSatisfy({ $0.icon != nil || $0.selectedIcon != nil }),
           !previous.needsPeriodicUpdate(for: bar) {
            return
        }
        guard previous?.isPresented == true || (!UIAccessibility.isVoiceOverRunning && !UIAccessibility.isReduceTransparencyEnabled) else { return }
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
        guard previous?.isPresented == true || Bundle.I27TBhasTabMetalResources else {
            I27TBSystemTabNote("resources-unavailable", bar); return
        }
        let oldData = previous?.data ?? []
        let tabs = items.indices.map { i in
            let item = items[i]
            return I27TBTabData(item, buttons[i], in: bar, index: i, count: items.count, selected: i == index,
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
            detach(bar)
            state = I27TBSystemTabsState(bar)
            guard I27TBIsEnabled(), !I27TBSystemTabIsCapturing() else { return }
            states.setObject(state, forKey: bar)
            state.glass.selectedIndex = index
            state.glass.preferredItemWidth = 66
            state.glass.ngHostFrame = frame
            state.apply(tabs, index: index, bar: bar, frame: frame)
            state.attach(to: bar, in: parent, at: frame)
            return
        }
        state.apply(tabs, index: index, bar: bar, frame: frame)
    }

    @objc(usesOverlay:) static func usesOverlay(_ bar: UITabBar) -> Bool {
        guard Thread.isMainThread, I27TBIsEnabled(), !I27TBSystemTabIsCapturing(),
              let state = states.object(forKey: bar), state.isPresented else { return false }
        return state.glass.superview != nil && bar.layer.mask === state.nativeMask
    }
}
