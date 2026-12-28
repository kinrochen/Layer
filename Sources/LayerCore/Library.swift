import Foundation

public struct BatchResult: Sendable {
    public internal(set) var operationID: UUID?
    public internal(set) var repaired = Set<String>()
    public var added: [UUID] = []
    public var duplicateIDs: [UUID] = []
    public var duplicates: [StagedCard] = []
    public var failures: [InputIssue] = []
    public var cancelled = 0
    public var summary: String {
        var parts = ["已收 \(added.count) 项"]
        if !duplicates.isEmpty { parts.append("重复 \(duplicates.count) 项") }
        if !failures.isEmpty { parts.append("失败 \(failures.count) 项") }
        if cancelled > 0 { parts.append("取消 \(cancelled) 项") }
        return parts.joined(separator: "，")
    }
    public var needsReview: Bool { !duplicates.isEmpty || !failures.isEmpty }
    public init() {}
}

public struct StorageSummary: Equatable, Sendable {
    public var cardCount = 0
    public var referenceCount = 0
    public var images: Int64 = 0
    public var previews: Int64 = 0
    public var trash: Int64 = 0
    public init() {}
}

private extension Draft {
    var hasContent: Bool {
        cardIDs?.isEmpty == false || [title, body, comment, source].contains { !$0.stripped.isEmpty }
    }
    /// Trashed records still own their drafts until those records are permanently removed.
    func hasOwner(in state: LibraryState) -> Bool {
        switch purpose {
        case .addEntry, .addNote: state.folders[folderID] != nil
        case .editEntry: state.entries[id] != nil
        case .editCard: state.cards[id] != nil
        }
    }
}

extension Draft {
    /// Only advance a draft that still matched the card before its reference changed.
    mutating func followReference(from old: Card, to updated: Card) {
        guard basedOn == old.modified else { return }
        if title == old.title { title = updated.title }
        basedOn = updated.modified
    }
}

/// Serial writer owned by the app's main actor. Image decoding, search and backup use value snapshots instead.
public final class Library {
    public let paths: LibraryPaths
    let database: Database
    public private(set) var state: LibraryState
    public private(set) var index: SearchIndex
    public private(set) var imageWords = ImageWords()
    public private(set) var imageRevision: UInt = 0
    public func setImageWords(_ words: [UUID: String]) throws {
        let cards = words.keys.compactMap { state.cards[$0] }.filter { state.folder($0.folderID) != nil }
        try imageWords.insert(words, for: cards, paths: paths)
    }
    public func clearImageWords() throws { try imageWords.clear(paths) }

    /// Build and write the plist off the UI thread. Only the final atomic
    /// rename and the in-memory swap belong to the library's serial writer.
    @MainActor public func indexImageWords(_ words: [UUID: String]) async throws -> Bool {
        let cards = words.keys.compactMap { state.cards[$0] }.filter {
            $0.kind == .image && $0.image != nil && $0.deletedAt == nil && state.folder($0.folderID) != nil
        }
        guard !cards.isEmpty else { return true }
        let snapshot = imageWords, source = paths
        let file = source.pending.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let updated = try await Task.detached(priority: .utility) {
            var next = snapshot
            try next.insert(words, for: cards, paths: source, staging: file)
            return next
        }.value
        try Task.checkCancellation()
        guard imageWords.generation == snapshot.generation, cards.allSatisfy({ original in
            guard let current = state.cards[original.id], current.deletedAt == nil,
                  state.folder(current.folderID) != nil else { return false }
            return current.image == original.image
        }) else { return false }
        try updated.publish(file, in: source)
        imageWords = updated
        return true
    }

    private var past: [Changes] = []
    private var future: [Changes] = []
    public private(set) var recovered = 0
    public var undoName: String? { past.last?.title }
    public var undoID: UUID? { past.last?.id }
    public var redoName: String? { future.last?.title }

