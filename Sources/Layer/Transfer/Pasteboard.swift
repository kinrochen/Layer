import AppKit
import LayerCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum Exchange {
    struct Hint {
        var detail: String
        var valid: Bool
    }
    static let urlName = NSPasteboard.PasteboardType("public.url-name")
    static let webNames = NSPasteboard.PasteboardType("WebURLsWithTitlesPboardType")
    static let jpg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
    static let heic = NSPasteboard.PasteboardType(UTType.heic.identifier)
    static let bmp = NSPasteboard.PasteboardType(UTType.bmp.identifier)
    static let gif = NSPasteboard.PasteboardType(UTType.gif.identifier)
    static let bitmapTypes: [NSPasteboard.PasteboardType] = [
        .png, jpg, heic, .tiff, bmp, gif, .init(UTType.webP.identifier)
    ]
    static let accepted: [NSPasteboard.PasteboardType] = [.fileURL] + bitmapTypes + [.URL, webNames, .string, .rtf]
    static let registration = accepted + [.init("public.data"), .init("public.item"), .init("com.apple.filepromise")]
    /// Some browser address fields only allow a link operation. Inspect types alone until mouse-up.
    static func operation(for sender: NSDraggingInfo) -> NSDragOperation {
        let mask = sender.draggingSourceOperationMask
        if mask.contains(.copy) { return .copy }
        guard mask.contains(.link), let items = sender.draggingPasteboard.pasteboardItems,
            !items.isEmpty, items.count <= Limits.count,
            items.allSatisfy({ $0.types.contains(.URL) || $0.types.contains(webNames) || $0.types.contains(.fileURL) })
        else { return [] }
        return .link
    }
    static func hint(_ board: NSPasteboard) -> Hint {
        guard let objects = board.pasteboardItems, !objects.isEmpty else { return Hint(detail: "请改用粘贴或选择文件", valid: false) }
        guard objects.count <= Limits.count else { return Hint(detail: "每批最多 50 项", valid: false) }
        var kinds = Set<String>()
        for item in objects {
            if item.types.contains(.fileURL) {
                kinds.insert("个文件")
            } else if item.types.contains(.URL) && (item.types.contains(urlName) || item.types.contains(webNames)) {
                kinds.insert("个网址")
            } else if item.types.contains(where: bitmapTypes.contains) {
                kinds.insert("张图片")
            } else if item.types.contains(.URL) || item.types.contains(webNames) {
                kinds.insert("个网址")
            } else if item.types.contains(.string) || item.types.contains(.rtf) {
                kinds.insert("段文字")
            } else {
                kinds.insert("项待检查")
            }
        }
        if kinds == ["项待检查"] { return Hint(detail: "暂不支持，请选择原文件", valid: false) }
        return Hint(detail: "\(objects.count) " + (kinds.count == 1 ? kinds.first! : "项资料"), valid: true)
    }

    /// Materialize representations only on a drop or explicit paste, never on a hover.
    static func read(_ board: NSPasteboard) throws -> [Incoming] {
        guard let values = board.pasteboardItems, !values.isEmpty else { throw LayerError("没有可放入的内容，请复制图片、网址或文字。") }
        guard values.count <= Limits.count else { throw LayerError("一次最多放入 50 项。本批未保存。") }
        let fileCount = values.filter { $0.types.contains(.fileURL) }.count
        // Reading NSURL representations obtains the sandbox extensions. Never offset subsequent
        // files by a position when one provider returned a broken representation.
        let urls =
            fileCount > 0
            ? (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? [] : []
        var index = 0
        return values.map { value in
            let types = Set(value.types)
            if types.contains(.fileURL) {
                defer { index += 1 }
                if urls.count == fileCount, urls.indices.contains(index) { return .file(urls[index]) }
                if let string = value.string(forType: .fileURL), let url = URL(string: string), url.isFileURL {
                    return .file(url)
                }
                return .unsupported("文件地址无效，请选择原文件。")
            }
            let meta = types.contains(webNames) ? (value.propertyList(forType: webNames) as? [[String]]) : nil
            let address = value.string(forType: .URL) ?? meta?.first?.first
            var title = value.string(forType: urlName)
            if title == nil, let meta, meta.count > 1 { title = meta[1].first }
            let plain = types.contains(.string) ? value.string(forType: .string) : nil
            let webpage = address.flatMap { Addresses.web($0) != nil ? $0 : nil }
            let isIllustration =
                types.contains(.init("public.html"))
                && (value.string(forType: .html)?.lowercased().contains("<img") == true)
            if let web = webpage, !isIllustration, (title != nil || meta != nil),
                plain == nil || plain == web || plain == title
            {
                return .web(web, title: title)
            }
            if let type = bitmapTypes.first(where: types.contains), let data = value.data(forType: type), !data.isEmpty {
                return .bitmap(data, origin: webpage)
            }
            if let text = plain, !text.stripped.isEmpty, (text != address && text != title) { return .text(text) }
            if let url = address { return .web(url, title: title) }
            if let text = plain { return .text(text) }
            if let rtf = value.data(forType: .rtf), let s = NSAttributedString(rtf: rtf, documentAttributes: nil) {
                return .text(s.string)
            }
            return .unsupported("没有可读取的实体内容。请粘贴文字或添加原文件。")
        }
    }

    static func copyString(_ value: String, to board: NSPasteboard = .general) throws {
        guard !value.isEmpty else { throw LayerError("没有可复制的内容。") }
        board.clearContents()
        guard board.setString(value, forType: .string) else { throw LayerError("未能写入剪贴板，请再试一次。") }
    }
    static func send(_ cards: [Card], paths: LibraryPaths, to board: NSPasteboard = .general) throws {
        guard !cards.isEmpty else { return }
        let exchange = try representations(cards, paths: paths, dragging: false)
        guard !exchange.items.isEmpty else { throw LayerError("没有可复制的内容。") }
        board.clearContents()
        guard withExtendedLifetime(exchange.leases, { board.writeObjects(exchange.items) }) else {
            throw LayerError("未能写入剪贴板，请再试一次。")
        }
    }

    struct Payload {
        var items: [NSPasteboardItem] = []
        var leases: [FileLease] = []
    }
    /// Only resolve bookmarks and read, verify or stage files on the worker.
    /// Keep AppKit pasteboard writers and the final drag session on the main thread.
    enum PreparedItem: Sendable {
        case text(String)
        case link(String, String)
        case file(FileLease)
        case photo(file: URL?, bytes: Data?, format: String, converted: Data?)

        nonisolated func discardTransfer(in paths: LibraryPaths) {
            if case .photo(let url?, _, _, _) = self {
                // transferCopy creates one unique, disposable directory per image.
                let directory = url.deletingLastPathComponent()
                guard directory.deletingLastPathComponent().standardizedFileURL == paths.outgoing.standardizedFileURL,
                      UUID(uuidString: directory.deletingPathExtension().lastPathComponent) != nil else { return }
                try? FileManager.default.removeItem(at: url)
                _ = rmdir(directory.path)
            }
        }
    }

    nonisolated static func prepare(_ cards: [Card], paths: LibraryPaths, dragging: Bool) throws -> [PreparedItem] {
        if cards.count > 1 && cards.allSatisfy({ !$0.kind.isAttachment }) {
            return [.text(cards.map(\.body).joined(separator: "\n\n"))]
        }
        var prepared = [PreparedItem]()
        do {
            for card in cards {
                try Task.checkCancellation()
                switch card.kind {
                case .note, .quote: prepared.append(.text(card.body))
                case .link: prepared.append(.link(card.body, card.title))
                case .file:
                    guard let lease = References.resolve(card.original) else {
                        throw LayerError("「\(card.filename)」的原件暂不可用，请重新定位。")
                    }
                    prepared.append(.file(lease))
                case .image:
                    guard let image = card.image else { throw LayerError("没有找到图片副本。") }
                    let data = try paths.checkedImage(image)
                    try Task.checkCancellation()
                    var copy: URL?, png: Data?
                    if dragging || cards.count > 1 {
                        copy = try paths.transferCopy(image, named: card.filename, data: data)
                    } else if image.format != "png",
                              let converted = Media.thumbnail(paths.url(image), maxPixels: max(image.pixelWidth, image.pixelHeight)) {
                        png = try Media.png(converted)
                    }
                    prepared.append(.photo(file: copy, bytes: cards.count == 1 ? data : nil, format: image.format, converted: png))
                }
            }
            try Task.checkCancellation()
            return prepared
        } catch {
            prepared.forEach { $0.discardTransfer(in: paths) }
            throw error
        }
    }

    static func representations(_ cards: [Card], paths: LibraryPaths, dragging: Bool) throws -> Payload {
        writers(try prepare(cards, paths: paths, dragging: dragging))
    }

    static func writers(_ prepared: [PreparedItem]) -> Payload {
        var payload = Payload()
        for value in prepared {
            let item = NSPasteboardItem()
            switch value {
            case .text(let text): item.setString(text, forType: .string)
            case .link(let url, let title):
                item.setString(url, forType: .URL)
                item.setString(title, forType: urlName)
                item.setString(url, forType: .string)
            case .file(let lease):
                payload.leases.append(lease)
                item.setString(lease.url.absoluteString, forType: .fileURL)
            case .photo(let file, let bytes, let format, let converted):
                if let file { item.setString(file.absoluteString, forType: .fileURL) }
                if let bytes { item.setData(bytes, forType: format == "png" ? .png : format == "jpg" ? jpg : heic) }
                if let converted { item.setData(converted, forType: .png) }
            }
            payload.items.append(item)
        }
        return payload
    }
}

@MainActor
final class Thumbnails: ObservableObject {
    enum Size: Int, CaseIterable, Sendable {
        case icon = 192, small = 384, medium = 768, regular = 1100

        static func covering(_ pixels: CGFloat) -> Size {
            allCases.first { CGFloat($0.rawValue) >= pixels } ?? .regular
        }
    }
    static let shared = Thumbnails()
    @Published private(set) var generation = 0
    private let images = NSCache<NSString, NSImage>()
    private var tasks: [String: Task<CGImage?, Never>] = [:]
    private init() {
        images.totalCostLimit = 64 * 1024 * 1024
        images.countLimit = 72
    }
    func clear() {
        FilePreviews.shared.clear()
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        images.removeAllObjects()
        generation &+= 1
    }
    // Transitions and drag images can use any warm size. Display requests
    // use exact tiers so a tiny folder icon never replaces a board image.
    func cached(_ file: ImageFile, atLeast minimum: Size = .icon) -> NSImage? {
        for size in Size.allCases.reversed() where size.rawValue >= minimum.rawValue {
            if let image = cached(file, size: size) { return image }
        }
        return nil
    }
    func cached(_ file: ImageFile, size: Size) -> NSImage? {
        images.object(forKey: "\(file.hash):\(size.rawValue)" as NSString)
    }
    func load(_ file: ImageFile, in paths: LibraryPaths, size: Size = .regular) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = cached(file, size: size) { return cached }
        let key = "\(file.hash):\(size.rawValue)"
        let task: Task<CGImage?, Never>
        if let existing = tasks[key] {
            task = existing
        } else {
            task = Task.detached(priority: .userInitiated) {
                await PreviewQueue.photos.perform {
                    autoreleasepool {
                        guard !Task.isCancelled else { return nil }
                        let preview = paths.thumbnail(file)
                        if FileManager.default.fileExists(atPath: preview.path),
                           let image = Media.thumbnail(preview, maxPixels: size.rawValue) { return image }
                        guard let image = Media.thumbnail(paths.url(file), maxPixels: size.rawValue) else { return nil }
                        // Only the original 1100-pixel tier belongs at the shared disk URL.
                        if size == .regular, !Task.isCancelled, let data = try? Media.png(image),
                           FileManager.default.fileExists(atPath: paths.url(file).path)
                        {
                            try? data.write(to: preview, options: .atomic)
                        }
                        return image
                    }
                }
            }
            tasks[key] = task
        }
        let result = await task.value
        if tasks[key] == task { tasks[key] = nil }
        guard let cg = result, !task.isCancelled else { return nil }
        if let cached = cached(file, size: size) { return cached }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        images.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
        return image
    }
}

