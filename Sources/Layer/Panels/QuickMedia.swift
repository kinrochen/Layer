import AVKit
import AppKit
import LayerCore
import PDFKit
import Quartz
import SwiftUI

extension NSView {
    var descendantPDF: PDFView? {
        if let pdf = self as? PDFView { return pdf }
        for sub in subviews { if let pdf = sub.descendantPDF { return pdf } }
        return nil
    }
}

struct SystemPreview: NSViewRepresentable {
    let lease: FileLease
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 640, height: 430), style: .normal)!
        view.shouldCloseWithWindow = false
        view.autostarts = false
        view.previewItem = lease.url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

/// Search a separate PDFKit document on a serial executor. Never touch the
/// visible PDFView here and do not retain page strings once a match is found.
private actor PDFSearch {
    struct Hit: Sendable {
        let match: DocumentFind.Match
        let area: CGRect?
    }
    let lease: FileLease
    private var file: PDFDocument?
    init(_ lease: FileLease) { self.lease = lease }

    func locate(_ query: String, pages: Int, start: Int, after prior: DocumentFind.Match?, backward: Bool) throws
        -> Hit?
    {
        try Task.checkCancellation()
        if file == nil { file = PDFDocument(url: lease.url) }
        guard let file, !file.isLocked, file.pageCount == pages else { throw LayerError("请重新打开文档。") }
        let result = try DocumentFind.find(query, pages: pages, startingAt: start, after: prior, backward: backward) {
            number in
            try Task.checkCancellation()
            return autoreleasepool { file.page(at: number)?.string }
        }
        try Task.checkCancellation()
        guard let result, let page = file.page(at: result.page) else { return nil }
        let bounds =
            NSMaxRange(result.range) <= page.numberOfCharacters
            ? page.selection(for: result.range)?.bounds(for: page) : nil
        return Hit(match: result, area: bounds.flatMap { $0.isNull || $0.isInfinite || $0.isEmpty ? nil : $0 })
    }
}

/// A non-interactive focus ring remains visible when the find field, rather
/// than the PDF view, is first responder. Store page coordinates. Convert them
/// only when drawing, after PDFKit has updated the scroll or magnification.
final class PDFMatchOutline: NSView {
    private weak var pdf: PDFView?
    private weak var page: PDFPage?
    private var lines: [CGRect] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isOpaque: Bool { false }
    var locations: [CGRect] {
        guard let page, let pdf, page.document === pdf.document, window != nil else { return [] }
        return lines.compactMap { line in
            let rect = convert(pdf.convert(line, from: page), from: pdf).standardized
            guard !rect.isEmpty, !rect.isInfinite, !rect.isNull else { return nil }
            return rect
        }
    }
    func mark(_ selection: PDFSelection, on page: PDFPage, in pdf: PDFView) {
        clear()
        let fragments = selection.selectionsByLine()
        var spans = (fragments.isEmpty ? [selection] : fragments).map { $0.bounds(for: page) }
            .filter { !$0.isEmpty && !$0.isNull && !$0.isInfinite }
        if spans.isEmpty { spans = [selection.bounds(for: page)] }
        self.pdf = pdf
        self.page = page
        lines = spans
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(redraw), name: .PDFViewScaleChanged, object: pdf)
        center.addObserver(self, selector: #selector(redraw), name: .PDFViewPageChanged, object: pdf)
        if let content = pdf.documentView {
            content.postsFrameChangedNotifications = true
            center.addObserver(self, selector: #selector(redraw), name: NSView.frameDidChangeNotification, object: content)
            if let clip = content.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                center.addObserver(
                    self, selector: #selector(redraw), name: NSView.boundsDidChangeNotification, object: clip)
            }
        }
        needsDisplay = true
    }
    func clear() {
        NotificationCenter.default.removeObserver(self)
        pdf = nil
        page = nil
        lines = []
        needsDisplay = true
    }
    @objc private func redraw(_ notification: Notification) { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        for rect in locations {
            let box = rect.insetBy(dx: -3, dy: -1.5)
            guard dirtyRect.intersects(box.insetBy(dx: -2, dy: -2)) else { continue }
            let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
            NSColor(srgbRed: 1, green: 0.79, blue: 0.08, alpha: 0.29).setFill()
            path.fill()
            NSColor(srgbRed: 0.78, green: 0.38, blue: 0.025, alpha: 0.94).setStroke()
            path.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 2.5 : 1.5
            path.stroke()
        }
    }
}

@MainActor
private final class PageReader: NSObject, ObservableObject, PageSearchTarget {
    weak var view: PDFView?
    @Published var index = 1
    let file: PDFDocument
    let outline = PDFMatchOutline(frame: .zero)
    private let scanner: PDFSearch
    private var prior: DocumentFind.Match?
    private var pendingJump: PDFJump?
    init(_ document: PDFDocument, lease: FileLease, jump: PDFJump?) {
        file = document
        scanner = PDFSearch(lease)
        pendingJump = jump
        index = jump?.quote.pdfExcerpt?.pageNumber ?? 1
    }