    public init(paths: LibraryPaths) throws {
        self.paths = paths
        let db = try Database(paths: paths)
        var initial = try db.read()
        if initial.folders.isEmpty && initial.cards.isEmpty && initial.entries.isEmpty && initial.drafts.isEmpty {
            initial.folders[Folder.inboxID] = Folder(id: Folder.inboxID, name: "暂存区")
            try db.commit(Changes("创建暂存区", LibraryState(), initial))
        }
        guard let inbox = initial.folder(Folder.inboxID), !inbox.archived else { throw LayerError("暂存区记录异常，已保留现有资料。") }
        database = db
        state = initial
        index = SearchIndex(initial)
        recovered = try reconcile()
        imageWords.load(paths, state: state)
        if let cutoff = Calendar.current.date(byAdding: .day, value: -Limits.retentionDays, to: Date()) {
            try purge(expiredBefore: cutoff)
        }
    }

    @discardableResult
    func change<T>(
        _ title: String, undoable: Bool = true, draftsOnly: Bool = false,
        _ edit: (inout LibraryState) throws -> T
    ) throws -> T {
        var next = state
        let result = try edit(&next)
        let delta = Changes(title, state, next, onlyDrafts: draftsOnly)
        guard !delta.isEmpty else { return result }
        if !delta.placements.isEmpty || !delta.instances.isEmpty { try next.validatePlugins() }
        try database.commit(delta)
        state = next
        index.apply(delta)
        if delta.cards.contains(where: {
            $0.after?.image != nil && ($0.before?.image != $0.after?.image || $0.before?.deletedAt != $0.after?.deletedAt)
        }) || delta.folders.contains(where: { $0.before?.deletedAt != nil && $0.after?.deletedAt == nil }) {
            imageRevision &+= 1
        }
        if undoable {
            past.append(delta)
            if past.count > Limits.history { past.removeFirst(past.count - Limits.history) }
            future.removeAll()
        }
        return result
    }
    public func undo() throws {
        guard var edit = past.last else { return }
        // Redo of creation or detaching must restore the latest committed content, never the initial defaults.
        edit.instances = edit.instances.map { e in
            Edit(key: e.key, before: e.before, after: state.pluginInstances[e.key])
        }
        try applyHistory(edit, reverse: true)
        future.append(edit)
        past.removeLast()
    }
    public func redo() throws {
        guard let edit = future.last else { return }
        try applyHistory(edit, reverse: false)
        past.append(edit)
        future.removeLast()
    }
    private func applyHistory(_ edit: Changes, reverse: Bool) throws {
        try change(edit.title, undoable: false) { next in
            next = edit.applying(to: next, reverse: reverse)
            // Drafts saved after the original operation aren't necessarily in its delta.
            for draft in next.drafts.values where !draft.hasOwner(in: next) && draft.hasOwner(in: state) {
                if draft.hasContent {
                    let name = state.folders[draft.folderID]?.name ?? "原工作夹"
                    throw LayerError("「\(name)」中仍有未提交的草稿。请先另存内容并丢弃草稿，再试一次。")
                }
                next.drafts[draft.key] = nil
            }
        }
    }

