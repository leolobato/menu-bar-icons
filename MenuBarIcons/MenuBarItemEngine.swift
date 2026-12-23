import AppKit
import ApplicationServices
import ScreenCaptureKit

/// `bounds` uses WindowServer coordinates (origin at the main display's top left).
struct ManagedMenuItem: Identifiable {
    /// Only movable items have an identity suitable for saving preferences.
    let id: String
    let windowID: CGWindowID
    let name: String
    let image: NSImage?
    let bounds: CGRect
    let isMovable: Bool
}

/// Native WindowServer/Accessibility implementation. The private API behavior was
/// researched against Ice (https://github.com/jordanbaird/Ice); no Ice source is
/// included. Keep private API access isolated in Engine/WindowServer.swift.
@MainActor
final class MenuBarItemEngine {
    enum EngineError: LocalizedError {
        case accessibility, recording, unavailable(String), missingItem, unidentifiedItem
        case busy, userInput, eventDelivery, moveFailed(String), itemNotVisible

        var errorDescription: String? {
            switch self {
            case .accessibility:
                "Enable Menu Bar Icons in System Settings → Privacy & Security → Accessibility, then try again."
            case .recording:
                "Enable Menu Bar Icons in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch it."
            case .unavailable(let detail):
                "macOS menu bar access is unavailable: \(detail). Icons have been left visible."
            case .missingItem:
                "This menu bar icon disappeared. Refresh the icon list and try again."
            case .unidentifiedItem:
                "This icon cannot be identified safely or macOS does not allow it to be hidden. It will stay visible."
            case .busy:
                "Another menu bar operation is still running. Try again shortly."
            case .userInput:
                "Release the mouse buttons and modifier keys, then try again."
            case .eventDelivery:
                "macOS did not deliver the menu bar event. Check Accessibility permission and quit other menu bar managers."
            case .moveFailed(let name):
                "macOS did not move \(name) to the requested position. The menu bar has been left expanded; quit other menu bar managers and try again."
            case .itemNotVisible:
                "The icon is not fully visible in the menu bar. Reveal it before opening its menu."
            }
        }
    }

    var hasAccessibility: Bool { AXIsProcessTrusted() }
    var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    private var eventPIDs: [CGWindowID: pid_t] = [:]
    private var cachedItems: [CGWindowID: ManagedMenuItem] = [:]
    private var unidentifiedIDs: [CGWindowID: String] = [:]
    private struct VerifiedSource {
        let ownerPID: pid_t
        let windowTitle: String?
        let source: EngineAXItem
    }
    private var verifiedSources: [CGWindowID: VerifiedSource] = [:]
    /// Some apps put their status in the AX identifier (OneDrive's sync state,
    /// Twingate's connection state). A live window keeps its first identity,
    /// and each later variant is saved as an alias of it, so a status change
    /// is not treated as a new icon.
    private var windowIdentities: [CGWindowID: String] = [:]
    private var identityAliases: [String: String]
    /// Identity variants merged during the last discovery, for preferences.
    private(set) var mergedIdentities: [(variant: String, canonical: String)] = []
    private static let aliasesKey = "IdentityAliases"
    private var operating = false
    private let mouseSource = CGEventSource(stateID: .hidSystemState)

    init() {
        identityAliases = UserDefaults.standard.dictionary(forKey: Self.aliasesKey) as? [String: String] ?? [:]
        EngineWindowServer.allowCursorHidingInBackground()
    }

    /// Aliases persist only for an app's single icon. With several icons, a
    /// window can briefly pair with a neighbor's AX element while the bar
    /// shifts, and saving that would merge two icons for good.
    private func stableIdentity(_ computed: String, window: CGWindowID, persist: Bool) -> String {
        let resolved = identityAliases[computed] ?? computed
        guard let previous = windowIdentities[window], previous != resolved,
              Self.namespacePrefix(previous) == Self.namespacePrefix(resolved) else {
            windowIdentities[window] = resolved
            return resolved
        }
        guard persist else { return previous }
        for (variant, canonical) in identityAliases where canonical == resolved {
            identityAliases[variant] = previous
        }
        identityAliases[resolved] = previous
        identityAliases[computed] = previous
        identityAliases.removeValue(forKey: previous)
        UserDefaults.standard.set(identityAliases, forKey: Self.aliasesKey)
        mergedIdentities.append((resolved, previous))
        if computed != resolved { mergedIdentities.append((computed, previous)) }
        return previous
    }

    private static func namespacePrefix(_ identity: String) -> Substring? {
        guard identity.hasPrefix("item:"), let end = identity.lastIndex(of: ":") else { return nil }
        return identity[..<end]
    }