struct Photo: View {
    @ObservedObject private var cache = Thumbnails.shared
    @Environment(\.displayScale) private var displayScale
    let file: ImageFile
    let paths: LibraryPaths
    var fit = false
    var fullSize = false
    @State private var displayed: (request: Request, image: NSImage)?
    @State private var failed = false
    private struct Request: Equatable {
        let hash: String
        let generation: Int
        let size: Thumbnails.Size
    }

    private func tier(in bounds: CGSize) -> Thumbnails.Size {
        let width = CGFloat(max(1, file.pixelWidth)), height = CGFloat(max(1, file.pixelHeight))
        let x = bounds.width / width, y = bounds.height / height
        let ratio = fit ? min(x, y) : max(x, y)
        return .covering(max(width, height) * ratio * displayScale)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = tier(in: proxy.size)
            let request = Request(hash: file.hash, generation: cache.generation, size: size)
            ZStack {
                Ink.weak
                // A live resize may cross a size tier. Keep the current photo
                // until its replacement arrives, but never across a cache purge.
                if let displayed, displayed.request.hash == request.hash,
                   displayed.request.generation == request.generation {
                    Image(nsImage: displayed.image).resizable().interpolation(.high)
                        .aspectRatio(contentMode: fit ? .fit : .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else if failed {
                    Label("副本不可用", systemImage: "exclamationmark.triangle").layerText(12, .medium, Ink.warning)
                } else {
                    Image(systemName: "photo").foregroundStyle(Ink.secondary.opacity(0.5))
                }
            }.frame(width: proxy.size.width, height: proxy.size.height)
            .task(id: request) {
                failed = false
                if displayed?.request.hash != request.hash || displayed?.request.generation != request.generation {
                    displayed = nil
                }
                let result = await cache.load(file, in: paths, size: size)
                guard !Task.isCancelled else { return }
                displayed = result.map { (request, $0) }
                failed = result == nil
                if fullSize, !Task.isCancelled,
                    let cg = await Task.detached(
                        priority: .userInitiated, operation: { Media.thumbnail(paths.url(file), maxPixels: 3000) }
                    ).value
                {
                    guard !Task.isCancelled else { return }
                    displayed = (request, NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                }
            }
        }
        .onDisappear { displayed = nil }
    }
}
