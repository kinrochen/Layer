import Foundation

/// Only live cards and committed entries take part in a folder's cover or filters.
public struct FolderOverview: Identifiable, Sendable {
    public let folder: Folder
    public var id: UUID { folder.id }
    public private(set) var count = 0
    public private(set) var latest: Entry?
    public private(set) var cover: Card?
    public private(set) var samples: [Card] = []
    public var stack: [Card] {
        guard let cover else { return [] }
        return [cover] + samples.filter { $0.id != cover.id }.prefix(2)
    }
    public private(set) var categories = Set<SearchFilter>()

    fileprivate init(_ folder: Folder) {
        self.folder = folder
    }

    fileprivate mutating func include(_ entry: Entry) {
        categories.insert(.entry)
        if let latest, latest.created >= entry.created { return }
        latest = entry
    }

    fileprivate mutating func include(_ card: Card) {
        count += 1
        categories.insert(.category(card.kind))
        func priority(_ item: Card) -> Int {
            if item.id == folder.coverID { return 3 }
            if item.kind == .image { return 2 }
            return item.kind.isText ? 1 : 0
        }
        if samples.count < 3 || (samples.last?.rank ?? 0) < card.rank {
            samples.append(card)
            samples.sort { $0.rank > $1.rank }
            if samples.count > 3 { samples.removeLast() }
        }
        if let cover, (priority(cover), cover.rank) >= (priority(card), card.rank) { return }
        cover = card
    }
}

public extension LibraryState {
    /// One pass over the library, even when several hundred folders are visible.
    func overview(
        matching query: String = "", containing type: SearchFilter = .all,
        modifiedSince cutoff: Date? = nil, includingArchived: Bool = false, includingInbox: Bool = false
    ) -> [FolderOverview] {
        let words = query.normalizedSearch.split(whereSeparator: \.isWhitespace).map(String.init)
        var candidates: [UUID: FolderOverview] = [:]
        for folder in folders.values
        where (includingInbox || !folder.isInbox) && folder.deletedAt == nil && (!folder.archived || includingArchived) {
            if let cutoff, folder.modified < cutoff { continue }
            if !words.isEmpty {
                let name = folder.name.normalizedSearch
                guard words.allSatisfy({ name.contains($0) }) else { continue }
            }
            candidates[folder.id] = FolderOverview(folder)
        }
        for item in cards.values where item.deletedAt == nil { candidates[item.folderID]?.include(item) }
        for entry in entries.values where entry.deletedAt == nil { candidates[entry.folderID]?.include(entry) }
        return candidates.values.filter { type == .all || type == .folder || $0.categories.contains(type) }.sorted {
            if $0.folder.modified == $1.folder.modified { return $0.folder.name < $1.folder.name }
            return $0.folder.modified > $1.folder.modified
        }
    }
}
