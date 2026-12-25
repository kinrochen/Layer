import Foundation

/// A user-placed panel is anchored at its top centre in visible display
/// coordinates. Adding a card can extend it down, without moving the header.
public struct TrayPosition: Codable, Equatable, Sendable {
    public let centerX: Double
    public let top: Double

    public init(frame: CGRect, visible: CGRect) {
        centerX = min(1, max(0, (frame.midX - visible.minX) / max(1, visible.width)))
        top = min(1, max(0, (visible.maxY - frame.maxY) / max(1, visible.height)))
    }

    public func frame(visible: CGRect, size: CGSize) -> CGRect {
        let w = max(1, min(visible.width, size.width))
        let h = max(1, min(visible.height, size.height))
        let x = visible.minX + min(1, max(0, centerX)) * visible.width - w / 2
        let y = visible.maxY - min(1, max(0, top)) * visible.height - h
        return CGRect(
            x: max(visible.minX, min(x.rounded(), visible.maxX - w)),
            y: max(visible.minY, min(y.rounded(), visible.maxY - h)), width: w, height: h)
    }

    /// Select the display containing the grab point. In a gap use the largest
    /// overlap, so that releasing between dissimilar screens is recoverable.
    public static func display(for point: CGPoint, panel: CGRect, screens: [CGRect]) -> Int? {
        if let exact = screens.firstIndex(where: { $0.contains(point) }) { return exact }
        func area(_ index: Int) -> CGFloat {
            let overlap = screens[index].intersection(panel)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        return screens.indices.max { area($0) < area($1) }
    }
}
