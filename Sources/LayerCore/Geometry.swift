import Foundation

public enum EdgeSide: String, CaseIterable, Codable, Sendable {
    case left, right, top, bottom
    public var isHorizontal: Bool { self == .top || self == .bottom }
    /// The outer normal, in AppKit screen coordinates.
    public var normal: CGPoint {
        switch self {
        case .left: CGPoint(x: -1, y: 0)
        case .right: CGPoint(x: 1, y: 0)
        case .top: CGPoint(x: 0, y: 1)
        case .bottom: CGPoint(x: 0, y: -1)
        }
    }
}

/// The position editor uses a top-left origin, unlike the desktop. Reserve half
/// the drawn handle at either end so it stays visible, including at 0 and 1.
public struct EdgePlacement: Equatable, Sendable {
    public let side: EdgeSide
    public let position: Double

    public init(side: EdgeSide, position: Double) {
        self.side = side
        self.position = position.isFinite ? min(1, max(0, position)) : 0.5
    }

    public func point(in rect: CGRect, inset: Double) -> CGPoint {
        let offset = (position - 0.5) * max(0, (side.isHorizontal ? rect.width : rect.height) - 2 * inset)
        return CGPoint(
            x: rect.midX + (side.isHorizontal ? offset : side.normal.x * rect.width / 2),
            y: rect.midY + (side.isHorizontal ? -side.normal.y * rect.height / 2 : offset))
    }

    public func moving(to p: CGPoint, in rect: CGRect, inset: Double) -> Self {
        guard rect.width > 0, rect.height > 0, p.x.isFinite, p.y.isFinite else { return self }
        let distances: [(EdgeSide, Double)] = [
            (.left, p.x - rect.minX), (.right, rect.maxX - p.x),
            (.top, p.y - rect.minY), (.bottom, rect.maxY - p.y)
        ]
        guard let nearest = distances.min(by: { $0.1 < $1.1 }) else { return self }
        // A small hysteresis at the diagonal keeps a drag from jumping between two edges.
        let current = distances.first { $0.0 == side }?.1 ?? .infinity
        let edge = current <= nearest.1 + 3 ? side : nearest.0
        let length = (edge.isHorizontal ? rect.width : rect.height) - 2 * inset
        let along = edge.isHorizontal ? p.x - rect.minX : p.y - rect.minY
        return Self(side: edge, position: length > 0 ? (along - inset) / length : 0.5)
    }
}

public struct EdgeSlot: Equatable, Sendable {
    public let side: EdgeSide
    public let center: CGPoint
    public let frame: CGRect
    public var coordinate: Double { side.isHorizontal ? center.x : center.y }
    private static let endMargin: CGFloat = 96
    private static let halfLength: CGFloat = 88