    func requestAccessibility() {
        if hasAccessibility {
            openPrivacyPane("Privacy_Accessibility")
            return
        }
        let options = ["AXTrustedCheckOptionPrompt": true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func requestScreenRecording() {
        if hasScreenRecording {
            openPrivacyPane("Privacy_ScreenCapture")
            return
        }
        // Unlike CGRequestScreenCaptureAccess, this also prompts on macOS 15.
        SCShareableContent.getWithCompletionHandler { _, _ in }
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Tahoe's NSStatusItem proxy NSWindow numbers are 64-bit handles, not
    /// CGWindowIDs. Resolve a known own AX identifier to the hosted window.
    /// Give each status button a unique accessibilityIdentifier before calling.
    func statusWindowID(for statusItem: NSStatusItem) -> CGWindowID? {
        guard let button = statusItem.button else { return nil }
        if let number = button.window?.windowNumber, let direct = CGWindowID(exactly: number),
           EngineWindowServer.ownerPID(direct) == getpid(), EngineWindowServer.bounds(direct) != nil {
            eventPIDs[direct] = getpid()
            return direct
        }
        let identifier = button.accessibilityIdentifier()
        guard hasAccessibility, !identifier.isEmpty,
              let windows = try? EngineWindowServer.menuBarWindows() else { return nil }
        let application = EngineAXApplication(pid: getpid(), bundleID: Bundle.main.bundleIdentifier,
                                              executable: Bundle.main.executableURL?.path, name: nil)
        let children = EngineAccessibility.items(in: [application]).filter { $0.identifier == identifier }
        guard children.count == 1, let child = children.first else { return nil }
        // The hosted window is titled with the item's autosave name. Prefer it:
        // AX frames lag the windows whenever an icon changes width, so matching
        // by position can then find nothing, or a neighbor.
        let titled = windows.filter { $0.title == statusItem.autosaveName }
        let matches = titled.count == 1 ? titled : windows.filter { child.matches($0.bounds) }
        guard matches.count == 1, let window = matches.first else { return nil }
        eventPIDs[window.id] = getpid()
        verifiedSources[window.id] = VerifiedSource(ownerPID: window.ownerPID, windowTitle: window.title,
                                                   source: child)
        return window.id
    }

    func sourcePID(for item: ManagedMenuItem) -> pid_t? {
        eventPIDs[item.windowID]
    }

    func discover() async throws -> [ManagedMenuItem] {
        guard hasAccessibility else { throw EngineError.accessibility }
        guard hasScreenRecording else { throw EngineError.recording }
        let windows = try EngineWindowServer.menuBarWindows()
        let applications = NSWorkspace.shared.runningApplications.compactMap { app -> EngineAXApplication? in
            guard app.isFinishedLaunching, !app.isTerminated,
                  app.activationPolicy != .prohibited else { return nil }
            return EngineAXApplication(pid: app.processIdentifier,
                                       bundleID: app.bundleIdentifier,
                                       executable: app.executableURL?.path,
                                       name: app.localizedName)
        }
        // AX calls can block on an unresponsive application. Bound each call and
        // keep them off the main thread so settings and recovery remain usable.
        let sources = await Task.detached(priority: .userInitiated) {
            EngineAccessibility.items(in: applications)
        }.value
        try Task.checkCancellation()

        mergedIdentities = []
        var provisional: [(EngineWindow, String?, String, pid_t?, Bool)] = []
        var ownWindowPIDs: [CGWindowID: pid_t] = [:]
        for window in windows {
            if window.ownerPID == getpid() {
                ownWindowPIDs[window.id] = getpid()
                continue
            }
            // On Tahoe the owner is Control Center, not the item's creator.
            // Matching AXExtrasMenuBar is required before trusting its identity.
            let matches = sources.filter { $0.matches(window.bounds) }
            let matched = matches.count == 1 ? matches.first : nil
            let resolved: EngineAXItem?
            if let matched {
                resolved = matched
                verifiedSources[window.id] = VerifiedSource(ownerPID: window.ownerPID,
                                                            windowTitle: window.title, source: matched)
            } else if matches.isEmpty, let verified = verifiedSources[window.id],
                      verified.ownerPID == window.ownerPID, verified.windowTitle == window.title,
                      let app = NSRunningApplication(processIdentifier: verified.source.pid),
                      !app.isTerminated,
                      (app.bundleIdentifier ?? app.executableURL?.path) == verified.source.namespace {
                // Hidden backing windows may disappear from AX while their
                // WindowServer identity remains valid. Trust only a previously
                // matched window from the same still-running source application.
                resolved = verified.source
            } else {
                resolved = nil
            }
            if resolved?.pid == getpid() {
                ownWindowPIDs[window.id] = getpid()
                continue
            }
            let source: EngineAXItem?
            if #available(macOS 26.0, *) {
                source = resolved
            } else {
                source = resolved?.pid == window.ownerPID ? resolved : nil
            }
            let legacyApp: NSRunningApplication? = if #available(macOS 26.0, *) {
                nil
            } else {
                NSRunningApplication(processIdentifier: window.ownerPID)
            }
            let namespace = source?.namespace ?? legacyApp?.bundleIdentifier
                ?? legacyApp?.executableURL?.path
            let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let token = source?.identifier.nonempty ?? title?.nonempty
                ?? ((source?.siblingCount == 1) ? "single-status-item" : nil)
            let identity = namespace.flatMap { namespace in
                token.map { token in "item:" + Self.component(namespace) + ":" + Self.component(token) }
            }.map { stableIdentity($0, window: window.id, persist: source?.siblingCount == 1) }
            let name = Self.displayName(source: source, legacyName: legacyApp?.localizedName,
                                        namespace: namespace, title: title)
            let pid = source?.pid ?? legacyApp?.processIdentifier
            // Privacy indicators and fixed system controls must never be hidden.
            let protected = Self.isProtectedSystemItem(namespace: namespace, title: title)
                || title == "System Status Item Clone"
            provisional.append((window, identity, name, pid, protected))
        }

        let counts = provisional.reduce(into: [String: Int]()) { counts, value in
            if let id = value.1 { counts[id, default: 0] += 1 }
        }
        var result: [ManagedMenuItem] = []
        var newPIDs = ownWindowPIDs
        for (window, identity, name, pid, protected) in provisional {
            let unique = identity.map { counts[$0] == 1 } ?? false
            let id: String
            if let identity, unique {
                id = identity
            } else {
                // Never save preferences for this session-only fallback.
                id = unidentifiedIDs[window.id] ?? "unidentified:" + UUID().uuidString
                unidentifiedIDs[window.id] = id
            }
            let captured = EngineWindowServer.capture(window.id)
            let image = captured.map { NSImage(cgImage: $0, size: window.bounds.size) }
                ?? cachedItems[window.id]?.image
            // A single unavailable backing store must not disable every other
            // icon. Keep that item visible until it can be represented safely.
            let movable = unique && pid != nil && !protected && captured != nil
            let item = ManagedMenuItem(id: id, windowID: window.id, name: name,
                                      image: image, bounds: window.bounds, isMovable: movable)
            result.append(item)
            if let pid { newPIDs[window.id] = pid }
        }
        if !result.isEmpty && result.allSatisfy({ $0.image == nil }) {
            throw EngineError.unavailable("menu bar icon capture failed; check Screen Recording permission")
        }
        eventPIDs = newPIDs
        cachedItems = Dictionary(uniqueKeysWithValues: result.map { ($0.windowID, $0) })
        unidentifiedIDs = unidentifiedIDs.filter { cachedItems[$0.key] != nil }
        let existingWindows = Set(windows.map(\.id))
        verifiedSources = verifiedSources.filter { existingWindows.contains($0.key) }
        windowIdentities = windowIdentities.filter { existingWindows.contains($0.key) }
        return result.sorted { lhs, rhs in
            lhs.bounds.minY == rhs.bounds.minY
                ? lhs.bounds.minX < rhs.bounds.minX : lhs.bounds.minY < rhs.bounds.minY
        }
    }

    func refresh(_ item: ManagedMenuItem) -> ManagedMenuItem? {
        guard let bounds = EngineWindowServer.bounds(item.windowID) else { return nil }
        return ManagedMenuItem(id: item.id, windowID: item.windowID, name: item.name,
                               image: item.image, bounds: bounds, isMovable: item.isMovable)
    }

    /// With `adjacent` false, any final position on the requested side counts.
    /// Drops into the part of a crowded menu bar hidden by the notch or the
    /// active app's menus land at the far left, not beside the target.
    func move(_ item: ManagedMenuItem, relativeTo windowID: CGWindowID, toRight: Bool,
              adjacent: Bool = true) async throws {
        guard hasAccessibility else { throw EngineError.accessibility }
        let ownPID = EngineWindowServer.ownerPID(item.windowID).flatMap { $0 == getpid() ? $0 : nil }
        guard item.isMovable, let pid = eventPIDs[item.windowID] ?? ownPID else { throw EngineError.unidentifiedItem }
        guard item.windowID != windowID else { return }
        guard !operating else { throw EngineError.busy }
        operating = true
        defer { operating = false }
        try await waitForIdleInput()
        _ = try await boundsWhenStable(item.windowID)
        _ = try await boundsWhenStable(windowID)
        if (try? hasPosition(item.windowID, relativeTo: windowID, toRight: toRight, adjacent: adjacent)) == true { return }

        for _ in 0..<3 {
            try Task.checkCancellation()
            let itemBounds = try await boundsWhenStable(item.windowID)
            let target = try await boundsWhenStable(windowID)
            // Command-down targets the source backing window at the destination
            // edge, including when the source or boundary edge is offscreen.
            // The release offset accounts for the source vacating its old slot.
            var start = CGPoint(x: toRight ? target.maxX : target.minX, y: target.minY)
            var end = start
            if toRight {
                if itemBounds.minX <= target.maxX { end.x -= itemBounds.width }
                else { start.x += 1 }
            } else {
                if itemBounds.maxX <= target.minX { end.x -= itemBounds.width }
                else { start.x -= 1 }
            }
            try await drag(item: item, pid: pid, targetWindow: windowID, start: start, end: end)
            // Completion means the observed final relative position is correct,
            // not merely that CGEvent.post returned successfully.
            for _ in 0..<25 {
                try Task.checkCancellation()
                if (try? hasPosition(item.windowID, relativeTo: windowID, toRight: toRight, adjacent: adjacent)) == true {
                    try await Task.sleep(for: .milliseconds(40))
                    if (try? hasPosition(item.windowID, relativeTo: windowID, toRight: toRight, adjacent: adjacent)) == true { return }
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        throw EngineError.moveFailed(item.name)
    }

    func click(_ item: ManagedMenuItem, rightClick: Bool) async throws {
        guard hasAccessibility else { throw EngineError.accessibility }
        guard !operating else { throw EngineError.busy }
        guard let current = refresh(item), eventPIDs[item.windowID] != nil else { throw EngineError.missingItem }
        guard EngineWindowServer.isFullyVisible(current.windowID, bounds: current.bounds) else {
            throw EngineError.itemNotVisible
        }
        operating = true
        defer { operating = false }
        try await waitForIdleInput()
        let point = CGPoint(x: current.bounds.midX, y: current.bounds.midY)
        let button: CGMouseButton = rightClick ? .right : .left
        guard let down = CGEvent(mouseEventSource: mouseSource,
                                 mouseType: rightClick ? .rightMouseDown : .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: button),
              let up = CGEvent(mouseEventSource: mouseSource,
                               mouseType: rightClick ? .rightMouseUp : .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: button) else { throw EngineError.eventDelivery }
        down.flags = []
        up.flags = []
        let oldCursor = CGEvent(source: nil)?.location
        let cursorHidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
        // Cleanup is synchronous and unconditional, including cancellation and
        // delivery timeouts after mouse-down.
        defer {
            up.post(tap: .cghidEventTap)
            if let oldCursor { CGWarpMouseCursorPosition(oldCursor) }
            if cursorHidden { CGDisplayShowCursor(CGMainDisplayID()) }
        }
        CGWarpMouseCursorPosition(point)
        try await EngineEventDelivery.sendVisible(down)
        try await Task.sleep(for: .milliseconds(25))
        try await EngineEventDelivery.sendVisible(up)
        // Hosted status buttons forward their action asynchronously over XPC.
        // Keep the cursor on its display until that native hit is consumed.
        try await Task.sleep(for: .milliseconds(150))
    }

    private func drag(item: ManagedMenuItem, pid: pid_t, targetWindow: CGWindowID,
                      start: CGPoint, end: CGPoint) async throws {
        let down = try event(type: .leftMouseDown, point: start, button: .left,
                             window: item.windowID, pid: pid, command: true, moving: true)
        let up = try event(type: .leftMouseUp, point: end, button: .left,
                           window: targetWindow, pid: pid, command: false, moving: true)
        let oldCursor = CGEvent(source: nil)?.location
        let cursorHidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
        defer {
            release(up, pid: pid)
            if let oldCursor { CGWarpMouseCursorPosition(oldCursor) }
            if cursorHidden { CGDisplayShowCursor(CGMainDisplayID()) }
        }
        try await EngineEventDelivery.send(down, pid: pid, forceProcessDelivery: true)
        // The backing window changes before Tahoe finishes laying out the
        // surrounding items. Releasing during that transition can cancel a drop.
        try await Task.sleep(for: .milliseconds(100))
        try await EngineEventDelivery.send(up, pid: pid, forceProcessDelivery: true)
        try await Task.sleep(for: .milliseconds(100))
    }

    private func release(_ event: CGEvent, pid: pid_t) {
        // Release through both routes even if taps could not be installed.
        event.flags = []
        event.post(tap: .cgSessionEventTap)
        event.postToPid(pid)
        event.postToPid(pid)
    }

    private func event(type: CGEventType, point: CGPoint, button: CGMouseButton,
                       window: CGWindowID, pid: pid_t, command: Bool, moving: Bool = false) throws -> CGEvent {
        guard let source = mouseSource,
              let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: button) else {
            throw EngineError.eventDelivery
        }
        source.localEventsSuppressionInterval = 0
        if let combined = CGEventSource(stateID: .combinedSessionState) {
            let allowed: CGEventFilterMask = [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents]
            combined.setLocalEventsFilterDuringSuppressionState(allowed, state: .eventSuppressionStateRemoteMouseDrag)
            combined.setLocalEventsFilterDuringSuppressionState(allowed, state: .eventSuppressionStateSuppressionInterval)
            combined.localEventsSuppressionInterval = 0
        }
        event.flags = command ? .maskCommand : []
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
        // 0x33 is WindowServer's target-window field, needed for Command moves.
        if moving {
            if let field = CGEventField(rawValue: 0x33) { event.setIntegerValueField(field, value: Int64(window)) }
        }
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        if !moving {
            event.setIntegerValueField(.mouseEventClickState,
                                      value: (type == .leftMouseDown || type == .rightMouseDown) ? 1 : 0)
        }
        return event
    }

    private func hasPosition(_ item: CGWindowID, relativeTo target: CGWindowID, toRight: Bool,
                             adjacent: Bool) throws -> Bool {
        guard let bounds = EngineWindowServer.bounds(item), let other = EngineWindowServer.bounds(target) else {
            throw EngineError.missingItem
        }
        let gap = toRight ? bounds.minX - other.maxX : other.minX - bounds.maxX
        return (adjacent ? abs(gap) <= 1 : gap >= -1)
            && abs(bounds.midY - other.midY) <= max(bounds.height, other.height)
    }

    private func boundsWhenStable(_ window: CGWindowID) async throws -> CGRect {
        var previous: CGRect?
        // Tahoe briefly replaces or shrinks hosted backing windows while a
        // native menu closes. Allow that transition to finish before a drag.
        for _ in 0..<40 {
            try Task.checkCancellation()
            if let current = EngineWindowServer.bounds(window) {
                if current == previous { return current }
                previous = current
            } else {
                previous = nil
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw EngineError.missingItem
    }

    private func waitForIdleInput() async throws {
        for _ in 0..<40 {
            try Task.checkCancellation()
            let modifiers = CGEventSource.flagsState(.combinedSessionState)
                .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
            if modifiers.isEmpty && !CGEventSource.buttonState(.combinedSessionState, button: .left)
                && !CGEventSource.buttonState(.combinedSessionState, button: .right) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw EngineError.userInput
    }

    private static func component(_ string: String) -> String {
        Data(string.utf8).base64EncodedString()
    }

    private static func displayName(source: EngineAXItem?, legacyName: String?, namespace: String?, title: String?) -> String {
        if namespace == "com.apple.controlcenter", let title {
            if title.hasPrefix("BentoBox") { return "Control Center" }
            if title == "AudioVideoModule" { return "Camera / microphone indicator" }
            if title == "WiFi" { return "Wi-Fi" }
            return title.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
        }
        if namespace == "com.apple.systemuiserver", title?.contains("TimeMachine") == true { return "Time Machine" }
        let appName = source?.name.nonempty ?? legacyName
        if let appName, let title, source?.siblingCount ?? 0 > 1, title != "Item-0" {
            return appName + " — " + title
        }
        return appName ?? title?.nonempty ?? "Unidentified menu bar icon"
    }

    private static func isProtectedSystemItem(namespace: String?, title: String?) -> Bool {
        guard let namespace else { return true }
        // Conservative treatment avoids hiding privacy/capture indicators.
        if namespace == "com.apple.screencaptureui" { return true }
        if namespace == "com.apple.controlcenter" {
            return ["Clock", "BentoBox", "BentoBox-0", "AudioVideoModule", "FaceTime"]
                .contains(title ?? "") || title?.hasPrefix("Privacy") == true
        }
        return namespace == "com.apple.systemuiserver" && title == "Siri"
    }
}

private extension String {
    var nonempty: String? { isEmpty ? nil : self }
}
