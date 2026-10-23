import ApplicationServices
import Foundation

struct EngineAXApplication: Sendable {
    let pid: pid_t
    let bundleID: String?
    let executable: String?
    let name: String?
}

struct EngineAXItem: Sendable {
    let pid: pid_t
    let namespace: String?
    let name: String
    let identifier: String
    let siblingCount: Int
    let frame: CGRect

    func matches(_ bounds: CGRect) -> Bool {
        // Tahoe's CG window includes horizontal padding and its 33pt menu bar
        // background; AX exposes the inner 22/24pt button. Their centers agree.
        abs(frame.midX - bounds.midX) <= 1 && abs(frame.midY - bounds.midY) <= 1
    }
}

enum EngineAccessibility {
    static func items(in applications: [EngineAXApplication]) -> [EngineAXItem] {
        var result: [EngineAXItem] = []
        for application in applications {
            if Task.isCancelled { break }
            let app = AXUIElementCreateApplication(application.pid)
            AXUIElementSetMessagingTimeout(app, 0.12)
            guard let barValue = attribute("AXExtrasMenuBar", of: app),
                  CFGetTypeID(barValue) == AXUIElementGetTypeID() else { continue }
            let bar = unsafeDowncast(barValue, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(bar, 0.12)
            guard let children = attribute(kAXChildrenAttribute, of: bar) as? [AXUIElement] else { continue }
            for child in children {
                AXUIElementSetMessagingTimeout(child, 0.12)
                guard let frame = frame(child) else { continue }
                let identifier = attribute(kAXIdentifierAttribute, of: child) as? String ?? ""
                let name = application.name ?? application.bundleID
                    ?? (attribute(kAXTitleAttribute, of: child) as? String) ?? "Menu bar icon"
                result.append(EngineAXItem(pid: application.pid,
                                           namespace: application.bundleID ?? application.executable,
                                           name: name, identifier: identifier,
                                           siblingCount: children.count, frame: frame))
            }
        }
        return result
    }

    private static func attribute(_ key: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: element),
              let size = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}
