# Menu Bar Icons Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Collapse a manually arranged group on a notched primary screen while preserving the group to the right.
**Architecture:** AppKit status items plus a small independently tested visibility policy. Screen changes feed the policy; a separate visible control toggles the divider width.
**Tech Stack:** Swift 6, macOS 15+, XcodeGen, Swift Testing, ServiceManagement.
**Spec:** `docs/superpowers/specs/2026-10-23-menu-bar-icons-design.md`

## Global constraints

No dependencies, icon enumeration, event interception, or Chauffeur edits. Follow sibling signing/build conventions. Work in this new checkout on a feature branch; approval to proceed already supplied.

## Review focus

- Uncertain display configuration reveals the hidden group.
- Repeated screen notifications preserve a manual reveal.
- Returning from an external primary display restores automatic collapsing.
- First launch permits arrangement before hiding anything.
- Reversed divider/control placement must remain recoverable.

## Tasks

- [x] Add `Package.swift`, `Tests/MenuBarIconsCoreTests/VisibilityPolicyTests.swift`: test initial setup, notched/notchless/unknown screens, manual toggle, repeated notifications, display transitions, and arrangement mode. Run `swift test` to observe missing implementation.
- [x] Implement `MenuBarIcons/Core/VisibilityPolicy.swift`: `VisibilityPolicy`, `DisplayMode`, `updateDisplay(_:)`, `toggle()`, and `setConfigured(_:)`; expose `isCollapsed`, `mode`, and `isConfigured`. Run `swift test`.
- [x] Add `MenuBarIcons/MenuBarIconsApp.swift` and `StatusBarController.swift`: status items with persistent names, first-run arrangement, screen/wake observers, debounce, login toggle, quit cleanup, and reopen recovery. Guard reversed item order before collapse.
- [x] Add XcodeGen project, signing config, Makefile and README. Run `make build`, `make test`, and signing verification. Document manual display and physical arrangement checks that cannot be verified headlessly.
- [x] Perform independent code review, resolve material findings, update this ledger and commit verified work.

## Execution ledger

- Design approved; Chauffeur explicitly excluded by user.
- Ruling: implement in the fresh checkout on a feature branch, without another worktree or approval round.
- Ruling: start expanded until the user finishes arranging, to avoid hiding their essential icons before they have defined the group.

- User confirmed auto-show follows the notchless primary display. Added a persisted, enabled-by-default setting; disabling it permits manual collapse on any known display.
- Verification: seven Swift Testing tests pass; Release build succeeds; strict code signature verification succeeds. Xcode's only build warning is skipped App Intents metadata extraction because this app does not use App Intents.
- Smoke check: launched the Release application and verified its process stays running. Left it running, expanded for first-time arrangement.
- Independent review: no blocking findings. Removed stale Chauffeur work instructions as requested by the reviewer.
- Interactive icon dragging, primary-display hardware changes, wake, restart position restoration, and login behavior remain unverified; README includes the acceptance checklist.
- Work remains on `feat/minimal-divider`; no remote push, merge, or installation performed.
