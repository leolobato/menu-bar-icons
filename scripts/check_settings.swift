import AppKit
import Foundation

@main
struct CheckSettings {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "org.lobato.menubaricons.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        precondition(model.autoShow && model.hiddenIDs.isEmpty)
        model.items = [
            IconRow(id: "stable", name: "Fixture", image: nil, prioritized: true, canMove: true),
            IconRow(id: "fixed", name: "Fixed", image: nil, prioritized: true, canMove: false)
        ]
        model.setPrioritized("stable", false)
        model.setPrioritized("fixed", false)
        model.setPrioritized("unknown", false)
        model.autoShow = false
        model.appearance = .dark
        let reloaded = AppModel(defaults: defaults)
        precondition(reloaded.hiddenIDs == ["stable"])
        precondition(!reloaded.autoShow && reloaded.appearance == .dark)
        model.setPrioritized("stable", true)
        precondition(AppModel(defaults: defaults).hiddenIDs.isEmpty)
        print("Settings persistence: PASS (pinning, immovable/unknown safety, auto-show, appearance)")
    }
}
