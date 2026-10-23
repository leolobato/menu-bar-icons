import AppKit
import ServiceManagement

@MainActor
final class StatusBarController: NSObject {
    private let divider: NSStatusItem
    private let control: NSStatusItem
    private var policy: VisibilityPolicy
    private var refreshTask: Task<Void, Never>?
    private var isSettling = true
    private var placementIsValid = true
    private let expandedWidth: CGFloat = 18
    private static let configuredKey = "HasArrangedIcons"
    private static let autoShowKey = "AutomaticallyShowOnNotchlessPrimary"

    override init() {
        policy = VisibilityPolicy(isConfigured: UserDefaults.standard.bool(forKey: Self.configuredKey))
        UserDefaults.standard.register(defaults: [Self.autoShowKey: true])
        policy.setAutoShow(UserDefaults.standard.bool(forKey: Self.autoShowKey))
        // AppKit stores positions under these keys. Seed only on first creation;
        // subsequently the user's Command-drag arrangement takes precedence.
        let defaults = UserDefaults.standard
        for (name, position) in [("Toggle", 0), ("Divider", 1)] {
            let key = "NSStatusItem Preferred Position \(name)"
            if defaults.object(forKey: key) == nil { defaults.set(position, forKey: key) }
        }
        control = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        control.autosaveName = "Toggle"
        divider = NSStatusBar.system.statusItem(withLength: expandedWidth)
        divider.autosaveName = "Divider"
        super.init()

        divider.button?.title = "│"
        divider.button?.toolTip = "Command-drag: hidden icons on the left, always-visible icons on the right"
        divider.button?.target = self
        divider.button?.action = #selector(showMenu)
        control.button?.target = self
        control.button?.action = #selector(controlClicked)
        control.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        NotificationCenter.default.addObserver(self, selector: #selector(scheduleRefresh),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(scheduleRefresh),
            name: NSWorkspace.didWakeNotification, object: nil)
        scheduleRefresh()
    }

    @objc private func scheduleRefresh() {
        refreshTask?.cancel()
        isSettling = true
        applyVisibility()
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self else { return }
            let mode: DisplayMode
            if let primary = NSScreen.screens.first {
                mode = primary.safeAreaInsets.top > 0 ? .notched : .notchless
            } else {
                mode = .unknown
            }
            policy.updateDisplay(mode)
            isSettling = false
            applyVisibility()
        }
    }

    private func applyVisibility() {
        // Never expand the spacer across our own control. Invalid arrangements
        // fail open and remain recoverable by reopening the app from Finder.
        if divider.length <= expandedWidth {
            if let dividerFrame = divider.button?.window?.frame,
               let controlFrame = control.button?.window?.frame {
                placementIsValid = dividerFrame.maxX <= controlFrame.minX + 1
            } else {
                placementIsValid = false
            }
        }
        let collapsed = policy.isCollapsed && !isSettling && placementIsValid
        divider.length = collapsed ? 10_000 : expandedWidth
        divider.button?.title = collapsed ? "" : "│"
        control.button?.image = NSImage(systemSymbolName: collapsed ? "chevron.left" : "chevron.right",
            accessibilityDescription: collapsed ? "Show hidden icons" : "Menu Bar Icons")
        control.button?.toolTip = policy.isConfigured
            ? "Menu Bar Icons — click to toggle, right-click for options"
            : "Menu Bar Icons — right-click to finish arranging icons"
    }

    @objc private func controlClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || !policy.canCollapse || !placementIsValid {
            showMenu()
        } else {
            policy.toggle()
            applyVisibility()
        }
    }

    @objc private func toggle() {
        policy.toggle()
        applyVisibility()
    }

    @objc func beginArranging() {
        policy.setConfigured(false)
        UserDefaults.standard.set(false, forKey: Self.configuredKey)
        applyVisibility()
        let alert = NSAlert()
        alert.messageText = "Arrange your menu bar icons"
        alert.informativeText = "Hold Command and drag icons. Put icons to collapse LEFT of │. Keep essential icons and this app’s arrow RIGHT of │.\n\nWhen you’re done, right-click the arrow and choose Finish Arranging. Icons stay expanded until then."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func finishArranging() {
        policy.setConfigured(true)
        applyVisibility()
        guard placementIsValid else {
            policy.setConfigured(false)
            let alert = NSAlert()
            alert.messageText = "Move the arrow to the right of the divider"
            alert.informativeText = "Hold Command and drag the arrow to the right of │, then choose Finish Arranging again."
            alert.runModal()
            return
        }
        UserDefaults.standard.set(true, forKey: Self.configuredKey)
    }

    @objc private func showMenu() {
        guard let button = control.button else { return }
        let menu = NSMenu()
        let status: String
        if !policy.isConfigured { status = "Arrange icons, then finish below" }
        else if !placementIsValid { status = "Move the arrow right of the divider" }
        else if policy.mode == .notchless && policy.autoShow { status = "All icons shown on this primary display" }
        else if isSettling || policy.mode == .unknown { status = "Waiting for display configuration" }
        else { status = "Click the arrow to show or hide icons" }
        menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        if policy.isConfigured {
            let item = menu.addItem(withTitle: policy.isCollapsed ? "Show Hidden Icons" : "Hide Icons",
                action: #selector(toggle), keyEquivalent: "")
            item.target = self
            item.isEnabled = policy.canCollapse && !isSettling && placementIsValid
        } else {
            menu.addItem(withTitle: "Finish Arranging", action: #selector(finishArranging), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Arrange Icons…", action: #selector(beginArranging), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let automatic = menu.addItem(withTitle: "Auto-show on Notchless Primary Display", action: #selector(toggleAutoShow), keyEquivalent: "")
        automatic.target = self
        automatic.state = policy.autoShow ? .on : .off
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        if SMAppService.mainApp.status == .requiresApproval {
            menu.addItem(withTitle: "Approve in Login Items…", action: #selector(openLoginSettings), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Menu Bar Icons", action: #selector(quit), keyEquivalent: "q").target = self
        menu.autoenablesItems = false
        menu.items.filter { $0.action == nil }.forEach { $0.isEnabled = false }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
    }

    @objc private func toggleAutoShow() {
        policy.setAutoShow(!policy.autoShow)
        UserDefaults.standard.set(policy.autoShow, forKey: Self.autoShowKey)
        applyVisibility()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval { openLoginSettings() }
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
    @objc private func quit() { NSApp.terminate(nil) }

    func stop() {
        refreshTask?.cancel()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        divider.length = expandedWidth
        NSStatusBar.system.removeStatusItem(divider)
        NSStatusBar.system.removeStatusItem(control)
    }
}
