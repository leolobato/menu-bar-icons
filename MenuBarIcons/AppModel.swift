import AppKit
import Observation
import ServiceManagement

struct IconRow: Identifiable {
    let id: String
    let name: String
    let image: NSImage?
    let prioritized: Bool
    let canMove: Bool
}

@MainActor @Observable
final class AppModel {
    var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "Appearance")
            NSApp.appearance = appearance.nativeAppearance
            appearanceChanged?()
        }
    }
    var autoShow: Bool {
        didSet {
            defaults.set(autoShow, forKey: "AutomaticallyShowOnNotchlessPrimary")
            configurationChanged?()
        }
    }
    var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                if SMAppService.mainApp.status == .requiresApproval { openLoginSettings() }
            } catch {
                errorMessage = error.localizedDescription
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
    var items: [IconRow] = []
    var hasAccessibility = false
    var hasScreenRecording = false
    var isRefreshing = false
    var errorMessage: String?
    var statusMessage = "Checking menu bar…"
    private(set) var hiddenIDs: Set<String>

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var configurationChanged: (() -> Void)?
    @ObservationIgnored var appearanceChanged: (() -> Void)?
    @ObservationIgnored var refreshHandler: (() async -> Void)?
    @ObservationIgnored var accessibilityHandler: (() -> Void)?
    @ObservationIgnored var recordingHandler: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["AutomaticallyShowOnNotchlessPrimary": true])
        autoShow = defaults.bool(forKey: "AutomaticallyShowOnNotchlessPrimary")
        appearance = AppAppearance(rawValue: defaults.string(forKey: "Appearance") ?? "system") ?? .system
        hiddenIDs = Set(defaults.stringArray(forKey: "HiddenIconIDs") ?? [])
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var policy: OverflowPolicy { OverflowPolicy(hiddenIDs: hiddenIDs, autoShow: autoShow) }

    func setPrioritized(_ id: String, _ value: Bool) {
        guard items.contains(where: { $0.id == id && $0.canMove }) else { return }
        if value { hiddenIDs.remove(id) } else { hiddenIDs.insert(id) }
        defaults.set(hiddenIDs.sorted(), forKey: "HiddenIconIDs")
        items = items.map { row in
            IconRow(id: row.id, name: row.name, image: row.image,
                prioritized: !policy.shouldHide(id: row.id, canMove: row.canMove), canMove: row.canMove)
        }
        configurationChanged?()
    }

    /// Keeps an icon hidden when its saved identity turns out to be a status
    /// variant of the identity it now reports.
    func adoptIdentityMerges(_ merges: [(variant: String, canonical: String)]) {
        let adopted = merges.filter { hiddenIDs.contains($0.variant) }.map(\.canonical)
        guard !hiddenIDs.isSuperset(of: adopted) else { return }
        hiddenIDs.formUnion(adopted)
        defaults.set(hiddenIDs.sorted(), forKey: "HiddenIconIDs")
    }

    func refresh() async { await refreshHandler?() }
    func requestAccessibility() { accessibilityHandler?() }
    func requestScreenRecording() { recordingHandler?() }
    func openAccessibilitySettings() { openPrivacySettings("Privacy_Accessibility") }
    func openScreenRecordingSettings() { openPrivacySettings("Privacy_ScreenCapture") }
    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func openPrivacySettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) else { return }
        NSWorkspace.shared.open(url)
    }
}