    /// Commit one undo group only after all accepted image bytes are readable in the private vault.
    /// Staging files survive a failed DB commit so the caller can offer a retry.
    @discardableResult
    public func insert(
        _ batch: Preparation, into folderID: UUID, allowDuplicates: Bool = false,
        viewport: CGRect? = nil, point: CGPoint? = nil, creating folder: Folder? = nil,
        firstEntry: String? = nil, at committed: Date = Date()
    ) throws -> BatchResult {
        guard batch.accepted.count <= Limits.count else { throw LayerError("每批最多 50 项。") }
        guard state.folder(folderID) != nil || (folder != nil && folder?.id == folderID && state.folders[folderID] == nil)
        else {
            throw LayerError("目标工作夹已移除。请先恢复工作夹。")
        }
        var result = BatchResult()
        result.failures = batch.failures
        result.cancelled = batch.cancelled
        let old = state.onBoard(folderID)
        var accepted: [StagedCard] = []
        var available = old
        for input in batch.accepted {
            if let asset = input.card.image {
                guard asset.isValid else { throw LayerError("无法验证图片。") }
                let url = paths.url(asset)
                if !result.repaired.contains(asset.hash),
                    input.damagedExistingImage
                        || (!FileManager.default.fileExists(atPath: url.path)
                            && state.cards.values.contains(where: { $0.image?.hash == asset.hash }))
                {
                    // Only repair the exact same content. Never read a Finder reference here.
                    guard let temp = input.temporary,
                        temp.deletingLastPathComponent().standardizedFileURL == paths.pending.standardizedFileURL,
                        UUID(uuidString: temp.lastPathComponent) != nil
                    else { throw LayerError("没有可用的暂存副本。") }
                    let contents = try Data(contentsOf: temp, options: .mappedIfSafe)
                    guard Media.checksum(contents) == asset.hash else { throw LayerError("图片副本校验失败。") }
                    try contents.write(to: url, options: .atomic)
                    try? deletePrivate(paths.thumbnail(asset))
                    result.repaired.insert(asset.hash)
                    imageRevision &+= 1
                }
            }
            if !allowDuplicates, let c = available.first(where: { $0.sameContent(as: input.card) }) {
                result.duplicates.append(input)
                result.duplicateIDs.append(c.id)
                continue
            }
            guard input.card.kind != .image || (input.card.image?.isValid == true) else { throw LayerError("无法验证图片。") }
            var item = input
            if available.contains(where: { $0.id == item.card.id }) || state.cards[item.card.id] != nil {
                item.card = item.card.duplicated()
            }
            item.card.folderID = folderID
            accepted.append(item)
            available.append(item.card)
        }
        guard !accepted.isEmpty || folder != nil else { return result }
        var created: [URL] = []
        do {
            for item in accepted {
                guard let image = item.card.image else { continue }
                let target = paths.url(image)
                if FileManager.default.fileExists(atPath: target.path) {
                    guard let values = try? target.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
                        values.fileSize == image.byteCount, values.isSymbolicLink != true
                    else {
                        throw LayerError("已有图片副本不完整，请先从备份还原。")
                    }
                } else {
                    guard let temp = item.temporary,
                        temp.deletingLastPathComponent().standardizedFileURL == paths.pending.standardizedFileURL
                    else {
                        throw LayerError("图片暂存文件不可用，请再次添加。")
                    }
                    // A hard link is atomic and avoids a second 50 MB copy on the UI thread.
                    do { try FileManager.default.linkItem(at: temp, to: target) } catch {
                        try FileManager.default.copyItem(at: temp, to: target)
                    }
                    created.append(target)
                }
            }
            let occupied = state.boardPositions(folderID)
            let targetViewport =
                viewport ?? (!occupied.isEmpty ? CGRect(x: 0, y: 0, width: 960, height: 630) : nil)
            let positions: [UUID: Placement] =
                targetViewport.map { viewport in
                    if occupied.isEmpty && point == nil {
                        return BoardLayout.initial(accepted.map(\.card), size: viewport.size).mapValues {
                            $0.offset(viewport.minX, viewport.minY)
                        }
                    }
                    return BoardLayout.adding(
                        accepted.map(\.card), among: occupied, viewport: viewport, at: point)
                } ?? [:]
            let title = folder != nil ? "创建示例工作夹" : "放入 \(accepted.count) 项"
            try change(title) { next in
                if let folder { next.folders[folder.id] = folder }
                let rank = next.cards.values.map(\.rank).max() ?? 0
                for (i, a) in accepted.enumerated() {
                    var card = a.card
                    card.rank = rank + Int64(accepted.count - i)
                    card.placement = positions[card.id]
                    next.cards[card.id] = card
                    result.added.append(card.id)
                }
                next.folders[folderID]?.modified = committed
                if let firstEntry {
                    let e = Entry(folderID: folderID, body: firstEntry, at: committed)
                    next.entries[e.id] = e
                }
            }
        } catch {
            for file in created { try? FileManager.default.removeItem(at: file) }
            throw error
        }
        accepted.forEach { $0.discard() }
        result.operationID = undoID
        return result
    }

    /// Recheck the owner after the background file read. Use the normal insert transaction for layout and undo.
    @discardableResult
    public func savePDFQuote(_ quote: Card, from source: Card, viewport: CGRect? = nil) throws -> UUID {
        guard let current = state.activeCard(source.id), current.kind == .file, current.documentKind == .pdf,
            current.original == source.original, current.folderID == source.folderID,
            quote.kind == .quote, quote.pdfExcerpt?.sourceID == current.id, quote.folderID == current.folderID,
            quote.original == nil, quote.image == nil, !quote.title.isEmpty
        else { throw LayerError("PDF 引用已变化，请重新打开原件后再摘录。") }
        _ = try Addresses.checkedText(quote.body)
        var batch = Preparation()
        batch.accepted = [StagedCard(card: quote)]
        let result = try insert(batch, into: current.folderID, viewport: viewport)
        guard let id = result.added.first else { throw LayerError("此处文字已存为摘录。") }
        return id
    }

