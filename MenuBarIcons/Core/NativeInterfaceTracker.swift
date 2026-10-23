struct NativeWindow {
    let id: UInt32
    let ownerPID: Int32
}

struct NativeInterfaceTracker {
    let ownerPID: Int32
    private let before: Set<UInt32>

    init(ownerPID: Int32, before: [NativeWindow], knownInterfaces: Set<UInt32> = []) {
        self.ownerPID = ownerPID
        self.before = Self.visibleIDs(ownerPID: ownerPID, in: before).subtracting(knownInterfaces)
    }

    func newlyOpened(in windows: [NativeWindow]) -> Set<UInt32> {
        Self.visibleIDs(ownerPID: ownerPID, in: windows).subtracting(before)
    }

    static func visibleIDs(ownerPID: Int32, in windows: [NativeWindow]) -> Set<UInt32> {
        Set(windows.filter { $0.ownerPID == ownerPID }.map(\.id))
    }
}
