struct OverflowPolicy {
    var hiddenIDs: Set<String> = []
    var autoShow = true

    func shouldHide(id: String, canMove: Bool) -> Bool {
        canMove && hiddenIDs.contains(id)
    }

    func shouldCollapse(mode: DisplayMode, hasAccessibility: Bool, hasScreenRecording: Bool) -> Bool {
        !hiddenIDs.isEmpty && hasAccessibility && hasScreenRecording && mode != .unknown
            && (!autoShow || mode == .notched)
    }

    func layout(items: [LayoutCandidate], control: LayoutCandidate) -> MenuBarLayoutPlan {
        let visible = items.filter { !shouldHide(id: $0.id, canMove: $0.canMove) } + [control]
        let hidden = items.filter { shouldHide(id: $0.id, canMove: $0.canMove) }.sorted { $0.x < $1.x }
        return MenuBarLayoutPlan(anchorID: visible.min(by: { $0.x < $1.x })!.id,
                                 hiddenIDs: hidden.map(\.id))
    }

    func matchesLayout(items: [LayoutCandidate], control: LayoutCandidate,
                       boundaryMinX: Double, boundaryMaxX: Double) -> Bool {
        guard control.x >= boundaryMaxX - 2 else { return false }
        return items.allSatisfy { item in
            shouldHide(id: item.id, canMove: item.canMove)
                ? item.x + item.width <= boundaryMinX + 2 : item.x >= boundaryMaxX - 2
        }
    }
}

struct LayoutCandidate {
    let id: String
    let x: Double
    let canMove: Bool
    var width: Double = 0
}

struct PanelPresentationIntent {
    private var generation: UInt64 = 0
    private var pending = false

    mutating func toggle() -> UInt64? {
        generation &+= 1
        pending.toggle()
        return pending ? generation : nil
    }

    mutating func cancel() {
        generation &+= 1
        pending = false
    }

    mutating func consume(_ token: UInt64) -> Bool {
        guard pending && token == generation else { return false }
        pending = false
        return true
    }
}

struct MenuBarLayoutPlan {
    let anchorID: String
    let hiddenIDs: [String]
}
