enum DisplayMode {
    case unknown, notched, notchless
}

struct VisibilityPolicy {
    private(set) var isConfigured: Bool
    private(set) var mode: DisplayMode = .unknown
    private(set) var isCollapsed = false
    private(set) var autoShow = true

    var canCollapse: Bool {
        isConfigured && mode != .unknown && (mode == .notched || !autoShow)
    }

    mutating func updateDisplay(_ newMode: DisplayMode) {
        guard mode != newMode else { return }
        mode = newMode
        isCollapsed = canCollapse
    }

    mutating func toggle() {
        guard canCollapse else { return }
        isCollapsed.toggle()
    }

    mutating func setConfigured(_ configured: Bool) {
        isConfigured = configured
        isCollapsed = canCollapse
    }

    mutating func setAutoShow(_ enabled: Bool) {
        guard autoShow != enabled else { return }
        autoShow = enabled
        isCollapsed = canCollapse
    }
}
