import AppKit
import LayerCore

extension Workspace {
    var historyKey: String { "layer.folders." + paths.root.lastPathComponent }
    var orderedFolders: [Folder] { history.ordered(state) }

    func loadHistory() {
        var saved =
            defaults.data(forKey: historyKey).flatMap {
                try? JSONDecoder().decode(FolderHistory.self, from: $0)
            } ?? FolderHistory()
        saved.prune(state)
        history = saved
        lastDragFolder = nil
    }
    var previousFolder: Folder? {
        guard let id = history.recent.first, let folder = state.folder(id), !folder.archived else { return nil }
        return folder
    }
    var resumeFolder: Folder? { current.isInbox ? previousFolder : nil }
    func resumeWork() {
        guard let folder = previousFolder else { return }
        let keepTray = preferences.openTrayFirst == true && surface != .board
        let tray = keepTray || lastDragFolder == folder.id || !folder.position.onBoard
        open(folder.id, as: tray ? .tray : .board, restoring: folder.position)
        if tray, folder.position.onBoard, let id = activeCard?.id { reveal(id) }
    }
    func rememberTransfer(_ id: UUID, dragged: Bool = false) {
        guard let folder = state.folder(id), !folder.archived, !folder.isInbox else { return }
        history.use(folder)
        lastDragFolder = dragged ? folder.id : nil
    }
    func showOrganizer() {
        guard current.isInbox else { return }
        organizingIDs = selection
        inboxFilter = nil
        push(.organize)
    }
    func saveAsFolder(_ cards: [Card]) {
        guard !cards.isEmpty else { return }
        chosen = cards.map(\.id)
        formName = state.suggestedName()
        push(.folderForm(.save))
    }
    func move(_ cards: [Card], directlyTo folder: Folder) {
        guard !cards.isEmpty, let target = state.folder(folder.id), !target.archived, target.id != currentID else { return }
        chosen = cards.map(\.id)
        move(to: target)
    }

    // Temporary panels leave the user's default surface and their canvas viewport intact.
    func dockTransfer(activate: Bool) {
        guard surface == .board, let page, page == .checklist || page == .search else { return }
        host?.finishPanelEditing()
        transferFromBoard = page
        surface = .tray
        host?.showMain(.tray, on: host?.activeScreen, activate: activate)
    }
    /// The destination should be reachable even if a large Quick View was
    /// open above the list. Dismiss the child without taking back key focus.
    func yieldToDestination() {
        guard keepsTrayOpen && !pinned else { return }
        if previewID != nil {
            host?.dismissQuickView()
            previewSequence = []
            pages.removeLast()
        }
        dockTransfer(activate: false)
    }
    func restoreTransferBoard() {
        transferFromBoard = nil
        surface = .board
        host?.showMain(.board, on: host?.activeScreen)
    }

    /// Keep temporary marks independent from the selection on the canvas.
    var takeoutRows: [Card] {
        let groups = TransferSelection(inChecklist)
        return groups.text + groups.attachments
    }

    func chooseTakeout(_ id: UUID, flags: NSEvent.ModifierFlags) {
        let ids = takeoutRows.map(\.id)
        guard page == .checklist, let end = ids.firstIndex(of: id) else { return }
        clearNotice()
        var marks = takeoutSelection ?? []
        if flags.contains(.shift), let anchor = takeoutAnchor, let start = ids.firstIndex(of: anchor) {
            let range = Set(ids[min(start, end)...max(start, end)])
            marks = flags.contains(.command) ? marks.union(range) : range
        } else {
            if !marks.insert(id).inserted { marks.remove(id) }
            takeoutAnchor = id
        }
        takeoutSelection = marks
    }

    func selectTakeoutAll() {
        guard page == .checklist else { return }
        clearNotice()
        let ids = takeoutRows.map(\.id)
        takeoutSelection = Set(ids)
        takeoutAnchor = ids.first
    }

    func excludeTakeout(_ id: UUID) {
        guard page == .checklist else { return }
        takeoutSelection?.remove(id)
        if takeoutAnchor == id { takeoutAnchor = nil }
        if workflowHover == id { workflowHover = nil }
        chosen.removeAll { $0 == id }
        clearNotice()
    }

    /// Apply the same selection to a section or the text checklist, preserving its order.
    func takeoutSubset(_ cards: [Card]) -> [Card] {
        guard let marks = takeoutSelection else { return cards }
        return cards.filter { marks.contains($0.id) }
    }

