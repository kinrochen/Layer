import AppKit
import Combine
import LayerCore
import PDFKit
import SwiftUI

enum PreviewCommand {
    case zoom(CGFloat), page(Int), info, play, documentText, savePDFExcerpt
}

final class PreviewControls: ObservableObject {
    let action = PassthroughSubject<PreviewCommand, Never>()
    @Published var textSearch: PageTextSearch?
    var pdfJump: PDFJump?
}

/// Scoped to one visit. Pass the already checked document to the reader, never reopen by filename.
final class PDFJump {
    let quote: Card
    let card: Card
    let source: PDFSource
    let document: PDFDocument
    let sequence: [UUID]

    init(quote: Card, card: Card, source: PDFSource, document: PDFDocument, sequence: [UUID]) {
        self.quote = quote
        self.card = card
        self.source = source
        self.document = document
        self.sequence = sequence
    }
}

extension Workspace {
    var previewID: UUID? {
        if case .preview(let id) = page { return id }
        return nil
    }
    var underlyingPage: Page? { previewID == nil ? page : pages.dropLast().last }

    /// A committed journal entry can use the same read-only paper and text
    /// finder as a note. It is never inserted into a folder or its card list.
    func previewContent(_ id: UUID) -> Card? {
        if let card = state.cards[id] {
            return card.deletedAt == nil && state.folder(card.folderID) != nil ? card : nil
        }
        guard let entry = state.entries[id], entry.deletedAt == nil, let room = state.folder(entry.folderID) else {
            return nil
        }
        var note = Card(
            id: id, folderID: entry.folderID, kind: .note, title: room.name + " · 续记", body: entry.body, at: entry.created)
        note.modified = entry.modified
        return note
    }

    func lookEntry(_ entry: Entry, sequence: [UUID]) {
        guard !outgoing, !enteringSheet, surface != .hidden, previewContent(entry.id) != nil else { return }
        previewSequence = sequence.contains(entry.id) ? sequence : [entry.id]
        push(.preview(entry.id))
    }

    func look(_ id: UUID? = nil, in sequence: [UUID]? = nil, pdfJump: PDFJump? = nil) {
        guard !outgoing, !enteringSheet, surface != .hidden else { return }
        let fallback = surface == .board ? canvas?.hoveredCard : trayHover
        guard let target = id ?? activeCard?.id ?? fallback ?? items.first?.id,
            let card = state.cards[target], card.deletedAt == nil, state.folder(card.folderID) != nil
        else { return }
        previewControls.pdfJump = pdfJump
        if sequence == nil && card.folderID == currentID && !selection.contains(target) { select(target) }
        if let sequence {
            previewSequence = sequence
        } else {
            previewSequence = selection.count > 1 && selection.contains(target) ? selected.map(\.id) : items.map(\.id)
        }
        if previewID != nil {
            pages[pages.count - 1] = .preview(target)
            host?.synchronizeQuickView()
        } else {
            push(.preview(target))
        }
    }

    /// Leave the quote on screen until the file and its exact selection are verified.
    func followPDFExcerpt(_ quote: Card) async {
        guard previewID == quote.id, let excerpt = quote.pdfExcerpt,
            let card = state.activeCard(excerpt.sourceID), card.kind == .file
        else { return }
        let task = Task.detached(priority: .userInitiated) { try PDFSource.reopen(quote, from: card) }
        do {
            let (source, document) = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { task.cancel() }
            guard !Task.isCancelled, previewID == quote.id else { return }
            guard state.activeCard(quote.id) == quote, state.activeCard(card.id)?.original == card.original else {
                throw LayerError("资料已变化，请重新打开摘录。")
            }
            let jump = PDFJump(quote: quote, card: card, source: source, document: document, sequence: previewSequence)
            let sequence = previewSequence.contains(card.id) ? previewSequence : [quote.id, card.id]
            clearNotice()
            look(card.id, in: sequence, pdfJump: jump)
        } catch {
            guard !Task.isCancelled, previewID == quote.id else { return }
            let canRelink = (error as? LayerError) == PDFSource.missing && state.activeCard(card.id) != nil
            inform(error.localizedDescription, error: true, action: canRelink ? .relink(card.id) : nil)
        }
    }

