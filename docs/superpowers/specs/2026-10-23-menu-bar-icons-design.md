# Menu Bar Icons

## Intent and scope

A small personal macOS utility that collapses a manually chosen group of menu bar icons on the laptop and shows them when using a primary display without a notch. The user's essential requirement is a fixed group that this app never hides.

## Approaches

The user selected a manually arranged divider over automatic overflow detection. A divider avoids enumerating, identifying, and programmatically rearranging other applications' icons. Automatic overflow would preserve more visible icons but add substantial tracking and layout machinery. A broad Ice fork would retain unnecessary features and maintenance overhead. Build a small native utility using Ice as a behavioral reference.

## Behavior

- Use Command-drag to put collapsible icons left of a divider and essential icons to its right. A separate control item remains on the visible side and toggles the collapsible section.
- Collapsing expands the divider's status-item width, pushing only the icons to its left out of the usable menu bar. Expanding returns it to a small width. Keep the divider registered and give both items stable autosave names so macOS can preserve their positions.
- The app never deliberately hides or rearranges icons right of the divider. macOS can still omit icons if the essential group itself exceeds available space; this utility cannot guarantee physically unlimited room.
- Proposed default: automatic collapsing on a notched primary display, expanded on a primary display without a notch. Use the primary menu-bar display, not the screen of the currently focused window or the mere presence of an external display. No arbitrary pixel-width threshold in v1.
- Reevaluate after display configuration changes and wake, allowing display layout to settle. Show all while the display configuration is uncertain.
- On the laptop, clicking the control reveals or collapses the group. Keep a manually revealed group open until the next click or display-mode transition; no automatic timer in v1.
- On a primary display without a notch, keep the group expanded. Restore automatic behavior when returning to the notched primary display.
- Reveal all before normal quit. Process exit removes the app's spacer; verify recovery after termination as well.
- Provide a small menu with launch-at-login, show/hide where applicable, arrangement instructions, and quit. No settings window is needed initially.

## Chauffeur shortcut

Chauffeur's current `Sources/ChauffeurNotifications/ServiceMenu.swift` handles its shortcut by calling `statusItem.button.performClick(nil)`. Ice's hidden-item activation path first moves an item into visible space. These code paths suggest the shortcut fails because it relies on an off-screen status-item anchor; this is a hypothesis pending reproduction.

Include a narrowly scoped fix in the Chauffeur repository: opening its menu from the keyboard must work while its status item is hidden, without requiring this utility to intercept Control-Space. Prefer a standalone menu popup at a visible, clamped screen location for keyboard invocation if reproduction confirms the anchor failure. Preserve normal icon-click behavior and menu rebuilding, dismissal, and keyboard navigation. Precise positioning and API choice are builder decisions to validate against AppKit behavior. This must also work when hiding is caused by Ice, without requiring an integration protocol between applications.

## Project setup and boundaries

Follow sibling utilities: XcodeGen `project.yml`, Swift 6, macOS 15+, accessory application (`LSUIElement`), shared `Configuration/Base.xcconfig`, ignored local signing overrides, and Makefile build/install commands. AppKit owns status items and menu lifecycle. Use system frameworks; no third-party dependencies, screenshot-based icon strip, screen recording, or accessibility event interception is planned.

Implementation details such as product name (`MenuBarIcons` proposed), divider symbol, menu wording, and notification debounce are builder decisions. Launch-at-login is a proposed convenience addition. Installation and running interactive verification should avoid running this utility alongside Ice's active divider management.

## Non-goals

No automatic overflow calculation, app-by-app pinning database, automatic icon reordering, permanently hidden third section, appearance customization, updater, or shortcut interception. The visible group is defined by position, not application identity. New or relaunched third-party icons remain subject to macOS's position restoration; verify this behavior rather than claiming app-level pinning guarantees.

## Validation

Build and verify signing using the sibling conventions. Unit-test display-policy transitions independently from AppKit where meaningful. On the real menu bar, verify arrangement persistence, the essential group's visibility when collapsing, expand/collapse, primary-display changes in both directions, sleep/wake, and quit/termination recovery. Verify Chauffeur's shortcut with its icon visible and hidden, including menu dismissal, keyboard selection, and repeated invocation. Clearly distinguish compiled/unit-tested results from interactive checks not yet performed.