    public func savePosition(_ position: ReadingPosition, in id: UUID) throws {
        guard var f = state.folder(id) else { return }
        var position = position
        position.selection.removeAll { state.cards[$0]?.folderID != id || state.cards[$0]?.deletedAt != nil }
        guard position != f.position else { return }
        // Do not compare thousands of unrelated items each time a scroll settles.
        let before = f
        f.position = position
        var a = LibraryState(), b = LibraryState()
        a.folders[id] = before
        b.folders[id] = f
        try database.commit(Changes("记录视图", a, b))
        state.folders[id] = f
    }
    public func place(_ changes: [UUID: Placement], in folder: UUID, name: String = "移动", undoable: Bool = true) throws {
        try change(name, undoable: undoable) { next in
            var modified = false
            for (id, p) in changes {
                guard let c = next.cards[id], c.folderID == folder, c.deletedAt == nil, c.placement != p else { continue }
                guard p.isValid else { throw LayerError("卡片超出工作台范围，请调整位置或尺寸。") }
                next.cards[id]?.placement = p
                modified = true
            }
            if modified && undoable { next.folders[folder]?.modified = Date() }
        }
    }
    public func ensureLayout(_ id: UUID, in size: CGSize) throws {
        let all = state.onBoard(id)
        let missing = all.filter { $0.placement == nil }
        guard !missing.isEmpty else { return }
        let occupied = state.boardPositions(id)
        let p =
            occupied.isEmpty
            ? BoardLayout.initial(all, size: size)
            : BoardLayout.adding(missing, among: occupied, viewport: CGRect(origin: .zero, size: size))
        try place(p, in: id, undoable: false)
    }

