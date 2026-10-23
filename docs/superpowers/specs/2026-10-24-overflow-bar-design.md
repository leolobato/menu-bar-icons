# Single-button overflow bar

Supersedes the initial divider design. User approved the corrected interaction and requested settings modeled on the Meetings sibling app.

- Exactly one visible status button. Left click toggles an app-rendered horizontal overflow panel below it; right click opens a menu with Settings and Quit.
- An invisible one-point internal status item may provide the hide boundary. It is infrastructure, never a visible divider or a user arrangement control.
- Settings uses Meetings' 640×560 tabbed grouped forms and palette. General controls appearance, login, and auto-show on a notchless primary display (enabled by default). Icons has per-item Always visible toggles. Permissions explains and requests Accessibility and Screen Recording.
- Newly discovered icons remain visible by default. User choices are saved using stable item identities, never PIDs or window IDs. Ambiguous or immovable items remain visible and are explained in settings.
- Only explicit hidden selections appear in the overflow panel. Render captured native icons; do not substitute application icons for failed captures. A click temporarily moves the selected native item into usable menu-bar space and invokes its actual menu; restore after the interface closes. Support right-click activation too.
- Preserve screen-change/wake handling. Primary display without a notch shows everything when auto-show is enabled. Unknown screen or missing permissions fails open. Opening the overflow does not expand the whole group in the native menu bar.
- Quit reveals all. Reopen opens Settings. No changes to Chauffeur.

## Approach

Extend the small native utility with a focused icon engine rather than importing Ice's full app. Read Ice to understand private window enumeration, capture, and event targeting required on current macOS. Own implementations have explicit failure checks and observed move completion. The previous simple divider cannot provide the approved overflow behavior and is removed from the UI.

## Validation

Unit-test hidden selections, immovable and new items, display policy, and layout gating. Compile the complete app and verify signing. Independently review UI/controller and engine integration. Actual icon capture/movement depends on macOS permissions and a logged-in desktop; report any unperformed interactive checks, and never interpret policy tests as proof of native behavior.
