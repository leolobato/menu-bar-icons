import Testing
@testable import MenuBarIconsCore

@Test func onlyExplicitMovableSelectionsHide() {
    let policy = OverflowPolicy(hiddenIDs: ["chosen", "fixed"])
    #expect(policy.shouldHide(id: "chosen", canMove: true))
    #expect(!policy.shouldHide(id: "new", canMove: true))
    #expect(!policy.shouldHide(id: "fixed", canMove: false))
}

@Test func overflowRequiresKnownScreenAndBothPermissions() {
    let policy = OverflowPolicy(hiddenIDs: ["chosen"])
    #expect(policy.shouldCollapse(mode: .notched, hasAccessibility: true, hasScreenRecording: true))
    #expect(!policy.shouldCollapse(mode: .unknown, hasAccessibility: true, hasScreenRecording: true))
    #expect(!policy.shouldCollapse(mode: .notched, hasAccessibility: false, hasScreenRecording: true))
    #expect(!policy.shouldCollapse(mode: .notched, hasAccessibility: true, hasScreenRecording: false))
}

@Test func autoShowOnlyFollowsPrimaryDisplayMode() {
    var policy = OverflowPolicy(hiddenIDs: ["chosen"])
    #expect(!policy.shouldCollapse(mode: .notchless, hasAccessibility: true, hasScreenRecording: true))
    policy.autoShow = false
    #expect(policy.shouldCollapse(mode: .notchless, hasAccessibility: true, hasScreenRecording: true))
    #expect(!policy.shouldCollapse(mode: .unknown, hasAccessibility: true, hasScreenRecording: true))
}

@Test func noSelectionsNeverCollapse() {
    let policy = OverflowPolicy()
    #expect(!policy.shouldCollapse(mode: .notched, hasAccessibility: true, hasScreenRecording: true))
}

@Test func layoutMovesBoundaryBeforePinnedItemsInsteadOfMovingThem() {
    let policy = OverflowPolicy(hiddenIDs: ["hidden", "fixed"])
    let plan = policy.layout(items: [
        LayoutCandidate(id: "hidden", x: 10, canMove: true),
        LayoutCandidate(id: "fixed", x: 20, canMove: false),
        LayoutCandidate(id: "pinned", x: 30, canMove: true)
    ], control: LayoutCandidate(id: "control", x: 40, canMove: true))
    #expect(plan.anchorID == "fixed")
    #expect(plan.hiddenIDs == ["hidden"])
}

@Test func controlAnchorsLayoutWhenAllOtherItemsHidden() {
    let policy = OverflowPolicy(hiddenIDs: ["one", "two"])
    let plan = policy.layout(items: [
        LayoutCandidate(id: "two", x: 20, canMove: true),
        LayoutCandidate(id: "one", x: 10, canMove: true)
    ], control: LayoutCandidate(id: "control", x: 30, canMove: true))
    #expect(plan.anchorID == "control")
    #expect(plan.hiddenIDs == ["one", "two"])
}

@Test func manualMovesInvalidateCollapsedLayout() {
    let policy = OverflowPolicy(hiddenIDs: ["hidden"])
    let hidden = LayoutCandidate(id: "hidden", x: -1010, canMove: true, width: 10)
    let pinned = LayoutCandidate(id: "pinned", x: 101, canMove: true, width: 20)
    let control = LayoutCandidate(id: "control", x: 130, canMove: true, width: 20)
    #expect(policy.matchesLayout(items: [hidden, pinned], control: control, boundaryMinX: -1000, boundaryMaxX: 100))
    #expect(!policy.matchesLayout(items: [hidden, LayoutCandidate(id: "pinned", x: -1030, canMove: true, width: 20)], control: control, boundaryMinX: -1000, boundaryMaxX: 100))
    #expect(!policy.matchesLayout(items: [hidden, pinned], control: LayoutCandidate(id: "control", x: -1050, canMove: true, width: 20), boundaryMinX: -1000, boundaryMaxX: 100))
}

@Test func pendingPanelOpenCanBeToggledOff() {
    var intent = PanelPresentationIntent()
    let first = intent.toggle()!
    let toggledOff = intent.toggle()
    #expect(toggledOff == nil)
    let firstAccepted = intent.consume(first)
    #expect(!firstAccepted)
    let next = intent.toggle()!
    let nextAccepted = intent.consume(next)
    let repeatedAccepted = intent.consume(next)
    #expect(nextAccepted)
    #expect(!repeatedAccepted)
}

@Test func settingsInvalidatesPendingPanelOpen() {
    var intent = PanelPresentationIntent()
    let pending = intent.toggle()!
    intent.cancel()
    let accepted = intent.consume(pending)
    #expect(!accepted)
}

@Test func revealChecksWholeIconRatherThanOnlyAnchor() {
    #expect(MenuBarSpace.canReveal(itemWidth: 24, anchorMaxX: 142, usableMinX: 100, displayMaxX: 200))
    #expect(!MenuBarSpace.canReveal(itemWidth: 60, anchorMaxX: 142, usableMinX: 100, displayMaxX: 200))
    #expect(!MenuBarSpace.canReveal(itemWidth: 24, anchorMaxX: 210, usableMinX: 100, displayMaxX: 200))
}
