import Foundation

public struct LayerError: LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Limits {
    public static let count = 50
    public static let imageBytes = 50_000_000
    public static let imagePixels = 50_000_000
    public static let textBytes = 1_000_000
    public static let titleLength = 512
    public static let retentionDays = 30
    public static let history = 50
}

public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
    case image, quote, note, link, file
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .image: "图片"
        case .quote: "摘录"
        case .note: "便笺"
        case .link: "网址"
        case .file: "本地文件"
        }
    }
    public var symbol: String {
        switch self {
        case .image: "photo"
        case .quote: "text.alignleft"
        case .note: "note.text"
        case .link: "link"
        case .file: "doc.text"
        }
    }
    public var isText: Bool { self == .quote || self == .note }
    public var isAttachment: Bool { self == .image || self == .file }
}

public struct Placement: Codable, Equatable, Sendable {
    public var x, y, width, height: Double
    public var z: Int
    public init(x: Double, y: Double, width: Double, height: Double, z: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.z = z
    }
    public init(_ rect: CGRect, z: Int) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height, z: z)
    }
    public var rect: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set {
            x = newValue.minX
            y = newValue.minY
            width = newValue.width
            height = newValue.height
        }
    }
    public func offset(_ dx: Double, _ dy: Double) -> Placement {
        Placement(rect.offsetBy(dx: dx, dy: dy), z: z)
    }
    /// The live database and a restored library accept the same canvas coordinates.
    var isValid: Bool {
        abs(x) <= 1e9 && abs(y) <= 1e9 && (160...720).contains(width)
            && (40...2000).contains(height) && (-1_000_000_000...1_000_000_000).contains(z)
    }
}

public struct Camera: Codable, Equatable, Sendable {
    public var x: Double = 0
    public var y: Double = 0
    public var zoom: Double = 1
    public init(x: Double = 0, y: Double = 0, zoom: Double = 1) {
        self.x = x
        self.y = y
        self.zoom = zoom
    }
    public func project(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * zoom + x, y: p.y * zoom + y) }
    public func unproject(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - x) / zoom, y: (p.y - y) / zoom) }
    public func project(_ rect: CGRect) -> CGRect {
        CGRect(origin: project(rect.origin), size: CGSize(width: rect.width * zoom, height: rect.height * zoom))
    }
    public func scaled(_ factor: Double, around pivot: CGPoint) -> Camera {
        let loc = unproject(pivot), next = min(2, max(0.5, zoom * factor))
        return Camera(x: pivot.x - loc.x * next, y: pivot.y - loc.y * next, zoom: next)
    }
}

public struct ReadingPosition: Codable, Equatable, Sendable {
    public var onBoard = false
    public var camera = Camera()
    public var selection: [UUID] = []
    public var scrollY: Double = 0
    public init() {}
    var isValid: Bool {
        abs(camera.x) <= 1e10 && abs(camera.y) <= 1e10 && (0.00001...2).contains(camera.zoom)
            && (0...1e10).contains(scrollY) && Set(selection).count == selection.count
    }
}

public struct Folder: Codable, Equatable, Identifiable, Sendable {
    public static let inboxID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public let id: UUID
    public var name: String
    public var modified: Date
    public var coverID: UUID?
    public var archived = false
    public var deletedAt: Date?
    public var position = ReadingPosition()
    public var isInbox: Bool { id == Self.inboxID }
    public init(id: UUID = UUID(), name: String, modified: Date = Date()) {
        self.id = id
        self.name = name
        self.modified = modified
    }
}

/// Pixel dimensions after applying EXIF orientation. No bitmap or original file data.
public struct PixelSize: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
    public var isValid: Bool { (1...Int(Int32.max)).contains(width) && (1...Int(Int32.max)).contains(height) }
    public var aspect: Double { isValid ? Double(width) / Double(height) : 1 }
}

