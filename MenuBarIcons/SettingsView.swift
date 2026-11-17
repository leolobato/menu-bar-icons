import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedPane = Pane.general

    private enum Pane: String, CaseIterable, Identifiable {
        case general = "General", icons = "Icons", permissions = "Permissions"
        var id: Self { self }
    }

    private var palette: MenuBarIconsPalette { MenuBarIconsPalette(scheme: colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings section", selection: $selectedPane) {
                ForEach(Pane.allCases) { pane in Text(pane.rawValue).tag(pane) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 360)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)

            Divider()

            Group {
                switch selectedPane {
                case .general: general
                case .icons: icons
                case .permissions: permissions
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 640, height: 560)
        .background(palette.canvas)
        .foregroundStyle(palette.foreground)
        .tint(palette.accent)
        .preferredColorScheme(model.appearance.colorScheme)
        .task { await model.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refresh() } }
        }
    }

    private var hasMissingPermissions: Bool { !model.hasAccessibility || !model.hasScreenRecording }

    private var general: some View {
        pane {
            if hasMissingPermissions { feedback }
            Section("Appearance") {
                Picker("Appearance", selection: $model.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
                help("System follows macOS. Light or Dark overrides the appearance for every Menu Bar Icons window.")
            }
            Section("Menu bar") {
                Toggle("Automatically show icons on a notchless primary display", isOn: $model.autoShow)
                help("When your primary display has no notch, keep your menu bar icons visible without opening the overflow strip.")
            }
            Section("Startup") {
                Toggle("Launch at login", isOn: $model.launchAtLogin)
                Button("Open Login Items Settings…") { model.openLoginSettings() }
                help("macOS may ask you to approve Menu Bar Icons in Login Items.")
            }
            if !hasMissingPermissions { feedback }
        }
    }

    private var icons: some View {
        pane {
            if hasMissingPermissions { feedback }
            Section {
                HStack {
                    Text("Menu bar icons").font(.headline)
                    Spacer()
                    refreshButton
                }
                help("Prioritized icons stay in the menu bar while there is room. Icons that don’t fit, and all other movable icons, appear in the overflow strip.")
                if model.items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No menu bar icons found").font(.callout.weight(.medium))
                        help("Check permissions, then refresh. Open the apps whose menu bar icons you want to manage.")
                    }
                    .padding(.vertical, 8)
                } else {
                    ForEach(model.items) { item in
                        iconRow(item)
                    }
                }
            }
            if !hasMissingPermissions { feedback }
        }
    }

    private var permissions: some View {
        pane {
            Section("Accessibility") {
                permissionStatus(granted: model.hasAccessibility)
                help("Allows Menu Bar Icons to identify, move, and open your menu bar items.")
                Button(model.hasAccessibility ? "Open Accessibility Settings…" : "Allow Accessibility…") {
                    model.requestAccessibility()
                }
                if !model.hasAccessibility {
                    help("If the switch is already on, turn it off and on again. An older build’s approval may no longer match this app. If that does not help, remove the entry and add this copy from Applications.")
                }
            }
            Section("Screen Recording") {
                permissionStatus(granted: model.hasScreenRecording)
                help("Allows the overflow strip to show snapshots of your actual menu bar icons. Without access, all icons stay visible in the menu bar.")
                Button(model.hasScreenRecording ? "Open Screen Recording Settings…" : "Allow Screen Recording…") {
                    model.requestScreenRecording()
                }
            }
            Section {
                HStack {
                    help("After changing access in System Settings, return here and refresh. macOS may require you to quit and reopen the app.")
                    Spacer(minLength: 16)
                    refreshButton
                }
            }
            feedback
        }
    }

    private func iconRow(_ item: IconRow) -> some View {
        HStack(spacing: 12) {
            Group {
                if item.name == "Clock", !item.canMove {
                    Image(systemName: "clock")
                        .font(.system(size: 18))
                } else if let image = item.image {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "rectangle.dashed")
                        .foregroundStyle(.secondary)
                        .help("Icon preview unavailable")
                }
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(1)
                if !item.canMove {
                    help("This item cannot be identified or moved safely.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Prioritize")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()
            Toggle("Prioritize", isOn: Binding(
                get: { item.prioritized },
                set: { model.setPrioritized(item.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .fixedSize()
            .disabled(!item.canMove || model.isRefreshing)
            .accessibilityLabel("Prioritize \(item.name) in the menu bar")
        }
        .padding(.vertical, 3)
    }

    private var refreshButton: some View {
        Button {
            Task { await model.refresh() }
        } label: {
            Label(model.isRefreshing ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(model.isRefreshing)
    }

    @ViewBuilder private var feedback: some View {
        if let message = model.errorMessage, !message.isEmpty {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                missingPermissionButtons
            }
        } else if !model.hasAccessibility || !model.hasScreenRecording {
            Section("Permissions needed") {
                missingPermissionButtons
            }
        }
        if !model.statusMessage.isEmpty {
            Section { help(model.statusMessage) }
        }
    }

    @ViewBuilder private var missingPermissionButtons: some View {
        if !model.hasAccessibility {
            Button("Open Accessibility Settings…") { model.openAccessibilitySettings() }
        }
        if !model.hasScreenRecording {
            Button("Open Screen Recording Settings…") { model.openScreenRecordingSettings() }
        }
    }

    private func permissionStatus(granted: Bool) -> some View {
        LabeledContent("Status") {
            Label(granted ? "Allowed" : "Access needed", systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(granted ? palette.accent : .secondary)
        }
    }

    private func pane<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Form { content() }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(palette.canvas)
    }

    private func help(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
