import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    private var palette: MenuBarIconsPalette { MenuBarIconsPalette(scheme: colorScheme) }

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            icons.tabItem { Label("Icons", systemImage: "menubar.rectangle") }
            permissions.tabItem { Label("Permissions", systemImage: "hand.raised") }
        }
        .tabViewStyle(.grouped)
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

    private var general: some View {
        pane {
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
            feedback
        }
    }

    private var icons: some View {
        pane {
            Section {
                HStack {
                    Text("Menu bar icons").font(.headline)
                    Spacer()
                    refreshButton
                }
                help("Keep essential icons in the menu bar. Other movable icons appear in the overflow strip.")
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
            feedback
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
                if let image = item.image {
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
            Text("Always visible")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()
            Toggle("Always visible", isOn: Binding(
                get: { item.alwaysVisible },
                set: { model.setAlwaysVisible(item.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .fixedSize()
            .disabled(!item.canMove || model.isRefreshing)
            .accessibilityLabel("Always show \(item.name)")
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
            }
        }
        if !model.statusMessage.isEmpty {
            Section { help(model.statusMessage) }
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
