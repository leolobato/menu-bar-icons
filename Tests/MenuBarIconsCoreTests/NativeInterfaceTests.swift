import Testing
@testable import MenuBarIconsCore

@Test func unrelatedWindowsCannotHoldAnIconVisible() {
    let before = [NativeWindow(id: 1, ownerPID: 10)]
    let tracker = NativeInterfaceTracker(ownerPID: 10, before: before)
    let after = [NativeWindow(id: 1, ownerPID: 10), NativeWindow(id: 2, ownerPID: 10), NativeWindow(id: 3, ownerPID: 20)]
    #expect(tracker.newlyOpened(in: after) == [2])
    let afterMenuClosed = [NativeWindow(id: 1, ownerPID: 10), NativeWindow(id: 3, ownerPID: 20)]
    #expect(NativeInterfaceTracker.visibleIDs(ownerPID: 10, in: afterMenuClosed).isDisjoint(with: [2]))
}

@Test func reusedNativeInterfaceStillRetainsItsNewAnchor() {
    let windows = [NativeWindow(id: 1, ownerPID: 10), NativeWindow(id: 2, ownerPID: 10)]
    let tracker = NativeInterfaceTracker(ownerPID: 10, before: windows, knownInterfaces: [2])
    #expect(tracker.newlyOpened(in: windows) == [2])
}