    func clearFind() {
        outline.clear()
        if prior != nil || view?.highlightedSelections?.isEmpty == false {
            view?.highlightedSelections = nil
            view?.clearSelection()
        }
        prior = nil
    }
    func locate(_ phrase: String, backward: Bool, fromStart: Bool) async throws -> Bool {
        let hit = try await scanner.locate(
            phrase, pages: file.pageCount, start: index - 1,
            after: fromStart ? nil : prior, backward: backward)
        try Task.checkCancellation()
        guard let hit else {
            clearFind()
            return false
        }
        guard let view, view.document === file,
            let page = file.page(at: hit.match.page),
            let selection = liveSelection(for: hit, on: page, phrase: phrase)
        else {
            clearFind()
            throw LayerError("无法定位这段文字。")
        }
        prior = hit.match
        index = hit.match.page + 1
        highlight(selection, on: page, in: view)
        return true
    }
    private func highlight(_ selection: PDFSelection, on page: PDFPage, in view: PDFView) {
        // PDFKit can clear its transient selection as the focused search field
        // scrolls across a page break. Keep a separate persistent find highlight.
        selection.color = NSColor.systemYellow.withAlphaComponent(0.6)
        view.go(to: selection)
        view.highlightedSelections = [selection]
        view.setCurrentSelection(selection, animate: false)
        outline.mark(selection, on: page, in: view)
    }
    func revealExcerpt(in model: Workspace) {
        guard let jump = pendingJump else { return }
        pendingJump = nil
        // Verify against the laid-out PDFKit page as well as the background document.
        DispatchQueue.main.async { [weak self, weak model, weak view] in
            guard let self, let model, let view, self.view === view, view.document === self.file,
                model.previewControls.pdfJump === jump, model.previewID == jump.card.id
            else { return }
            guard model.state.activeCard(jump.card.id)?.original == jump.card.original,
                let excerpt = jump.quote.pdfExcerpt,
                let selection = try? excerpt.selection(in: self.file, text: jump.quote.body),
                let page = selection.pages.first
            else {
                model.returnToExcerpt(jump)
                model.inform("无法核对原文位置，已保留摘录。", error: true)
                return
            }
            self.index = excerpt.pageNumber
            self.highlight(selection, on: page, in: view)
        }
    }
    // TextKit can change PDF reading order after laying out a page. An offset
    // from the isolated scan is a hint, never the identity of the visible hit.
    // Verify the actual glyphs and use the paper coordinates for repeated words.
    private func liveSelection(for hit: PDFSearch.Hit, on page: PDFPage, phrase: String) -> PDFSelection? {
        let options: NSString.CompareOptions = [.caseInsensitive, .widthInsensitive]
        func check(_ selection: PDFSelection?) -> PDFSelection? {
            guard let selection, let text = selection.string,
                text.compare(phrase, options: options) == .orderedSame
            else { return nil }
            let rect = selection.bounds(for: page)
            guard !rect.isEmpty, !rect.isNull, !rect.isInfinite else { return nil }
            if let area = hit.area, !area.insetBy(dx: -1, dy: -1).contains(CGPoint(x: rect.midX, y: rect.midY)) {
                return nil
            }
            return selection
        }
        if NSMaxRange(hit.match.range) <= page.numberOfCharacters,
            let selection = check(page.selection(for: hit.match.range))
        {
            return selection
        }
        if let area = hit.area, let selection = check(page.selection(for: area)) { return selection }
        guard let source = page.string as NSString? else { return nil }
        var remaining = NSRange(location: 0, length: source.length)
        while remaining.length > 0 {
            let range = source.range(of: phrase, options: options, range: remaining)
            guard range.location != NSNotFound, range.length > 0 else { break }
            if NSMaxRange(range) <= page.numberOfCharacters,
                let selection = check(page.selection(for: range))
            {
                return selection
            }
            remaining.location = NSMaxRange(range)
            remaining.length = source.length - remaining.location
        }
        return nil
    }
    func observe(_ view: PDFView) {
        self.view = view
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .PDFViewPageChanged, object: view)
    }
    @objc private func changed(_ note: Notification) {
        guard let page = view?.currentPage, page.document === file else { return }
        let number = file.index(for: page) + 1
        DispatchQueue.main.async { [weak self, weak page] in
            guard let self, let page, self.view?.currentPage === page, self.index != number else { return }
            self.index = number
        }
    }
    func releaseView() {
        outline.clear()
        outline.removeFromSuperview()
        NotificationCenter.default.removeObserver(self)
        view = nil
    }
}