public struct Original: Codable, Equatable, Sendable {
    public var name: String
    public var size: Int64
    public var identity: String?
    public var bookmark: Data?
    public var pixels: PixelSize?
    public var modified: Date?
    public init(name: String, size: Int64, identity: String? = nil, bookmark: Data? = nil, modified: Date? = nil) {
        self.name = name
        self.size = size
        self.identity = identity
        self.bookmark = bookmark
        self.modified = modified
    }
}

public struct ImageFile: Codable, Hashable, Sendable {
    public let hash: String
    public let format: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let byteCount: Int
    public var resourceName: String { hash + "." + format }
    public var aspect: Double { Double(pixelWidth) / Double(max(pixelHeight, 1)) }
    public init(hash: String, format: String, pixelWidth: Int, pixelHeight: Int, byteCount: Int) {
        self.hash = hash
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = byteCount
    }
}

public struct Card: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var folderID: UUID
    public var kind: Kind
    public var title: String
    public var body: String
    public var comment: String
    public var source: String?
    /// Only PDF quotes carry a location. The source card owns the sole file bookmark.
    public internal(set) var pdfExcerpt: PDFExcerpt?
    public var original: Original?
    public var image: ImageFile?
    public var placement: Placement?
    public var stackID: UUID?
    public var rank: Int64 = 0
    public var created: Date
    public var modified: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(), folderID: UUID = Folder.inboxID, kind: Kind, title: String, body: String = "",
        comment: String = "", source: String? = nil, original: Original? = nil, image: ImageFile? = nil,
        at date: Date = Date()
    ) {
        self.id = id
        self.folderID = folderID
        self.kind = kind
        self.title = title
        self.body = body
        self.comment = comment
        self.source = source
        self.original = original
        self.image = image
        self.created = date
        self.modified = date
    }

    public var filename: String { original?.name ?? title }
    public var host: String? {
        guard let address = kind == .link ? body : source else { return nil }
        return URL(string: address)?.host
    }
    public var plainText: String { kind.isAttachment ? filename : body }
    public var listText: String {
        switch kind {
        case .image: "图片 · " + filename
        case .file: "文件 · " + filename
        case .link: title + "\n" + body
        case .note, .quote: body
        }
    }
    public func sameContent(as other: Card) -> Bool {
        if kind.isText && other.kind.isText {
            return pdfExcerpt == other.pdfExcerpt && body.utf8.elementsEqual(other.body.utf8)
        }
        guard kind == other.kind else { return false }
        switch kind {
        case .image: return image?.hash != nil && image?.hash == other.image?.hash
        case .file: return original?.identity != nil && original?.identity == other.original?.identity
        default: return body.utf8.elementsEqual(other.body.utf8)
        }
    }
    public func duplicated() -> Card {
        var copy = Card(
            folderID: folderID, kind: kind, title: title, body: body, comment: comment, source: source,
            original: original, image: image)
        copy.pdfExcerpt = pdfExcerpt
        return copy
    }
}

public struct Entry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var folderID: UUID
    public var body: String
    /// Optional for pre-link libraries. IDs survive moves, deletion/restore and undo.
    public var cardIDs: [UUID]?
    public var created: Date
    public var modified: Date
    public var deletedAt: Date?
    public init(id: UUID = UUID(), folderID: UUID, body: String, at date: Date = Date()) {
        self.id = id
        self.folderID = folderID
        self.body = body
        created = date
        modified = date
    }
}

/// Drafts are independent of committed records. A failed save or undo must not overwrite newer input.
public struct Draft: Codable, Equatable, Identifiable, Sendable {
    public enum Purpose: String, Codable, Sendable { case addNote, editCard, addEntry, editEntry }
    public let id: UUID
    public internal(set) var folderID: UUID
    public let purpose: Purpose
    public var title = ""
    public var body = ""
    public var source = ""
    public var comment = ""
    public var modified = Date()
    public var basedOn: Date?
    public var cardIDs: [UUID]?
    public init(id: UUID, folderID: UUID, purpose: Purpose) {
        self.id = id
        self.folderID = folderID
        self.purpose = purpose
    }
    public var key: String { purpose.rawValue + id.uuidString }
}