    /// Before the four-edge editor the vertical slider included the corners.
    /// Convert its value once, keeping the same reachable point on that screen.
    public static func upgradedPosition(_ position: Double, screen: CGRect, visible: CGRect) -> Double {
        let first = min(screen.maxY - endMargin, visible.maxY) - halfLength
        let last = max(screen.minY + endMargin, visible.minY) + halfLength
        guard first > last else { return 0.5 }
        let oldCenter = screen.maxY - screen.height * position
        return min(1, max(0, (first - oldCenter) / (first - last)))
    }
    public static let handleDepth: Double = 6
    public var handle: CGRect { area(width: Self.handleDepth, height: 72) }
    public var drop: CGRect { area(width: 14, height: Self.halfLength * 2) }
    public var hover: CGRect { area(width: 4, height: 144) }
    public var trigger: CGRect { area(width: side.isHorizontal ? 7 : Self.handleDepth, height: 84) }
    public var tab: CGRect { area(width: 32, height: 88) }
    public var target: CGRect { area(width: 192, height: 192) }
    /// Width is the depth measured from the chosen side, height runs along it.
    public func area(width: Double, height: Double) -> CGRect {
        let size = side.isHorizontal ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let normal = side.normal
        return CGRect(
            x: center.x - (1 + normal.x) * size.width / 2,
            y: center.y - (1 + normal.y) * size.height / 2, width: size.width, height: size.height)
    }
    /// Slider and direct drag use the same interval, including corner clearance.
    fileprivate static func track(screen: CGRect, usable: CGRect, side: EdgeSide) -> ClosedRange<CGFloat>? {
        let a = side.isHorizontal ? max(screen.minX + endMargin, usable.minX) : max(screen.minY + endMargin, usable.minY)
        let b = side.isHorizontal ? min(screen.maxX - endMargin, usable.maxX) : min(screen.maxY - endMargin, usable.maxY)
        guard b - a >= 2 * halfLength else { return nil }
        return (a + halfLength)...(b - halfLength)
    }
    /// Frame coordinates are in global screen points, origin at bottom left.
    public static func resolve(screen: CGRect, visible: CGRect, neighbors: [CGRect], side: EdgeSide, position: Double)
        -> EdgeSlot?
    {
        let usable = screen.intersection(visible)
        guard !usable.isNull, usable.width >= 192, usable.height >= 192 else { return nil }
        let horizontal = side.isHorizontal
        let high = side == .right || side == .top
        let edge = horizontal ? (high ? screen.maxY : screen.minY) : (high ? screen.maxX : screen.minX)
        let inside = horizontal ? (high ? usable.maxY : usable.minY) : (high ? usable.maxX : usable.minX)
        // A side Dock owns that side. Horizontal handles sit just inside the
        // work area so they never cover the menu bar, notch or bottom Dock.
        guard horizontal || abs(edge - inside) <= 1 else { return nil }
        guard let track = track(screen: screen, usable: usable, side: side) else { return nil }
        var segments = [(track.lowerBound - halfLength, track.upperBound + halfLength)]
        for other in neighbors where other != screen {
            let lo = horizontal ? other.minY : other.minX
            let hi = horizontal ? other.maxY : other.maxX
            guard high ? lo <= edge + 1 && hi > edge : hi >= edge - 1 && lo < edge else { continue }
            let start = horizontal ? other.minX : other.minY
            let end = horizontal ? other.maxX : other.maxY
            segments = segments.flatMap { l, r -> [(CGFloat, CGFloat)] in
                guard start < r, end > l else { return [(l, r)] }
                return [(l, min(r, start)), (max(l, end), r)].filter { $0.1 > $0.0 }
            }
        }
        // The slider traverses the usable portion of the edge end to end.
        let fraction = EdgePlacement(side: side, position: position).position
        let preferred = track.lowerBound + (horizontal ? fraction : 1 - fraction) * (track.upperBound - track.lowerBound)
        let locations = segments.compactMap { lower, upper -> Double? in
            guard upper - lower >= 2 * halfLength else { return nil }
            return min(upper - halfLength, max(lower + halfLength, preferred.rounded()))
        }
        guard let along = locations.min(by: { abs($0 - preferred) < abs($1 - preferred) }) else { return nil }
        let point = horizontal ? CGPoint(x: along, y: inside) : CGPoint(x: edge, y: along)
        return EdgeSlot(side: side, center: point, frame: screen)
    }
    public static func tray(visible: CGRect, side: EdgeSide, at coordinate: Double, width: Double, height: Double) -> CGRect
    {
        let w = min(max(320, min(440, width)), visible.width - 24)
        let h = min(height, visible.height - 24)
        let x =
            side.isHorizontal
            ? max(visible.minX + 12, min(coordinate - w / 2, visible.maxX - w - 12))
            : (side == .right ? visible.maxX - w - 12 : visible.minX + 12)
        let y =
            side.isHorizontal
            ? (side == .top ? visible.maxY - h - 12 : visible.minY + 12)
            : max(visible.minY + 12, min(coordinate - h / 2, visible.maxY - h - 12))
        return CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
    }
}

