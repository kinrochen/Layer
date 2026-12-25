import AppKit
import LayerCore
import QuartzCore

/// A single transparent, noninteractive flight window bridges the NSPanel and the ordinary document window.
@MainActor
final class CardTransition {
    private weak var host: AppDelegate?
    private var panel: NSPanel?
    private var plane: CALayer?
    private weak var clippingLayer: CALayer?
    private weak var pictureLayer: CALayer?
    private weak var captionLayer: CALayer?
    private var departure: CGRect?
    private struct ContentsPose {
        let clip, picture, title: CGRect?
        let opacity: Float?
    }
    private var end: DispatchWorkItem?
    private var active: UUID?
    private var generation = 0
    #if DEBUG || LAYER_QA
    var testingFrame: CGRect? { currentFrame() }
    private(set) var testingHandoff: CGRect?
    var testingVisible: Bool { panel?.isVisible == true && active != nil }
    var testingCount: Int { panel?.contentView?.layer?.sublayers?.count ?? 0 }
    func destination(_ app: AppDelegate, id: UUID) -> CGRect? { rect(app, app.model.surface, id) }
    #endif

    private func currentFrame() -> CGRect? {
        guard let layer = plane, let panel else { return nil }
        if layer.presentation() == nil, let departure { return departure }
        let r = layer.presentation()?.frame ?? layer.frame
        return r.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
    }
    private func rect(_ host: AppDelegate, _ surface: Surface, _ id: UUID) -> CGRect? {
        if surface == .board { return host.model.canvas?.screenRect(for: id) }
        guard let anchor = host.anchors.object(forKey: id as NSUUID), let window = anchor.window,
            !anchor.visibleRect.isEmpty, anchor.bounds.width > 0
        else { return nil }
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }
    func finish() {
        generation += 1
        end?.cancel()
        end = nil
        panel?.orderOut(nil)
        panel = nil
        plane = nil
        departure = nil
        clippingLayer = nil
        pictureLayer = nil
        captionLayer = nil
        host?.model?.mainTransitionID = nil
        active = nil
    }
    func move(host: AppDelegate, from: Surface, to: Surface, hero: Card?, screen: NSScreen) {
        let model = host.model!
        let item = hero.flatMap { selected in model.items.first(where: { $0.id == selected.id }) }
        let pivot = item.flatMap { active == $0.id ? currentFrame() : rect(host, from, $0.id) }
        // Reversing a moving photo has to keep the visible crop as well as its outer rectangle.
        let pose =
            active != nil && active == item?.id
            ? ContentsPose(
                clip: clippingLayer?.presentation()?.frame, picture: pictureLayer?.presentation()?.frame,
                title: captionLayer?.presentation()?.frame, opacity: captionLayer?.presentation()?.opacity) : nil
        finish()
        self.host = host
        let source = (from == .tray ? host.tray : host.board)!
        let target = (to == .tray ? host.tray : host.board)!
        if to == .board {
            host.positionBoard(on: screen)
        } else {
            target.setFrame(host.trayFrame(on: screen), display: false)
        }
        let canMove = !Motion.reduced && item != nil && pivot != nil
        if canMove { model.mainTransitionID = item?.id }
        model.surface = to
        target.ignoresMouseEvents = false
        target.alphaValue = 0
        target.makeKeyAndOrderFront(nil)
        target.contentView?.layoutSubtreeIfNeeded()
        model.canvas?.sync()
        source.orderOut(nil)
        WindowMotion.reset(source)
        let duration = Motion.reduced ? 0.065 : (to == .board ? 0.28 : 0.22)
        WindowMotion.play(target, entering: true, duration: min(0.08, duration))
        guard canMove, let item, let start = pivot else {
            model.mainTransitionID = nil
            return
        }
        let token = generation
        active = item.id
        if let destination = rect(host, to, item.id) {
            fly(card: item, from: start, to: destination, pose: pose, duration: duration)
        } else {
            DispatchQueue.main.async { [weak self, weak host] in
                guard let self, let host, self.generation == token else { return }
                target.contentView?.layoutSubtreeIfNeeded()
                if let destination = self.rect(host, to, item.id) {
                    self.fly(card: item, from: start, to: destination, pose: pose, duration: duration)
                } else {
                    self.finish()
                }
            }
        }
    }
    private func flightWindow(_ rect: CGRect) -> CALayer {
        let window = NSPanel(
            contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        let v = NSView(frame: CGRect(origin: .zero, size: rect.size))
        v.wantsLayer = true
        window.contentView = v
        panel = window
        return v.layer!
    }
    private func fly(card: Card, from start: CGRect, to target: CGRect, pose: ContentsPose?, duration: Double) {
        guard let host else { return }
        let area = start.union(target).insetBy(dx: -35, dy: -35).integral
        let plane = flightWindow(area)
        let layer = CALayer()
        #if DEBUG || LAYER_QA
        testingHandoff = nil
        #endif
        layer.backgroundColor = (card.kind.isText ? CardPainter.wheat : CardPainter.paper).cgColor
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowOffset = CGSize(width: 0, height: -8)
        layer.shadowRadius = 16
        let frame = target.offsetBy(dx: -area.minX, dy: -area.minY)
        layer.frame = frame
        plane.addSublayer(layer)
        let isPicture = card.kind == .image
        self.plane = layer
        departure = start
        let token = generation
        let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        // Bind the moving layers and the handoff to the same clock. Waiting for
        // the next implicit transaction to start the animation can cost a frame.
        let startTime = CACurrentMediaTime()
        let center = CGPoint(x: start.midX - area.minX, y: start.midY - area.minY)
        func animate(_ l: CALayer, _ key: String, _ from: Any, _ to: Any) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from
            a.toValue = to
            a.beginTime = l.convertTime(startTime, from: nil)
            a.timingFunction = timing
            a.duration = duration * 0.78
            a.fillMode = .both
            a.isRemovedOnCompletion = false
            l.add(a, forKey: key)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animate(layer, "position", center, layer.position)
        animate(layer, "bounds.size", start.size, target.size)
        let toBoard = host.model.surface == .board
        func imageBounds(_ size: CGSize, board: Bool) -> CGRect {
            let scale = board ? size.width / max(1, card.placement?.width ?? size.width) : 1
            let inset = (board ? BoardLayout.frameInset : 7.0) * scale
            let footer = (board ? BoardLayout.titleHeight : 42.0) * scale
            return CGRect(
                x: inset, y: footer, width: max(1, size.width - 2 * inset), height: max(1, size.height - inset - footer))
        }
        func place(_ child: CALayer, from a: CGRect, to b: CGRect) {
            child.frame = b
            animate(child, "position", CGPoint(x: a.midX, y: a.midY), child.position)
            animate(child, "bounds.size", a.size, b.size)
        }
        if isPicture, let file = card.image, let photo = Thumbnails.shared.cached(file) {
            let a = pose?.clip ?? imageBounds(start.size, board: !toBoard), b = imageBounds(target.size, board: toBoard)
            let clip = CALayer()
            clippingLayer = clip
            clip.masksToBounds = true
            clip.cornerRadius = 9
            clip.cornerCurve = .continuous
            clip.backgroundColor = NSColor.pair(0xEFF2F7, 0x1D2331).cgColor
            layer.addSublayer(clip)
            place(clip, from: a, to: b)
            let picture = CALayer()
            pictureLayer = picture
            picture.contents = photo.cgImage(forProposedRect: nil, context: nil, hints: nil)
            clip.addSublayer(picture)
            func aspect(_ size: CGSize, board: Bool) -> CGRect {
                let width = size.width / photo.size.width, height = size.height / photo.size.height
                let k = board ? min(width, height) : max(width, height)
                let w = photo.size.width * k, h = photo.size.height * k
                return CGRect(x: (size.width - w) * 0.5, y: (size.height - h) * 0.5, width: w, height: h)
            }
            place(picture, from: pose?.picture ?? aspect(a.size, board: !toBoard), to: aspect(b.size, board: toBoard))
            let title = CATextLayer()
            captionLayer = title
            title.contentsScale = panel?.backingScaleFactor ?? 2
            title.truncationMode = .middle
            title.string = NSAttributedString(
                string: card.title,
                attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: CardPainter.ink])
            func label(_ size: CGSize, area: CGRect, board: Bool) -> CGRect {
                let offset = board ? 15 * size.width / max(1, card.placement?.width ?? size.width) : 40
                return CGRect(x: offset, y: max(0, area.minY / 2 - 10), width: max(1, size.width - offset - 42), height: 20)
            }
            layer.addSublayer(title)
            place(
                title, from: pose?.title ?? label(start.size, area: a, board: !toBoard),
                to: label(target.size, area: b, board: toBoard))
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.beginTime = title.convertTime(startTime, from: nil)
            fade.values = [Double(pose?.opacity ?? 0.92), 0.1, 0.1, 1]
            fade.keyTimes = [0, 0.24, 0.72, 1]
            fade.duration = duration
            title.add(fade, forKey: "caption")
        } else {
            let size = card.placement?.rect.size ?? start.size
            let data = CardPainter.render(
                card, size: size, photo: nil, lost: host.model.offline.contains(card.id),
                scale: host.model.preferences.textScale, density: 2, file: FilePreviews.shared.cached(card))
            let content = CALayer()
            content.contents = data.cgImage(forProposedRect: nil, context: nil, hints: nil)
            content.contentsGravity = .resizeAspect
            layer.addSublayer(content)
            let m = CardPainter.margin
            place(
                content, from: CGRect(origin: .zero, size: start.size).insetBy(dx: -m, dy: -m),
                to: CGRect(origin: .zero, size: target.size).insetBy(dx: -m, dy: -m))
        }
        CATransaction.commit()
        panel?.orderFrontRegardless()
        CATransaction.flush()
        let finish = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token else { return }
            #if DEBUG || LAYER_QA
            self.testingHandoff = self.currentFrame()
            #endif
            self.finish()
        }
        end = finish
        let remaining = max(0, duration - (CACurrentMediaTime() - startTime))
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: finish)
    }
    func collapse(host: AppDelegate) -> Bool {
        guard !Motion.reduced, host.model.preferences.showHandle,
            host.model.page == nil, let screen = host.board.screen,
            let anchor = host.edges?.anchor(on: screen), let canvas = host.model.canvas
        else { return false }
        let cards = host.model.spread.lazy.compactMap { c -> (Card, CGRect, CGImage)? in
            guard let rect = canvas.screenRect(for: c.id), let tile = canvas.departureTile(c.id),
                rect.intersects(screen.frame), rect.width < screen.frame.width * 1.6
            else { return nil }
            return (c, rect, tile)
        }.prefix(4)
        guard !cards.isEmpty else { return false }
        self.host = host
        let area = cards.reduce(anchor) { $0.union($1.1) }.insetBy(dx: -20, dy: -20).integral
        let root = flightWindow(area)
        for (i, pair) in cards.reversed().enumerated() {
            let (_, r, tile) = pair
            let layer = CALayer()
            layer.frame = r.offsetBy(dx: -area.minX, dy: -area.minY)
            layer.contents = tile
            layer.contentsGravity = .resize
            layer.shadowOpacity = 0.26
            layer.shadowRadius = 9
            layer.shadowOffset = CGSize(width: 0, height: -4)
            root.addSublayer(layer)
            let pos = CABasicAnimation(keyPath: "position")
            pos.fromValue = layer.position
            pos.toValue = CGPoint(x: anchor.midX - area.minX, y: anchor.midY - area.minY + Double(i) * 4)
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 1
            scale.toValue = 0.025
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 1
            opacity.toValue = 0
            opacity.duration = 0.065
            opacity.beginTime = 0.155
            let group = CAAnimationGroup()
            group.animations = [pos, scale, opacity]
            group.duration = 0.22
            group.timingFunction = .init(controlPoints: 0.4, 0, 1, 1)
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            layer.add(group, forKey: "collapse")
        }
        panel?.orderFrontRegardless()
        let token = generation
        let item = DispatchWorkItem { [weak self] in if self?.generation == token { self?.finish() } }
        end = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: item)
        return true
    }
}