    /// A marked row carries all marked rows; an unmarked row is an explicit single-item action.
    func takeoutItems(_ source: [Card]? = nil) -> [Card] {
        guard page == .checklist else { return [] }
        let rows = takeoutRows
        if let source {
            let ids = Set(source.map(\.id))
            guard let first = ids.first, ids.isSubset(of: Set(rows.map(\.id))) else { return [] }
            if ids.count > 1 { return takeoutSubset(rows.filter { ids.contains($0.id) }) }
            if takeoutSelection?.contains(first) != true { return rows.filter { $0.id == first } }
        }
        if takeoutSelection != nil { return takeoutSubset(rows) }
        if let hovered = rows.first(where: { $0.id == workflowHover }) { return [hovered] }
        return rows
    }

    func takeoutDestination(_ board: NSPasteboard?) -> NSPasteboard {
        #if DEBUG || LAYER_QA
        if let takeoutTestBoard { return board ?? takeoutTestBoard }
        #endif
        return board ?? .general
    }

    func copyTakeout(_ source: [Card]? = nil, to board: NSPasteboard? = nil) {
        let cards = takeoutItems(source)
        guard !cards.isEmpty else { return }
        deliverCopy(cards, to: takeoutDestination(board))
    }

    var canCopySearchResult: Bool {
        page == .search && !search.busy && search.results.indices.contains(search.focus)
            && search.results[search.focus].category != .folder
    }

    func copySearchResult(_ id: UUID? = nil, to board: NSPasteboard = .general) {
        guard page == .search, !search.busy, !search.word.stripped.isEmpty else { return }
        let resultID: UUID
        if let id {
            guard search.results.contains(where: { $0.id == id }) else { return }
            resultID = id
        } else {
            guard canCopySearchResult else { return }
            resultID = search.results[search.focus].id
        }
        guard let item = previewContent(resultID) else { return }
        do {
            try Exchange.send([item], paths: paths, to: board)
            takingSearchResult = true
            rememberTransfer(item.folderID)
            finishLesson()
            inform("已复制" + (state.entries[item.id] == nil ? item.kind.label : "续记"))
        } catch { warn(error) }
    }

    func setLinks(_ ids: [UUID]) {
        guard var draft = editor, draft.purpose == .addEntry || draft.purpose == .editEntry else { return }
        var seen = Set<UUID>()
        draft.cardIDs = ids.filter { seen.insert($0).inserted }
        draft.modified = Date()
        editor = draft
        formError = nil
        saveDraft()
    }

    func writeAbout(_ cards: [Card]) {
        startEdit(.addEntry)
        guard page == .draft, let draft = editor, draft.purpose == .addEntry else { return }
        setLinks((draft.cardIDs ?? []) + cards.map(\.id))
    }
    func viewLinks(_ id: UUID) {
        guard let links = LinkedTakeout(id, in: state) else { return }
        if page == .timeline { foundEntry = id }
        // Seed candidates only on a fresh visit. When the tray closes, SwiftUI
        // recreates the page and chosen contains exactly the remaining tray IDs.
        chosen = links.rows.filter(\.isDefault).map(\.id)
        push(.linked(id))
    }

    /// Check the requested cards again without changing the visible folder,
    /// preview sequence or canvas selection. Return any newly offline IDs.
    func takeLinkedCards(_ links: LinkedTakeout, selection: Set<UUID>, checks: [UUID: Bool]) async -> Set<UUID> {
        guard page == .linked(links.entryID), !selection.isEmpty else { return [] }
        let source = paths
        let changed = "关联资料已变化，未放入托盘。请核对后重试。"
        guard let requested = links.confirmed(selection, checks: checks, in: state) else {
            inform(changed, error: true)
            return []
        }
        var fresh: [UUID: Bool] = [:]
        for card in requested where card.kind.isAttachment {
            guard !Task.isCancelled else { return [] }
            fresh[card.id] = await LinkedTakeout.check(card, paths: source)
        }
        guard !Task.isCancelled, page == .linked(links.entryID), source == paths else { return [] }
        guard let cards = links.confirmed(selection, checks: fresh, in: state) else {
            let lost = selection.subtracting(links.available(fresh))
            inform(lost.isEmpty ? changed : "所选中有 \(lost.count) 项已离线，未放入托盘。请核对后重试。", error: true)
            return lost
        }
        makeChecklist(cards)
        return []
    }
}