private struct QuickPDF: NSViewRepresentable {
    let reader: PageReader
    let model: Workspace
    func makeCoordinator() -> PageReader { reader }
    func makeNSView(context: Context) -> NSView {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 620))
        let view = PDFView(frame: host.bounds)
        view.autoresizingMask = [.width, .height]
        host.addSubview(view)
        let outline = reader.outline
        outline.frame = host.bounds
        outline.autoresizingMask = [.width, .height]
        outline.setAccessibilityElement(false)
        host.addSubview(outline)
        view.backgroundColor = NSColor(layer: 0x1C1C1D)
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.pageBreakMargins = .init(top: 10, left: 6, bottom: 10, right: 6)
        view.document = reader.file
        if let page = reader.file.page(at: reader.index - 1) { view.go(to: page) }
        view.autoScales = true
        view.maxScaleFactor = 12
        reader.observe(view)
        reader.revealExcerpt(in: model)
        return host
    }
    func updateNSView(_ view: NSView, context: Context) {}
    static func dismantleNSView(_ view: NSView, coordinator: PageReader) {
        let pdf = coordinator.view
        coordinator.releaseView()
        pdf?.document = nil
    }
}

struct BookReader: View {
    @EnvironmentObject private var controls: PreviewControls
    @StateObject private var reader: PageReader
    let source: PDFSource
    let model: Workspace
    let card: Card
    @State private var saving: Task<Void, Never>?
    @State private var continuous = false
    @StateObject private var finder = PageTextSearch()
    private var usesPDFView: Bool { continuous || finder.visible }
    @State private var picture: NSImage?
    @State private var issue: String?
    @State private var ratio: CGFloat = 1

    init(_ file: PDFDocument, source: PDFSource, model: Workspace, card: Card, jump: PDFJump? = nil) {
        self.source = source
        self.model = model
        self.card = card
        _continuous = State(initialValue: jump != nil)
        _reader = StateObject(wrappedValue: PageReader(file, lease: source.lease, jump: jump))
    }

    private func saveExcerpt() {
        guard saving == nil else { return }
        guard usesPDFView, let selection = reader.view?.currentSelection else {
            continuous = true
            model.inform("在同一页内选中文字，再点「摘录」。")
            return
        }
        do {
            let passage = try PDFPassage(selection, in: reader.file)
            let source = source, card = card
            saving = Task { @MainActor in
                defer { saving = nil }
                let task = Task.detached(priority: .userInitiated) { try source.quote(passage, from: card) }
                do {
                    let quote = try await withTaskCancellationHandler {
                        try await task.value
                    } onCancel: { task.cancel() }
                    guard !Task.isCancelled, model.previewID == card.id else { return }
                    let viewport = card.folderID == model.currentID ? model.visibleRegion : nil
                    try model.library.savePDFQuote(quote, from: card, viewport: viewport)
                    model.refresh()
                    let name = model.state.folder(card.folderID)?.name ?? "原工作夹"
                    model.inform("摘录已存入「\(name)」", action: .undo)
                } catch {
                    if !Task.isCancelled && model.previewID == card.id { model.warn(error) }
                }
            }
        } catch { model.warn(error) }
    }