    public func saveDraft(_ draft: Draft) throws {
        if let previous = state.drafts[draft.key], previous.modified > draft.modified {
            throw LayerError("已有较新的草稿。请重新打开后检查。")
        }
        try change("保留草稿", undoable: false, draftsOnly: true) { $0.drafts[draft.key] = draft }
    }
    public func discardDraft(_ draft: Draft) throws {
        if let previous = state.drafts[draft.key], previous.modified > draft.modified {
            throw LayerError("已有较新的草稿，请重新打开后检查。")
        }
        try change("丢弃草稿", undoable: false, draftsOnly: true) { $0.drafts[draft.key] = nil }
    }
    private func validate(_ draft: Draft) throws {
        if let previous = state.drafts[draft.key], previous.modified > draft.modified {
            throw LayerError("已有较新的草稿。请重新打开后检查。")
        }
        guard state.folder(draft.folderID) != nil else { throw LayerError("原工作夹已移除，草稿仍保留。") }
        guard draft.title.count <= Limits.titleLength, draft.comment.utf8.count <= Limits.textBytes else {
            throw LayerError("标题或备注过长，请缩短后再试。")
        }
        if !draft.source.stripped.isEmpty, Addresses.web(draft.source.stripped) == nil {
            throw LayerError("来源请填写有效的 HTTP 或 HTTPS 网址。")
        }
    }
    @discardableResult
    public func submit(_ draft: Draft, viewport: CGRect? = nil) throws -> UUID {
        try validate(draft)
        let now = Date()
        return try change(draft.purpose == .addEntry ? "追加续记" : "编辑资料") { next in
            let id: UUID
            switch draft.purpose {
            case .addEntry, .editEntry:
                let text = try Addresses.checkedText(draft.body)
                var e: Entry
                if draft.purpose == .editEntry {
                    guard let previous = next.entries[draft.id], previous.folderID == draft.folderID,
                        previous.deletedAt == nil, previous.modified == draft.basedOn
                    else { throw LayerError("原续记已经变化，未覆盖原文。") }
                    e = previous
                    e.body = text
                    e.modified = now
                } else {
                    e = Entry(folderID: draft.folderID, body: text)
                }
                if let links = draft.cardIDs {
                    let previous = Set(e.cardIDs ?? [])
                    var seen = Set<UUID>()
                    let unique = links.filter { seen.insert($0).inserted }
                    for link in unique where !previous.contains(link) {
                        guard let card = next.cards[link], card.deletedAt == nil, next.folder(card.folderID) != nil else {
                            throw LayerError("部分关联资料已移除，请取消关联或还原资料后再提交。")
                        }
                    }
                    e.cardIDs = unique.isEmpty ? nil : unique
                }
                id = e.id
                next.entries[id] = e
            case .addNote, .editCard:
                var card: Card
                if draft.purpose == .addNote {
                    let text = try Addresses.checkedText(draft.body)
                    card = Card(folderID: draft.folderID, kind: .note, title: text.layerTitle, body: text)
                    card.rank = (next.cards.values.map(\.rank).max() ?? 0) + 1
                    let existing = next.boardPositions(draft.folderID)
                    if viewport != nil || !existing.isEmpty {
                        card.placement =
                            BoardLayout.adding(
                                [card], among: existing, viewport: viewport ?? CGRect(x: 0, y: 0, width: 960, height: 630))[
                                card.id]
                    }
                } else {
                    guard let previous = next.cards[draft.id], previous.deletedAt == nil,
                        previous.folderID == draft.folderID,
                        previous.modified == draft.basedOn
                    else { throw LayerError("原条目已经变化，未覆盖原文。") }
                    card = previous
                    if card.kind == .note { card.body = try Addresses.checkedText(draft.body) }
                    if card.kind == .link {
                        guard Addresses.web(draft.body) != nil else { throw LayerError("需要有效的 HTTP 或 HTTPS 网址。") }
                        card.body = draft.body
                    }
                }
                if !draft.title.stripped.isEmpty {
                    card.title = draft.title.layerTitle
                } else if card.kind == .note {
                    let line = card.body.layerTitle
                    let marks = line.prefix { $0 == "#" }.count
                    let rest = line.dropFirst(marks)
                    card.title = (1...6).contains(marks) && rest.first == " " ? String(rest).stripped : line
                } else if card.kind.isText {
                    card.title = card.body.layerTitle
                }
                card.source = draft.source.stripped.isEmpty ? nil : draft.source.stripped
                card.comment = draft.comment
                card.modified = now
                if var p = card.placement, card.kind.isText {
                    p.height = BoardLayout.height(for: card, width: p.width)
                    card.placement = p
                }
                id = card.id
                next.cards[id] = card
            }
            next.drafts[draft.key] = nil
            next.folders[draft.folderID]?.modified = now
            return id
        }
    }
    /// Metadata for a large folder is committed once. Never replace a
    /// bookmark that was edited while the background check was in flight.
    public func refreshReferences(_ updated: [UUID: Original], matching cards: [Card]) throws {
        guard !updated.isEmpty else { return }
        try change("刷新文件引用", undoable: false) { next in
            for prior in cards {
                guard let replacement = updated[prior.id], let current = next.cards[prior.id],
                    current.kind == .file, current.deletedAt == nil, current.original == prior.original
                else { continue }
                Self.replaceReference(current, with: replacement, in: &next, refresh: true)
            }
        }
    }

    public func relink(_ id: UUID, to original: Original, refresh: Bool = false) throws {
        try change("重新定位原件", undoable: !refresh) { next in
            guard let c = next.cards[id], c.kind == .file, c.deletedAt == nil else { throw LayerError("找不到这条引用。") }
            Self.replaceReference(c, with: original, in: &next, refresh: refresh)
        }
    }
    private static func replaceReference(_ c: Card, with original: Original, in next: inout LibraryState, refresh: Bool) {
        guard c.original != original else { return }
        var updated = c
        if c.title == c.original?.name { updated.title = original.name }
        updated.original = original
        if !refresh || c.original?.name != original.name {
            updated.modified = Date()
            next.folders[c.folderID]?.modified = updated.modified
            let key = Draft.Purpose.editCard.rawValue + c.id.uuidString
            next.drafts[key]?.followReference(from: c, to: updated)
        }
        next.cards[c.id] = updated
    }
}

