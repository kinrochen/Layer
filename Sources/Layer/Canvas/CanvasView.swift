import AppKit
import LayerCore

final class CanvasView: NSView {
    weak var model: Workspace?
    private(set) var pluginTiles = [UUID: PluginTile]()
    private(set) var focusedPlugin: UUID?
    private var beforePluginZoom: Camera?
    private var showingPlugins = false
    private var order: [Card] = []
    private var allIDs = Set<UUID>()
    private var stacks = BoardStacks([])
    private var positions: [UUID: Placement] = [:]
    private struct PhotoRequest: Hashable {
        let file: ImageFile
        let size: Thumbnails.Size
    }
    // Hold completed decodes until the next paint, not for the entire time
    // the card is visible. The rendered bitmap already contains the photo.
    private var previews: [PhotoRequest: NSImage] = [:]
    private var loading: [PhotoRequest: Set<UUID>] = [:]
    private var readingFiles = Set<UUID>()
    private var failed = Set<String>()
    private var tiles: [UUID: RenderedTile] = [:]
    // Share finished artwork across short trips to another folder or the tray.
    // An evicted bitmap is always recoverable. Active on-screen tiles stay pinned.
    private final class RenderedTile {
        let card: Card
        let size: CGSize
        let members: Int
        let density: Double
        let image: NSImage
        init(_ card: Card, size: CGSize, members: Int, density: Double, image: NSImage) {
            self.card = card
            self.size = size
            self.members = members
            self.density = density
            self.image = image
        }
    }
    private let recent = NSCache<NSUUID, RenderedTile>()
    private var previewEpoch = 0
    private var refinements = 0
    private var lastRevision = -1
    private var displayedFolder: UUID?
    private var lastScale = 1.0
    private var unavailable = Set<UUID>()
    private var selected = Set<UUID>()
    private var view = Camera()
    private var gesture: Gesture?
    private var hints: (x: Double?, y: Double?) = (nil, nil)
    private var marquee: CGRect?
    var hoveredCard: UUID? { hover }
    private var hover: UUID?
    private var tracking: NSTrackingArea?
    private var neighborRects = [CGRect]()
    private var dragged = false
    private var ghostID: UUID?
    private let scene = CanvasLayers()
    private var actionView: BoardActionView?
    private var cardElements = [UUID: CanvasCardElement]()
    #if DEBUG || LAYER_QA
    private(set) var frameCount = 0
    private(set) var artworkHits = 0
    func hasArtwork(_ id: UUID) -> Bool { recent.object(forKey: id as NSUUID) != nil }
    #endif
    private enum Gesture {
        case move(origin: CGPoint, starting: [UUID: Placement], selected: Set<UUID>, single: UUID)
        case resize(origin: CGPoint, card: Card, corner: Int, before: Placement)
        case marquee(origin: CGPoint, existing: Set<UUID>)
        case export(Card, NSEvent)
    }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([PluginDragHandle.type])
        recent.countLimit = 120
        recent.totalCostLimit = 80 * 1024 * 1024
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityRole(.group)
        setAccessibilityLabel("工作台。按方向键选择，按空格预览，按 Command B 返回等价列表。")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        invalidateAppearance()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateAppearance()
    }
    func discardRecent() { recent.removeAllObjects() }
    func invalidateAppearance() {
        discardRecent()
        tiles.removeAll()
        scene.invalidate()
        needsDisplay = true
    }
    func resetPreviews() {
        previewEpoch &+= 1
        loading.removeAll()
        readingFiles.removeAll()
        failed.removeAll()
        previews.removeAll()
        invalidateAppearance()
    }
    func welcome() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.model?.surface == .board,
                self.window?.isVisible == true, !Motion.reduced
            else { return }
            self.sync()
            self.displayIfNeeded()
            self.scene.arrive()
        }
    }
    func moveCamera(_ next: Camera) {
        view = next
        needsDisplay = true
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self,
            userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sync()
    }
    func sync() {
        guard let model else { return }
        let toolsVisible = model.surface == .board && model.page == nil && window != nil && model.host?.suspended != true
        if toolsVisible != showingPlugins { showingPlugins = toolsVisible; needsDisplay = true }
        if !toolsVisible { stopPlugins() }
        if !model.selection.isEmpty && focusedPlugin != nil { clearPluginFocus() }
        if scene.showDots != (model.preferences.showDots ?? false) {
            scene.showDots = model.preferences.showDots ?? false
            needsDisplay = true
        }
        if model.surface != .board {
            if !cardElements.isEmpty { cardElements.removeAll() }
            if !order.isEmpty {
                allIDs.removeAll()
                stacks = BoardStacks([])
                positions.removeAll()
                order = []
                tiles = [:]
                previews = [:]
                lastRevision = -1
                scene.clear()
                actionView?.isHidden = true
                failed.removeAll()
                gesture = nil
                hints = (nil, nil)
                marquee = nil
                hover = nil
                dragged = false
            }
            return
        }
        if model.revision != lastRevision || displayedFolder != model.currentID || allIDs.count != model.items.count {
            let all = model.items
            let oldStacks = stacks
            stacks = model.stacks
            if !Motion.reduced, displayedFolder == model.currentID, model.page == nil {
                var folds: [(UUID, CGRect)] = [], opens = [UUID: CGRect]()
                for c in all where allIDs.contains(c.id) {
                    let previous = oldStacks.cover(c.id), next = stacks.cover(c.id)
                    if previous == next { continue }
                    if next != c.id, let leader = positions[next] {
                        folds.append((c.id, leader.rect))
                    } else if previous != c.id, let leader = positions[previous] {
                        opens[c.id] = leader.rect
                    }
                }
                scene.fold(changes: folds, reopen: opens)
            }
            allIDs = Set(all.map(\.id))
            let updated = model.spread.sorted { ($0.placement?.z ?? -1) < ($1.placement?.z ?? -1) }
            if !cardElements.isEmpty { cardElements = cardElements.filter { allIDs.contains($0.key) } }
            tiles = tiles.filter { allIDs.contains($0.key) }
            let oldByID = Dictionary(uniqueKeysWithValues: order.map { ($0.id, $0) })
            for c in all where tiles[c.id] != nil {
                if oldStacks.members(c.id) != stacks.members(c.id) || oldByID[c.id] == nil { tiles[c.id] = nil }
                if let old = oldByID[c.id],
                    old.modified != c.modified || old.placement?.width != c.placement?.width
                        || old.placement?.height != c.placement?.height || old.title != c.title || old.image != c.image
                        || old.original != c.original
                {
                    tiles[c.id] = nil
                }
            }
            order = updated
            if gesture == nil { loadPositions() }
            lastRevision = model.revision
            displayedFolder = model.currentID
            needsDisplay = true
        }
        if selected != model.selection || view != model.camera || ghostID != model.mainTransitionID {
            let announce = selected != model.selection && !cardElements.isEmpty && accessibleWorkspace != nil
            selected = model.selection
            view = model.camera
            ghostID = model.mainTransitionID
            needsDisplay = true
            if announce { NSAccessibility.post(element: self, notification: .selectedChildrenChanged) }
        }
        if lastScale != model.preferences.textScale {
            lastScale = model.preferences.textScale
            invalidateAppearance()
        }
        if unavailable != model.offline {
            for id in unavailable.symmetricDifference(model.offline) {
                tiles[id] = nil
                recent.removeObject(forKey: id as NSUUID)
            }
            unavailable = model.offline
            needsDisplay = true
        }
    }
    var accessibleWorkspace: Workspace? {
        guard let model, model.surface == .board, model.page == nil,
            model.host?.suspended != true, window?.isVisible == true, !isHiddenOrHasHiddenAncestor
        else { return nil }
        return model
    }
    private func accessibleCard(_ id: UUID) -> CanvasCardElement {
        if let existing = cardElements[id] { return existing }
        let element = CanvasCardElement(id, in: self)
        cardElements[id] = element
        return element
    }
    override func accessibilityChildren() -> [Any]? {
        guard let model = accessibleWorkspace else { return [] }
        let cards = model.items.compactMap { card -> CanvasCardElement? in
            guard stacks.isVisible(card.id), card.id != model.mainTransitionID, let p = positions[card.id],
                visibleRect.intersects(view.project(p.rect))
            else { return nil }
            return accessibleCard(card.id)
        }
        return (cards as [Any]) + Array(pluginTiles.values)
    }
    override func accessibilitySelectedChildren() -> [Any]? {
        guard let model = accessibleWorkspace else { return [] }
        return Set(model.selection.map(stacks.cover)).compactMap { id -> CanvasCardElement? in
            guard stacks.isVisible(id), model.mainTransitionID != id, screenRect(for: id) != nil else { return nil }
            return accessibleCard(id)
        }
    }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let model = accessibleWorkspace, let window else { return nil }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard visibleRect.contains(local) else { return nil }
        for tile in subviews.reversed().compactMap({ $0 as? PluginTile }) where tile.hitTest(local) != nil {
            return tile.accessibilityHitTest(point)
        }
        for card in order.reversed() where card.id != model.mainTransitionID {
            if let p = positions[card.id], view.project(p.rect).contains(local) { return accessibleCard(card.id) }
        }
        return self
    }
    func screenRect(for id: UUID) -> CGRect? {
        guard let p = positions[stacks.cover(id)], let window else { return nil }
        let projected = view.project(p.rect)
        guard bounds.intersects(projected) else { return nil }
        return window.convertToScreen(convert(projected, to: nil))
    }
    /// Cropped from our own rendered tile. This never captures the desktop.
    func departureTile(_ id: UUID) -> CGImage? {
        guard let image = tiles[id]?.image, let bitmap = (image.representations.first as? NSBitmapImageRep)?.cgImage,
            let size = positions[id]?.rect.size
        else { return nil }
        let dx = CGFloat(bitmap.width) / image.size.width, dy = CGFloat(bitmap.height) / image.size.height
        let cut = CGRect(
            x: CardPainter.margin * dx, y: CardPainter.margin * dy, width: size.width * dx, height: size.height * dy)
        return bitmap.cropping(to: cut.integral)
    }
    private func loadPositions() {
        positions = Dictionary(
            uniqueKeysWithValues: (model?.items ?? order).compactMap { c in c.placement.map { (c.id, $0) } })
    }
    private func photo(_ file: ImageFile, for id: UUID, size: Thumbnails.Size) -> NSImage? {
        let request = PhotoRequest(file: file, size: size)
        if let image = previews[request] ?? Thumbnails.shared.cached(file, atLeast: size) { return image }
        guard let model, !failed.contains(file.hash) else { return nil }
        guard loading[request, default: []].insert(id).inserted, loading[request]?.count == 1 else { return nil }
        let paths = model.paths, epoch = previewEpoch
        Task { [weak self] in
            let image = await Thumbnails.shared.load(file, in: paths, size: size)
            guard let self, epoch == self.previewEpoch else { return }
            guard let ids = self.loading.removeValue(forKey: request),
                self.model?.paths == paths, self.model?.surface == .board else { return }
            self.previews[request] = image
            if image == nil { self.failed.insert(file.hash) }
            // A resize or a fast zoom can finish the new tier first. Only
            // invalidate the placeholder that actually requested this tier.
            for id in ids {
                guard let tile = self.tiles[id], tile.card.image == file,
                    Thumbnails.Size.covering(max(tile.size.width, tile.size.height) * tile.density) == size
                else { continue }
                self.tiles[id] = nil
            }
            self.needsDisplay = true
        }
        return nil
    }
    private func loadDocument(_ c: Card) {
        guard c.kind == .file, !readingFiles.contains(c.id), c.original?.bookmark != nil else { return }
        readingFiles.insert(c.id)
        let epoch = previewEpoch
        Task { [weak self] in
            let preview = await FilePreviews.shared.load(c)
            guard let self, epoch == self.previewEpoch else { return }
            self.readingFiles.remove(c.id)
            guard preview != nil, self.model?.surface == .board,
                self.model?.state.cards[c.id]?.original == c.original
            else { return }
            self.tiles[c.id] = nil
            self.needsDisplay = true
        }
    }
    private func tile(_ c: Card, size: CGSize, scale: Double) -> NSImage {
        let existing = tiles[c.id]
        if let existing {
            // A 1x overview tile covers every displayed pixel up to 50% on
            // Retina. Upgrade in small batches as the user zooms back in.
            guard existing.density == 1, scale > 1 else { return existing.image }
            guard refinements < 3 else {
                if refinements == 3 {
                    DispatchQueue.main.async { [weak self] in self?.needsDisplay = true }
                    refinements += 1
                }
                return existing.image
            }
        }
        let key = c.id as NSUUID
        let members = stacks.members(c.id).count
        let lost = unavailable.contains(c.id) || failed.contains(c.image?.hash ?? "")
        if !lost, let prior = recent.object(forKey: key), prior.size == size, prior.members == members,
            prior.density >= scale, prior.card == c
        {
            #if DEBUG || LAYER_QA
            artworkHits += 1
            #endif
            tiles[c.id] = prior
            return prior.image
        }
        let photo = c.image.flatMap { self.photo($0, for: c.id, size: .covering(max(size.width, size.height) * scale)) }
        let document = c.kind == .file && !lost ? FilePreviews.shared.cached(c) : nil
        if c.kind == .file && document == nil && !lost { loadDocument(c) }
        if let existing, !lost, (c.image != nil && photo == nil || readingFiles.contains(c.id)) { return existing.image }
        if existing != nil { refinements += 1 }
        let value = CardPainter.render(
            c, size: size, photo: photo, lost: lost, scale: lastScale, density: scale, file: document, stack: members)
        let tile = RenderedTile(c, size: size, members: members, density: scale, image: value)
        if !lost, c.image == nil || photo != nil,
            c.kind != .file || document?.image != nil || document?.text != nil,
            let rep = value.representations.first as? NSBitmapImageRep
        {
            recent.setObject(tile, forKey: key, cost: rep.bytesPerRow * rep.pixelsHigh)
        }
        tiles[c.id] = tile
        return value
    }
    override func updateLayer() {
        guard let layer, bounds.width > 0, bounds.height > 0, view.zoom.isFinite, view.zoom > 0 else { return }
        #if DEBUG || LAYER_QA
        frameCount += 1
        #endif
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let backing = Double(window?.backingScaleFactor ?? 2)
        let scale = backing * view.zoom <= 1 ? 1 : min(2.5, backing * max(1, view.zoom))
        refinements = 0
        scene.begin(host: layer, bounds: bounds, camera: view, scale: backing)
        var actions: (CGRect, CGRect?)?
        var visible = Set<UUID>()
        let outer = bounds.insetBy(dx: -32, dy: -32)
        for (z, card) in order.enumerated() {
            guard let p = positions[card.id], card.id != ghostID else { continue }
            let rect = view.project(p.rect)
            guard outer.intersects(rect) else { continue }
            if rect.width < 28 || rect.height < 9 {
                scene.miniature(rect, warm: card.kind.isText)
            } else {
                visible.insert(card.id)
                let image = tile(card, size: p.rect.size, scale: scale)
                let lifted = dragged && selected.contains(card.id) && marquee == nil && !Motion.reduced
                scene.paint(card.id, image, frame: p.rect, z: z, elevated: lifted)
            }
            if selected.contains(card.id) || (stacks.isFolded(card.id) && stacks.members(card.id).contains(where: selected.contains)) {
                scene.mark(rect)
            }
            if hover == card.id && !dragged && view.zoom > 0.48 {
                let export = exportRect(rect, card: card)
                let look = previewRect(rect, card: card)
                if card.kind.isAttachment, rect.height >= 43, rect.width >= 91 {
                    actions = (export, look)
                } else {
                    scene.revealPickup(export, look: look)
                }
            }
        }
        scene.finish(hints: hints, marquee: marquee)
        drawPlugins()
        if let (pickup, glance) = actions {
            let panel: BoardActionView
            if let existing = actionView {
                panel = existing
                if panel.rootView.showPreview != (glance != nil) {
                    panel.rootView = AttachmentActions(showPreview: glance != nil)
                }
            } else {
                panel = BoardActionView(rootView: AttachmentActions(showPreview: glance != nil))
                panel.sizingOptions = []
                addSubview(panel)
                actionView = panel
            }
            let frame = pickup.union(glance ?? pickup).insetBy(dx: -1, dy: -1)
            if panel.frame != frame { panel.frame = frame }
            panel.isHidden = false
        } else {
            actionView?.isHidden = true
        }
        // The byte-limited recent cache already handles trips back to nearby cards.
        if tiles.count > visible.count { tiles = tiles.filter { visible.contains($0.key) } }
        previews.removeAll(keepingCapacity: true)
    }
    override func draw(_ dirtyRect: NSRect) {
        // Off-screen printing goes through draw(_:) even for a layer-backed NSView.
        if let ctx = NSGraphicsContext.current, !ctx.isDrawingToScreen {
            layer?.render(in: ctx.cgContext)
        }
    }
    private func corners(_ r: CGRect) -> [CGPoint] {
        [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)
        ]
    }
    private func hit(_ point: CGPoint) -> Card? {
        let world = view.unproject(point)
        return order.reversed().first { positions[$0.id]?.rect.contains(world) == true }
    }
    private func handle(_ point: CGPoint) -> (Card, Int)? {
        guard view.zoom >= 0.28 else { return nil }
        for card in order.reversed() where selected.contains(card.id) {
            guard let r = positions[card.id]?.rect else { continue }
            let rect = view.project(r).insetBy(dx: -3.5, dy: -3.5)
            for (index, c) in corners(rect).enumerated() where abs(point.x - c.x) <= 14 && abs(point.y - c.y) <= 14 {
                return (card, index)
            }
        }
        return nil
    }
    private func moreRect(_ r: CGRect, card: Card) -> CGRect {
        if card.kind.isAttachment {
            let size = CGSize(width: r.width / view.zoom, height: r.height / view.zoom)
            let point = AttachmentFrame(CGRect(origin: .zero, size: size)).menu
            return CGRect(
                x: r.minX + point.x * view.zoom - 15, y: r.minY + point.y * view.zoom - 15,
                width: 30, height: 30)
        }
        let y = card.kind.isText ? r.minY + 28 * view.zoom : r.midY
        return CGRect(x: r.maxX - 25 * view.zoom - 15, y: y - 15, width: 30, height: 30)
    }
    private func exportRect(_ r: CGRect, card: Card) -> CGRect {
        if card.kind.isAttachment, r.width >= 91, r.height >= 43 {
            let overPreview = r.height >= 82 && r.height / view.zoom >= 125
            let x = overPreview ? r.maxX - 45 : min(r.midX - 8, r.minX + 12)
            let y = overPreview ? r.minY + 13 : r.midY - 16
            return CGRect(x: x, y: y, width: 32, height: 32)
        }
        return moreRect(r, card: card).offsetBy(dx: -31, dy: 0)
    }
    private func previewRect(_ rect: CGRect, card: Card) -> CGRect? {
        if card.kind.isAttachment {
            guard rect.width >= 126, rect.height >= 82, rect.height / view.zoom >= 125 else { return nil }
            return exportRect(rect, card: card).offsetBy(dx: -33, dy: 0)
        }
        guard rect.width >= 165, rect.height >= 52 else { return nil }
        return exportRect(rect, card: card).offsetBy(dx: -32, dy: 0)
    }
    override func mouseMoved(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        let card = hit(loc)
        if hover != card?.id {
            hover = card?.id
            needsDisplay = true
        }
        if handle(loc) != nil {
            NSCursor.resizeLeftRight.set()
        } else if let c = card, let p = positions[c.id] {
            let r = view.project(p.rect)
            if moreRect(r, card: c).contains(loc) || (view.zoom > 0.48 && previewRect(r, card: c)?.contains(loc) == true) {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.openHand.set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }
    override func mouseExited(with event: NSEvent) {
        hover = nil
        NSCursor.arrow.set()
        needsDisplay = true
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let model else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let c = hit(p) {
            if model.selectedMember(of: c.id) == nil { model.select(c.id) }
            let target = model.selectedMember(of: c.id).flatMap { model.state.cards[$0] } ?? c
            model.host?.itemMenu(target, event: event, in: self)
        } else {
            model.host?.boardMenu(event: event, in: self)
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard let model else { return }
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        clearPluginFocus()
        window?.makeFirstResponder(self)
        let loc = convert(event.locationInWindow, from: nil)
        dragged = false
        if let (card, index) = handle(loc), let p = positions[card.id] {
            gesture = .resize(origin: view.unproject(loc), card: card, corner: index, before: p)
            return
        }
        if let card = hit(loc), let frame = positions[card.id] {
            if moreRect(view.project(frame.rect), card: card).contains(loc) {
                rightMouseDown(with: event)
                return
            }
            let multi = !event.modifierFlags.intersection([.command, .shift]).isEmpty
            let pickup = hover == card.id && view.zoom > 0.48 && exportRect(view.project(frame.rect), card: card).contains(loc)
            let preview = event.clickCount >= 2
                || (hover == card.id && view.zoom > 0.48
                    && previewRect(view.project(frame.rect), card: card)?.contains(loc) == true)
            if !multi, (pickup || preview), let member = model.selectedMember(of: card.id), let target = model.state.cards[member] {
                if preview { model.look(member) } else { gesture = .export(target, event) }
                return
            }
            if !selected.contains(card.id) || multi || (stacks.isFolded(card.id) && !stacks.members(card.id).allSatisfy(selected.contains)) {
                model.select(card.id, flags: event.modifierFlags)
                selected = model.selection
            }
            if stacks.isFolded(card.id), loc.y < view.project(frame.rect).minY + 31 * view.zoom,
                loc.x < view.project(frame.rect).minX + 85 * view.zoom, !multi
            {
                model.unstackSelection()
                return
            }
            if preview {
                model.look(card.id)
                return
            }
            if multi && !selected.contains(card.id) { return }
            if pickup {
                gesture = .export(card, event)
                return
            }
            let current = positions.filter { selected.contains($0.key) }
            neighborRects = positions.filter { stacks.isVisible($0.key) && !selected.contains($0.key) }.map(\.value.rect)
            gesture = .move(origin: view.unproject(loc), starting: current, selected: selected, single: card.id)
        } else {
            let existing = event.modifierFlags.contains(.command) ? selected : []
            model.selection = existing
            selected = existing
            gesture = .marquee(origin: loc, existing: existing)
        }
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let model, let gesture else { return }
        let loc = convert(event.locationInWindow, from: nil)
        let p = view.unproject(loc)
        switch gesture {
        case .export(let card, let first):
            self.gesture = nil
            let drag = CardDrag()
            drag.model = model
            drag.start(selected.contains(card.id) ? model.selected : [card], in: self, event: first)
            return
        case .move(let origin, let originals, _, _):
            var delta = CGPoint(x: p.x - origin.x, y: p.y - origin.y)
            if !dragged && hypot(delta.x, delta.y) * view.zoom < 2 { return }
            hints = (nil, nil)
            if !event.modifierFlags.contains(.option) {
                let group = originals.reduce(CGRect.null) { rect, member in
                    stacks.isVisible(member.key) ? rect.union(member.value.rect) : rect
                }.offsetBy(dx: delta.x, dy: delta.y)
                let snap = BoardLayout.snap(group, others: neighborRects, zoom: view.zoom)
                delta.x += snap.offset.x
                delta.y += snap.offset.y
                hints = (snap.x.map { $0 * view.zoom + view.x }, snap.y.map { $0 * view.zoom + view.y })
            }
            for (id, f) in originals { positions[id] = f.offset(delta.x, delta.y) }
            NSCursor.closedHand.set()
        case .resize(let origin, let card, let corner, let before):
            let left = corner % 2 == 0, upper = corner < 2
            let dx = (p.x - origin.x) * (left ? -1 : 1)
            let dy = (p.y - origin.y) * (upper ? -1 : 1)
            var amount = dx
            if let aspect = card.pictureAspect {
                let slope = 1 / aspect
                amount = (dx + dy * slope) / (1 + slope * slope)
            }
            let width = min(720, max(160, before.width + amount))
            let height = BoardLayout.height(for: card, width: width)
            positions[card.id] = Placement(
                x: left ? before.rect.maxX - width : before.x, y: upper ? before.rect.maxY - height : before.y,
                width: width, height: height, z: before.z)
            tiles[card.id] = nil
        case .marquee(let start, let existing):
            let r = CGRect(
                x: min(loc.x, start.x), y: min(loc.y, start.y), width: abs(loc.x - start.x), height: abs(loc.y - start.y))
            marquee = r
            let ids = stacks.expanding(
                Set(positions.filter { stacks.isVisible($0.key) && view.project($0.value.rect).intersects(r) }.keys))
            selected = existing.symmetricDifference(ids)
            model.selection = selected
        }
        dragged = true
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let model, let action = gesture else { return }
        gesture = nil
        marquee = nil
        hints = (nil, nil)
        defer {
            dragged = false
            needsDisplay = true
            NSCursor.arrow.set()
            model.saveSoon()
        }
        var changes: [UUID: Placement] = [:]
        var title = "移动卡片"
        switch action {
        case .move(_, _, let selected, let single):
            if !dragged {
                if event.modifierFlags.intersection([.command, .shift]).isEmpty { model.select(single) }
                return
            }
            changes = positions.filter { selected.contains($0.key) }
        case .resize(_, let card, _, _):
            guard dragged else { return }
            title = "调整卡片尺寸"
            changes[card.id] = positions[card.id]
        default: return
        }
        do {
            try model.library.place(changes, in: model.currentID, name: title)
            model.refresh()
        } catch {
            loadPositions()
            tiles.removeAll()
            model.warn(error)
        }
    }
    @discardableResult
    func cancelInteraction() -> Bool {
        if let id = focusedPlugin, let tile = pluginTiles[id], tile.temporary != nil { tile.cancelDrag(); return true }
        guard let active = gesture else { return false }
        if case .marquee(_, let old) = active {
            model?.selection = old
            selected = old
        }
        gesture = nil
        dragged = false
        marquee = nil
        hints = (nil, nil)
        loadPositions()
        tiles.removeAll()
        NSCursor.arrow.set()
        needsDisplay = true
        return true
    }
    override func scrollWheel(with event: NSEvent) {
        guard let model, gesture == nil else { return }
        let loc = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) {
            model.magnifyStudio(exp(event.scrollingDeltaY * 0.008), at: loc)
            return
        } else {
            let factor: Double = event.hasPreciseScrollingDeltas ? 1 : 16
            if event.modifierFlags.contains(.shift) && event.scrollingDeltaX == 0 {
                view.x += event.scrollingDeltaY * factor
            } else {
                view.x += event.scrollingDeltaX * factor
                view.y += event.scrollingDeltaY * factor
            }
        }
        model.camera = view
        model.saveSoon()
        needsDisplay = true
    }
    override func magnify(with event: NSEvent) {
        guard let model, gesture == nil else { return }
        model.magnifyStudio(1 + event.magnification, at: convert(event.locationInWindow, from: nil))

    }
}

extension CanvasView {
    func stopPlugins(id: String? = nil) {
        if let id, model?.floatingPrompter?.runtime.pluginID == id { model?.floatingPrompter?.close() }
        for (key, tile) in pluginTiles where id == nil || tile.runtime?.pluginID == id ||
            model?.state.pluginInstances[tile.placement.instanceID]?.pluginID == id {
            tile.stop()
            tile.removeFromSuperview()
            pluginTiles[key] = nil
        }
        if id == nil {
            if let camera = beforePluginZoom, model?.currentID == displayedFolder { model?.camera = camera }
            focusedPlugin = nil
            beforePluginZoom = nil
        }
        needsDisplay = true
    }
    func deliverPluginUpdate(_ instance: PluginInstance) {
        for tile in pluginTiles.values { tile.runtime?.update(instance) }
    }
    private func drawPlugins() {
        guard let model, model.surface == .board, model.page == nil, window != nil,
            model.host?.suspended != true else { return }
        let places = model.pluginFrames
        if let id = focusedPlugin, !places.contains(where: { $0.id == id }) { clearPluginFocus() }
        let ordered = places
        let visible = bounds.insetBy(dx: -20, dy: -20)
        var shown = Set<UUID>()
        for (rank, p) in ordered.enumerated() {
            let existing = pluginTiles[p.id]
            let pos = existing?.temporary ?? p.position
            let rect = view.project(pos.rect)
            guard visible.intersects(rect) || existing?.temporary != nil else { continue }
            if rect.width < 24 || rect.height < 10 { continue }
            let tile = existing ?? PluginTile(p, canvas: self)
            if existing == nil {
                pluginTiles[p.id] = tile
                addSubview(tile)
            }
            let elevated = focusedPlugin == p.id && beforePluginZoom != nil
            let cuts: [CGRect] = elevated ? [] : order.compactMap { card -> CGRect? in
                guard let frame = positions[card.id], frame.z > pos.z || (dragged && selected.contains(card.id)),
                      frame.rect.intersects(pos.rect) else { return nil }
                return view.project(frame.rect).offsetBy(dx: -rect.minX, dy: -rect.minY)
            }
            tile.layer?.zPosition = elevated ? 10_000 : CGFloat(rank + 1)
            tile.render(p, camera: view, focused: focusedPlugin == p.id, occlusion: cuts, elevated: elevated)
            shown.insert(p.id)
        }
        for (key, tile) in pluginTiles where !shown.contains(key) {
            tile.stop()
            tile.removeFromSuperview()
            pluginTiles[key] = nil
        }
        if !shown.isEmpty { actionView?.layer?.zPosition = 20_000 }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if !pluginTiles.isEmpty && bounds.contains(local) && !isHiddenOrHasHiddenAncestor {
            for tile in pluginTiles.values.sorted(by: { ($0.layer?.zPosition ?? 0) > ($1.layer?.zPosition ?? 0) }) {
                if let hit = tile.hitTest(local) { return hit }
            }
        }
        return super.hitTest(point)
    }
    func focusPlugin(_ id: UUID, keyboard: Bool = true) {
        guard let model, model.state.activePlugin(id)?.folderID == model.currentID else { return }
        if focusedPlugin != id {
            if beforePluginZoom != nil { clearPluginFocus() }
            focusedPlugin = id
            hover = nil
            model.selection = []
            model.saveSoon()
        }
        if keyboard { window?.makeFirstResponder(self) }
        needsDisplay = true
    }
    func clearPluginFocus() {
        focusedPlugin = nil
        if let previous = beforePluginZoom { model?.camera = previous; beforePluginZoom = nil }
        needsDisplay = true
    }
    func togglePluginZoom() {
        guard let model, let id = focusedPlugin, let p = model.state.activePlugin(id) else { return }
        if let previous = beforePluginZoom {
            model.camera = previous
            beforePluginZoom = nil
        } else {
            beforePluginZoom = model.camera
            model.camera = BoardLayout.fit([p.position], in: model.boardSize, maximum: 2)
        }
        needsDisplay = true
    }
    var savedCamera: Camera? { beforePluginZoom }
    var editingPlugin: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return pluginTiles.values.contains { tile in
            guard let web = tile.runtime?.web else { return false }
            return responder === web || responder.isDescendant(of: web)
        }
    }
    func pluginKey(_ event: NSEvent) -> Bool {
        guard let id = focusedPlugin, let tile = pluginTiles[id], let model else { return false }
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53:
            if tile.temporary != nil { tile.cancelDrag() }
            else if beforePluginZoom != nil { togglePluginZoom() }
            else { clearPluginFocus() }
        case 49 where !command: if !event.isARepeat { togglePluginZoom() }
        case 36, 76: if let web = tile.runtime?.web { window?.makeFirstResponder(web) }
        case 51, 117: if !event.isARepeat { model.removePluginPosition(id) }
        case 123, 124, 125, 126:
            guard !command else { return false }
            let step: Double = event.modifierFlags.contains(.shift) ? 10 : 1
            let dx = event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0
            let dy = event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0
            model.modify { try model.library.positionPlugin(id, in: model.currentID, at: tile.placement.position.offset(dx, dy)) }
        default: return false
        }
        return true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let model, model.surface == .board, model.page == nil, !model.current.archived,
            let source = sender.draggingSource as? PluginDragHandle.Handle,
            model.installedPlugins[source.id]?.enabled == true else { return [] }
        return .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !draggingEntered(sender).isEmpty, let source = sender.draggingSource as? PluginDragHandle.Handle,
            let model else { return false }
        model.addPlugin(source.id, point: model.camera.unproject(convert(sender.draggingLocation, from: nil)))
        return true
    }
}
