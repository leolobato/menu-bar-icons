import AppKit
import ApplicationServices
import OSLog
import SwiftUI

private let log = Logger(subsystem: "org.lobato.menubaricons", category: "layout")

/// Owns the single visible button and serializes all native icon movements.
@MainActor
final class StatusBarController: NSObject {
    let model = AppModel()
    private let engine = MenuBarItemEngine()
    private let control: NSStatusItem
    private let boundary: NSStatusItem
    private let overflow = OverflowPanel()
    private var settingsWindow: NSWindow?
    private var heartbeat: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var managedItems: [ManagedMenuItem] = []
    private var lastLayout: String?
    /// Icons whose layout last failed. Every attempt drags icons with the
    /// cursor, so the heartbeat and clicks must not retry it indefinitely.
    private var failedLayout: String?
    /// Icons whose last layout hit a supposedly transient change. A second
    /// consecutive one is not transient, so it stops retrying like a failure.
    private var changedLayout: String?
    private var pendingLayout = false
    private var epoch = 0
    private var stopped = false
    private var collapsed = false
    private var mode = DisplayMode.unknown
    private var interfaceMonitor: Task<Void, Never>?
    private var deferredRestores: [String: NativePresentation] = [:]
    private var pendingActivation: Task<Void, Never>?

    override init() {
        let defaults = UserDefaults.standard
        for (name, position) in [("OverflowButton", 0), ("OverflowBoundary", 1)] {
            let key = "NSStatusItem Preferred Position \(name)"
            if defaults.object(forKey: key) == nil { defaults.set(position, forKey: key) }
        }
        control = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        control.autosaveName = "OverflowButton"
        boundary = NSStatusBar.system.statusItem(withLength: 1)
        boundary.autosaveName = "OverflowBoundary"
        super.init()
        boundary.button?.title = ""
        boundary.button?.setAccessibilityIdentifier("OverflowBoundary")
        control.button?.setAccessibilityIdentifier("OverflowButton")
        control.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Menu Bar Icons")
        control.button?.toolTip = "Menu Bar Icons — click for hidden icons, right-click for settings"
        control.button?.target = self
        control.button?.action = #selector(controlClicked)
        control.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        model.configurationChanged = { [weak self] in self?.invalidateLayout() }
        model.appearanceChanged = { [weak self] in self?.closeOverflow() }
        model.refreshHandler = { [weak self] in await self?.refreshNow(force: true) }
        model.accessibilityHandler = { [weak self] in self?.engine.requestAccessibility() }
        model.recordingHandler = { [weak self] in self?.engine.requestScreenRecording() }
        NSApp.appearance = model.appearance.nativeAppearance
        for name in [NSApplication.didChangeScreenParametersNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(displayChanged), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayChanged),
            name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        displayChanged()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                self?.scheduleRefresh()
            }
        }
    }

    private func closeOverflow() {
        pendingActivation?.cancel()
        pendingActivation = nil
        overflow.close()
    }

    private func reveal() {
        boundary.length = 1
        collapsed = false
    }

    @objc private func spaceChanged() {
        closeOverflow()
        invalidateLayout()
    }

    @objc private func displayChanged() {
        closeOverflow()
        epoch += 1
        reveal()
        pendingLayout = true
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            self?.scheduleRefresh()
        }
    }

    private func invalidateLayout() {
        epoch += 1
        reveal()
        pendingLayout = true
        closeOverflow()
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        guard !stopped, operation == nil else { return }
        operation = Task { [weak self] in
            guard let self else { return }
            await reconcile()
            finishOperation()
        }
    }

    private func finishOperation() {
        operation = nil
        if pendingLayout && !stopped { scheduleRefresh() }
    }

    private func refreshNow(force: Bool = false) async {
        if let operation { await operation.value }
        guard !stopped else { return }
        if force { pendingLayout = true }
        scheduleRefresh()
        await operation?.value
    }

    private func checkCurrent(_ expectedEpoch: Int) throws {
        guard !stopped, epoch == expectedEpoch, !Task.isCancelled else { throw CancellationError() }
    }

    private func reconcile() async {
        let revision = epoch
        var attemptedLayout: String?
        var dragged = false
        let force = pendingLayout
        pendingLayout = false
        model.isRefreshing = true
        defer { model.isRefreshing = false }
        model.hasAccessibility = engine.hasAccessibility
        model.hasScreenRecording = engine.hasScreenRecording
        mode = NSScreen.screens.first.map { $0.safeAreaInsets.top > 0 ? .notched : .notchless } ?? .unknown
        if !model.policy.shouldCollapse(mode: mode, hasAccessibility: model.hasAccessibility,
                                       hasScreenRecording: model.hasScreenRecording) {
            reveal()
            lastLayout = nil
            deferredRestores.removeAll()
            interfaceMonitor?.cancel()
        }
        do {
            for (id, restoration) in deferredRestores {
                guard onScreenWindows(pid: restoration.pid).isDisjoint(with: restoration.windows) else { continue }
                deferredRestores.removeValue(forKey: id)
                let item = restoration.item
                if collapsed || !model.policy.shouldHide(id: item.id, canMove: item.isMovable) {
                    try await restore(item)
                    try checkCurrent(revision)
                }
            }
            if !deferredRestores.isEmpty {
                model.statusMessage = "Selected app interfaces are open; their icons stay temporarily visible."
                return
            }
            interfaceMonitor?.cancel()
            let discovered = try await engine.discover()
            try checkCurrent(revision)
            for merge in engine.mergedIdentities {
                log.notice("Icon identity \(merge.variant, privacy: .public) is a variant of \(merge.canonical, privacy: .public)")
            }
            model.adoptIdentityMerges(engine.mergedIdentities)
            managedItems = discovered
            publishItems()
            guard model.hasAccessibility && model.hasScreenRecording else {
                reveal()
                lastLayout = nil
                model.statusMessage = "Allow Accessibility and Screen Recording to manage hidden icons."
                return
            }
            let hidden = discovered.filter { model.policy.shouldHide(id: $0.id, canMove: $0.isMovable) }
            guard !hidden.isEmpty else {
                reveal()
                lastLayout = nil
                model.statusMessage = "All icons visible. Turn off Prioritize for icons you want in the overflow bar."
                model.errorMessage = nil
                return
            }
            let shouldCollapse = model.policy.shouldCollapse(mode: mode,
                hasAccessibility: model.hasAccessibility, hasScreenRecording: model.hasScreenRecording)
            guard shouldCollapse else {
                reveal()
                lastLayout = nil
                model.statusMessage = "All icons shown on the primary display."
                model.errorMessage = nil
                return
            }
            let signature = discovered.map { "\($0.id):\($0.windowID):\(model.policy.shouldHide(id: $0.id, canMove: $0.isMovable))" }.sorted().joined(separator: "|")
            var boundaryID = engine.statusWindowID(for: boundary)
            var controlID = engine.statusWindowID(for: control)
            var snapshot = layoutSnapshot(discovered, boundaryID: boundaryID, controlID: controlID)
            if collapsed, !force, snapshot?.matches != true {
                // Icon positions settle shortly after the spacer grows or an icon
                // appears or resizes. Only a mismatch, or a missing window, that
                // persists warrants revealing the bar and dragging icons.
                try await Task.sleep(for: .milliseconds(600))
                try checkCurrent(revision)
                boundaryID = engine.statusWindowID(for: boundary)
                controlID = engine.statusWindowID(for: control)
                snapshot = layoutSnapshot(discovered, boundaryID: boundaryID, controlID: controlID)
            }
            let matchesLayout = snapshot?.matches ?? false
            if force || lastLayout != signature || !collapsed || !matchesLayout {
                guard force || failedLayout != signature else {
                    // Keep the previous error until the icons, display or settings change.
                    reveal()
                    return
                }
                attemptedLayout = signature
                log.notice("Layout needed: force=\(force), signatureChanged=\(self.lastLayout != signature), collapsed=\(self.collapsed), matches=\(matchesLayout), boundary=\(String(describing: snapshot?.boundary), privacy: .public)")
                // A few misplaced icons are repaired in place. Many at once means
                // the bar itself is off, which the full layout handles.
                if !force, collapsed, let boundaryID, let controlID, let snapshot,
                   EngineWindowServer.isFullyVisible(controlID, bounds: snapshot.controlFrame),
                   let repair = model.policy.repair(items: snapshot.items, control: snapshot.control,
                                                    boundaryMinX: snapshot.boundary.minX,
                                                    boundaryMaxX: snapshot.boundary.maxX),
                   repair.moveCount <= min(3, hidden.count),
                   case let outcome = try await repairLayout(repair, items: discovered, boundaryID: boundaryID,
                                                             controlID: controlID, revision: revision),
                   outcome != .fallback {
                    // Busy or held input: stay collapsed and retry on the next heartbeat.
                    guard outcome == .repaired else { return }
                    lastLayout = signature
                    failedLayout = nil
                    changedLayout = nil
                    try await keepControlVisible(revision)
                    model.statusMessage = "\(hidden.count) hidden icon\(hidden.count == 1 ? "" : "s") · click the menu bar button to open them."
                    model.errorMessage = nil
                    return
                }
                reveal()
                try await Task.sleep(for: .milliseconds(150))
                try checkCurrent(revision)
                guard let boundaryID = engine.statusWindowID(for: boundary),
                      let controlID = engine.statusWindowID(for: control) else {
                    throw LayoutError.unavailable
                }
                guard let ownBounds = windowBounds(boundaryID), let controlBounds = windowBounds(controlID) else {
                    throw LayoutError.unavailable
                }
                let currentItems = discovered.compactMap { engine.refresh($0) }
                guard currentItems.count == discovered.count else { throw LayoutError.changed }
                let candidates = currentItems.map {
                    LayoutCandidate(id: $0.id, x: $0.bounds.minX, canMove: $0.isMovable)
                }
                let controlCandidate = LayoutCandidate(id: "internal:control", x: controlBounds.minX, canMove: true)
                let plan = model.policy.layout(items: candidates, control: controlCandidate)
                if !model.policy.boundaryIsPlaced(items: candidates, control: controlCandidate,
                                                  boundaryMaxX: ownBounds.maxX) {
                    let anchorID = currentItems.first(where: { $0.id == plan.anchorID })?.windowID ?? controlID
                    // Move our invisible boundary, never the user's pinned or fixed icons.
                    let ownItem = ManagedMenuItem(id: "internal:boundary", windowID: boundaryID,
                        name: "overflow boundary", image: nil, bounds: ownBounds, isMovable: true)
                    dragged = true
                    try await engine.move(ownItem, relativeTo: anchorID, toRight: false)
                }
                for id in plan.hiddenIDs {
                    try checkCurrent(revision)
                    guard let item = currentItems.first(where: { $0.id == id }),
                          let current = engine.refresh(item),
                          let boundaryBounds = windowBounds(boundaryID) else { throw LayoutError.changed }
                    if current.bounds.maxX > boundaryBounds.minX + 2 {
                        dragged = true
                        try await engine.move(current, relativeTo: boundaryID, toRight: false, adjacent: false)
                    }
                }
                try checkCurrent(revision)
                // Verify the entire visible group before growing the spacer.
                guard let edge = windowBounds(boundaryID)?.maxX else { throw LayoutError.unavailable }
                for item in discovered where !model.policy.shouldHide(id: item.id, canMove: item.isMovable) {
                    guard let current = engine.refresh(item), current.bounds.minX >= edge - 2 else {
                        log.notice("Visible icon \(item.name, privacy: .public) is left of the boundary after layout")
                        throw LayoutError.changed
                    }
                }
                boundary.length = 10_000
                collapsed = true
                lastLayout = signature
                failedLayout = nil
                changedLayout = nil
            }
            try await keepControlVisible(revision)
            model.statusMessage = "\(hidden.count) hidden icon\(hidden.count == 1 ? "" : "s") · click the menu bar button to open them."
            model.errorMessage = nil
        } catch is CancellationError {
            reveal()
        } catch {
            reveal()
            lastLayout = nil
            // Icons appearing mid-layout, such as the camera indicator, are
            // transient, so they get one retry. Failed drags, or a change that
            // repeats, wait until the icons, display or settings change.
            if let attemptedLayout {
                let repeated = dragged && changedLayout == attemptedLayout
                if !(error is LayoutError) || repeated { failedLayout = attemptedLayout }
                changedLayout = error is LayoutError && dragged ? attemptedLayout : nil
            }
            log.error("Layout failed: \(String(describing: error), privacy: .public)")
            model.errorMessage = error.localizedDescription
            model.statusMessage = "Icons remain visible because the layout could not be applied."
        }
    }

    private func layoutSnapshot(_ items: [ManagedMenuItem], boundaryID: CGWindowID?,
                                controlID: CGWindowID?) -> LayoutSnapshot? {
        guard let boundaryFrame = boundaryID.flatMap(windowBounds),
              let controlFrame = controlID.flatMap(windowBounds) else { return nil }
        let candidates = items.map { item in
            let bounds = engine.refresh(item)?.bounds ?? item.bounds
            return LayoutCandidate(id: item.id, x: bounds.minX, canMove: item.isMovable, width: bounds.width)
        }
        let control = LayoutCandidate(id: "internal:control", x: controlFrame.minX, canMove: true)
        return LayoutSnapshot(items: candidates, control: control, controlFrame: controlFrame, boundary: boundaryFrame,
            matches: model.policy.matchesLayout(items: candidates, control: control,
                                                boundaryMinX: boundaryFrame.minX, boundaryMaxX: boundaryFrame.maxX))
    }

    /// Moves only the misplaced icons while the bar stays collapsed, so hidden
    /// icons neither flash nor get dragged again. Returns false when the bar
    /// still does not match, and the caller falls back to a full layout.
    private func repairLayout(_ repair: LayoutRepair, items: [ManagedMenuItem], boundaryID: CGWindowID,
                              controlID: CGWindowID, revision: Int) async throws -> RepairOutcome {
        log.notice("Repairing layout: stranded=\(repair.stranded, privacy: .public) escaped=\(repair.escaped, privacy: .public)")
        do {
            for id in repair.escaped {
                try checkCurrent(revision)
                guard let item = items.first(where: { $0.id == id }), let current = engine.refresh(item) else { return .fallback }
                try await engine.move(current, relativeTo: boundaryID, toRight: false, adjacent: false)
            }
            // macOS inserts a relaunched app's icon at the far left; its new
            // home is beside the button, which is known to be drawn.
            for id in repair.stranded {
                try checkCurrent(revision)
                guard let item = items.first(where: { $0.id == id }), item.isMovable,
                      let current = engine.refresh(item) else { return .fallback }
                try await engine.move(current, relativeTo: controlID, toRight: false)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch MenuBarItemEngine.EngineError.userInput, MenuBarItemEngine.EngineError.busy {
            log.notice("Layout repair deferred until input is idle")
            return .deferred
        } catch {
            log.error("Layout repair failed: \(String(describing: error), privacy: .public)")
            return .fallback
        }
        try checkCurrent(revision)
        let current = items.compactMap { engine.refresh($0) }
        guard current.count == items.count, let boundary = windowBounds(boundaryID),
              let control = windowBounds(controlID),
              model.policy.matchesLayout(items: current.map {
                  LayoutCandidate(id: $0.id, x: $0.bounds.minX, canMove: $0.isMovable, width: $0.bounds.width)
              }, control: LayoutCandidate(id: "internal:control", x: control.minX, canMove: true),
              boundaryMinX: boundary.minX, boundaryMaxX: boundary.maxX) else {
            log.notice("Layout repair did not converge; running a full layout")
            return .fallback
        }
        return .repaired
    }

    /// Icons right of the button take precedence over it, so on a crowded bar
    /// macOS can hide the button itself. Move it beside the fixed system icons
    /// at the right end, which macOS always draws.
    private func keepControlVisible(_ revision: Int) async throws {
        guard let controlID = engine.statusWindowID(for: control),
              !EngineWindowServer.onScreenWindowIDs().contains(controlID),
              let controlBounds = windowBounds(controlID) else { return }
        let right = managedItems.compactMap { engine.refresh($0) }
            .filter { $0.bounds.minX > controlBounds.minX }
            .sorted { $0.bounds.minX < $1.bounds.minX }
        let fixedStart = (right.lastIndex(where: \.isMovable) ?? -1) + 1
        guard fixedStart < right.count else { return }
        let button = ManagedMenuItem(id: "internal:control", windowID: controlID, name: "Menu Bar Icons button",
                                     image: nil, bounds: controlBounds, isMovable: true)
        log.info("Moving the hidden button beside \(right[fixedStart].name, privacy: .public)")
        try await engine.move(button, relativeTo: right[fixedStart].windowID, toRight: false)
        try checkCurrent(revision)
    }

    private func publishItems() {
        model.items = managedItems.map {
            IconRow(id: $0.id, name: $0.name, image: $0.image,
                prioritized: !model.policy.shouldHide(id: $0.id, canMove: $0.isMovable), canMove: $0.isMovable)
        }
    }

    @objc private func controlClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            closeOverflow()
            showMenu()
        } else if overflow.isVisible {
            closeOverflow()
        } else {
            guard let window = control.button?.window,
                  let screen = window.screen ?? NSScreen.screens.first else { return }
            // Open from the last snapshot. Discovery takes up to a few seconds,
            // so refresh afterwards and update the open panel in place.
            overflow.show(items: overflowRows(), anchor: window.frame, screen: screen, appearance: model.appearance,
                onSelect: { [weak self] id, rightClick in self?.activate(id, rightClick: rightClick) },
                onSettings: { [weak self] in self?.showSettings() })
            Task { [weak self] in
                guard let self else { return }
                await refreshNow()
                guard !stopped, overflow.isVisible else { return }
                overflow.update(items: overflowRows())
            }
        }
    }

    /// Movable icons the menu bar does not currently draw: unprioritized icons
    /// in the overflow, and prioritized icons macOS hides for lack of room.
    private func overflowRows() -> [IconRow] {
        let drawn = EngineWindowServer.onScreenWindowIDs()
        let undrawn = Set(managedItems.filter { $0.isMovable && !drawn.contains($0.windowID) }.map(\.id))
        return model.items.filter { undrawn.contains($0.id) }
    }

    /// Returns an icon opened from the overflow panel to where it lives.
    private func restore(_ item: ManagedMenuItem) async throws {
        guard let boundaryID = engine.statusWindowID(for: boundary),
              let current = engine.refresh(item) else { throw LayoutError.changed }
        if model.policy.shouldHide(id: item.id, canMove: item.isMovable) {
            try await engine.move(current, relativeTo: boundaryID, toRight: false, adjacent: false)
            return
        }
        // A prioritized icon rejoins the visible group, ahead of its first icon.
        // When that spot is hidden behind the notch, macOS drops the icon at the
        // start of the hidden part, which is still right of the boundary.
        guard let edge = windowBounds(boundaryID)?.maxX,
              let first = try? EngineWindowServer.menuBarWindows()
                .filter({ $0.id != item.windowID && $0.id != boundaryID && $0.bounds.minX >= edge - 2 })
                .min(by: { $0.bounds.minX < $1.bounds.minX }),
              current.bounds.minX > first.bounds.minX else { return }
        try await engine.move(current, relativeTo: first.id, toRight: false, adjacent: false)
    }

    private func activate(_ id: String, rightClick: Bool) {
        pendingActivation?.cancel()
        pendingActivation = Task { [weak self] in
            guard let self else { return }
            while let running = operation {
                await running.value
                guard !Task.isCancelled, !stopped else { return }
            }
            guard !Task.isCancelled, !stopped else { return }
            startActivation(id, rightClick: rightClick)
        }
    }

    private func startActivation(_ id: String, rightClick: Bool) {
        guard let item = managedItems.first(where: { $0.id == id }),
              let controlID = engine.statusWindowID(for: control),
              let sourcePID = engine.sourcePID(for: item) else {
            model.errorMessage = "This icon changed while refreshing. Open the overflow bar and try again."
            return
        }
        guard let anchorBounds = windowBounds(controlID),
              EngineWindowServer.isFullyVisible(controlID, bounds: anchorBounds) else {
            reveal()
            lastLayout = nil
            model.errorMessage = "The menu bar button is obscured. Move it into the visible area to the right of the notch, then try again."
            return
        }
        guard canReveal(item, beside: anchorBounds) else {
            model.errorMessage = "There is not enough menu bar space to open this icon beside the button. Move the button farther right or use a larger display."
            return
        }
        let revision = epoch
        operation = Task { [weak self] in
            guard let self else { return }
            defer { finishOperation() }
            model.isRefreshing = true
            defer { model.isRefreshing = false }
            do {
                try await engine.move(item, relativeTo: controlID, toRight: true)
                try checkCurrent(revision)
                guard let visibleItem = engine.refresh(item) else { throw LayoutError.changed }
                let knownInterfaces = Set(deferredRestores.values.filter { $0.pid == sourcePID }.flatMap(\.windows))
                let tracker = NativeInterfaceTracker(ownerPID: sourcePID, before: windowSnapshot(), knownInterfaces: knownInterfaces)
                try await engine.click(visibleItem, rightClick: rightClick)
                // Poll for the selected app's interface, including delayed popups.
                // Other applications' windows cannot hold this operation open.
                var opened = Set<CGWindowID>()
                for _ in 0..<20 {
                    try await Task.sleep(for: .milliseconds(100))
                    try checkCurrent(revision)
                    opened = tracker.newlyOpened(in: windowSnapshot())
                    if !opened.isEmpty { break }
                }
                if opened.isEmpty {
                    try await restore(item)
                    try checkCurrent(revision)
                } else {
                    // Release the serialized operation while the native interface
                    // is open. Settings, refresh and later interactions stay usable.
                    deferredRestores[id] = NativePresentation(item: item, windows: opened, pid: sourcePID)
                    monitorInterface()
                }
            } catch is CancellationError {
                reveal()
                lastLayout = nil
            } catch {
                reveal()
                lastLayout = nil
                log.error("Opening \(item.name, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                model.errorMessage = error.localizedDescription
                model.statusMessage = "Icons revealed so you can access them directly."
            }
        }
    }

    private func monitorInterface() {
        interfaceMonitor?.cancel()
        interfaceMonitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, !stopped, !deferredRestores.isEmpty else { return }
                if deferredRestores.values.contains(where: {
                    onScreenWindows(pid: $0.pid).isDisjoint(with: $0.windows)
                }) {
                    scheduleRefresh()
                }
            }
        }
    }

    private func windowBounds(_ id: CGWindowID) -> CGRect? {
        EngineWindowServer.bounds(id)
    }

    private func canReveal(_ item: ManagedMenuItem, beside anchor: CGRect) -> Bool {
        guard let screen = NSScreen.screens.first(where: {
            guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayBounds(id.uint32Value).contains(anchor)
        }), let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        let display = CGDisplayBounds(id.uint32Value)
        var leftEdge = display.minX
        if let right = screen.auxiliaryTopRightArea {
            leftEdge = max(leftEdge, display.minX + right.minX - screen.frame.minX + 8)
        }
        if let appMenus = applicationMenuRightEdge(on: display, menuY: anchor.minY, menuHeight: anchor.height) {
            leftEdge = max(leftEdge, appMenus + 8)
        } else if screen.auxiliaryTopRightArea == nil {
            // If menu geometry is unavailable, only reuse already visible space.
            leftEdge = max(leftEdge, anchor.minX)
        }
        return MenuBarSpace.canReveal(itemWidth: item.bounds.width, anchorMaxX: anchor.maxX,
                                     usableMinX: leftEdge, displayMaxX: display.maxX)
    }

    private func applicationMenuRightEdge(on display: CGRect, menuY: CGFloat, menuHeight: CGFloat) -> CGFloat? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.05)
        func attribute(_ key: String, _ element: AXUIElement) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
        }
        guard let bar = attribute(kAXMenuBarAttribute, application), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        let menuBar = unsafeDowncast(bar, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(menuBar, 0.05)
        guard let children = attribute(kAXChildrenAttribute, menuBar) as? [AXUIElement] else { return nil }
        return children.compactMap { child -> CGFloat? in
            AXUIElementSetMessagingTimeout(child, 0.05)
            guard let position = attribute(kAXPositionAttribute, child),
                  let size = attribute(kAXSizeAttribute, child),
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero
            var dimensions = CGSize.zero
            guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
                  AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &dimensions),
                  point.y < menuY + menuHeight, point.y + dimensions.height > menuY,
                  point.x >= display.minX, point.x < display.maxX else { return nil }
            return point.x + dimensions.width
        }.max()
    }

    private func onScreenWindows(pid: pid_t) -> Set<CGWindowID> {
        NativeInterfaceTracker.visibleIDs(ownerPID: pid, in: windowSnapshot())
    }

    private func windowSnapshot() -> [NativeWindow] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { row in
            guard let pid = row[kCGWindowOwnerPID as String] as? Int32,
                  let number = row[kCGWindowNumber as String] as? UInt32 else { return nil }
            return NativeWindow(id: number, ownerPID: pid)
        }
    }

    @objc private func showMenu() {
        guard let button = control.button else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Menu Bar Icons", action: #selector(quit), keyEquivalent: "q").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
    }

    @objc func showSettings() {
        closeOverflow()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Menu Bar Icons Settings"
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        scheduleRefresh()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func stop() {
        stopped = true
        epoch += 1
        heartbeat?.cancel()
        interfaceMonitor?.cancel()
        debounce?.cancel()
        operation?.cancel()
        closeOverflow()
        reveal()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NSStatusBar.system.removeStatusItem(boundary)
        NSStatusBar.system.removeStatusItem(control)
    }
}

private struct NativePresentation {
    let item: ManagedMenuItem
    let windows: Set<CGWindowID>
    let pid: pid_t
}

private struct LayoutSnapshot {
    let items: [LayoutCandidate]
    let control: LayoutCandidate
    let controlFrame: CGRect
    let boundary: CGRect
    let matches: Bool
}

private enum RepairOutcome {
    case repaired, deferred, fallback
}

private enum LayoutError: LocalizedError {
    case unavailable, changed
    var errorDescription: String? {
        switch self {
        case .unavailable: "The menu bar is not ready. Try Refresh Icons in Settings."
        case .changed: "The menu bar changed while arranging icons. Try Refresh Icons."
        }
    }
}
