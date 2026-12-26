import Foundation

/// An entry's ordered references, independent of the visible folder and canvas selection.
public struct LinkedTakeout: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let card: Card?
        public let moved: Bool
        public let archived: Bool
        public var isDefault: Bool { card != nil && !moved && !archived }
    }

    public let entryID: UUID
    public let folderID: UUID
    public let rows: [Row]

    public init?(_ entryID: UUID, in state: LibraryState) {
        guard let entry = state.entries[entryID], entry.deletedAt == nil, state.folder(entry.folderID) != nil else {
            return nil
        }
        self.entryID = entryID
        folderID = entry.folderID
        var seen = Set<UUID>()
        rows = (entry.cardIDs ?? []).compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            let card = state.activeCard(id)
            let folder = card.flatMap { state.folder($0.folderID) }
            return Row(
                id: id, card: card, moved: card != nil && card?.folderID != entry.folderID,
                archived: folder?.archived == true)
        }
    }

    /// A missing result means the attachment is still being checked. The workspace's
    /// offline cache only covers its current folder and cannot answer this question.
    public func available(_ checks: [UUID: Bool]) -> Set<UUID> {
        Set(
            rows.compactMap { row in
                guard let card = row.card, !card.kind.isAttachment || checks[row.id] == true else { return nil }
                return row.id
            })
    }

    public func defaults(_ checks: [UUID: Bool]) -> Set<UUID> {
        available(checks).intersection(rows.filter(\.isDefault).map(\.id))
    }

    /// Revalidate the exact snapshot after asynchronous checks. Never turn a stale
    /// selection into a smaller tray or fall back to the full set of links.
    public func confirmed(_ selection: Set<UUID>, checks: [UUID: Bool], in state: LibraryState) -> [Card]? {
        guard !selection.isEmpty, selection.isSubset(of: available(checks)),
            self == LinkedTakeout(entryID, in: state)
        else { return nil }
        return rows.compactMap { selection.contains($0.id) ? $0.card : nil }
    }

    public static func check(_ card: Card, paths: LibraryPaths) async -> Bool {
        switch card.kind {
        case .file: return References.resolve(card.original) != nil
        case .image:
            guard let image = card.image else { return false }
            return (try? paths.checkedImage(image)) != nil
        case .quote, .note, .link: return true
        }
    }
}