public extension Library {
    @discardableResult
    func createFolder(_ raw: String, moving ids: [UUID] = [], from origin: UUID = Folder.inboxID) throws -> UUID {
        let name = try checkedName(raw)
        var created = Folder(name: name)
        if !ids.isEmpty, let previous = state.folder(origin) {
            created.position = previous.position
            created.position.selection = ids
            created.position.scrollY = 0
        }
        try change(ids.isEmpty ? "新建工作夹" : "存为工作夹") { next in
            next.folders[created.id] = created
            if !ids.isEmpty { try Self.transfer(ids, from: origin, to: created.id, in: &next) }
        }
        return created.id
    }
    private func checkedName(_ name: String, except: UUID? = nil) throws -> String {
        let n = name.stripped
        guard !n.isEmpty, !n.contains(where: \.isNewline), n.count <= 100 else { throw LayerError("工作夹名称请填写 1 至 100 个字符。") }
        guard !state.folders.values.contains(where: { $0.id != except && $0.name == n && $0.deletedAt == nil }) else {
            throw LayerError("已有同名工作夹，请换一个名字。")
        }
        return n
    }
    func rename(_ id: UUID, to raw: String) throws {
        guard id != Folder.inboxID, state.folder(id) != nil else { throw LayerError("暂存区名称固定。") }
        let name = try checkedName(raw, except: id)
        guard name != state.folder(id)?.name else { return }
        try change("更改工作夹名称") { next in
            next.folders[id]?.name = name
            next.folders[id]?.modified = Date()
        }
    }
    func cover(_ id: UUID, cardID: UUID?) throws {
        guard state.folder(id) != nil, id != Folder.inboxID else { throw LayerError("请先选择工作夹。") }
        if let c = cardID, state.cards[c]?.folderID != id || state.cards[c]?.deletedAt != nil {
            throw LayerError("封面必须来自这个工作夹。")
        }
        try change("更换封面") { next in
            next.folders[id]?.coverID = cardID
            next.folders[id]?.modified = Date()
        }
    }
    func archive(_ id: UUID, archived: Bool) throws {
        guard id != Folder.inboxID else { throw LayerError("暂存区无法归档。") }
        try change(archived ? "归档工作夹" : "取消归档") { next in
            next.folders[id]?.archived = archived
            next.folders[id]?.modified = Date()
        }
    }
    func move(_ ids: [UUID], from origin: UUID, to destination: UUID) throws {
        guard origin != destination, !ids.isEmpty else { return }
        try change("移动 \(ids.count) 项") { next in
            try Self.transfer(ids, from: origin, to: destination, in: &next)
        }
    }
    private static func transfer(_ ids: [UUID], from origin: UUID, to destination: UUID, in next: inout LibraryState) throws
    {
        let ids = Set(ids)
        let items = next.list(origin).filter { ids.contains($0.id) }
        guard items.count == ids.count, next.folder(destination) != nil else { throw LayerError("资料或目标已经变化，请重新选择。") }
        let membership = BoardStacks(next.list(origin))
        let existing = next.boardPositions(destination)
        let moved = items.compactMap(\.placement)
        var delta = CGPoint.zero
        if let left = moved.map(\.x).min(), let top = moved.map(\.y).min(),
            let bottom = existing.map(\.rect.maxY).max(),
            moved.contains(where: { a in existing.contains(where: { a.rect.intersects($0.rect) }) })
        {
            delta = CGPoint(x: 48 - left, y: bottom + 32 - top)
        }
        let zOffset = existing.isEmpty ? 0 : (existing.map(\.z).max() ?? 0) + 1 - (moved.map(\.z).min() ?? 0)
        let rank = next.cards.values.map(\.rank).max() ?? 0
        for (i, c) in items.enumerated() {
            var card = c
            card.folderID = destination
            if !Set(membership.members(c.id)).isSubset(of: ids) { card.stackID = nil }
            card.rank = rank + Int64(items.count - i)
            if var p = card.placement {
                p.z += zOffset
                card.placement = p.offset(delta.x, delta.y)
            }
            next.cards[card.id] = card
            let key = Draft.Purpose.editCard.rawValue + card.id.uuidString
            next.drafts[key]?.folderID = destination
        }
        if let cover = next.folders[origin]?.coverID, ids.contains(cover) { next.folders[origin]?.coverID = nil }
        next.folders[origin]?.modified = Date()
        next.folders[destination]?.modified = Date()
        next.folders[origin]?.position.selection.removeAll { ids.contains($0) }
    }
    func removeCards(_ ids: [UUID], at now: Date = Date()) throws {
        try change("移除 \(ids.count) 项") { next in
            for id in ids {
                guard let c = next.cards[id], c.deletedAt == nil else { continue }
                next.cards[id]?.deletedAt = now
                next.folders[c.folderID]?.modified = now
                next.folders[c.folderID]?.position.selection.removeAll { $0 == id }
            }
        }
    }
    func removeFolder(_ id: UUID, at now: Date = Date()) throws {
        guard id != Folder.inboxID else { throw LayerError("暂存区无法移除。") }
        try change("移除工作夹") { $0.folders[id]?.deletedAt = now }
    }
    func removeEntry(_ id: UUID, at now: Date = Date()) throws {
        try change("移除续记") { next in
            if let entry = next.entries[id] {
                next.entries[id]?.deletedAt = now
                next.folders[entry.folderID]?.modified = now
            }
        }
    }
    func restore(_ record: Removed, allowInbox: Bool = false) throws {
        guard state.trash.contains(where: { $0.id == record.id }) else { throw LayerError("记录已恢复或已清理。") }
        let destination: UUID
        if let folder = record.folderID, state.folder(folder) == nil {
            guard allowInbox else { throw LayerError("原工作夹已移除。恢复后将放入暂存区。") }
            destination = Folder.inboxID
        } else {
            destination = record.folderID ?? record.id
        }
        try change("恢复" + record.label) { next in
            switch record {
            case .folder(let f):
                next.folders[f.id]?.deletedAt = nil
                next.folders[f.id]?.name = state.suggestedName(base: f.name)
            case .entry(let e):
                next.entries[e.id]?.folderID = destination
                next.entries[e.id]?.deletedAt = nil
                next.drafts[Draft.Purpose.editEntry.rawValue + e.id.uuidString]?.folderID = destination
            case .plugin(let p, _):
                guard !next.plugins(in: destination).contains(where: { $0.instanceID == p.instanceID }) else {
                    throw LayerError("此空间已经在同步使用这个插件。已保留现有位置。")
                }
                next.pluginPlacements[p.id]?.folderID = destination
                next.pluginPlacements[p.id]?.deletedAt = nil
            case .card(let c):
                next.cards[c.id]?.folderID = destination
                next.cards[c.id]?.deletedAt = nil
                next.drafts[Draft.Purpose.editCard.rawValue + c.id.uuidString]?.folderID = destination
            }
            next.folders[destination]?.modified = Date()
        }
    }
    func emptyTrash() throws { try purge(expiredBefore: nil) }
    internal func purge(expiredBefore cutoff: Date?) throws {
        let records = state.trash.filter { $0.date <= (cutoff ?? .distantFuture) }
        guard !records.isEmpty else { return }
        let was = Set(state.cards.values.compactMap { $0.image })
        try change("清理最近删除", undoable: false) { next in
            for removed in records {
                switch removed {
                case .plugin(let p, _): next.pluginPlacements[p.id] = nil
                case .card(let card): next.cards[card.id] = nil
                case .entry(let entry): next.entries[entry.id] = nil
                case .folder(let folder):
                    // An independently deleted child can still be restored to the inbox during its own 30-day period.
                    next.cards = next.cards.filter { $0.value.folderID != folder.id || $0.value.deletedAt != nil }
                    next.entries = next.entries.filter { $0.value.folderID != folder.id || $0.value.deletedAt != nil }
                    next.pluginPlacements = next.pluginPlacements.filter { $0.value.folderID != folder.id || $0.value.deletedAt != nil }
                    next.folders[folder.id] = nil
                }
            }
            let retainedInstances = Set(next.pluginPlacements.values.map(\.instanceID))
            next.pluginInstances = next.pluginInstances.filter { retainedInstances.contains($0.key) }
            next.drafts = next.drafts.filter { _, draft in
                draft.hasOwner(in: next) || !draft.hasOwner(in: state)
            }
        }
        past.removeAll()
        future.removeAll()
        try imageWords.prune(paths, state: state)
        let retained = Set(state.cards.values.compactMap(\.image))
        let released = was.subtracting(retained)
        for file in released {
            try deletePrivate(paths.url(file))
            try deletePrivate(paths.thumbnail(file))
        }
        if !released.isEmpty { try pruneTransfers(released: Set(released.map(\.hash))) }
        try? database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }
    func clearCache() throws {
        for item in try FileManager.default.contentsOfDirectory(at: paths.cache, includingPropertiesForKeys: nil) {
            try deletePrivate(item)
        }
    }
    private func deletePrivate(_ url: URL) throws {
        guard
            [paths.assets, paths.cache, paths.pending, paths.outgoing].contains(where: {
                $0.standardizedFileURL.path == url.deletingLastPathComponent().standardizedFileURL.path
            })
        else { throw LayerError("文件不在资料库内，已停止清理。") }
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    /// The live writer no longer needs the images which were retained solely for redo.
    /// This never touches a staged import or a URL which came from Finder.
    func endSession() {
        past.removeAll()
        future.removeAll()
        try? pruneOrphanImages()
        try? imageWords.prune(paths, state: state)
    }
    private func pruneOrphanImages() throws {
        let fm = FileManager.default
        let active = Set(state.cards.values.compactMap { $0.image?.resourceName })
        for url in try fm.contentsOfDirectory(at: paths.assets, includingPropertiesForKeys: nil) {
            let hash = url.deletingPathExtension().lastPathComponent
            if hash.count == 64 && hash.allSatisfy(\.isHexDigit) && ["png", "heic", "jpg"].contains(url.pathExtension)
                && !active.contains(url.lastPathComponent)
            {
                try deletePrivate(url)
                try deletePrivate(paths.cache.appendingPathComponent(hash + ".png"))
            }
        }
    }
    private func reconcile() throws -> Int {
        let fm = FileManager.default
        var count = 0
        for url in try fm.contentsOfDirectory(at: paths.pending, includingPropertiesForKeys: nil) {
            guard UUID(uuidString: url.lastPathComponent) != nil else { continue }
            try deletePrivate(url)
            count += 1
        }
        try pruneOrphanImages()
        try pruneTransfers()
        return count
    }
    private func pruneTransfers(released: Set<String> = []) throws {
        for url in try FileManager.default.contentsOfDirectory(
            at: paths.outgoing, includingPropertiesForKeys: [.creationDateKey])
        {
            let hash = url.pathExtension
            guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                hash.isEmpty || (hash.count == 64 && hash.allSatisfy(\.isHexDigit))
            else { continue }
            if released.contains(hash) {
                try deletePrivate(url)
            } else if let date = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
                date.timeIntervalSinceNow < -86400
            {
                try? deletePrivate(url)
            }
        }
    }
    func storageUsage() -> StorageSummary {
        Self.storageUsage(state: state, paths: paths)
    }

    /// Count a value snapshot so the settings window never waits for cache directory I/O.
    static func storageUsage(state: LibraryState, paths: LibraryPaths) -> StorageSummary {
        var total = StorageSummary()
        var copies: [String: Int] = [:], deleted: [String: Int] = [:]
        for c in state.cards.values {
            let trashed = state.folder(c.folderID) == nil || c.deletedAt != nil
            if let f = c.image {
                if trashed { deleted[f.hash] = f.byteCount } else { copies[f.hash] = f.byteCount }
            }
            if trashed {
                total.trash += Int64(c.body.utf8.count + c.title.utf8.count + c.comment.utf8.count)
            } else {
                total.cardCount += 1
                if c.original != nil && c.image == nil { total.referenceCount += 1 }
            }
        }
        for e in state.entries.values where e.deletedAt != nil || state.folder(e.folderID) == nil {
            total.trash += Int64(e.body.utf8.count)
        }
        total.images = copies.values.reduce(0) { $0 + Int64($1) }
        for (hash, size) in deleted where copies[hash] == nil { total.trash += Int64(size) }
        for url
            in (try? FileManager.default.contentsOfDirectory(at: paths.cache, includingPropertiesForKeys: [.fileSizeKey]))
            ?? []
        {
            total.previews += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
