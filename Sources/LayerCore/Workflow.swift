import Foundation

/// Local navigation preferences. Never infer the last project from modification dates.
public struct FolderHistory: Codable, Equatable, Sendable {
    public private(set) var recent: [UUID] = []
    public private(set) var pinned: [UUID] = []
    /// A destination for normal opens, including an explicitly chosen inbox.
    /// Copies from search and moves between folders only change recency.
    public private(set) var lastOpenedID = Folder.inboxID
    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        recent = try values.decode([UUID].self, forKey: .recent)
        pinned = try values.decode([UUID].self, forKey: .pinned)
        // Through 1.3.3 the only resume hint was the "Continue" shortcut.
        lastOpenedID = try values.decodeIfPresent(UUID.self, forKey: .lastOpenedID) ?? recent.first ?? Folder.inboxID
    }

    public mutating func didOpen(_ folder: Folder) {
        guard !folder.archived, folder.deletedAt == nil else { return }
        lastOpenedID = folder.id
        use(folder)
    }

    public mutating func use(_ folder: Folder) {
        guard !folder.isInbox, !folder.archived, folder.deletedAt == nil, recent.first != folder.id else { return }
        recent.removeAll { $0 == folder.id }
        recent.insert(folder.id, at: 0)
        if recent.count > 20 { recent.removeLast() }
    }

    public mutating func togglePin(_ folder: Folder) {
        guard !folder.isInbox, !folder.archived, folder.deletedAt == nil else { return }
        if pinned.contains(folder.id) { pinned.removeAll { $0 == folder.id } } else { pinned.insert(folder.id, at: 0) }
    }

    public mutating func prune(_ state: LibraryState) {
        func unavailable(_ id: UUID) -> Bool {
            id == Folder.inboxID || state.folder(id)?.archived != false
        }
        var seen = Set<UUID>()
        recent = Array(recent.filter { !unavailable($0) && seen.insert($0).inserted }.prefix(20))
        seen.removeAll()
        pinned = pinned.filter { !unavailable($0) && seen.insert($0).inserted }
        if state.folder(lastOpenedID)?.archived != false { lastOpenedID = Folder.inboxID }
    }

    public func ordered(_ state: LibraryState) -> [Folder] {
        var seen = Set<UUID>()
        let first = (pinned + recent).compactMap { id -> Folder? in
            guard seen.insert(id).inserted, let f = state.folder(id), !f.archived, !f.isInbox else { return nil }
            return f
        }
        return first + state.collections().filter { !seen.contains($0.id) }
    }
}

extension LibraryState {
    public func activeCard(_ id: UUID) -> Card? {
        guard let card = cards[id], card.deletedAt == nil, folder(card.folderID) != nil else { return nil }
        return card
    }

    public func referencing(_ id: UUID) -> [Entry] {
        guard activeCard(id) != nil else { return [] }
        return entries.values.filter {
            $0.deletedAt == nil && folder($0.folderID) != nil && $0.cardIDs?.contains(id) == true
        }.sorted { $0.created > $1.created }
    }
}

/// Preserve the order shown in the checklist, even after individual exclusions.
public struct TransferSelection: Sendable {
    public let cards: [Card]
    public let attachments: [Card]
    public let text: [Card]
    public init(_ cards: [Card]) {
        self.cards = cards
        attachments = cards.filter { $0.kind.isAttachment }
        text = cards.filter { !$0.kind.isAttachment }
    }
    /// Quick Look follows the two sections shown on screen. Copy and export
    /// keep using the original selection order.
    public var previewOrder: [UUID] { text.map(\.id) + attachments.map(\.id) }
    public var textContent: String { Portable.checklist(text) }
    public var fullList: String { Portable.checklist(cards) }
}

public enum InboxPeriod: String, CaseIterable, Sendable {
    case today = "今天", yesterday = "昨天", recent = "2 至 6 天前", earlier = "7 天前及更早"
    public static func group(_ cards: [Card], now: Date = Date(), calendar: Calendar = .current) -> [Self: [Card]] {
        let day = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        let week = calendar.date(byAdding: .day, value: -6, to: day) ?? yesterday
        return Dictionary(grouping: cards) { card in
            if card.created >= day { return .today }
            if card.created >= yesterday { return .yesterday }
            return card.created >= week ? .recent : .earlier
        }
    }
}

/// Preserve date sections, the active filter and the original order in a
/// section. Choosing a different type never changes the pending move.
public struct InboxSections: Sendable {
    public let visible: [Card]
    public let groups: [InboxPeriod: [Card]]
    public init(_ cards: [Card], filter: Kind?, now: Date = Date(), calendar: Calendar = .current) {
        visible = cards.filter { filter == nil || $0.kind == filter }
        groups = InboxPeriod.group(visible, now: now, calendar: calendar)
    }

    public func previewOrder(selection: Set<UUID>, pointingAt id: UUID?) -> [UUID] {
        let all = InboxPeriod.allCases.flatMap { groups[$0] ?? [] }.map(\.id)
        if let id, all.contains(id), !selection.contains(id) { return all }
        let selected = all.filter(selection.contains)
        return selected.isEmpty ? all : selected
    }
}