    func returnToExcerpt(_ jump: PDFJump) {
        guard previewControls.pdfJump === jump else { return }
        guard state.activeCard(jump.quote.id) != nil else {
            back()
            return
        }
        look(jump.quote.id, in: jump.sequence)
    }

    func previewStep(_ delta: Int) {
        guard delta == -1 || delta == 1, let id = previewID, let i = previewSequence.firstIndex(of: id) else { return }
        var offset = i + delta
        while previewSequence.indices.contains(offset) {
            let next = previewSequence[offset]
            if previewContent(next) != nil {
                // Paging must not pan the workspace or replace its selection.
                if let jump = previewControls.pdfJump { previewSequence = jump.sequence }
                previewControls.pdfJump = nil
                pages[pages.count - 1] = .preview(next)
                host?.synchronizeQuickView()
                return
            }
            offset += delta
        }
    }
}

extension AppDelegate {
    func dismissQuickView() {
        guard let panel = quickPanel else { return }
        panel.makeFirstResponder(nil)
        quickPanel = nil
        model?.previewControls.textSearch = nil
        model?.previewControls.pdfJump = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
        panel.delegate = nil
        panel.close()
    }

    private func previewRect(_ card: Card, on screen: NSScreen, center: CGPoint? = nil) -> CGRect {
        let limit = screen.visibleFrame.insetBy(dx: 26, dy: 24)
        var natural = CGSize(width: min(1140, limit.width * 0.8), height: min(900, limit.height * 0.9))
        if card.kind.isText {
            let length = card.body.prefix(3000)
            let breaks = length.filter { $0.isNewline }.count
            let lines = Int(Double(length.count) * model.preferences.textScale / 31) + breaks
            natural = .init(width: lines < 7 ? 720 : 910, height: min(846, 400 + CGFloat(lines) * 27))
        } else if card.kind == .link {
            natural = .init(width: 738, height: 536)
        } else if card.kind == .file {
            switch card.documentKind {
            case .audio: natural = .init(width: 720, height: 686)
            case .markdown, .code, .text: natural = .init(width: 952, height: 788)
            case .pdf: natural.width = min(970, natural.width)
            default: break
            }
        } else if let photo = card.image, photo.aspect < 1 {
            natural.width = max(710, min(natural.width, natural.height * photo.aspect + 110))
        }
        let size = quickSize ?? natural
        let w = min(limit.width, max(560, size.width)), h = min(limit.height, max(340, size.height))
        let x = (center?.x ?? limit.midX) - w / 2
        let y = (center?.y ?? limit.midY) - h / 2
        return CGRect(
            x: max(limit.minX, min(limit.maxX - w, x)), y: max(limit.minY, min(limit.maxY - h, y)),
            width: w, height: h
        ).integral
    }
    /// A child panel, not the tray's detail page. It can be moved and resized
    /// independently and never needs to take over the system-wide QLPreviewPanel.
    func synchronizeQuickView() {
        guard let parent = mainWindow, let id = model.previewID, let card = model.previewContent(id),
            !suspended
        else {
            dismissQuickView()
            return
        }
        if let panel = quickPanel, panel.parent === parent {
            panel.title = card.title
            if quickSize == nil, let screen = panel.screen ?? parent.screen {
                let frame = previewRect(card, on: screen, center: CGPoint(x: panel.frame.midX, y: panel.frame.midY))
                if panel.frame != frame { panel.setFrame(frame, display: true) }
            }
            panel.makeKey()
            return
        }
        dismissQuickView()
        guard let screen = parent.screen ?? activeScreen ?? Self.pointerScreen else { return }
        let frame = previewRect(card, on: screen)
        let width = frame.width, height = frame.height
        let panel = TrayPanel(
            contentRect: frame, styleMask: [.borderless, .resizable],
            backing: .buffered, defer: false)
        panel.title = card.title
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.minSize = .init(width: min(530, width), height: min(340, height))
        panel.level = parent.level
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView: QuickView(model: model).environmentObject(model.previewControls))
        host.sizingOptions = []
        panel.contentView = host
        panel.delegate = self
        quickPanel = panel
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        WindowMotion.play(panel, entering: true, duration: Motion.reduced ? 0.06 : 0.16)
    }
}
