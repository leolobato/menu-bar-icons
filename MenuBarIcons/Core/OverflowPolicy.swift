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

    /// The boundary goes to the far left, then hidden items move to its left.
    /// A crowded menu bar hides its left part behind the notch or app menus,
    /// where macOS cannot drop an item beside a chosen neighbor, only at the
    /// far left. Both steps work there, so visible items never need placing.
    func layout(items: [LayoutCandidate], control: LayoutCandidate) -> MenuBarLayoutPlan {
        let hidden = items.filter { shouldHide(id: $0.id, canMove: $0.canMove) }.sorted { $0.x < $1.x }
        return MenuBarLayoutPlan(anchorID: (items + [control]).min(by: { $0.x < $1.x })!.id,
                                 hiddenIDs: hidden.map(\.id))
    }

    /// An arranged bar keeps its boundary, so forced relayouts drag nothing.
    func boundaryIsPlaced(items: [LayoutCandidate], control: LayoutCandidate, boundaryMaxX: Double) -> Bool {
        (items + [control]).allSatisfy { shouldHide(id: $0.id, canMove: $0.canMove) || $0.x >= boundaryMaxX - 2 }
    }

    /// Icons on the wrong side of an arranged boundary, such as a relaunched
    /// app's icon, which macOS inserts at the far left. Moving only these
    /// avoids revealing and re-dragging every hidden icon. Nil when the
    /// control itself is misplaced and the bar needs a full layout.
    func repair(items: [LayoutCandidate], control: LayoutCandidate,
                boundaryMinX: Double, boundaryMaxX: Double) -> LayoutRepair? {
        guard control.x >= boundaryMaxX - 2 else { return nil }
        let sorted = items.sorted { $0.x < $1.x }
        return LayoutRepair(
            stranded: sorted.filter { !shouldHide(id: $0.id, canMove: $0.canMove) && $0.x < boundaryMaxX - 2 }.map(\.id),
            escaped: sorted.filter { shouldHide(id: $0.id, canMove: $0.canMove) && $0.x + $0.width > boundaryMinX + 2 }.map(\.id))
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

struct LayoutRepair: Equatable {
    /// Visible icons left of the boundary; they belong beside the control.
    let stranded: [String]
    /// Hidden icons right of the boundary; they belong left of it.
    let escaped: [String]
    var moveCount: Int { stranded.count + escaped.count }
}

struct MenuBarLayoutPlan {
    let anchorID: String
    let hiddenIDs: [String]
}
