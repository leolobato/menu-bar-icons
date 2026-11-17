import AppKit
import Darwin

struct EngineWindow: Sendable {
    let id: CGWindowID
    let ownerPID: pid_t
    let title: String?
    let bounds: CGRect
}

/// Private APIs are resolved at runtime so an incompatible macOS update fails
/// open, without preventing launch or silently substituting a layer heuristic.
enum EngineWindowServer {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Count = @convention(c) (Int32, Int32, UnsafeMutablePointer<Int32>) -> CGError
    private typealias List = @convention(c) (Int32, Int32, Int32, UnsafeMutablePointer<CGWindowID>, UnsafeMutablePointer<Int32>) -> CGError
    private typealias Rect = @convention(c) (Int32, CGWindowID, UnsafeMutablePointer<CGRect>) -> CGError
    private typealias ActiveSpace = @convention(c) (Int32) -> Int
    private typealias Spaces = @convention(c) (Int32, UInt32, CFArray) -> Unmanaged<CFArray>?
    private typealias Capture = @convention(c) (CGRect, CFArray, CGWindowImageOption) -> Unmanaged<CGImage>?

    // dlsym's default namespace includes CoreGraphics and its SkyLight reexports.
    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(address, to: type)
    }

    static func menuBarWindows() throws -> [EngineWindow] {
        guard let connection = symbol("CGSMainConnectionID", as: Connection.self),
              let count = symbol("CGSGetWindowCount", as: Count.self),
              let list = symbol("CGSGetProcessMenuBarWindowList", as: List.self),
              let activeSpace = symbol("CGSGetActiveSpace", as: ActiveSpace.self),
              let spaces = symbol("CGSCopySpacesForWindows", as: Spaces.self) else {
            throw MenuBarItemEngine.EngineError.unavailable("WindowServer menu bar APIs are missing")
        }
        let cid = connection()
        var capacity: Int32 = 0
        guard count(cid, 0, &capacity) == .success, capacity >= 0, capacity < 100_000 else {
            throw MenuBarItemEngine.EngineError.unavailable("could not enumerate windows")
        }
        // Allow for windows created between the count and list calls.
        capacity += 256
        var ids = [CGWindowID](repeating: 0, count: Int(capacity))
        var actual: Int32 = 0
        guard list(cid, 0, capacity, &ids, &actual) == .success,
              actual >= 0, actual <= capacity else {
            throw MenuBarItemEngine.EngineError.unavailable("could not enumerate menu bar items")
        }
        guard actual > 0 else { return [] }
        let idsToDescribe = Array(Set(ids.prefix(Int(actual))))
        guard let windowArray = windowArray(idsToDescribe),
              let descriptions = CGWindowListCreateDescriptionFromArray(windowArray) as? [[String: Any]] else {
            throw MenuBarItemEngine.EngineError.unavailable("could not read menu bar windows")
        }
        let currentSpace = activeSpace(cid)
        return descriptions.compactMap { description in
            guard let id = description[kCGWindowNumber as String] as? CGWindowID,
                  let pid = description[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = description[kCGWindowLayer as String] as? Int,
                  layer != Int(CGWindowLevelForKey(.mainMenuWindow)),
                  let bounds = bounds(id), bounds.width > 0, bounds.height > 0 else { return nil }
            // 0x7 includes current/other user spaces, matching WindowServer's
            // space-membership query. Its input is CFNumbers, unlike the raw
            // window arrays used by CGWindowListCreateDescriptionFromArray.
            guard let memberships = spaces(cid, 0x7, [id] as CFArray)?.takeRetainedValue() as? [Int],
                  memberships.contains(currentSpace) else { return nil }
            return EngineWindow(id: id, ownerPID: pid,
                                title: description[kCGWindowName as String] as? String,
                                bounds: bounds)
        }
    }

    static func bounds(_ window: CGWindowID) -> CGRect? {
        guard let connection = symbol("CGSMainConnectionID", as: Connection.self),
              let rect = symbol("CGSGetScreenRectForWindow", as: Rect.self) else { return nil }
        var result = CGRect.zero
        guard rect(connection(), window, &result) == .success,
              !result.isNull, !result.isInfinite, result.width > 0, result.height > 0 else { return nil }
        return result
    }

    static func capture(_ window: CGWindowID) -> CGImage? {
        // ScreenCaptureKit cannot capture menu bar items shifted offscreen by a
        // spacer. Use the window's own backing store, with transparent bounds.
        guard let capture = symbol("CGWindowListCreateImageFromArray", as: Capture.self),
              let array = windowArray([window]) else { return nil }
        return capture(.null, array, [.boundsIgnoreFraming, .bestResolution])?.takeRetainedValue()
    }

    static func ownerPID(_ window: CGWindowID) -> pid_t? {
        guard let array = windowArray([window]),
              let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] else { return nil }
        return descriptions.first?[kCGWindowOwnerPID as String] as? pid_t
    }

    /// Windows WindowServer currently draws. Status items that macOS hides
    /// behind the notch or the active app's menus keep a frame but are absent.
    static func onScreenWindowIDs() -> Set<CGWindowID> {
        guard let connection = symbol("CGSMainConnectionID", as: Connection.self),
              let getCount = symbol("CGSGetOnScreenWindowCount", as: Count.self),
              let getList = symbol("CGSGetOnScreenWindowList", as: List.self) else { return [] }
        let cid = connection()
        var capacity: Int32 = 0
        guard getCount(cid, 0, &capacity) == .success, capacity >= 0, capacity < 100_000 else { return [] }
        capacity += 256
        var windows = [CGWindowID](repeating: 0, count: Int(capacity))
        var actual: Int32 = 0
        guard getList(cid, 0, capacity, &windows, &actual) == .success,
              actual >= 0, actual <= capacity else { return [] }
        return Set(windows.prefix(Int(actual)))
    }

    static func isFullyVisible(_ window: CGWindowID, bounds: CGRect) -> Bool {
        guard onScreenWindowIDs().contains(window) else { return false }
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayBounds($0).contains(bounds) }
    }

    /// Without this connection property CGDisplayHideCursor has no effect while
    /// the app is in the background, so every synthetic drag shows the cursor
    /// jumping to the menu bar. Set it before the first hide so counts balance.
    static func allowCursorHidingInBackground() {
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> CGError
        guard let connection = symbol("CGSMainConnectionID", as: Connection.self),
              let set = symbol("CGSSetConnectionProperty", as: SetProperty.self) else { return }
        let cid = connection()
        _ = set(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }

    private static func windowArray(_ windows: [CGWindowID]) -> CFArray? {
        // These APIs require raw window-ID bit patterns, not CFNumbers.
        var pointers = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        return CFArrayCreate(nil, &pointers, pointers.count, nil)
    }
}
