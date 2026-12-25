import Foundation

/// A month can have many more items than fit in the overview. Group by local
/// calendar day, keeping a stable order when a single import shares a timestamp.
public struct MonthReview: Identifiable, Sendable {
    public struct Day: Identifiable, Sendable {
        public let id: Date
        public let items: [UUID]
    }
    public var id: Date { shelf.start }
    public let shelf: TimeShelf
    public let days: [Day]
    public let ordered: [UUID]
    public init(_ shelf: TimeShelf, calendar: Calendar = .current) {
        self.shelf = shelf
        let all = shelf.orderedIDs + shelf.entries.map(\.id).filter { !shelf.cardIDs.contains($0) }
        let rank = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1, $0) })
        let order = all.sorted { lhs, rhs in
            let left = shelf.dates[lhs] ?? shelf.start
            let right = shelf.dates[rhs] ?? shelf.start
            return left == right ? (rank[lhs] ?? 0) < (rank[rhs] ?? 0) : left > right
        }
        var buckets = CalendarBuckets(.day, calendar: calendar)
        let groups = Dictionary(grouping: order) { id in
            let date = shelf.dates[id] ?? shelf.start
            return buckets.start(for: date) ?? calendar.startOfDay(for: date)
        }
        ordered = order
        days = groups.keys.sorted(by: >).map { Day(id: $0, items: groups[$0] ?? []) }
    }

    public func move(from id: UUID?, horizontal: Int, vertical: Int, columns: Int) -> UUID? {
        let width = max(1, min(columns, ordered.count))
        guard let id, let index = ordered.firstIndex(of: id) else { return ordered.first }
        if horizontal != 0 { return ordered[min(ordered.count - 1, max(0, index + (horizontal < 0 ? -1 : 1)))] }
        guard vertical != 0, let day = days.firstIndex(where: { $0.items.contains(id) }),
            let position = days[day].items.firstIndex(of: id)
        else { return id }
        let items = days[day].items
        let next = position + (vertical < 0 ? -width : width)
        let column = position % width
        if items.indices.contains(next) { return items[next] }
        if next < 0 {
            guard day > 0 else { return id }
            let prev = days[day - 1].items
            return prev[min(prev.count - 1, (prev.count - 1) / width * width + column)]
        }
        if (position / width + 1) * width < items.count { return items.last }
        guard day + 1 < days.count else { return id }
        let after = days[day + 1].items
        return after[min(after.count - 1, column)]
    }
}