/// A single press on a desktop handle. The pointer always stays in global
/// AppKit coordinates while the preview panel moves and rotates underneath it.
public struct EdgeHandleDrag {
    public struct Destination: Equatable {
        public let slot: EdgeSlot
        public let placement: EdgePlacement
    }
    public typealias Display = (frame: CGRect, visible: CGRect)
    private let start: CGPoint
    private let offset: CGPoint
    private let original: EdgeSide
    private let displays: [Display]
    private let neighbors: [CGRect]
    public private(set) var moved = false
    public private(set) var destination: Destination?

    public init(start: CGPoint, slot: EdgeSlot, displays: [Display]) {
        self.start = start
        original = slot.side
        // Keep the point under the finger on the original axis. Crossing to a
        // perpendicular edge centers the handle on the new axis.
        offset =
            slot.side.isHorizontal
            ? CGPoint(x: start.x - slot.center.x, y: 0) : CGPoint(x: 0, y: start.y - slot.center.y)
        self.displays = displays
        neighbors = displays.map { $0.frame }
    }

    public mutating func update(at point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite else { return }
        guard moved || hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
        // Returning to the press point must never turn a drag back into a click.
        moved = true
        let preferred = destination?.slot.side ?? original
        var best: Destination?
        var bestDistance = CGFloat.infinity
        var onPointerDisplay = false
        for display in displays {
            let local = display.frame.contains(point)
            if onPointerDisplay && !local { continue }
            let usable = display.frame.intersection(display.visible)
            guard !usable.isNull, !usable.isEmpty else { continue }
            for side in EdgeSide.allCases {
                guard let track = EdgeSlot.track(screen: display.frame, usable: usable, side: side) else { continue }
                let along = side.isHorizontal ? point.x - offset.x : point.y - offset.y
                let length = track.upperBound - track.lowerBound
                let fraction = length > 0 ? (along - track.lowerBound) / length : 0.5
                let requested = EdgePlacement(side: side, position: side.isHorizontal ? fraction : 1 - fraction)
                guard
                    let slot = EdgeSlot.resolve(
                        screen: display.frame, visible: display.visible, neighbors: neighbors, side: side,
                        position: requested.position)
                else { continue }
                let perpendicular = side.isHorizontal ? point.y - slot.center.y : point.x - slot.center.x
                let distance = hypot(perpendicular, along - slot.coordinate)
                guard
                    (local && !onPointerDisplay) || distance < bestDistance
                        || (distance == bestDistance && side == preferred)
                else { continue }
                // A partial seam may have moved the handle to a different point.
                // Persist that actual point, so reopening Settings agrees with it.
                let settled = length > 0 ? (slot.coordinate - track.lowerBound) / length : 0.5
                let position = side.isHorizontal ? settled : 1 - settled
                best = Destination(slot: slot, placement: EdgePlacement(side: side, position: position))
                bestDistance = distance
                onPointerDisplay = local
            }
        }
        destination = best
    }
}

