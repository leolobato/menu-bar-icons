# Menu Bar Icons

A small macOS menu bar utility: collapse a manually arranged group on your notched primary display, and show everything when the primary display has no notch.

## Setup

Quit Ice or other menu bar managers first. Launch Menu Bar Icons, then right-click its arrow and choose **Arrange Icons…**.

1. Hold Command and drag the `│` divider to the desired boundary.
2. Put icons you want to collapse **left** of the divider.
3. Put essential icons and this app’s arrow **right** of the divider.
4. Right-click the arrow and choose **Finish Arranging**.

The app starts expanded until you finish this setup. Left-click the arrow to show or hide the collapsible group on the laptop. A reveal stays open until you click again or the primary display mode changes. Right-click for arrangement, launch at login, and quit.

Icons right of the divider are never deliberately hidden or rearranged by this utility. They still need to fit in the physical menu bar. macOS controls third-party icon positions and restoration; this is a positional divider, not an application pinning database.

The primary display determines the automatic mode, even with multiple displays connected. The **Auto-show on Notchless Primary Display** setting is enabled by default and shows everything on a notchless primary display, regardless of pixel width. Turn it off to allow collapsing on any display. The app reevaluates after display changes and wake. While a display change settles it reveals the group. Normal quit reveals icons; process exit removes the spacer.

If the arrow becomes inaccessible, reopen the app from Finder or run `open -a MenuBarIcons` to reveal the group and enter arrangement mode.

## Build

Requires macOS 15+, Xcode 16+ and XcodeGen. No external Swift dependencies or accessibility/screen-recording permissions.

```sh
make build
make test
make install
```

Builds are ad-hoc signed by default. To use your Developer ID, copy `Configuration/LocalSigning.xcconfig.example` to `Configuration/LocalSigning.xcconfig` and fill in your team. Open the generated `MenuBarIcons.xcodeproj` to develop in Xcode; edit `project.yml` for project settings.

## Verification

`make test` covers first setup, display transitions, unknown displays, manual reveal persistence, and rearrangement. `make build` builds the app and verifies its signature.

Interactive acceptance checklist (requires the actual menu bar and displays):

- Arrange icons and confirm only the left group collapses; confirm the right group stays visible.
- Reveal, switch focused apps, and verify the group stays revealed.
- Connect/disconnect a display and change which display is primary; test wake and clamshell use.
- Quit/relaunch and confirm ordering persists. Terminate the process and confirm icons return.
- Reverse the divider/arrow order and confirm hiding fails open; reopen the app to recover.
- Enable launch at login from the installed app and verify on next login.

These interactive checks are not replaced by the policy tests. Chauffeur’s hidden-icon keyboard shortcut is being fixed separately in its own repository.

Screen selection uses the first `NSScreen.screens` entry, which Apple documents as the primary display, rather than the screen of the focused window: [Apple NSScreen documentation](https://developer.apple.com/documentation/AppKit/NSScreen/screens).
