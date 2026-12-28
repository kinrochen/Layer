import AppKit
import LayerCore
import SwiftUI

@MainActor
final class CardDrag: NSObject, NSDraggingSource {
    weak var model: Workspace?
    private var leases: [FileLease] = []
    private var count = 0
    private var sourceFolder: UUID?
    private var isImage = false

    func start(_ cards: [Card], in view: NSView, event: NSEvent) {
        guard let model, !cards.isEmpty, !model.outgoing else { return }
        guard cards.contains(where: { $0.kind.isAttachment }) else {
            do { begin(try Exchange.representations(cards, paths: model.paths, dragging: true), cards, in: view, event: event) }
            catch { model.warn(error) }
            return
        }
        let paths = model.paths, page = model.page, folder = model.currentID
        let preparation = Task.detached(priority: .userInitiated) {
            try Exchange.prepare(cards, paths: paths, dragging: true)
        }
        // Never begin a late drag after a release, another click, or Escape.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .leftMouseDown, .keyDown]) { input in
            if input.type != .keyDown || input.keyCode == 53 { preparation.cancel() }
            return input
        }
        Task { @MainActor [weak view, weak model] in
            defer { if let monitor { NSEvent.removeMonitor(monitor) } }
            do {
                let prepared = try await preparation.value
                var held = NSEvent.pressedMouseButtons & 1 != 0
                #if DEBUG || LAYER_QA
                if model?.host?.interactiveTest == true { held = (view as? PickUpArea.HitView)?.testDrag != nil }
                #endif
                guard !preparation.isCancelled, held, let model, let view, let window = view.window,
                      window === event.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor,
                      model.host?.suspended != true, !model.enteringSheet, !model.outgoing, model.surface != .hidden,
                      model.paths == paths, model.currentID == folder, model.page == page,
                      cards.allSatisfy({ model.state.activeCard($0.id) == $0 }) else {
                    Task.detached(priority: .utility) { prepared.forEach { $0.discardTransfer(in: paths) } }
                    return
                }
                begin(Exchange.writers(prepared), cards, in: view, event: event)
            } catch {
                guard !preparation.isCancelled, let model, model.paths == paths, model.currentID == folder else { return }
                model.checkOriginals()
                model.warn(error)
            }
        }
    }

    private func begin(_ payload: Exchange.Payload, _ cards: [Card], in view: NSView, event: NSEvent) {
        guard let model else { return }
        #if DEBUG || LAYER_QA
        // Exercise the actual drag threshold and writers without starting a desktop drag.
        if let capture = (view as? PickUpArea.HitView)?.testDrag {
            capture(payload)
            return
        }
        #endif
        var items: [NSDraggingItem] = []
        leases = payload.leases
        count = cards.count
        sourceFolder = cards.first?.folderID
        isImage = cards.first?.kind == .image
        let cursor = view.convert(event.locationInWindow, from: nil)
        for (index, data) in payload.items.enumerated() {
            let item = NSDraggingItem(pasteboardWriter: data)
            let card = cards[min(index, cards.count - 1)]
            let preview = dragImage(card)
            let inset = Double(min(3, index)) * 4
            item.setDraggingFrame(
                NSRect(
                    x: cursor.x - preview.size.width * 0.58 + inset,
                    y: cursor.y - preview.size.height * 0.55 + inset,
                    width: preview.size.width, height: preview.size.height), contents: preview)
            items.append(item)
        }
        model.outgoing = true
        model.host?.outgoingDrag = self
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = items.count > 1 ? .pile : .none
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        // Make the destination app directly reachable under the lifted card.
        guard let model, model.surface == .board, let host = model.host else { return }
        for window in [host.board, host.quickPanel] {
            window?.ignoresMouseEvents = true
            window?.alphaValue = 0
        }
    }

    private func dragImage(_ c: Card) -> NSImage {
        let size = CGSize(width: 164, height: c.image == nil ? 64 : 110)
        let result = NSImage(size: size)
        result.lockFocus()
        defer { result.unlockFocus() }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if c.kind == .image && !Motion.reduced {
            let t = NSAffineTransform()
            t.translateX(by: size.width / 2, yBy: size.height / 2)
            t.rotate(byDegrees: 5)
            t.translateX(by: -size.width / 2, yBy: -size.height / 2)
            t.concat()
        }
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: 9, dy: 11)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 7
        shadow.shadowOffset = CGSize(width: 0, height: -3)
        shadow.set()
        NSColor.pair(0xFFFFFF, 0x292F3D).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        if let photo = c.image, let image = Thumbnails.shared.cached(photo) {
            let r = rect.insetBy(dx: 4, dy: 4)
            NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).addClip()
            let ratio = max(r.width / image.size.width, r.height / image.size.height)
            let w = image.size.width * ratio, h = image.size.height * ratio
            image.draw(in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
        } else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ]
            (c.title as NSString).draw(in: rect.insetBy(dx: 10, dy: 11), withAttributes: attrs)
        }
        return result
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation
    {
        context == .outsideApplication ? .copy : []
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        finish(operation, from: sourceFolder)
    }

    func finish(_ operation: NSDragOperation, from folder: UUID?) {
        defer {
            leases.removeAll()
            model?.host?.outgoingDrag = nil
        }
        guard let model else { return }
        model.outgoing = false
        if !operation.isEmpty, let folder {
            model.rememberTransfer(folder, dragged: true)
            if model.page == .search {
                model.takingSearchResult = true
                model.dockTransfer(activate: false)
            }
        }
        if model.surface == .board, let host = model.host {
            if model.closeAfterDrag {
                model.closeAfterDrag = false
                if !operation.isEmpty { model.finishLesson() }
                model.collapse(restoreFocus: false, immediately: true)
                return
            }
            // Reveal the board behind the drop target, never over it. A cancelled
            // drag only restores key focus if Layer is still the active app.
            let restoreFocus = operation.isEmpty && NSApp.isActive && host.board.isOnActiveSpace
            if !restoreFocus {
                if host.board.isOnActiveSpace { host.board.orderBack(nil) }
                if NSApp.isActive && host.handlesDesktopEvents { NSApp.deactivate() }
            }
            for window in [host.board, host.quickPanel] {
                window?.ignoresMouseEvents = false
                window?.alphaValue = 1
            }
            if restoreFocus { (host.quickPanel ?? host.board)?.makeKeyAndOrderFront(nil) }
        }
        if !operation.isEmpty {
            model.finishLesson()
            model.inform("已拖出 \(count) 项" + (count == 1 && isImage ? "图片" : ""))
        }
        if model.closeAfterDrag || (!model.keepsTrayOpen && model.surface == .tray && !NSApp.isActive) {
            model.closeAfterDrag = false
            model.collapse(restoreFocus: false)
        }
    }
}

