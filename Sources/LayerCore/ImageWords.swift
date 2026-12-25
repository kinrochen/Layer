import Foundation

/// Derived data kept separate from cards, undo deltas, exports and portable
/// backups. A text record is useful only for the exact image selected by the user.
public struct ImageWords: Sendable {
    private struct Page: Codable, Sendable {
        let hash: String
        let text: String
    }
    private var pages: [UUID: Page] = [:]
    public var count: Int { pages.count }
    public subscript(_ item: Card) -> String? {
        guard let page = pages[item.id], page.hash == item.image?.hash, item.deletedAt == nil else { return nil }
        return page.text
    }
    public var text: [UUID: String] { pages.mapValues(\.text) }
    private func url(_ paths: LibraryPaths) -> URL { paths.root.appendingPathComponent("ImageWords.plist") }
    mutating func load(_ paths: LibraryPaths, state: LibraryState) {
        let file = url(paths)
        guard let details = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            details.isRegularFile == true, details.isSymbolicLink != true,
            (details.fileSize ?? Int.max) < 96 * 1024 * 1024,
            let data = try? Data(contentsOf: file),
            let values = try? PropertyListDecoder().decode([UUID: Page].self, from: data)
        else { return }
        pages = values
        try? prune(paths, state: state)
    }
    mutating func insert(_ values: [UUID: String], for cards: [Card], paths: LibraryPaths) throws {
        var next = pages
        for card in cards where card.deletedAt == nil {
            guard card.kind == .image, let hash = card.image?.hash, let text = values[card.id] else { continue }
            if text.isEmpty {
                next[card.id] = nil
                continue
            }
            next[card.id] = Page(hash: hash, text: String(text.prefix(60_000)))
        }
        try persist(next, paths: paths)
    }
    mutating func clear(_ paths: LibraryPaths) throws { try persist([:], paths: paths) }
    mutating func prune(_ paths: LibraryPaths, state: LibraryState) throws {
        let valid = pages.filter { state.cards[$0.key]?.image?.hash == $0.value.hash }
        if valid.count == pages.count { return }
        pages = valid
        try persist(valid, paths: paths)
    }
    private mutating func persist(_ values: [UUID: Page], paths: LibraryPaths) throws {
        var file = url(paths)
        if values.isEmpty {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        } else {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let encoded = try encoder.encode(values)
            guard encoded.count < 96 * 1024 * 1024 else { throw LayerError("图片文字索引过大，请先清理再试。") }
            try encoded.write(to: file, options: .atomic)
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try? file.setResourceValues(options)
        }
        pages = values
    }
}