public enum BoardLayout {
    public static let padding: Double = 12
    public static func height(for card: Card, width: Double) -> Double {
        if let picture = card.image {
            // Letterbox extreme panoramas and unusually long screenshots; never distort pixels.
            return frameHeight + max(86, min(830, ((width - 2 * frameInset) / picture.aspect).rounded()))
        }
        if card.kind.isText {
            let lines = card.body.prefix(400).split(separator: "\n", omittingEmptySubsequences: false).reduce(0) {
                $0 + max(1, Int(ceil(Double($1.count) * 20 / max(width - 46, 50))))
            }
            return max(180, min(360, 104 + Double(lines) * 29))
        }
        if card.kind == .file {
            let previewWidth = width - 2 * frameInset
            switch card.documentKind {
            case .photo:
                let ratio = card.pictureAspect ?? 1.36
                return frameHeight + max(86, min(830, (previewWidth / ratio).rounded()))
            case .video: return frameHeight + min(442, max(94, (previewWidth * 0.5625).rounded()))
            case .text, .markdown, .code:
                return min(340, max(176, (width * (card.isHTMLDocument ? 0.64 : 0.53)).rounded() + frameHeight))
            case .pdf: return min(270, max(174, (width * 0.49).rounded() + 30))
            case .quickLook: return min(248, max(158, (width * 0.55).rounded()))
            case .audio: return 138
            }
        }
        return 97
    }
    public static func initial(_ cards: [Card], size: CGSize) -> [UUID: Placement] {
        guard !cards.isEmpty else { return [:] }
        let width = max(320, size.width)
        var layout: [UUID: Placement] = [:]
        let images = cards.filter { $0.kind == .image || $0.pictureAspect != nil }
        if images.count == 1, let main = images.first, width >= 760 {
            let gap = min(64, width * 0.058)
            let left = max(24, width * 0.085)
            var w = min(696, width * 0.477)
            if let ratio = main.image?.aspect, ratio < 1 {
                w = min(w, max(216, (max(380, size.height) - 146) * ratio + 2 * frameInset))
            }
            w = referenceWidth(main, proposed: w, alone: cards.count == 1)
            let side = min(416, max(192, min(width * 0.32, width - gap - left - w - 40)))
            let x = cards.count == 1 ? (width - w) / 2 : max(24, (width - w - gap - side) / 2)
            let y = max(32, min(70, size.height * 0.095))
            layout[main.id] = Placement(x: x, y: y, width: w, height: height(for: main, width: w), z: 0)
            var top = y
            for c in cards where c.id != main.id {
                let itemWidth = referenceWidth(c, proposed: side)
                let h = height(for: c, width: itemWidth)
                layout[c.id] = Placement(x: x + w + gap, y: top, width: itemWidth, height: h, z: layout.count)
                top += h + 23
            }
            let difference = top - 23 - y - (layout[main.id]?.height ?? 0)
            if difference > 0 && difference < 245 {
                layout[main.id]?.y += difference / 2
            } else if difference < 0 {
                for c in cards where c.id != main.id { layout[c.id]?.y -= difference / 2 }
            }
        } else {
            let gap = 26.0
            let columns = width < 760 ? 1 : min(max(2, Int(width / 338)), cards.count)
            let margin = width < 760 ? 28.0 : 56
            let w = min(columns == 1 ? 560 : 428, (width - margin * 2 - gap * Double(columns - 1)) / Double(columns))
            let left = (width - Double(columns) * w - gap * Double(columns - 1)) / 2
            var y = 44.0, rowHeight = 0.0
            for (idx, c) in cards.enumerated() {
                if idx > 0 && idx % columns == 0 {
                    y += rowHeight + gap
                    rowHeight = 0
                }
                let itemWidth = referenceWidth(c, proposed: w, alone: cards.count == 1)
                let h = height(for: c, width: itemWidth)
                let x = left + (gap + w) * Double(idx % columns) + (w - itemWidth) / 2
                layout[c.id] = Placement(x: x, y: y, width: itemWidth, height: h, z: idx)
                rowHeight = max(rowHeight, h)
            }
        }
        let extent = layout.values.reduce(CGRect.null) { $0.union($1.rect) }
        if !extent.isNull, extent.height + 64 < size.height {
            let delta = (size.height / 2 - extent.midY).rounded()
            layout = layout.mapValues { $0.offset(0, delta) }
        }
        return layout
    }
    public static func adding(
        _ cards: [Card], among existing: [Placement], viewport: CGRect,
        at point: CGPoint? = nil
    ) -> [UUID: Placement] {
        if existing.isEmpty && point == nil {
            return initial(cards, size: viewport.size).mapValues { $0.offset(viewport.minX, viewport.minY) }
        }
        var placed: [UUID: Placement] = [:]
        var obstacles = existing.map(\.rect)
        var z = existing.map(\.z).max() ?? -1
        for (idx, card) in cards.enumerated() {
            let maxWidth = card.pictureAspect != nil ? 406.0 : (card.isHTMLDocument ? 342 : 302)
            let w = referenceWidth(card, proposed: min(maxWidth, max(180, viewport.width - 48)))
            let h = height(for: card, width: w)
            var next = CGRect(x: viewport.minX + 32, y: viewport.minY + 32, width: w, height: h)
            if let point {
                next.origin = CGPoint(x: point.x - 28 + Double(idx) * 26, y: point.y - 28 + Double(idx) * 26)
            } else {
                let right = viewport.maxX - 18
                for _ in 0...(obstacles.count * 3 + 2) {
                    let occupied = obstacles.filter { $0.intersects(next.insetBy(dx: -14, dy: -14)) }
                    guard !occupied.isEmpty else { break }
                    let x = (occupied.map(\.maxX).max() ?? next.maxX) + 24
                    if x + w <= right {
                        next.origin.x = x
                    } else {
                        next.origin.x = viewport.minX + 32
                        next.origin.y = (occupied.map(\.maxY).min() ?? next.maxY) + 24
                    }
                }
            }
            z += 1
            obstacles.append(next)
            placed[card.id] = Placement(next, z: z)
        }
        return placed
    }
    public static func fit(_ frames: [Placement], in size: CGSize, maximum: Double = 1) -> Camera {
        guard let first = frames.first, size.width > 10, size.height > 10 else { return Camera() }
        let rect = frames.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        let hPad = min(90, size.height * 0.155)
        let wPad = min(80, size.width * 0.096)
        let scale = max(
            0.00001,
            min(maximum, max(10, size.width - wPad) / max(rect.width, 1), max(10, size.height - hPad) / max(rect.height, 1))
        )
        return Camera(
            x: size.width * 0.5 - rect.midX * scale, y: size.height * 0.5 - rect.midY * scale - min(9, hPad / 10),
            zoom: scale)
    }
    public static func snap(_ moving: CGRect, others: [CGRect], zoom: Double) -> (offset: CGPoint, x: Double?, y: Double?) {
        let limit = 6 / max(zoom, 0.00001)
        var dx = Double.infinity, dy = Double.infinity, x: Double?, y: Double?
        for rect in others {
            for anchor in [rect.minX, rect.maxX] {
                for edge in [moving.minX, moving.maxX] where abs(anchor - edge) <= limit && abs(anchor - edge) < abs(dx) {
                    dx = anchor - edge
                    x = anchor
                }
            }
            for anchor in [rect.minY, rect.maxY] {
                for edge in [moving.minY, moving.maxY] where abs(anchor - edge) <= limit && abs(anchor - edge) < abs(dy) {
                    dy = anchor - edge
                    y = anchor
                }
            }
        }
        return (CGPoint(x: x == nil ? 0 : dx, y: y == nil ? 0 : dy), x, y)
    }
    public static func distributed(_ frames: [UUID: Placement], horizontal: Bool) -> [UUID: Placement] {
        let sorted = frames.sorted { horizontal ? $0.value.x < $1.value.x : $0.value.y < $1.value.y }
        guard let first = sorted.first, let last = sorted.last, sorted.count > 1 else { return frames }
        var start = horizontal ? first.value.x : first.value.y
        let end = horizontal ? last.value.rect.maxX : last.value.rect.maxY
        let extent = sorted.reduce(0.0) { $0 + (horizontal ? $1.value.width : $1.value.height) }
        let gap = max(16, (end - start - extent) / Double(sorted.count - 1))
        var out = frames
        for (id, f) in sorted {
            if horizontal {
                out[id]?.x = start
                start += f.width + gap
            } else {
                out[id]?.y = start
                start += f.height + gap
            }
        }
        return out
    }
}
