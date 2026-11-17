import AppKit
import SwiftUI

@MainActor
final class OverflowPanel {
    private var panel: NSPanel?
    private var localMonitor: EventMonitorToken?
    private var globalMonitor: EventMonitorToken?
    private var anchor = NSRect.zero
    private var screen: NSScreen?
    private var hosting: NSHostingView<OverflowContent>?
    private var onSelect: (String, Bool) -> Void = { _, _ in }
    private var onSettings: () -> Void = {}

    var isVisible: Bool { panel?.isVisible == true }

    func show(
        items: [IconRow],
        anchor: NSRect,
        screen: NSScreen,
        appearance: AppAppearance,
        onSelect: @escaping (String, Bool) -> Void,
        onSettings: @escaping () -> Void
    ) {
        close()
        self.anchor = anchor
        self.screen = screen
        self.onSelect = onSelect
        self.onSettings = onSettings

        let panel = OverflowWindow(
            contentRect: frame(for: items),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.appearance = appearance.nativeAppearance
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.setAccessibilityLabel("Hidden menu bar icons")

        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        // Mask the backdrop as well as the content. Layer clipping alone leaves
        // the behind-window material and window shadow rectangular at the corners.
        let radius: CGFloat = 12
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        material.maskImage = mask
        material.wantsLayer = true
        material.layer?.cornerRadius = radius
        material.layer?.masksToBounds = true
        let hosting = NSHostingView(rootView: content(for: items))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: material.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: material.bottomAnchor)
        ])
        panel.contentView = material
        self.panel = panel
        self.hosting = hosting
        installDismissalMonitors()
        // Keep the current application active so an icon can open its real menu.
        panel.orderFrontRegardless()
    }

    /// Replaces the icons of the open panel without closing it.
    func update(items: [IconRow]) {
        guard let panel, let hosting else { return }
        hosting.rootView = content(for: items)
        panel.setFrame(frame(for: items), display: true)
    }

    private func content(for items: [IconRow]) -> OverflowContent {
        OverflowContent(
            items: items,
            onSelect: { [weak self] id, rightClick in
                guard let self else { return }
                let onSelect = self.onSelect
                self.close()
                onSelect(id, rightClick)
            },
            onSettings: { [weak self] in
                guard let self else { return }
                let onSettings = self.onSettings
                self.close()
                onSettings()
            }
        )
    }

    private func frame(for items: [IconRow]) -> NSRect {
        guard let screen else { return .zero }
        let availableWidth = max(1, screen.visibleFrame.width - 24)
        let itemWidth = items.reduce(CGFloat.zero) { $0 + OverflowIconButton.width(for: $1) + 4 }
        let width = min(availableWidth, items.isEmpty ? 320 : max(140, itemWidth + 74))
        let height: CGFloat = items.isEmpty ? 112 : 60
        let bounds = screen.visibleFrame.insetBy(dx: 12, dy: 8)
        let x = min(max(anchor.midX - width / 2, bounds.minX), bounds.maxX - width)
        let y = max(bounds.minY, min(anchor.minY - height - 6, bounds.maxY - height))
        return NSRect(x: x, y: y, width: width, height: height)
    }

    func close() {
        localMonitor?.cancel()
        globalMonitor?.cancel()
        localMonitor = nil
        globalMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        hosting = nil
    }

    private func installDismissalMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.close()
                    return nil
                }
            } else if event.window !== self.panel && !self.anchor.contains(NSEvent.mouseLocation) {
                self.close()
            }
            return event
        }
        localMonitor = local.map(EventMonitorToken.init)
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            guard event.type != .keyDown || event.keyCode == 53 else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                // The status item owns its toggle action on mouse-up.
                if event.type == .keyDown || !self.anchor.contains(NSEvent.mouseLocation) {
                    self.close()
                }
            }
        }
        globalMonitor = global.map(EventMonitorToken.init)
    }

    deinit {
        localMonitor?.cancel()
        globalMonitor?.cancel()
    }
}

// AppKit's opaque tokens can be removed from a nonisolated deinitializer.
// The token is immutable and is only ever returned to removeMonitor(_:).
private final class EventMonitorToken: @unchecked Sendable {
    private let value: Any
    init(_ value: Any) { self.value = value }
    func cancel() { NSEvent.removeMonitor(value) }
}

private final class OverflowWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct OverflowContent: View {
    let items: [IconRow]
    let onSelect: (String, Bool) -> Void
    let onSettings: () -> Void

    var body: some View {
        Group {
            if items.isEmpty {
                VStack(spacing: 10) {
                    Text("No hidden icons available")
                        .font(.callout.weight(.medium))
                    Button("Open Settings…", action: onSettings)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 8) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(items) { item in
                                OverflowIconButton(item: item) { rightClick in
                                    onSelect(item.id, rightClick)
                                }
                                .frame(width: OverflowIconButton.width(for: item), height: 36)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    Divider().frame(height: 24)
                    Button(action: onSettings) {
                        Image(systemName: "gearshape")
                            .frame(width: 24, height: 30)
                    }
                    .buttonStyle(.plain)
                    .help("Menu Bar Icons Settings")
                    .accessibilityLabel("Open Menu Bar Icons Settings")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
        }
    }
}

private struct OverflowIconButton: NSViewRepresentable {
    let item: IconRow
    let onSelect: (Bool) -> Void

    static func width(for item: IconRow) -> CGFloat {
        guard let image = item.image, image.size.height > 0 else { return 100 }
        return max(32, min(120, image.size.width / image.size.height * 22 + 12))
    }

    func makeNSView(context: Context) -> MenuIconButton {
        let button = MenuIconButton()
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.imageScaling = .scaleProportionallyDown
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.setButtonType(.momentaryChange)
        button.target = button
        button.action = #selector(MenuIconButton.selectIcon)
        return button
    }

    func updateNSView(_ button: MenuIconButton, context: Context) {
        button.onSelect = onSelect
        button.image = item.image
        button.title = item.image == nil ? item.name : ""
        button.imagePosition = item.image == nil ? .noImage : .imageOnly
        button.toolTip = item.image == nil ? "\(item.name) — icon preview unavailable" : item.name
        button.setAccessibilityLabel(item.name)
        button.setAccessibilityHelp("Open menu. Right-click for alternate actions.")
    }
}

private final class MenuIconButton: NSButton {
    var onSelect: ((Bool) -> Void)?

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc func selectIcon() { onSelect?(false) }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onSelect?(true)
    }
}
