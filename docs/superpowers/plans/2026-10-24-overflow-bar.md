# Overflow Bar Implementation Plan

> **For agentic workers:** implement assigned components, integrate and review the complete application.

**Goal:** One visible status button opens a rendered overflow strip; Meetings-style settings selects always-visible icons.
**Architecture:** Native item engine, observable settings model, status controller with an invisible boundary, SwiftUI settings and AppKit floating panel.
**Tech stack:** Swift 6, AppKit, SwiftUI, ApplicationServices, ServiceManagement; no external dependencies.
**Spec:** `docs/superpowers/specs/2026-10-24-overflow-bar-design.md`

## Global constraints

No visible divider; no Chauffeur changes; primary-display auto-show remains enabled by default; new/ambiguous icons stay visible; permissions fail open.

## Review focus

Stable identities across restart; truthful missing-permission state; async operations cannot interleave moves; restoring temporary activation after menus close; actual icon capture and window targeting on macOS 26.

## Tasks

- [x] Root: test and implement pure selection/layout policy and persisted model.
- [x] item_engine: implement enumeration, stable identity, icon capture, movement and click with cleanup and observed completion.
- [x] settings_ui: Meetings-style settings, appearance, and overflow panel with outside-click/Escape dismissal.
- [x] Root: integrate serial layout/activation, single visible button, internal spacer, wake/display reconciliation, settings window and quit cleanup.
- [x] Root: build, test, review, update README and record interactive verification limits.

## Ledger

- User approved revised design and Meetings-style settings. Continued on existing feature branch.
- Native workers use GPT-6.1 Sol/high under agent-team skill. Root owns interfaces and integration.

- Native UI harness verified all three settings tabs in a plain NSWindow; used explicit grouped tab style. Settings persistence verified against an isolated defaults suite.
- Root policy suite now has 12 relevant tests; obsolete divider-only policy/tests removed.
- Independent review fixes: revalidate native positions each refresh; scope interface windows to their creator; release serialized operation while interfaces remain open; retain multiple restorations; queue icon selection behind discovery; invalidate pending popup opens when later user intent supersedes them; fail open before any interface deferral if permissions/display policy changes.
- Native discovery probe: 19 menu bar windows, 19 icon captures, 16 movable + 3 protected items. Live tests exposed Tahoe proxy window IDs wider than UInt32; resolve actual hosted IDs through Accessibility/WindowServer instead of casting NSWindow.windowNumber.
- Native movement completed and independently rerun via `make test-native`: own boundary movement; hidden backing image capture; reveal; actual native left/right menu actions (event types 2/4); restoration; fixture cleanup. Test boundary sits to the left of third-party icons so only test fixtures are hidden. This is same-process fixture validation; real apps can have their own menu behavior.
- Movement investigation resolved two native details: reveal destination must clear notch/application menus; hosted window bounds can be temporarily unavailable during transition. Engine observes final position with bounded stable-frame waits. Clicks use verified-visible native hit testing and wait for hosted action forwarding before restoring the cursor.
- Final independent verification: `make test` passes all 12 Swift Testing tests and isolated settings-persistence checks; `make test-native` passes; Release build and strict code-signature verification pass. Xcode reports only skipped App Intents metadata extraction (no App Intents dependency).
- Native UI verification exercised General/Icons/Permissions tabs in a real NSWindow and overflow show/close. Actual monitor hot-plug, sleep/wake, login, macOS 15 runtime, and third-party-specific menus still require manual checks.
- Final Release app launched from build output. No Chauffeur edits, remote pushes, or installation into /Applications.