public enum Removed: Identifiable, Equatable, Sendable {
    case card(Card), folder(Folder), entry(Entry), plugin(PluginPlacement, String)
    public var id: UUID {
        switch self {
        case .card(let c): c.id
        case .folder(let f): f.id
        case .plugin(let p, _): p.id
        case .entry(let e): e.id
        }
    }
    public var title: String {
        switch self {
        case .card(let c): c.title
        case .folder(let f): f.name
        case .plugin(_, let name): name
        case .entry(let e): e.body
        }
    }
    public var folderID: UUID? {
        switch self {
        case .card(let c): c.folderID
        case .folder: nil
        case .plugin(let p, _): p.folderID
        case .entry(let e): e.folderID
        }
    }
    public var date: Date {
        switch self {
        case .card(let c): c.deletedAt ?? c.modified
        case .folder(let f): f.deletedAt ?? f.modified
        case .plugin(let p, _): p.deletedAt ?? .distantPast
        case .entry(let e): e.deletedAt ?? e.modified
        }
    }
    public var label: String {
        switch self {
        case .card(let c): c.kind.label
        case .folder: "工作夹"
        case .plugin: "插件位置"
        case .entry: "续记"
        }
    }
}

public struct LibraryState: Equatable, Sendable {
    public internal(set) var folders: [UUID: Folder] = [:]
    public internal(set) var cards: [UUID: Card] = [:]
    public internal(set) var entries: [UUID: Entry] = [:]
    public internal(set) var pluginInstances: [UUID: PluginInstance] = [:]
    public internal(set) var pluginPlacements: [UUID: PluginPlacement] = [:]
    public internal(set) var drafts: [String: Draft] = [:]
    public init() {}

    public func folder(_ id: UUID) -> Folder? {
        guard let f = folders[id], f.deletedAt == nil else { return nil }
        return f
    }
    public func collections(archived: Bool = false) -> [Folder] {
        folders.values.filter { !$0.isInbox && $0.deletedAt == nil && $0.archived == archived }
            .sorted { $0.modified > $1.modified }
    }
    public func list(_ id: UUID) -> [Card] {
        guard folder(id) != nil else { return [] }
        return cards.values.filter { $0.folderID == id && $0.deletedAt == nil }.sorted { $0.rank > $1.rank }
    }
    public func notes(_ id: UUID) -> [Entry] {
        guard folder(id) != nil else { return [] }
        return entries.values.filter { $0.folderID == id && $0.deletedAt == nil }.sorted { $0.created > $1.created }
    }
    public func cover(_ id: UUID) -> Card? {
        let all = list(id)
        return all.first { $0.id == folders[id]?.coverID } ?? all.first { $0.kind == .image } ?? all.first {
            $0.kind.isText
        } ?? all.first
    }
    public var trash: [Removed] {
        var result = folders.values.filter { $0.deletedAt != nil && !$0.isInbox }.map(Removed.folder)
        result += cards.values.filter { $0.deletedAt != nil }.map(Removed.card)
        result += entries.values.filter { $0.deletedAt != nil }.map(Removed.entry)
        for p in pluginPlacements.values where p.deletedAt != nil {
            result.append(.plugin(p, pluginInstances[p.instanceID]?.name ?? "插件"))
        }
        return result.sorted { $0.date > $1.date }
    }
    public func suggestedName(base: String? = nil, at date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_Hans_CN")
        fmt.dateFormat = "M 月 d 日"
        let name = base ?? fmt.string(from: date)
        let used = Set(folders.values.filter { $0.deletedAt == nil }.map(\.name))
        var proposal = String(name.prefix(100)), serial = 2
        while used.contains(proposal) {
            let suffix = " \(serial)"
            proposal = String(name.prefix(100 - suffix.count)) + suffix
            serial += 1
        }
        return proposal
    }
}

public extension String {
    var stripped: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var layerTitle: String {
        String(stripped.prefix { !$0.isNewline }.prefix(Limits.titleLength)).stripped
    }
    var normalizedSearch: String {
        folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
