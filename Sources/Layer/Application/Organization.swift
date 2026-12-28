import AppKit
import LayerCore

extension Workspace {
    func folderForm(_ operation: FolderOperation) {
        switch operation {
        case .new:
            formName = state.suggestedName()
            chosen = []
        case .save:
            formName = state.suggestedName()
            chosen = listForSave.map(\.id)
        case .rename:
            formName = current.name
            chosen = []
        }
        push(.folderForm(operation))
    }
    func submitFolder(_ operation: FolderOperation) {
        do {
            if operation == .rename {
                try library.rename(currentID, to: formName)
                clearPages()
                refresh()
                inform("已更改工作夹名称", action: .undo)
            } else {
                let origin = currentID
                let previous = surface
                saveView()
                let id = try library.createFolder(formName, moving: operation == .save ? chosen : [], from: origin)
                clearPages()
                open(id, as: previous)
                refresh()
                inform("已存为「\(current.name)」", action: .undo)
            }
        } catch { formError = error.localizedDescription }
    }
    func moveForm(_ cards: [Card]) {
        guard !cards.isEmpty else { return }
        chosen = cards.map(\.id)
        push(.move)
    }
    func move(to folder: Folder) {
        do {
            try library.move(chosen, from: currentID, to: folder.id)
            history.use(folder)
            clearPages()
            refresh()
            inform("已将 \(chosen.count) 项移至「\(folder.name)」", action: .undo)
        } catch {
            if page == .move { formError = error.localizedDescription } else { warn(error) }
        }
    }
    func archive(_ id: UUID, _ archive: Bool) {
        do {
            try library.archive(id, archived: archive)
            if archive && id == currentID && surface != .hidden { open(Folder.inboxID, as: surface) }
            refresh()
            inform(archive ? "已归档，可在「已归档」中找回" : "已取消归档", action: .undo)
        } catch { warn(error) }
    }
    func chooseCover(_ card: Card?) {
        modify({ try library.cover(currentID, cardID: card?.id) }, success: "已更换工作夹封面", undo: true)
    }
    func askRemoval(_ request: Removal) {
        removal = request
        switch request {
        case .items(let ids):
            guard !ids.isEmpty else { return }
            if !preferences.firstDelete && ids.count == 1 {
                removeConfirmed()
                return
            }
        case .entry:
            if !preferences.firstDelete {
                removeConfirmed()
                return
            }
        default: break
        }
        push(.confirmRemoval)
    }
    func removeConfirmed() {
        guard let removal else { return }
        do {
            var goHome = false, undoable = true
            let message: String
            switch removal {
            case .items(let ids):
                try library.removeCards(ids)
                message = "\(ids.count) 项已移到最近删除"
            case .entry(let id):
                try library.removeEntry(id)
                message = "续记已移到最近删除"
            case .folder(let id):
                try library.removeFolder(id)
                goHome = id == currentID
                message = "工作夹已移到最近删除"
            case .emptyTrash:
                try library.emptyTrash()
                clearVisualCaches()
                undoable = false
                message = "已清空最近删除"
            }
            preferences.firstDelete = false
            if page == .confirmRemoval { back() }
            if case .preview = page { back() }
            self.removal = nil
            if goHome && surface != .hidden { open(Folder.inboxID, as: surface) }
            refresh()
            inform(message, action: undoable ? .undo : nil)
        } catch {
            formError = error.localizedDescription
            warn(error)
        }
    }
    func restore(_ record: Removed) {
        do {
            try library.restore(record, allowInbox: true)
            refresh()
            inform("已恢复「\(record.title.layerTitle.prefix(30))」", action: .undo)
        } catch { warn(error) }
    }
    func startEdit(_ purpose: Draft.Purpose, for target: UUID? = nil) {
        if editor != nil {
            saveDraft()
            guard editorError == nil else { return }
        }
        var draft = Draft(id: target ?? currentID, folderID: currentID, purpose: purpose)
        if let cached = state.drafts[draft.key] {
            draft = cached
        } else {
            switch purpose {
            case .addNote, .addEntry: break
            case .editCard:
                guard let card = state.cards[draft.id], card.deletedAt == nil else { return }
                draft.title = card.title
                draft.body = card.body
                draft.source = card.source ?? ""
                draft.comment = card.comment
                draft.basedOn = card.modified
            case .editEntry:
                guard let entry = state.entries[draft.id], entry.deletedAt == nil else { return }
                draft.body = entry.body
                draft.cardIDs = entry.cardIDs
                draft.basedOn = entry.modified
            }
        }
        editor = draft
        capturedDraft = draft
        editorError = nil
        noteMode = .write
        noteDetails = false
        push(.draft)
    }
    func edit(_ path: WritableKeyPath<Draft, String>, _ value: String) {
        guard var draft = editor, draft[keyPath: path] != value else { return }
        draft[keyPath: path] = value
        draft.modified = Date()
        editor = draft
        editorError = nil
        formError = nil
        editorTimer?.cancel()
        let t = DispatchWorkItem { [weak self] in self?.saveDraft() }
        editorTimer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: t)
    }
    func saveDraft() {
        editorTimer?.cancel()
        guard let editor, editor != capturedDraft else { return }
        do {
            try library.saveDraft(editor)
            capturedDraft = editor
            editorError = nil
            revision &+= 1
        } catch { editorError = "草稿未保存。\(error.localizedDescription)" }
    }
    func discardEditor() {
        guard let editor else { return }
        do {
            editorTimer?.cancel()
            try library.discardDraft(editor)
            self.editor = nil
            editorError = nil
            capturedDraft = nil
            back()
            refresh()
        } catch { editorError = error.localizedDescription }
    }
    func submitEditor() {
        host?.finishPanelEditing()
        guard let draft = editor else { return }
        saveDraft()
        guard editorError == nil else { return }
        do {
            let firstNote = draft.purpose == .addNote && items.isEmpty && surface == .board
            let id = try library.submit(draft, viewport: visibleRegion)
            self.editor = nil
            capturedDraft = nil
            editorError = nil
            back()
            refresh()
            if draft.purpose == .addEntry || draft.purpose == .editEntry {
                foundEntry = id
                if page != .timeline { push(.timeline) }
                inform("续记已保存", action: .undo)
            } else {
                select(id)
                if firstNote { fitBoard() } else { reveal(id) }
                inform(draft.purpose == .addNote ? "便笺已保存" : "更改已保存", action: .undo)
            }
        } catch { formError = error.localizedDescription }
    }
    func beginSearch() {
        if page != .search { push(.search) }
        query()
    }
    func setSearchScope(_ scope: SearchScope) {
        guard scope != search.scope else { return }
        search.scope = scope
        search.results = []
        query()
    }
    func query(more: Bool = false, refreshingImages: Bool = false) {
        indexing?.cancel()
        let preserveFocus = refreshingImages && !search.busy && search.results.indices.contains(search.focus)
            ? search.results[search.focus].id : nil
        if !refreshingImages {
            search.openAfterSearch = false
            search.pendingFocus = nil
        }
        search.hasMore = false
        if !more && !refreshingImages {
            search.count = 120
            search.position = 0
            search.focus = 0
        }
        let data = search, index = library.index, origin = currentID
        let words = preferences.imageText == true ? library.imageWords : nil
        if data.word.stripped.isEmpty {
            search.results = []
            search.busy = false
            return
        }
        search.busy = true
        indexing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) {
                index.find(
                    data.word, current: origin, scope: data.scope, filter: data.filter, includeArchived: data.archived,
                    limit: data.count + 1, imageIndex: words)
            }
            let result = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.search.results = Array(result.prefix(data.count))
            self.search.hasMore = result.count > data.count
            let kept = preserveFocus.flatMap { id in self.search.results.firstIndex { $0.id == id } }
            let focus = self.search.pendingFocus ?? kept ?? self.search.focus
            self.search.pendingFocus = nil
            self.search.focus = min(focus, max(0, self.search.results.count - 1))
            self.search.busy = false
            if !more && !refreshingImages { self.searchScroll?.contentView.scroll(to: .zero) }
            if self.search.openAfterSearch {
                self.search.openAfterSearch = false
                self.openFocusedResult()
            }
        }
    }
    func stepSearch(_ delta: Int) {
        // The visible rows still belong to the previous query during debounce.
        if search.busy {
            search.pendingFocus = min(max(0, (search.pendingFocus ?? search.focus) + delta), search.count - 1)
        } else {
            search.focus = min(max(0, search.focus + delta), max(0, search.results.count - 1))
        }
    }
    // A fast Return belongs to the current query. Changing the query or leaving
    // search cancels it so that an earlier result can never open under the user.
    func previewResult(_ id: UUID? = nil) {
        guard page == .search, !search.busy else { return }
        let hits = search.results
        guard let focus = id ?? (hits.indices.contains(search.focus) ? hits[search.focus].id : nil),
            hits.contains(where: { $0.id == focus })
        else { return }
        if let entry = state.entries[focus] {
            lookEntry(entry, sequence: hits.compactMap { state.entries[$0.id]?.id })
        } else if state.cards[focus] != nil {
            look(focus, in: hits.compactMap { state.cards[$0.id]?.id })
        } else if let cover = state.cover(focus) {
            look(cover.id, in: state.list(focus).map(\.id))
        }
    }
    func openFocusedResult() {
        guard page == .search, !search.word.stripped.isEmpty else { return }
        if search.busy {
            search.openAfterSearch = true
            return
        }
        if search.results.indices.contains(search.focus) { selectResult(search.results[search.focus]) }
    }
    func selectResult(_ hit: SearchResult) {
        guard page == .search, !search.busy, search.results.contains(hit) else { return }
        guard state.folder(hit.folderID) != nil else {
            query()
            return
        }
        let origin = Location(id: currentID, view: position)
        returnToSearch = origin
        open(hit.folderID, forSearch: true)
        if hit.category == .entry {
            foundEntry = hit.id
            push(.timeline)
        } else if hit.category != .folder {
            select(hit.id, single: true)
            reveal(hit.id)
            if surface == .board, stacks.isFolded(hit.id), let card = state.cards[hit.id] {
                inform("仅选中「\(card.title)」 · 所在叠共 \(stacks.members(hit.id).count) 项")
            }
        }
    }
    func resumeSearch() {
        guard let old = returnToSearch else { return }
        returnToSearch = nil
        open(state.folder(old.id) == nil ? Folder.inboxID : old.id, restoring: old.view, forSearch: true)
        push(.search)
        query(more: true)
    }
    func makeChecklist(_ cards: [Card]) {
        guard !cards.isEmpty else { return }
        takeoutSelection = nil
        takeoutAnchor = nil
        chosen = cards.map(\.id)
        push(.checklist)
        dockTransfer(activate: true)
    }
    var inChecklist: [Card] { chosen.compactMap { state.activeCard($0) } }

    func zoom(_ factor: Double) {
        magnifyStudio(factor, at: CGPoint(x: boardSize.width / 2, y: boardSize.height / 2), gesture: false)
    }
    func fitBoard() {
        camera = BoardLayout.fit(boardPositions, in: boardSize)
        saveSoon()
    }
    func arrange(_ action: LayoutAction) {
        let work = stacks.visible(selection.isEmpty ? items : selected)
        var changes: [UUID: Placement] = [:]
        let zOrder = items.sorted { ($0.placement?.z ?? 0) < ($1.placement?.z ?? 0) }
        let frames = Dictionary(uniqueKeysWithValues: work.compactMap { card in card.placement.map { (card.id, $0) } })
        switch action {
        case .grid:
            changes = BoardLayout.initial(spread, size: boardSize)
        case .front, .back:
            guard !selection.isEmpty else { return }
            let a = zOrder.filter { selection.contains($0.id) }
            let b = zOrder.filter { !selection.contains($0.id) }
            for (n, card) in (action == .front ? b + a : a + b).enumerated() {
                if var p = card.placement {
                    p.z = n
                    changes[card.id] = p
                }
            }
        case .distributeX, .distributeY: changes = BoardLayout.distributed(frames, horizontal: action == .distributeX)
        case .up, .down, .left, .right:
            guard !selection.isEmpty else { return }
            changes = frames.mapValues {
                $0.offset(
                    action == .left ? -10 : action == .right ? 10 : 0,
                    action == .up ? -10 : action == .down ? 10 : 0)
            }
        case .wider, .narrower:
            for card in work {
                if var p = card.placement {
                    p.width = max(160, min(720, p.width + (action == .wider ? 24 : -24)))
                    p.height = BoardLayout.height(for: card, width: p.width)
                    changes[card.id] = p
                }
            }
        }
        if action != .front && action != .back { changes = stacks.placingCovers(changes, among: items) }
        modify({ try library.place(changes, in: currentID, name: action.rawValue) })
        if action == .grid { fitBoard() }
    }
}

enum LayoutAction: String, CaseIterable {
    case front = "移到最前面", back = "移到最后面", distributeX = "横向等距排列", distributeY = "纵向等距排列"
    case left = "向左移动", right = "向右移动", up = "向上移动", down = "向下移动"
    case wider = "增大卡片", narrower = "缩小卡片", grid = "重新排列全部"
}
