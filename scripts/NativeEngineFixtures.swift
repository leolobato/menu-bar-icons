import AppKit
import ApplicationServices

private func report(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private struct FixtureFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Desktop integration test. It creates and moves only its own disposable
/// status items. Other applications are discovered read-only by the engine.
@MainActor
private final class FixtureApplication: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let names = ["NativeEngineFixtureControl", "NativeEngineFixtureBoundary", "NativeEngineFixtureTarget"]
    private let engine = MenuBarItemEngine()
    private var fixtures: [NSStatusItem] = []
    private var savedPositions: [String: Any] = [:]
    private var menuOpened = false
    private var fixtureMenu: NSMenu?
    private var stage = "setup"

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard engine.hasAccessibility, engine.hasScreenRecording else {
            report("Native test requires existing Accessibility and Screen Recording permissions for its execution host. It does not request permissions.")
            exit(1)
        }
        for (index, name) in names.enumerated() {
            let key = "NSStatusItem Preferred Position " + name
            savedPositions[key] = UserDefaults.standard.object(forKey: key)
            // The laptop may already have overflowed icons behind its notch.
            // Put fixture anchors in the usable right-hand menu bar region.
            UserDefaults.standard.set(index, forKey: key)
            let item = NSStatusBar.system.statusItem(withLength: index == 1 ? 1 : 34)
            item.autosaveName = NSStatusItem.AutosaveName(name)
            item.button?.title = index == 1 ? "" : (index == 0 ? "FC" : "FT")
            item.button?.setAccessibilityIdentifier(name)
            fixtures.append(item)
        }
        let menu = NSMenu(title: "Native engine fixture")
        menu.addItem(NSMenuItem(title: "Harmless fixture menu", action: nil, keyEquivalent: ""))
        menu.delegate = self
        fixtureMenu = menu
        fixtures[2].button?.target = self
        fixtures[2].button?.action = #selector(openFixtureMenu)
        fixtures[2].button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self else { return }
            self.finish(code: 124, message: "FAIL: native fixture timed out")
        }
        Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(500))
                try await self.verify()
                self.finish(code: 0, message: "PASS: same-process fixture discovery, boundary move, hide, capture, reveal, native click, and restoration")
            } catch {
                let frames = self.fixtures.map { fixture in
                    self.engine.statusWindowID(for: fixture).flatMap(EngineWindowServer.bounds)
                }
                report("Fixture frames on failure: \(frames)")
                self.finish(code: 1, message: "FAIL during \(self.stage): " + error.localizedDescription)
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpened = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { menu.cancelTracking() }
    }

    @objc private func openFixtureMenu() {
        guard let button = fixtures[2].button else { return }
        report("Fixture action: NSApp.currentEvent.type.rawValue=\(String(describing: NSApp.currentEvent?.type.rawValue))")
        fixtureMenu?.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    private func verify() async throws {
        let discovered = try await engine.discover()
        let control = try managed(0)
        var boundary = try managed(1)
        let target = try managed(2)
        guard !discovered.contains(where: { [control.windowID, boundary.windowID, target.windowID].contains($0.windowID) }) else {
            throw FixtureFailure("discover() included its own fixtures")
        }
        guard engine.sourcePID(for: target) == getpid() else { throw FixtureFailure("fixture creator PID did not resolve") }
        guard EngineWindowServer.isFullyVisible(control.windowID, bounds: control.bounds) else {
            throw FixtureFailure("fixture control is clipped; a usable visible anchor is required")
        }
        report("Hosted fixture IDs: \([control.windowID, boundary.windowID, target.windowID]); AppKit proxy IDs: \(fixtures.map { $0.button?.window?.windowNumber ?? -1 })")

        stage = "own boundary move"
        try await engine.move(boundary, relativeTo: control.windowID, toRight: true)
        try adjacent(boundary, to: control, right: true)
        try await engine.move(boundary, relativeTo: control.windowID, toRight: false)
        try adjacent(boundary, to: control, right: false)
        stage = "visible target movement"
        try await engine.move(target, relativeTo: boundary.windowID, toRight: false)
        try await engine.move(target, relativeTo: control.windowID, toRight: true)
        try adjacent(target, to: control, right: true)
        try await engine.move(target, relativeTo: boundary.windowID, toRight: false)
        try adjacent(target, to: boundary, right: false)

        stage = "hiding and capture"
        // A spacer collapses every item to its left. Recreate this fixture at
        // the far left before expanding it, so real application icons remain
        // on its right and only our target is deliberately hidden.
        try await engine.move(target, relativeTo: control.windowID, toRight: true)
        NSStatusBar.system.removeStatusItem(fixtures[1])
        UserDefaults.standard.set(10_000, forKey: "NSStatusItem Preferred Position " + names[1])
        let leftBoundary = NSStatusBar.system.statusItem(withLength: 1)
        leftBoundary.autosaveName = NSStatusItem.AutosaveName(names[1])
        leftBoundary.button?.setAccessibilityIdentifier(names[1])
        fixtures[1] = leftBoundary
        try await Task.sleep(for: .milliseconds(200))
        boundary = try managed(1)
        fixtures[1].length = 10_000
        try await Task.sleep(for: .milliseconds(200))
        try await engine.move(target, relativeTo: boundary.windowID, toRight: false)
        try adjacent(target, to: boundary, right: false)
        guard let hidden = engine.refresh(target),
              !EngineWindowServer.isFullyVisible(hidden.windowID, bounds: hidden.bounds),
              let image = EngineWindowServer.capture(hidden.windowID), image.width > 0, image.height > 0 else {
            throw FixtureFailure("fixture was not hidden with a capturable backing image")
        }
        report("Captured hidden fixture at \(hidden.bounds)")
        stage = "hidden target reveal"
        try await engine.move(target, relativeTo: control.windowID, toRight: true)
        try adjacent(target, to: control, right: true)
        guard let shown = engine.refresh(target), EngineWindowServer.isFullyVisible(shown.windowID, bounds: shown.bounds) else {
            throw FixtureFailure("revealed fixture is not fully visible")
        }
        stage = "native menu click"
        try await engine.click(target, rightClick: false)
        try await Task.sleep(for: .milliseconds(250))
        guard menuOpened else { throw FixtureFailure("native menu did not open after the click") }
        stage = "native right click"
        menuOpened = false
        try await engine.click(target, rightClick: true)
        try await Task.sleep(for: .milliseconds(250))
        guard menuOpened else { throw FixtureFailure("native menu did not open after the right click") }
        stage = "restore to hidden position"
        try await engine.move(target, relativeTo: boundary.windowID, toRight: false)
        try adjacent(target, to: boundary, right: false)
        guard let restored = engine.refresh(target),
              !EngineWindowServer.isFullyVisible(restored.windowID, bounds: restored.bounds) else {
            throw FixtureFailure("fixture was not restored to its hidden position")
        }
    }

    private func managed(_ index: Int) throws -> ManagedMenuItem {
        guard let id = engine.statusWindowID(for: fixtures[index]),
              let bounds = EngineWindowServer.bounds(id) else { throw FixtureFailure("could not resolve fixture hosted window") }
        return ManagedMenuItem(id: "fixture:\(index)", windowID: id, name: names[index],
                               image: nil, bounds: bounds, isMovable: true)
    }

    private func adjacent(_ source: ManagedMenuItem, to target: ManagedMenuItem, right: Bool) throws {
        guard let lhs = engine.refresh(source)?.bounds, let rhs = engine.refresh(target)?.bounds,
              abs((right ? lhs.minX - rhs.maxX : lhs.maxX - rhs.minX)) <= 1,
              abs(lhs.midY - rhs.midY) <= 1 else { throw FixtureFailure("fixture did not reach the requested adjacency") }
    }

    private func finish(code: Int32, message: String) -> Never {
        fixtureMenu?.cancelTracking()
        // Cleanup also runs on every assertion failure and the watchdog timeout.
        let point = CGEvent(source: nil)?.location ?? .zero
        if let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                            mouseCursorPosition: point, mouseButton: .left) { up.post(tap: .cgSessionEventTap) }
        for fixture in fixtures { NSStatusBar.system.removeStatusItem(fixture) }
        for name in names {
            let key = "NSStatusItem Preferred Position " + name
            if let previous = savedPositions[key] { UserDefaults.standard.set(previous, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        report(message)
        exit(code)
    }
}

@main
private struct NativeEngineFixtures {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = FixtureApplication()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