    private func next(_ direction: Int) {
        if usesPDFView {
            if direction > 0 { reader.view?.goToNextPage(nil) } else { reader.view?.goToPreviousPage(nil) }
        } else {
            reader.index = max(1, min(reader.file.pageCount, reader.index + direction))
        }
    }
    private func zoom(_ amount: CGFloat) {
        if usesPDFView {
            if amount > 1 {
                reader.view?.zoomIn(nil)
            } else if amount < 1 {
                reader.view?.zoomOut(nil)
            } else {
                reader.view?.autoScales = true
            }
        } else {
            ratio = amount == 1 ? 1 : max(1, min(6, ratio * amount))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if finder.visible { PageFindBar(search: finder) }
            if usesPDFView {
                QuickPDF(reader: reader, model: model)
            } else {
                sheet.task(id: reader.index) {
                    let page = reader.index, source = source.lease
                    picture = nil
                    issue = nil
                    ratio = 1
                    do {
                        let result = try await Task.detached(priority: .userInitiated) {
                            try PDFRaster.render(source, pageNumber: page, maxEdge: 2600)
                        }.value
                        guard !Task.isCancelled, reader.index == page else { return }
                        picture = NSImage(
                            cgImage: result.picture,
                            size: NSSize(width: result.picture.width, height: result.picture.height))
                    } catch { if !Task.isCancelled { issue = error.localizedDescription } }
                }
            }
            HStack(spacing: 3) {
                if finder.visible {
                    Image(systemName: "magnifyingglass").font(.system(size: 13)).padding(.horizontal, 6)
                        .accessibilityLabel("正在文档中查找")
                } else {
                    ViewThatFits(in: .horizontal) {
                        Picker("阅读方式", selection: $continuous) {
                            Text("单页").tag(false)
                            Text("连续阅读").tag(true)
                        }.pickerStyle(.segmented).frame(width: 155).labelsHidden().help("在连续阅读中可以选择文字")
                        ToolButton(
                            continuous ? "rectangle.portrait" : "rectangle.stack",
                            continuous ? "切换至单页" : "切换至连续阅读", side: 28, point: 14
                        ) { continuous.toggle() }
                    }
                }
                if saving != nil {
                    ProgressView().controlSize(.small).frame(width: 28).accessibilityLabel("正在保存摘录")
                } else {
                    ViewThatFits(in: .horizontal) {
                        Button("摘录", systemImage: "text.quote") { controls.action.send(.savePDFExcerpt) }
                            .buttonStyle(.bordered).fixedSize().help("将所选文字存为摘录")
                        ToolButton("text.quote", "将所选文字存为摘录", side: 28, point: 14) {
                            controls.action.send(.savePDFExcerpt)
                        }
                    }
                }
                Spacer(minLength: 2)
                ToolButton("chevron.up", "上一页", side: 28, point: 12) { next(-1) }.disabled(reader.index <= 1)
                Text("\(reader.index) / \(reader.file.pageCount)").monospacedDigit().font(
                    .system(size: 12, weight: .medium)
                ).lineLimit(1).minimumScaleFactor(0.8)
                ToolButton("chevron.down", "下一页", side: 28, point: 12) { next(1) }.disabled(
                    reader.index >= reader.file.pageCount)
                Spacer(minLength: 2)
                ToolButton("minus.magnifyingglass", "缩小页面", side: 28) { zoom(1 / 1.5) }
                ToolButton("plus.magnifyingglass", "放大页面", side: 28) { zoom(1.5) }
                ToolButton("viewfinder", "适合窗口", side: 28) { zoom(1) }
            }.padding(.horizontal, 14).padding(.vertical, 6)
        }.background(Color(0x1C1C1D))
            .onAppear {
                finder.document = reader
                controls.textSearch = finder
            }
            .onDisappear {
                saving?.cancel()
                finder.hide()
                finder.document = nil
                if controls.textSearch === finder { controls.textSearch = nil }
            }
            .onReceive(controls.action) { action in
                switch action {
                case .page(let change): next(change)
                case .zoom(let factor): zoom(factor)
                case .savePDFExcerpt: saveExcerpt()
                default: break
                }
            }
    }
    private var sheet: some View {
        GeometryReader { geo in
            ZStack {
                if let picture {
                    DetailImage(image: picture, label: "PDF 第 \(reader.index) 页", inset: 12, maximum: 6, zoom: $ratio)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if let issue {
                    VStack(spacing: 12) {
                        Text(issue)
                        Button("连续阅读") { continuous = true }
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
/// ImageIO decodes are synchronous. Run one at a time off the main actor,
/// keeping the SwiftUI task's cancellation when rapidly paging through photos.
private actor PictureDecoder {
    static let shared = PictureDecoder()

    func read(_ url: URL, lease: FileLease?, limit: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return withExtendedLifetime(lease) {
            autoreleasepool { Media.thumbnail(url, maxPixels: limit) }
        }
    }
}

struct QuickPicture: View {
    @EnvironmentObject private var controls: PreviewControls
    @Environment(\.displayScale) private var displayScale
    let url: URL
    let pixels: PixelSize?
    let placeholder: NSImage?
    var lease: FileLease?
    var fallback: (() -> Void)?
    @State private var rendered: NSImage?
    @State private var loadedLimit = 0
    @State private var failed = false
    @State private var zoom: CGFloat = 1

    private func limit(in viewport: CGSize) -> Int {
        let maximum = lease == nil ? 5120 : 4800
        var edge = max(viewport.width, viewport.height)
        var cap = maximum
        if let pixels, pixels.isValid {
            let width = CGFloat(pixels.width), height = CGFloat(pixels.height)
            edge = max(width, height) * min(viewport.width / width, viewport.height / height)
            cap = min(maximum, max(pixels.width, pixels.height))
        }
        let demand = edge * displayScale * zoom
        let tier = [1024, 1536, 2048, 3072].first { CGFloat($0) >= demand } ?? maximum
        return min(cap, tier)
    }

    private func load(_ limit: Int) async {
        guard limit > loadedLimit else { return }
        if placeholder != nil || rendered != nil {
            // Keep the existing image visible during a pinch or a burst of arrow keys.
            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
        }
        let frame = await PictureDecoder.shared.read(url, lease: lease, limit: limit)
        guard !Task.isCancelled else { return }
        guard let frame else {
            if rendered == nil {
                failed = true
                fallback?()
            }
            return
        }
        // Keep the same aspect ratio across tiers so upgrading doesn't move the zoom anchor.
        var size = NSSize(width: frame.width, height: frame.height)
        if let pixels, pixels.isValid { size = NSSize(width: pixels.width, height: pixels.height) }
        rendered = NSImage(cgImage: frame, size: size)
        loadedLimit = limit
    }

    var body: some View {
        GeometryReader { proxy in
            let target = limit(in: proxy.size)
            ZStack {
                if let image = rendered ?? placeholder {
                    DetailImage(image: image, label: "图片预览", zoom: $zoom)
                } else if failed {
                    Label("图片副本暂不可用", systemImage: "exclamationmark.triangle")
                } else {
                    ProgressView().controlSize(.small)
                }
            }
                .task(id: target) { await load(target) }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .onReceive(controls.action) { event in
                    if case .zoom(let delta) = event { zoom = delta == 1 ? 1 : max(1, min(10, zoom * delta)) }
                }
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 1) {
                        ToolButton("minus", "缩小", side: 29, point: 13) { zoom = max(1, zoom / 1.6) }.disabled(zoom <= 1)
                        Button {
                            zoom = 1
                        } label: {
                            Text(zoom <= 1.001 ? "适合" : "\(Int((zoom * 100).rounded()))%").monospacedDigit().font(
                                .system(size: 12, weight: .medium)
                            )
                            .frame(width: 49, height: 29)
                        }.buttonStyle(.plain).help("相对于适合窗口的比例。点按恢复。")
                        ToolButton("plus", "放大", side: 29, point: 13) { zoom = min(10, zoom * 1.6) }.disabled(zoom >= 10)
                    }.padding(4).background(Color.black.opacity(0.68), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.19), lineWidth: 0.7)).padding(14)
                }
        }
    }
}

struct QuickReference: View {
    @ObservedObject var model: Workspace
    let card: Card
    @State private var file: Content = .loading
    @State private var retry = 0
    @State private var useSystem = false
    private enum Content {
        case loading, missing, image(FileLease, NSImage?), text(DocumentText), system(FileLease)
        case pdf(PDFSource, PDFDocument), video(FileLease), audio(FileLease)
        case table(DocumentText, TableContent), article(LocalArticle)
    }
    private struct Revision: Equatable {
        let original: Original?
        let offline: Bool
        let retry: Int
    }
    private func resolve() async {
        let source = card.original
        file = .loading
        guard let lease = await Task.detached(priority: .userInitiated, operation: { References.resolve(source) }).value
        else {
            if !Task.isCancelled { file = .missing }
            return
        }
        guard !Task.isCancelled else { return }
        let url = lease.url
        if !useSystem {
            let kind = DocumentKind(url.lastPathComponent)
            if WebPageExcerpt.supports(url.lastPathComponent),
                let article = await Task.detached(priority: .userInitiated, operation: { LocalArticle(url: url) }).value
            {
                if !Task.isCancelled { file = .article(article) }
                return
            }
            if kind.readable,
                let text = await Task.detached(
                    priority: .userInitiated,
                    operation: {
                        try? DocumentText(url: url)
                    }
                ).value
            {
                guard !Task.isCancelled else { return }
                let ext = url.pathExtension.lowercased()
                if ["csv", "tsv"].contains(ext),
                    let table = await Task.detached(
                        priority: .userInitiated,
                        operation: {
                            TableContent(text.contents, tsv: ext == "tsv")
                        }
                    ).value
                {
                    if !Task.isCancelled { file = .table(text, table) }
                } else if !Task.isCancelled {
                    file = .text(text)
                }
                return
            }
            if kind == .pdf {
                let result = await Task.detached(priority: .userInitiated) { () -> (PDFSource, PDFDocument)? in
                    let source = PDFSource(lease)
                    guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else { return nil }
                    return (source, document)
                }.value
                if let (source, document) = result {
                    if !Task.isCancelled { file = .pdf(source, document) }
                    return
                }
            }
            if kind == .photo && url.pathExtension.lowercased() != "gif" {
                guard !Task.isCancelled else { return }
                let preview = FilePreviews.shared.cached(card) ?? FilePreviews.shared.cached(card, compact: true)
                file = .image(lease, preview?.image.map { NSImage(cgImage: $0, size: .zero) })
                return
            }
            if kind == .audio || kind == .video {
                let asset = AVURLAsset(url: url)
                if (try? await asset.load(.isPlayable)) == true {
                    if !Task.isCancelled { file = kind == .audio ? .audio(lease) : .video(lease) }
                    return
                }
            }
        }
        if !Task.isCancelled { file = .system(lease) }
    }
    var body: some View {
        ZStack {
            switch file {
            case .loading: ProgressView().controlSize(.small)
            case .missing:
                VStack(spacing: 14) {
                    Image(systemName: "doc.badge.ellipsis").font(.system(size: 40))
                    Text("原件暂不可用").font(.title3.bold())
                    Text(card.filename).textSelection(.enabled).foregroundStyle(.secondary)
                    HStack {
                        Pill("重试") {
                            model.checkOriginals()
                            retry += 1
                        }
                        Pill("重新定位…", style: .accent) { model.reconnect(card.id) }
                    }
                }
            case .image(let lease, let preview):
                QuickPicture(url: lease.url, pixels: card.original?.pixels, placeholder: preview, lease: lease,
                             fallback: { file = .system(lease) })
                    .id(ObjectIdentifier(lease))
            case .article(let article):
                QuickText(
                    text: article.source.contents, kind: .code, scale: model.preferences.textScale,
                    truncated: article.source.truncated, article: article)
            case .table(let document, let table):
                QuickTable(table: table, document: document, scale: model.preferences.textScale)
            case .text(let text):
                QuickText(
                    text: text.contents, kind: card.documentKind,
                    scale: model.preferences.textScale, truncated: text.truncated)
            case .system(let lease): DocumentReader(lease: lease, scale: model.preferences.textScale).id(lease.url)
            case .pdf(let source, let document):
                BookReader(document, source: source, model: model, card: card).id(ObjectIdentifier(document))
            case .video(let lease), .audio(let lease):
                MediaPlayer(card: card, lease: lease, video: card.documentKind == .video) {
                    useSystem = true
                    retry += 1
                }.id(lease.url)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Revision(original: card.original, offline: model.offline.contains(card.id), retry: retry)) {
            await resolve()
        }
        .onDisappear { file = .loading }
    }
}
