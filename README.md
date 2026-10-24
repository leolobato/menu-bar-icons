<p align="center">
  <img src="docs/assets/app-icon.png" alt="Menu Bar Icons app icon" width="160" />
</p>

# Menu Bar Icons

A small macOS utility with one visible menu-bar button and a custom overflow bar for the icons you choose to hide.

- **Left-click the grid button** to open or close the floating overflow bar.
- **Click an overflow icon** to open its actual app menu. Right-click supports alternate actions.
- **Right-click the grid button → Settings…** to choose icons and preferences.

## Settings

The settings window follows the sibling Meetings app: a native tabbed window, grouped sections, and System / Light / Dark appearance.

- **General:** appearance, launch at login, and **Automatically show icons on a notchless primary display** (on by default). This follows the primary display, not simply any connected monitor.
- **Icons:** turn off **Always visible** for icons that belong in the overflow bar. New icons stay visible by default. Choices are saved per identifiable item.
- **Permissions:** grant Accessibility for identifying, moving, and activating icons, and Screen Recording for capturing their actual appearance. Captures stay in memory. Missing permissions keep icons visible.

Quit Ice or other menu-bar managers before using this app. An invisible internal spacer hides the selected group; there is no divider to arrange. The app moves that boundary and selected hidden icons, leaving pinned icons in place. macOS still limits how many visible icons physically fit.

Unknown or protected icons stay visible. On macOS 26, Control Center hosts many third-party icons, so the app resolves the originating application before saving a choice. Private WindowServer APIs are isolated in `MenuBarIcons/Engine` and failures leave the menu bar expanded.

The overflow bar displays captured icons and temporarily brings a selected native item into accessible menu-bar space to open its real interface. Its icon is restored after that interface closes. If macOS cannot complete an operation, the app reveals icons and reports the error in Settings.

Reopen the app from Finder to open Settings. Quitting removes the internal spacer and reveals the hidden group. Chauffeur's keyboard shortcut is being fixed separately in its repository.

The app icon uses two editable SVG layers in `MenuBarIcons/AppIcon.icon`, matching the sibling projects’ Icon Composer format. Xcode compiles the vector artwork into the app’s icon resources.

## Build

Requires macOS 15+, Xcode 26+ and XcodeGen. No third-party Swift dependencies.

```sh
make build
make test
make install
```

Builds require certificate-backed Developer ID signing so Accessibility approvals survive rebuilds. Copy `Configuration/LocalSigning.xcconfig.example` to `Configuration/LocalSigning.xcconfig` and fill in your Developer ID team. Ad-hoc builds are rejected by the signing check. [Apple explains how permissions are tied to code identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). If upgrading from an older ad-hoc build, reapprove Accessibility and Screen Recording once in System Settings. Open the generated `MenuBarIcons.xcodeproj` to develop in Xcode; edit `project.yml` for project configuration.

## Verification

`make test` covers selection defaults, immovable items, display/permission policy, partition planning, manual rearrangement detection, pending panel cancellation, and settings persistence with an isolated preferences domain. `make build` builds the app and verifies its code signature.

`make test-native` runs a bounded desktop integration test with disposable status items, requiring existing Accessibility and Screen Recording permissions for the execution host. It verifies hosted window resolution, hiding, actual icon capture, native menu activation, and restoration. Its fixtures and temporary preference changes are cleaned up.

Native verification must additionally exercise actual item capture and movement, opening and dismissing native menus, real display changes, wake, login, and restart persistence. Automated policy tests alone do not establish those behaviors. See the implementation ledger in `docs/superpowers/plans/2026-10-24-overflow-bar.md` for the checks performed in this revision.
