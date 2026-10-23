enum MenuBarSpace {
    static func canReveal(itemWidth: Double, anchorMaxX: Double, usableMinX: Double, displayMaxX: Double) -> Bool {
        itemWidth > 0 && anchorMaxX - itemWidth >= usableMinX && anchorMaxX <= displayMaxX
    }
}
