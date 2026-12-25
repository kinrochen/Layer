import Foundation

/// A normalized point survives changes in window size and details-sidebar
/// visibility. Content smaller than an axis stays centered on that axis.
public struct DetailViewport: Equatable, Sendable {
    public private(set) var zoom: CGFloat = 1
    public private(set) var center = CGPoint(x: 0.5, y: 0.5)
    public init() {}

    private func constrained(_ point: CGPoint, size: CGSize, viewport: CGSize) -> CGPoint {
        func axis(_ value: CGFloat, _ length: CGFloat, _ available: CGFloat) -> CGFloat {
            guard length.isFinite, length > available, available > 0, value.isFinite else { return 0.5 }
            let half = available / (2 * length)
            return min(1 - half, max(half, value))
        }
        return CGPoint(x: axis(point.x, size.width, viewport.width), y: axis(point.y, size.height, viewport.height))
    }

    public func frame(fit: CGSize, viewport: CGSize) -> CGRect {
        guard fit.width > 0, fit.height > 0, fit.width.isFinite, fit.height.isFinite,
            viewport.width > 0, viewport.height > 0
        else { return .zero }
        let size = CGSize(width: fit.width * zoom, height: fit.height * zoom)
        let anchor = constrained(center, size: size, viewport: viewport)
        return CGRect(
            x: viewport.width / 2 - anchor.x * size.width, y: viewport.height / 2 - anchor.y * size.height,
            width: size.width, height: size.height)
    }

    public mutating func magnify(to value: CGFloat, around pivot: CGPoint, fit: CGSize, viewport: CGSize) {
        let old = frame(fit: fit, viewport: viewport)
        guard value.isFinite, pivot.x.isFinite, pivot.y.isFinite, !old.isEmpty else { return }
        let next = min(10, max(1, value))
        if next == 1 {
            self = DetailViewport()
            return
        }
        guard next != zoom else { return }
        let point = CGPoint(x: (pivot.x - old.minX) / old.width, y: (pivot.y - old.minY) / old.height)
        zoom = next
        let size = CGSize(width: fit.width * zoom, height: fit.height * zoom)
        let newCenter = CGPoint(
            x: point.x + (viewport.width / 2 - pivot.x) / size.width,
            y: point.y + (viewport.height / 2 - pivot.y) / size.height)
        center = constrained(newCenter, size: size, viewport: viewport)
    }

    public mutating func pan(by delta: CGPoint, fit: CGSize, viewport: CGSize) {
        let rect = frame(fit: fit, viewport: viewport)
        guard zoom > 1, !rect.isEmpty, delta.x.isFinite, delta.y.isFinite else { return }
        let shifted = CGPoint(
            x: (viewport.width / 2 - rect.minX - delta.x) / rect.width,
            y: (viewport.height / 2 - rect.minY - delta.y) / rect.height)
        center = constrained(shifted, size: rect.size, viewport: viewport)
    }
}
