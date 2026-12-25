import Foundation

extension BoardLayout {
    /// Content insets and the title strip are shared by the canvas and its flight animation.
    public static let frameInset = 6.0
    public static let titleHeight = 46.0
    public static let frameHeight = frameInset + titleHeight

    static func referenceWidth(_ card: Card, proposed: Double, alone: Bool = false) -> Double {
        guard card.kind == .file else { return proposed }
        if let aspect = card.pictureAspect, aspect < 1 {
            let idealHeight = alone ? 490.0 : 360.0
            return min(proposed, max(198, (idealHeight * aspect + 2 * frameInset).rounded()))
        }
        return proposed
    }

    /// Layer 1.0 stored file references as 84 pt rows. Early 1.1 photos were
    /// always laid out as movies. Project only those frames, keeping the source
    /// placement intact until an explicit move, resize or arrange action.
    public static func presenting(_ original: [Card]) -> [Card] {
        let candidates = original.indices.filter { index in
            let c = original[index]
            guard c.kind == .file, let p = c.placement else { return false }
            if p.height <= 108 { return true }
            guard c.pictureAspect != nil else { return false }
            let oldHeight = min(480, max(166, (p.width - 18) * 0.5625 + 72))
            return abs(p.height - oldHeight) < 0.01
        }
        guard !candidates.isEmpty else { return original }
        var result = original
        let stacks = BoardStacks(original)
        // The top edge never moves and each accepted frame stays within
        // its original horizontal extent. Index that whole column once.
        let expanding = Set(candidates)
        var grid = FootprintGrid()
        for i in original.indices {
            let c = original[i]
            guard let p = c.placement, p.isValid, stacks.isVisible(c.id) else { continue }
            var extent = p.rect
            if expanding.contains(i) {
                let width = referenceWidth(c, proposed: p.width)
                extent.size.height = max(p.height, height(for: c, width: width))
            }
            grid.insert(i, extent: extent)
        }
        for i in candidates {
            let card = original[i]
            guard let old = card.placement, old.isValid, stacks.isVisible(card.id) else { continue }
            let w = referenceWidth(card, proposed: old.width)
            let h = height(for: card, width: w)
            let delta = old.width - w
            let anchors = delta > 1 ? [delta / 2, delta, 0] : [0]
            let region = CGRect(x: old.x, y: old.y, width: old.width, height: h)
                .insetBy(dx: -10, dy: -12)
            let adjacent = grid.adjacent(to: region)
            var best: Placement?
            for dx in anchors {
                var frame = CGRect(x: old.x + dx, y: old.y, width: w, height: h)
                // Keep the original top edge. Never cover a neighbour, even
                // when it lives just below a vertically oriented image.
                for j in adjacent where i != j {
                    guard let neighbor = result[j].placement?.rect,
                        frame.intersects(neighbor.insetBy(dx: -10, dy: -12))
                    else { continue }
                    frame.size.height = max(0, neighbor.minY - 12 - old.y)
                    if frame.height < 125 { break }
                }
                if frame.height >= 125, frame.height > (best?.height ?? 0) { best = Placement(frame, z: old.z) }
                if frame.height == h { break }
            }
            if let best { result[i].placement = best }
        }
        return result
    }
}

/// Bounds the number of nearby rows inspected when reopening a large old
/// board. The dictionary keys are indices for this one immutable snapshot.
private struct FootprintGrid {
    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }
    private var grid = [Cell: [Int]]()
    private static func each(_ rect: CGRect, _ visit: (Cell) -> Void) {
        func section(_ value: Double) -> Int { Int(floor(value / 384)) }
        for x in section(rect.minX)...section(rect.maxX) {
            for y in section(rect.minY)...section(rect.maxY) { visit(Cell(x: x, y: y)) }
        }
    }
    mutating func insert(_ index: Int, extent: CGRect) {
        Self.each(extent) { grid[$0, default: []].append(index) }
    }
    func adjacent(to rect: CGRect) -> Set<Int> {
        var indices = Set<Int>()
        Self.each(rect) { if let items = grid[$0] { indices.formUnion(items) } }
        return indices
    }
}

public extension LibraryState {
    func onBoard(_ id: UUID) -> [Card] { BoardLayout.presenting(list(id)) }
}
