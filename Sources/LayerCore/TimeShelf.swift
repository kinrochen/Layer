import Foundation

/// Calendar groups are derived on demand from committed items, without creating
/// a second history or giving a recent viewing time the weight of an edit.
public struct TimeShelf: Identifiable, Sendable {
    public var id: Date { start }
    public let start: Date
    public var folders: [FolderOverview]
    public var cardIDs: Set<UUID>
    public var entryIDs: Set<UUID>
    public var latest: Entry?
    public var cover: Card?
    public fileprivate(set) var orderedIDs: [UUID] = []
    public fileprivate(set) var entries: [Entry] = []
    public fileprivate(set) var dates: [UUID: Date] = [:]
    fileprivate mutating func record(_ id: UUID, date: Date) {
        if date > (dates[id] ?? .distantPast) { dates[id] = date }
    }
    fileprivate mutating func order(using state: LibraryState) {
        func before(_ a: UUID, _ b: UUID) -> Bool {
            let left = dates[a] ?? .distantPast, right = dates[b] ?? .distantPast
            if left != right { return left > right }
            let x = state.cards[a]?.rank ?? 0, y = state.cards[b]?.rank ?? 0
            if x != y { return x > y }
            return a.uuidString < b.uuidString
        }
        let ids = cardIDs.sorted(by: before)
        let notes = entryIDs.sorted(by: before)
        orderedIDs = ids
        entries = notes.compactMap { state.entries[$0] }
        latest = entries.first
        let images = ids.first { state.cards[$0]?.image != nil }
        let representative = images ?? ids.first(where: { state.cards[$0]?.kind == .file }) ?? ids.first
        cover = representative.flatMap { state.cards[$0] }
    }
    public var count: Int { cardIDs.count + entryIDs.count }
}

/// Each grouping pass is local to one calendar. A UTC day is only a lookup hint.
/// Recheck the half-open interval on every hit so a local midnight, year change
/// or time-zone offset change cannot put a card in the wrong bucket.
struct CalendarBuckets {
    let calendar: Calendar
    let component: Calendar.Component
    private var last: DateInterval?
    private var lookup: [TimeInterval: DateInterval] = [:]

    init(_ component: Calendar.Component, calendar: Calendar) {
        self.component = component
        self.calendar = calendar
    }

    mutating func start(for date: Date) -> Date? {
        if let last, date >= last.start, date < last.end { return last.start }
        let day = (date.timeIntervalSinceReferenceDate / 86_400).rounded(.down)
        if let match = lookup[day], date >= match.start, date < match.end {
            last = match
            return match.start
        }
        guard let interval = calendar.dateInterval(of: component, for: date) else { return nil }
        last = interval
        lookup[day] = interval
        return interval.start
    }
}

public extension LibraryState {
    /// An item may appear in its creation and most recent revision month.
    /// A multi-month project belongs to every month in which it had activity.
    func timeline(_ rooms: [FolderOverview], byYear: Bool, calendar: Calendar = .current) -> [TimeShelf] {
        let ids = Set(rooms.map(\.id))
        var groups: [Date: TimeShelf] = [:]
        var known = [Date: Set<UUID>]()
        var map: [UUID: FolderOverview] = [:]
        var buckets = CalendarBuckets(byYear ? .year : .month, calendar: calendar)
        func include(_ folder: UUID, _ date: Date, card: Card? = nil, entry: Entry? = nil) {
            guard let start = buckets.start(for: date), let room = map[folder] else { return }
            if groups[start] == nil {
                groups[start] = TimeShelf(start: start, folders: [], cardIDs: [], entryIDs: [])
            }
            if known[start, default: []].insert(folder).inserted { groups[start]?.folders.append(room) }
            if let card {
                groups[start]?.cardIDs.insert(card.id)
                groups[start]?.record(card.id, date: date)
            }
            if let entry {
                groups[start]?.entryIDs.insert(entry.id)
                groups[start]?.record(entry.id, date: date)
            }
        }
        for room in rooms {
            map[room.id] = room
            if !room.folder.isInbox && room.count == 0 && room.latest == nil {
                include(room.id, room.folder.modified)
            }
        }
        for card in cards.values where card.deletedAt == nil && ids.contains(card.folderID) {
            include(card.folderID, card.created, card: card)
            if card.modified != card.created { include(card.folderID, card.modified, card: card) }
        }
        for entry in entries.values where entry.deletedAt == nil && ids.contains(entry.folderID) {
            include(entry.folderID, entry.created, entry: entry)
            if entry.modified != entry.created { include(entry.folderID, entry.modified, entry: entry) }
        }
        return groups.values.map { group in
            var group = group
            group.order(using: self)
            group.folders.sort {
                if $0.folder.modified == $1.folder.modified { return $0.folder.name < $1.folder.name }
                return $0.folder.modified > $1.folder.modified
            }
            return group
        }.sorted { $0.start > $1.start }
    }
}
