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

@Test func layoutMovesBoundaryToFarLeftAndOnlyHiddenItemsPastIt() {
    let policy = OverflowPolicy(hiddenIDs: ["hidden", "fixed"])
    let plan = policy.layout(items: [
        LayoutCandidate(id: "pinned", x: 10, canMove: true),
        LayoutCandidate(id: "fixed", x: 20, canMove: false),
        LayoutCandidate(id: "hidden", x: 30, canMove: true)
    ], control: LayoutCandidate(id: "control", x: 40, canMove: true))
    // A pinned item at the far left may sit behind the notch, where macOS
    // cannot place the boundary immediately before it.
    #expect(plan.anchorID == "pinned")
    #expect(plan.hiddenIDs == ["hidden"])
}

@Test func leftmostHiddenItemAnchorsLayout() {
    let policy = OverflowPolicy(hiddenIDs: ["one", "two"])
    let plan = policy.layout(items: [
        LayoutCandidate(id: "two", x: 20, canMove: true),
        LayoutCandidate(id: "one", x: 10, canMove: true)
    ], control: LayoutCandidate(id: "control", x: 30, canMove: true))
    #expect(plan.anchorID == "one")
    #expect(plan.hiddenIDs == ["one", "two"])
}

@Test func controlAnchorsLayoutWhenItIsLeftmost() {
    let policy = OverflowPolicy(hiddenIDs: ["one"])
    let plan = policy.layout(items: [LayoutCandidate(id: "one", x: 20, canMove: true)],
                             control: LayoutCandidate(id: "control", x: 10, canMove: true))
    #expect(plan.anchorID == "control")
}

@Test func arrangedBoundaryStaysInPlace() {
    let policy = OverflowPolicy(hiddenIDs: ["hidden"])
    let control = LayoutCandidate(id: "control", x: 60, canMove: true)
    let hidden = LayoutCandidate(id: "hidden", x: 10, canMove: true)
    #expect(policy.boundaryIsPlaced(items: [hidden, LayoutCandidate(id: "pinned", x: 40, canMove: true)],
                                    control: control, boundaryMaxX: 40))
    #expect(policy.boundaryIsPlaced(items: [LayoutCandidate(id: "hidden", x: 50, canMove: true)],
                                    control: control, boundaryMaxX: 40))
    #expect(!policy.boundaryIsPlaced(items: [hidden, LayoutCandidate(id: "pinned", x: 20, canMove: true)],
                                     control: control, boundaryMaxX: 40))
    #expect(!policy.boundaryIsPlaced(items: [hidden], control: LayoutCandidate(id: "control", x: 20, canMove: true),
                                     boundaryMaxX: 40))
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

@Test func revealChecksWholeIconRatherThanOnlyAnchor() {
    #expect(MenuBarSpace.canReveal(itemWidth: 24, anchorMaxX: 142, usableMinX: 100, displayMaxX: 200))
    #expect(!MenuBarSpace.canReveal(itemWidth: 60, anchorMaxX: 142, usableMinX: 100, displayMaxX: 200))
    #expect(!MenuBarSpace.canReveal(itemWidth: 24, anchorMaxX: 210, usableMinX: 100, displayMaxX: 200))
}

@Test func repairMovesOnlyIconsOnTheWrongSide() {
    let policy = OverflowPolicy(hiddenIDs: ["one", "two", "late"])
    let control = LayoutCandidate(id: "control", x: 130, canMove: true, width: 20)
    // A relaunched visible app lands at the far left, behind the boundary.
    let repair = policy.repair(items: [
        LayoutCandidate(id: "relaunched", x: -1050, canMove: true, width: 20),
        LayoutCandidate(id: "one", x: -1030, canMove: true, width: 10),
        LayoutCandidate(id: "two", x: -1020, canMove: true, width: 10),
        LayoutCandidate(id: "late", x: 110, canMove: true, width: 10),
        LayoutCandidate(id: "pinned", x: 101, canMove: true, width: 20)
    ], control: control, boundaryMinX: -1000, boundaryMaxX: 100)
    #expect(repair == LayoutRepair(stranded: ["relaunched"], escaped: ["late"]))
}

@Test func arrangedBarNeedsNoRepair() {
    let policy = OverflowPolicy(hiddenIDs: ["hidden"])
    let repair = policy.repair(items: [
        LayoutCandidate(id: "hidden", x: -1010, canMove: true, width: 10),
        LayoutCandidate(id: "pinned", x: 101, canMove: true, width: 20)
    ], control: LayoutCandidate(id: "control", x: 130, canMove: true, width: 20), boundaryMinX: -1000, boundaryMaxX: 100)
    #expect(repair?.moveCount == 0)
}

@Test func misplacedControlRequiresFullLayout() {
    let policy = OverflowPolicy(hiddenIDs: ["hidden"])
    #expect(policy.repair(items: [LayoutCandidate(id: "hidden", x: -1010, canMove: true, width: 10)],
                          control: LayoutCandidate(id: "control", x: -1050, canMove: true, width: 20),
                          boundaryMinX: -1000, boundaryMaxX: 100) == nil)
}
