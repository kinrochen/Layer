import Foundation

public enum SearchScope: Hashable, Sendable {
    case all, currentFolder
}

public enum SearchFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case image = "图片"
    case text = "文字"
    case link = "网址"
    case file = "文件"
    case entry = "续记"
    case folder = "工作夹"
    public var id: String { rawValue }
    static func category(_ kind: Kind) -> Self {
        switch kind {
        case .image: .image
        case .file: .file
        case .link: .link
        case .quote, .note: .text
        }
    }
}

public struct SearchResult: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let folderID: UUID
    public let category: SearchFilter
    public let title: String
    public let excerpt: String
    public let modified: Date
    public let relevance: Int
}

/// An expendable local index. Only plain metadata and committed text enter it.
/// The dictionary is a value snapshot so queries can run off the main thread.
public struct SearchIndex: Sendable {
    // Vision sometimes splits adjacent Han characters across words or lines.
    // Compile once per query, keeping punctuation and Latin words literal.
    private struct ImageTerm {
        let word: String
        let separated: NSRegularExpression?
        init(_ word: String) {
            self.word = word
            if word.unicodeScalars.allSatisfy(\.properties.isUnifiedIdeograph), word.count > 1 {
                separated = try? NSRegularExpression(pattern: word.map(String.init).joined(separator: #"\s*"#))
            } else {
                separated = nil
            }
        }
        func match(in text: String) -> Range<String.Index>? {
            guard let separated else {
                return text.range(of: word, options: [.caseInsensitive, .widthInsensitive])
            }
            guard let hit = separated.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            return Range(hit.range, in: text)
        }
    }

    private static func imageExcerpt(_ text: String, match: Range<String.Index>) -> String {
        let start = text.index(match.lowerBound, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
        let before = (start > text.startIndex ? "…" : "") + String(text[start..<match.lowerBound])
        // Join only the matched words for highlighting. The original OCR text stays intact.
        let keyword = String(text[match].prefix(110).filter { !$0.isWhitespace })
        let preview = before + keyword + String(text[match.upperBound...].prefix(110))
        return "图片文字 · " + String(preview.prefix(110))
    }

    private struct Document: Sendable {
        let id, folderID: UUID
        let category: SearchFilter
        let title: String
        let details: [String]
        let matchTitle, matchBody: String
        let modified: Date
        init(_ id: UUID, _ folderID: UUID, _ category: SearchFilter, _ title: String, _ details: [String], _ modified: Date)
        {
            self.id = id
            self.folderID = folderID
            self.category = category
            self.title = title
            self.details = details.filter { !$0.isEmpty && (category == .entry || $0 != title) }
            self.modified = modified
            matchTitle = title.normalizedSearch
            matchBody = self.details.joined(separator: "\n").normalizedSearch
        }
        func excerpt(for words: [String]) -> String {
            for detail in details {
                for word in words {
                    if let r = detail.range(of: word, options: [.caseInsensitive, .widthInsensitive]) {
                        let start =
                            detail.index(r.lowerBound, offsetBy: -18, limitedBy: detail.startIndex) ?? detail.startIndex
                        return (start > detail.startIndex ? "…" : "") + String(detail[start...].prefix(118))
                    }
                }
            }
            return String((details.first ?? "").prefix(116))
        }
    }
    private var documents: [UUID: Document] = [:]
    private var archived: Set<UUID> = []
    private var active: Set<UUID> = []

    public init(_ state: LibraryState) {
        for f in state.folders.values { update(f) }
        for c in state.cards.values { update(c) }
        for e in state.entries.values { update(e) }
    }
    private mutating func update(_ folder: Folder) {
        if folder.deletedAt != nil { active.remove(folder.id) } else { active.insert(folder.id) }
        if folder.archived { archived.insert(folder.id) } else { archived.remove(folder.id) }
        if !folder.isInbox {
            documents[folder.id] = Document(folder.id, folder.id, .folder, folder.name, [], folder.modified)
        }
    }
    private mutating func update(_ card: Card) {
        guard card.deletedAt == nil else {
            documents[card.id] = nil
            return
        }
        documents[card.id] = Document(
            card.id, card.folderID, .category(card.kind), card.title,
            [card.body, card.filename, card.comment, card.source ?? "", card.host ?? ""], card.modified)
    }
    private mutating func update(_ entry: Entry) {
        guard entry.deletedAt == nil else {
            documents[entry.id] = nil
            return
        }
        documents[entry.id] = Document(entry.id, entry.folderID, .entry, "续记", [entry.body], entry.modified)
    }
    mutating func apply(_ changes: Changes) {
        for edit in changes.folders {
            if let f = edit.after {
                update(f)
            } else {
                active.remove(edit.key)
                archived.remove(edit.key)
                documents[edit.key] = nil
            }
        }
        for edit in changes.cards {
            if let c = edit.after {
                if edit.before?.modified != c.modified || edit.before?.deletedAt != c.deletedAt
                    || edit.before?.folderID != c.folderID || edit.before?.filename != c.filename
                {
                    update(c)
                }
            } else {
                documents[edit.key] = nil
            }
        }
        for edit in changes.entries {
            if let e = edit.after { update(e) } else { documents[edit.key] = nil }
        }
    }
    public func find(
        _ text: String, current: UUID, scope: SearchScope = .all, filter: SearchFilter = .all,
        includeArchived: Bool = false, limit: Int = 120, imageWords: [UUID: String] = [:], imageIndex: ImageWords? = nil
    ) -> [SearchResult] {
        let normalized = text.stripped.normalizedSearch
        let words = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        func recognized(_ id: UUID) -> String? { imageIndex?[id] ?? imageWords[id] }
        let imageTerms = imageIndex == nil && imageWords.isEmpty ? [] : words.map(ImageTerm.init)
        var matches: [(doc: Document, score: Int, imageHit: Range<String.Index>?)] = []
        for d in documents.values {
            if Task.isCancelled { return [] }
            guard scope == .all || d.folderID == current,
                active.contains(d.folderID), (includeArchived || !archived.contains(d.folderID)),
                filter == .all || filter == d.category
            else { continue }
            var imageHit: Range<String.Index>?
            var titleOnly = d.category != .entry
            var ok = true
            for (position, word) in words.enumerated() {
                if d.category != .entry && d.matchTitle.contains(word) { continue }
                titleOnly = false
                if d.matchBody.contains(word) { continue }
                guard d.category == .image, let text = recognized(d.id), let hit = imageTerms[position].match(in: text) else {
                    ok = false
                    break
                }
                if imageHit == nil { imageHit = hit }
            }
            if ok { matches.append((d, titleOnly ? (d.matchTitle == normalized ? 0 : 1) : 2, imageHit)) }
        }
        matches.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            if (a.doc.folderID == current) != (b.doc.folderID == current) { return a.doc.folderID == current }
            if a.doc.modified != b.doc.modified { return a.doc.modified > b.doc.modified }
            return a.doc.id.uuidString < b.doc.id.uuidString
        }
        return matches.prefix(max(0, limit)).map { item in
            let d = item.doc
            let excerpt: String
            if let hit = item.imageHit, let text = recognized(d.id) {
                excerpt = Self.imageExcerpt(text, match: hit)
            } else {
                excerpt = d.excerpt(for: words)
            }
            return SearchResult(
                id: d.id, folderID: d.folderID, category: d.category, title: d.title,
                excerpt: excerpt, modified: d.modified, relevance: item.score)
        }
    }
}
