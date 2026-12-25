import AppKit
import QuartzCore

/// Window alpha animations started through NSAnimator can complete after another
/// presentation has already begun. Replacing one layer animation keeps opacity,
/// position and hit testing in sync without making the whole NSWindow transparent.
@MainActor
enum WindowMotion {
    static let key = "layer.presentation"

    static func reset(_ window: NSWindow) {
        window.contentView?.layer?.removeAnimation(forKey: key)
        window.alphaValue = 1
    }

    static func play(_ window: NSWindow, entering: Bool, duration: TimeInterval, offset: CGPoint = .zero) {
        window.contentView?.wantsLayer = true
        window.ignoresMouseEvents = !entering
        defer { window.alphaValue = 1 }
        guard let layer = window.contentView?.layer else { return }

        let current = layer.animation(forKey: key) == nil ? nil : layer.presentation()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = current?.opacity ?? (entering ? 0 : 1)
        fade.toValue = entering ? 1 : 0
        fade.duration = duration
        var components: [CAAnimation] = [fade]
        if !Motion.reduced && offset != .zero {
            let vertical = offset.y != 0
            let distance = vertical ? (layer.isGeometryFlipped ? -offset.y : offset.y) : offset.x
            let translation = CABasicAnimation(keyPath: vertical ? "transform.translation.y" : "transform.translation.x")
            translation.fromValue =
                current.map { vertical ? $0.transform.m42 : $0.transform.m41 } ?? (entering ? distance : 0)
            translation.toValue = entering ? 0 : distance
            translation.duration = duration
            components.append(translation)
        }
        let animation = CAAnimationGroup()
        animation.animations = components
        animation.duration = duration
        animation.timingFunction =
            entering
            ? CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            : CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
        animation.isRemovedOnCompletion = entering
        animation.fillMode = .forwards
        layer.add(animation, forKey: key)
    }
}
