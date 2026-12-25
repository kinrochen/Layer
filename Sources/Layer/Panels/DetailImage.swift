import AppKit
import LayerCore
import SwiftUI

/// One drawing surface per open page. No giant SwiftUI layout, no offscreen
/// bitmap at 10x, and no continuous animation while the user is reading.
struct DetailImage: NSViewRepresentable {
    let image: NSImage
    let label: String
    var inset: CGFloat = 8
    var maximum: CGFloat = 10
    @Binding var zoom: CGFloat

    func makeNSView(context: Context) -> DetailImageView {
        let view = DetailImageView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityHelp("双击或捏合放大，按住拖动。按 ⌘0 恢复适合窗口。")
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DetailImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .init(width: 640, height: 420))
    }
    func updateNSView(_ view: DetailImageView, context: Context) {
        view.setAccessibilityLabel(label)
        view.configure(image: image, inset: inset, maximum: maximum, zoom: zoom)
        let binding = $zoom
        view.changed = { binding.wrappedValue = $0 }
    }
    static func dismantleNSView(_ view: DetailImageView, coordinator: ()) {
        view.changed = nil
        view.picture = nil
    }
}

final class DetailImageView: NSView {
    var picture: NSImage?
    var changed: ((CGFloat) -> Void)?
    private var inset: CGFloat = 8
    private var maximum: CGFloat = 10
    private var down: CGPoint?
    private(set) var position = DetailViewport()
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var fit: CGSize {
        guard let picture, bounds.width > 2 * inset, bounds.height > 2 * inset else { return .zero }
        return CardPainter.fitRect(picture.size, in: bounds.insetBy(dx: inset, dy: inset)).size
    }
    var pictureRect: CGRect { position.frame(fit: fit, viewport: bounds.size) }
    func configure(image: NSImage, inset: CGFloat, maximum: CGFloat, zoom: CGFloat) {
        if picture !== image || self.inset != inset {
            picture = image
            self.inset = inset
            needsDisplay = true
        }
        self.maximum = maximum
        if position.zoom != zoom {
            magnify(to: zoom, at: CGPoint(x: bounds.midX, y: bounds.midY), notify: false)
        }
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let picture, let context = NSGraphicsContext.current else { return }
        let rect = pictureRect
        guard !rect.isEmpty && rect.intersects(dirtyRect) else { return }
        context.saveGraphicsState()
        context.imageInterpolation = .high
        picture.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        context.restoreGraphicsState()
    }
    override func resetCursorRects() {
        if position.zoom > 1 {
            addCursorRect(bounds, cursor: .openHand)
        } else if #available(macOS 15, *) {
            addCursorRect(bounds, cursor: .zoomIn)
        } else {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }
    func magnify(to amount: CGFloat, at pivot: CGPoint, notify: Bool = true) {
        let old = position.zoom
        position.magnify(to: min(maximum, amount), around: pivot, fit: fit, viewport: bounds.size)
        if position.zoom != old {
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            if notify { changed?(position.zoom) }
        }
    }
    private func pan(_ delta: CGPoint) {
        let old = position
        position.pan(by: delta, fit: fit, viewport: bounds.size)
        if position != old { needsDisplay = true }
    }
    override func magnify(with event: NSEvent) {
        guard event.phase != .cancelled else { return }
        magnify(to: position.zoom * (1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }
    override func smartMagnify(with event: NSEvent) {
        // Leave room to pan a portrait page in a landscape window. Bound
        // panoramic images so a double click never jumps by more than 3x.
        let fill = max(bounds.width / max(fit.width, 1), bounds.height / max(fit.height, 1))
        let detail = min(3, max(2.25, 1.38 * fill))
        magnify(to: position.zoom > 1.001 ? 1 : detail, at: convert(event.locationInWindow, from: nil))
    }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            guard event.momentumPhase.isEmpty else { return }
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 0.01 : 0.17
            magnify(to: position.zoom * exp(event.scrollingDeltaY * factor), at: convert(event.locationInWindow, from: nil))
        } else if position.zoom > 1 {
            let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 26
            pan(.init(x: event.scrollingDeltaX * multiplier, y: event.scrollingDeltaY * multiplier))
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            down = nil
            smartMagnify(with: event)
        } else if position.zoom > 1 {
            down = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = down else { return }
        let here = convert(event.locationInWindow, from: nil)
        pan(CGPoint(x: here.x - start.x, y: here.y - start.y))
        down = here
    }
    override func mouseUp(with event: NSEvent) {
        guard down != nil else { return }
        down = nil
        window?.invalidateCursorRects(for: self)
    }
}
