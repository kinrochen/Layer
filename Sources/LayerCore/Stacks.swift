import Foundation

/// A stack is a reversible visual fold. The library retains each member's real
/// placement; only the leader is drawn, and translations are applied to all members.
public struct BoardStacks: Sendable {
    private var covers: [UUID: UUID] = [:]
    private var piles: [UUID: [UUID]] = [:]
    public init(_ cards: [Card]) {
        let grouped = Dictionary(grouping: cards.filter { $0.stackID != nil && $0.deletedAt == nil }, by: \.stackID)
        for group in grouped.values where group.count > 1 {
            for room in Dictionary(grouping: group, by: \.folderID).values where room.count > 1 {
                let ordered = room.sorted { a, b in
                    let l = a.placement?.z ?? 0, r = b.placement?.z ?? 0
                    return l == r ? a.rank > b.rank : l > r
                }
                guard let cover = ordered.first else { continue }
                piles[cover.id] = ordered.map(\.id)
                for c in ordered { covers[c.id] = cover.id }
            }
        }
    }
    public func cover(_ id: UUID) -> UUID { covers[id] ?? id }
    public func members(_ id: UUID) -> [UUID] { piles[cover(id)] ?? [id] }
    public func isFolded(_ id: UUID) -> Bool { covers[id] != nil }
    public func isVisible(_ id: UUID) -> Bool { id == cover(id) }
    public func expanding(_ selection: Set<UUID>) -> Set<UUID> {
        guard !covers.isEmpty else { return selection }
        var selected = selection
        for id in selection where covers[id] != nil { selected.formUnion(members(id)) }
        return selected
    }
    /// Translate folded members along with their visible cover during a layout
    /// operation. Reflow must never promote a hidden card or erase the offsets.
    public func placingCovers(_ changes: [UUID: Placement], among items: [Card]) -> [UUID: Placement] {
        guard !piles.isEmpty else { return changes }
        let old = Dictionary(uniqueKeysWithValues: items.compactMap { c in c.placement.map { (c.id, $0) } })
        var result = changes
        for (id, group) in piles {
            guard let new = changes[id], let was = old[id] else { continue }
            let x = new.x - was.x, y = new.y - was.y
            for member in group where id != member {
                if let before = old[member] { result[member] = before.offset(x, y) }
            }
            result[id]?.z = was.z
        }
        return result
    }
    public func visible(_ cards: [Card]) -> [Card] { cards.filter { isVisible($0.id) } }
}

public extension Library {
    func makeStack(_ ids: Set<UUID>, in folderID: UUID, top: UUID? = nil) throws {
        guard ids.count > 1, state.folder(folderID) != nil else { throw LayerError("至少选择两项资料。") }
        let all = state.list(folderID)
        guard ids.isSubset(of: Set(all.map(\.id))) else { throw LayerError("资料已移动，请重新选择。") }
        let members = BoardStacks(all).expanding(ids)
        let stack = UUID()
        let topLayer = min(1_000_000_000, (all.compactMap { $0.placement?.z }.max() ?? 0) + 1)
        try change("叠放成组") { state in
            for id in members {
                state.cards[id]?.stackID = stack
                if id == top { state.cards[id]?.placement?.z = topLayer }
            }
            state.folders[folderID]?.modified = Date()
        }
    }
    func separateStacks(_ ids: Set<UUID>, in folderID: UUID) throws {
        let all = state.list(folderID)
        let stacks = Set(all.filter { ids.contains($0.id) }.compactMap(\.stackID))
        guard !stacks.isEmpty else { throw LayerError("没有选中的资料叠。") }
        try change("拆开叠放") { state in
            for c in all where c.stackID.map(stacks.contains) == true { state.cards[c.id]?.stackID = nil }
            state.folders[folderID]?.modified = Date()
        }
    }
}
