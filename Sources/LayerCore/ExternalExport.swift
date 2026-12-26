import Foundation

/// One export session owns the optional values. Only the reviewed snapshot
/// crosses into the directory picker and the background writer.
public struct ExternalExport: Sendable {
    public static let folderName = "Layer 资料"
    public static let documentName = "资料.md"

    public enum Field: Hashable, Sendable { case source, comment }

    public struct Draft: Sendable {
        private struct Options: Sendable {
            let index: Int
            var fields = [Field: String]()
        }

        public private(set) var preview: ExternalExport
        private let available: [UUID: Options]

        public init(_ cards: [Card], paths: LibraryPaths) throws {
            guard !cards.isEmpty else { throw LayerError("请先选择要导出的资料。") }
            var items = [Item](), fields = [UUID: Options]()
            for card in cards {
                guard fields[card.id] == nil, card.deletedAt == nil else {
                    throw LayerError("资料重复或已删除，请重新选择。")
                }
                var options = Options(index: items.count)
                if let source = card.source, !source.isEmpty { options.fields[.source] = source }
                if !card.comment.isEmpty { options.fields[.comment] = card.comment }
                fields[card.id] = options
                items.append(try Item(card, number: items.count + 1, paths: paths))
            }
            available = fields
            preview = ExternalExport(items: items)
        }

        public func has(_ field: Field, for id: UUID) -> Bool { available[id]?.fields[field] != nil }

        public func isIncluded(_ field: Field, for id: UUID) -> Bool {
            guard let options = available[id] else { return false }
            return preview.items[options.index].fields[field] != nil
        }

        public mutating func setIncluded(_ included: Bool, _ field: Field, for id: UUID) {
            guard let options = available[id], let value = options.fields[field] else { return }
            preview.items[options.index].fields[field] = included ? value : nil
        }
    }

    public struct Picture: Sendable {
        public let path: String
        public let image: ImageFile
        fileprivate let paths: LibraryPaths

        /// Revalidate against the same content hash for display and for writing.
        public func data() throws -> Data { try Portable.exportImage(image, paths: paths) }
    }

    public struct Item: Identifiable, Sendable {
        public let id: UUID
        public let number: Int
        public let kind: Kind
        public let title: String
        public let content: String
        public let picture: Picture?
        public fileprivate(set) var fields = [Field: String]()

        fileprivate init(_ card: Card, number: Int, paths: LibraryPaths) throws {
            id = card.id
            self.number = number
            kind = card.kind
            title = card.title
            switch kind {
            case .note, .quote:
                content = card.body
            case .link:
                content = "<\(card.body)>"
            case .file:
                // Never resolve a bookmark, even to report the original's availability.
                content = (card.filename as NSString).lastPathComponent + " · 仅列文件名，未附原件"
            case .image:
                guard let image = card.image, image.isValid else { throw LayerError("找不到图片副本。") }
                let path = "Images/\(number).\(image.format)"
                picture = Picture(path: path, image: image, paths: paths)
                content = "![图片](\(path))"
                return
            }
            picture = nil
        }

        public var markdown: String {
            var text = "## \(title)\n\n" + content
            if let source = fields[.source] { text += "\n\n来源 <\(source)>" }
            if let comment = fields[.comment] { text += "\n\n备注\n\n" + comment }
            return text + "\n\n"
        }
    }

    public private(set) var items: [Item]
    public var summary: String {
        var pictures = 0, sources = 0, comments = 0
        for item in items {
            if item.picture != nil { pictures += 1 }
            if item.fields[.source] != nil { sources += 1 }
            if item.fields[.comment] != nil { comments += 1 }
        }
        return "\(items.count) 项资料 · \(pictures) 张图片 · \(sources) 条来源 · \(comments) 条备注"
    }
}
