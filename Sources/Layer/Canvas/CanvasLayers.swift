import AppKit
import LayerCore
import QuartzCore

/// The card surface, focus rings and input affordances live at different scales.
/// AppKit owns the root. Panning only changes the transform of the content layer.
@MainActor
final class CanvasLayers {
    private let background = CAReplicatorLayer()
    var showDots: Bool = false { didSet { background.isHidden = !showDots } }
    func arrive() {
        guard !Motion.reduced, cards.count < 90 else { return }
        let time = CACurrentMediaTime()
        for (i, layer) in cards.values.sorted(by: { $0.frame.midX < $1.frame.midX }).enumerated() {
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.14
            opacity.toValue = 1.0
            let size = CABasicAnimation(keyPath: "transform.scale")
            size.fromValue = 0.86
            size.toValue = 1
            let drift = CABasicAnimation(keyPath: "transform.translation.y")
            drift.fromValue = 18
            drift.toValue = 0
            let motion = CAAnimationGroup()
            motion.animations = [opacity, size, drift]
            motion.beginTime = layer.convertTime(time, from: nil) + min(0.10, Double(i) * 0.025)
            motion.duration = 0.36
            motion.fillMode = .backwards
            motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.78, 0.17, 1)
            layer.add(motion, forKey: "arrival")
        }
    }
    private let row = CAReplicatorLayer()
    private let dots = CALayer()
    private let world = CALayer()
    private let rings = CAShapeLayer()
    private let handles = CAShapeLayer()
    private let snap = CAShapeLayer()
    private let box = CAShapeLayer()
    private let pickup = CALayer()
    private let icon = CALayer()
    private let glance = CALayer()
    private let eye = CALayer()
    private let distantPaper = CAShapeLayer()
    private let distantText = CAShapeLayer()
    private var cards: [UUID: CALayer] = [:]
    private var folding: [CALayer] = []
    private var opening: [UUID: CGRect] = [:]
    private var surfaces: [UUID: NSImage] = [:]
    private var drawn = Set<UUID>()
    private var focus = CGMutablePath()
    private var points = CGMutablePath()
    private var miniaturePaper = CGMutablePath()
    private var miniatureText = CGMutablePath()
    private var zoom = 1.0
    private var bounds = CGRect.zero
    private var scale = 2.0
    private var prepared = false
    private var contrast = false

    init() {
        for layer in [world, row, background, dots] {
            layer.anchorPoint = .zero
            layer.position = .zero
        }
        background.addSublayer(row)
        row.addSublayer(dots)
        for (base, glyph) in [(glance, eye), (pickup, icon)] {
            base.addSublayer(glyph)
            base.cornerRadius = 15
            base.cornerCurve = .continuous
            base.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
            base.shadowOpacity = 0.18
            base.shadowRadius = 4
            base.shadowOffset = CGSize(width: 0, height: 2)
            base.borderWidth = 0.7
            base.borderColor = NSColor.white.withAlphaComponent(0.65).cgColor
            glyph.frame = base.bounds.insetBy(dx: 7, dy: 7)
            glyph.contentsGravity = .resizeAspect
        }
        rings.fillColor = nil
        rings.lineWidth = 2
        handles.lineWidth = 1.7
        snap.fillColor = nil
    }

    func clear() {
        finishFolding()
        for layer in cards.values { layer.removeFromSuperlayer() }
        cards.removeAll()
        surfaces.removeAll()
        drawn.removeAll()
        for part in [rings, handles, snap, box, distantText, distantPaper] { part.path = nil }
        pickup.isHidden = true
        glance.isHidden = true
    }
    func invalidate() { prepared = false }
    private func configure(_ host: CALayer, scale: Double) {
        if world.superlayer !== host {
            for l in [background, world, distantText, distantPaper, rings, handles, snap, box, pickup, glance] {
                host.addSublayer(l)
            }
        }
        host.masksToBounds = true
        host.backgroundColor = nil
        background.isHidden = !showDots
        contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let blue = NSColor(layer: 0x8AD9FF).cgColor
        let paper = CardPainter.paper.cgColor
        for part in [rings, handles, snap, box, distantPaper, distantText] { part.contentsScale = scale }
        rings.strokeColor = blue
        handles.strokeColor = blue
        handles.fillColor = paper
        snap.strokeColor = blue
        box.strokeColor = blue
        box.fillColor = CardPainter.accent.withAlphaComponent(0.10).cgColor
        distantPaper.fillColor = paper
        distantText.fillColor = CardPainter.wheat.cgColor
        distantPaper.strokeColor = CardPainter.line.cgColor
        distantText.strokeColor = CardPainter.line.cgColor
        pickup.backgroundColor = paper
        glance.backgroundColor = paper
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium).applying(
            .init(paletteColors: [CardPainter.accent]))
        let symbol = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        icon.contents = symbol?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        eye.contents = NSImage(systemSymbolName: "eye", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let pixels = Int(304 * scale)
        if let ctx = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        {
            ctx.scaleBy(x: scale, y: scale)
            ctx.setFillColor(NSColor.white.withAlphaComponent(contrast ? 0.45 : 0.24).cgColor)
            for x in 0..<16 {
                for y in 0..<16 {
                    ctx.fill(CGRect(x: CGFloat(19 * x), y: 304 - CGFloat(19 * y) - 1.35, width: 1.35, height: 1.35))
                }
            }
            dots.contents = ctx.makeImage()
        }
        self.scale = scale
        prepared = true
    }

    func begin(host: CALayer, bounds: CGRect, camera: Camera, scale: Double) {
        if !prepared || self.scale != scale || world.superlayer !== host { configure(host, scale: scale) }
        self.bounds = bounds
        zoom = camera.zoom
        if world.bounds != bounds { world.bounds = bounds }
        let origin = CGPoint(x: camera.x, y: camera.y)
        if world.position != origin { world.position = origin }
        if world.transform.m11 != zoom { world.setAffineTransform(.init(scaleX: zoom, y: zoom)) }
        // Repeat a small texture in two axes. No per-frame list of dots or desktop-sized bitmaps.
        var step = 19 * zoom
        while step < 12 { step *= 2 }
        let size = 16 * step
        let x = camera.x.truncatingRemainder(dividingBy: step) - step
        let y = camera.y.truncatingRemainder(dividingBy: step) - step
        background.position = CGPoint(x: x, y: y)
        background.bounds = CGRect(x: 0, y: 0, width: bounds.width + 2 * step, height: bounds.height + 2 * step)
        row.bounds = CGRect(x: 0, y: 0, width: bounds.width + 2 * step, height: size)
        dots.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        row.instanceTransform = CATransform3DMakeTranslation(size, 0, 0)
        row.instanceCount = Int(ceil((bounds.width + 2 * step) / size))
        background.instanceTransform = CATransform3DMakeTranslation(0, size, 0)
        background.instanceCount = Int(ceil((bounds.height + 2 * step) / size))
        drawn.removeAll(keepingCapacity: true)
        focus = CGMutablePath()
        points = CGMutablePath()
        miniaturePaper = CGMutablePath()
        miniatureText = CGMutablePath()
        pickup.isHidden = true
        glance.isHidden = true
    }
    func paint(_ id: UUID, _ tile: NSImage, frame rect: CGRect, z: Int, elevated: Bool) {
        drawn.insert(id)
        let layer: CALayer
        if let existing = cards[id] {
            layer = existing
        } else {
            layer = CALayer()
            layer.magnificationFilter = .linear
            layer.minificationFilter = .linear
            layer.contentsScale = scale
            cards[id] = layer
            world.addSublayer(layer)
        }
        if layer.isHidden { layer.isHidden = false }
        let margin = CardPainter.margin
        let frame = rect.insetBy(dx: -margin, dy: -margin)
        if layer.frame != frame { layer.frame = frame }
        let rank = CGFloat(z) + (elevated ? 200000 : 0)
        if layer.zPosition != rank { layer.zPosition = rank }
        if surfaces[id] !== tile, let surface = (tile.representations.first as? NSBitmapImageRep)?.cgImage {
            surfaces[id] = tile
            layer.contents = surface
        }
        if layer.shadowPath == nil || layer.shadowPath?.boundingBoxOfPath.size != rect.size {
            layer.shadowPath = CGPath(
                roundedRect: layer.bounds.insetBy(dx: margin, dy: margin),
                cornerWidth: 17, cornerHeight: 17, transform: nil)
        }
        layer.shadowOpacity = elevated ? 0.42 : 0.24
        layer.shadowRadius = elevated ? 28 : 15
        layer.shadowOffset = CGSize(width: 0, height: elevated ? 21 : 9)
        if let from = opening.removeValue(forKey: id), !Motion.reduced {
            layer.add(stackAnimation(tile: layer, source: from, target: frame, opening: true), forKey: "reopen")
        }
    }
    private func finishFolding() {
        for piece in folding { piece.removeFromSuperlayer() }
        folding = []
        opening = [:]
    }
    /// Keep members' true positions. Only the presentation layer folds, so
    /// interrupting an animation never modifies a placement or the undo log.
    func fold(changes: [(UUID, CGRect)], reopen: [UUID: CGRect]) {
        guard !changes.isEmpty || !reopen.isEmpty else { return }
        finishFolding()
        guard !Motion.reduced else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, target) in changes.prefix(12) {
            guard let current = cards[id], current.contents != nil else { continue }
            let tile = CALayer()
            tile.bounds = current.bounds
            tile.position = current.position
            tile.contents = current.contents
            tile.zPosition = current.zPosition
            tile.shadowRadius = 15
            tile.shadowOpacity = 0.24
            world.addSublayer(tile)
            let movement = stackAnimation(tile: tile, source: tile.frame, target: target, opening: false)
            tile.add(movement, forKey: "fold")
            folding.append(tile)
        }
        opening = reopen
        CATransaction.commit()
        let leaving = folding
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.31) { [weak self] in
            for piece in leaving { piece.removeFromSuperlayer() }
            self?.folding.removeAll(where: { leaving.contains($0) })
        }
    }
    private func stackAnimation(tile: CALayer, source: CGRect, target: CGRect, opening: Bool) -> CAAnimationGroup {
        let from = CGPoint(x: source.midX, y: source.midY), to = CGPoint(x: target.midX, y: target.midY)
        let curve = CGMutablePath()
        curve.move(to: from)
        let lift = min(65, abs(to.x - from.x) * 0.15)
        curve.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2 - lift))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = curve
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        let inside = opening ? source : target
        let size = min(0.91, min(inside.width / tile.bounds.width, inside.height / tile.bounds.height) * 0.88)
        shrink.fromValue = opening ? size : 1.0
        shrink.toValue = opening ? 1.0 : size
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opening ? 0.0 : 1.0
        fade.toValue = opening ? 1.0 : 0.0
        fade.beginTime = opening ? 0 : 0.15
        fade.duration = 0.12
        let animation = CAAnimationGroup()
        animation.animations = [move, shrink, fade]
        animation.duration = 0.27
        animation.fillMode = .both
        animation.isRemovedOnCompletion = opening
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.7, 0.2, 1)
        return animation
    }
    func miniature(_ rect: CGRect, warm: Bool) {
        (warm ? miniatureText : miniaturePaper).addRoundedRect(in: rect, cornerWidth: 1.5, cornerHeight: 1.5)
    }
    func mark(_ rect: CGRect) {
        let r = rect.insetBy(dx: -3.5, dy: -3.5)
        let corner = 15 * zoom + 3
        focus.addRoundedRect(in: r, cornerWidth: corner, cornerHeight: corner)
        if zoom >= 0.28 {
            for x in [r.minX, r.maxX] {
                for y in [r.minY, r.maxY] {
                    points.addEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                }
            }
        }
    }
    func revealPickup(_ rect: CGRect, look: CGRect?) {
        if let look {
            glance.position = CGPoint(x: look.midX, y: look.midY)
            glance.isHidden = false
        }
        pickup.position = CGPoint(x: rect.midX, y: rect.midY)
        pickup.isHidden = false
    }
    func finish(hints: (x: Double?, y: Double?), marquee: CGRect?) {
        opening.removeAll(keepingCapacity: true)
        let stale = cards.keys.filter { !drawn.contains($0) }
        for id in stale {
            cards.removeValue(forKey: id)?.removeFromSuperlayer()
            surfaces[id] = nil
        }
        rings.path = focus.isEmpty ? nil : focus
        handles.path = points.isEmpty ? nil : points
        distantPaper.path = miniaturePaper.isEmpty ? nil : miniaturePaper
        distantText.path = miniatureText.isEmpty ? nil : miniatureText
        let guidelines = CGMutablePath()
        if let x = hints.x {
            guidelines.move(to: CGPoint(x: x, y: 0))
            guidelines.addLine(to: CGPoint(x: x, y: bounds.height))
        }
        if let y = hints.y {
            guidelines.move(to: CGPoint(x: 0, y: y))
            guidelines.addLine(to: CGPoint(x: bounds.width, y: y))
        }
        snap.path = guidelines.isEmpty ? nil : guidelines
        box.path = marquee.map { CGPath(rect: $0, transform: nil) }
    }
}