struct PickUpArea: NSViewRepresentable {
    var model: Workspace
    let card: Card
    var previewOnly = false
    var transfer: [Card]? = nil
    func makeNSView(context: Context) -> HitView {
        let v = HitView()
        v.model = model
        v.card = card
        v.previewOnly = previewOnly
        v.transfer = transfer
        return v
    }
    func updateNSView(_ v: HitView, context: Context) {
        v.card = card
        v.previewOnly = previewOnly
        v.transfer = transfer
    }
    final class HitView: NSView {
        weak var model: Workspace?
        var card: Card?
        var previewOnly = false
        var transfer: [Card]?
        #if DEBUG || LAYER_QA
        var testDrag: ((Exchange.Payload) -> Void)?
        #endif
        private var down: NSEvent?
        private var deferSingle = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let card, let model else { return }
            if event.modifierFlags.contains(.control) {
                rightMouseDown(with: event)
                return
            }
            if model.page == .checklist, transfer?.count == 1,
                !event.modifierFlags.intersection([.command, .shift]).isEmpty
            {
                down = nil
                model.chooseTakeout(card.id, flags: event.modifierFlags)
                return
            }
            if transfer == nil { window?.makeFirstResponder(nil) }
            down = event
            guard !previewOnly else { return }
            deferSingle =
                model.selection.contains(card.id) && model.selection.count > 1
                && event.modifierFlags.intersection([.command, .shift]).isEmpty
            if !deferSingle { model.select(card.id, flags: event.modifierFlags) }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let model, let down, let card else { return }
            let a = event.locationInWindow, b = down.locationInWindow
            guard hypot(a.x - b.x, a.y - b.y) >= 3 else { return }
            self.down = nil
            let drag = CardDrag()
            drag.model = model
            let cards = transfer ?? (previewOnly ? [card] : model.selected)
            drag.start(model.page == .checklist ? model.takeoutItems(cards) : cards, in: self, event: down)
        }
        override func mouseUp(with event: NSEvent) {
            guard let model, down != nil, let card else { return }
            down = nil
            if previewOnly && model.page == .checklist, let transfer {
                if event.clickCount == 1 && bounds.contains(convert(event.locationInWindow, from: nil)) {
                    model.copyTakeout(transfer)
                }
                return
            }
            guard !previewOnly else { return }
            if deferSingle { model.select(card.id) }
            if event.clickCount >= 2 { model.look(card.id) }
        }
        override func rightMouseDown(with event: NSEvent) {
            guard transfer == nil, let model, let card else { return }
            if !previewOnly && !model.selection.contains(card.id) { model.select(card.id) }
            model.host?.itemMenu(card, event: event, in: self)
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
}

/// Window-level destination catches drops over both the panel's chrome and its scrollable content.
final class ReceivingHost<Root: View>: NSHostingView<Root> {
    weak var model: Workspace?
    private var sequence: Int?
    private var destination: UUID?
    private var lastHandled: Int?

    func install(_ model: Workspace) {
        self.model = model
        registerForDraggedTypes(Exchange.registration)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let model, sender.draggingSource == nil, !model.outgoing, model.surface != .hidden,
            model.page == nil, !model.enteringSheet
        else { return [] }
        let operation = Exchange.operation(for: sender)
        guard !operation.isEmpty else { return [] }
        let hint = Exchange.hint(sender.draggingPasteboard)
        destination = model.currentID
        sequence = sender.draggingSequenceNumber
        model.dropInvalid = !hint.valid
        model.dropText = hint.detail
        return hint.valid ? operation : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let model, sequence == sender.draggingSequenceNumber, model.surface != .hidden,
            sender.draggingSource == nil, !model.outgoing, model.page == nil, !model.enteringSheet,
            destination == model.currentID, model.dropText != nil, !model.dropInvalid
        else { return [] }
        return Exchange.operation(for: sender)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { clear() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clear() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !draggingUpdated(sender).isEmpty }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clear() }
        guard let model, prepareForDragOperation(sender), lastHandled != sender.draggingSequenceNumber else { return false }
        lastHandled = sender.draggingSequenceNumber
        var point: CGPoint?
        if model.surface == .board, let board = model.canvas {
            let local = board.convert(sender.draggingLocation, from: nil)
            if board.bounds.contains(local) { point = model.camera.unproject(local) }
        }
        return model.accept(sender.draggingPasteboard, at: point)
    }
    private func clear() {
        sequence = nil
        destination = nil
        model?.dropText = nil
        model?.dropInvalid = false
    }
}
