import AppKit
import LayerCore

private extension ImportDestination {
    // Keep the original command when a batch is queued or retried.
    static let inboxPaste = ImportDestination(
        folderID: Folder.inboxID, viewport: nil, point: nil, sample: nil, origin: .inboxPaste)
}

extension Workspace {
    @discardableResult
    func accept(_ board: NSPasteboard, at point: CGPoint? = nil) -> Bool {
        do {
            let inputs = try Exchange.read(board)
            collect(inputs, at: point)
            return true
        } catch {
            warn(error)
            return false
        }
    }
    func collect(_ inputs: [Incoming], at point: CGPoint? = nil, destination: UUID? = nil, sample: Folder? = nil) {
        guard inputs.count <= Limits.count else {
            inform("一次最多放入 50 项，本批未保存。", error: true)
            return
        }
        let target = surface == .hidden && destination == nil ? Folder.inboxID : (destination ?? currentID)
        let route = ImportDestination(
            folderID: target, viewport: sample == nil ? visibleRegion : nil, point: point, sample: sample,
            origin: .folder(currentID)
        )
        enqueue(inputs, destination: route)
    }

    func collectInboxPaste(_ inputs: [Incoming]) {
        guard !inputs.isEmpty, inputs.count <= Limits.count else {
            inboxFeedback(inputs.isEmpty ? "剪贴板为空，未放入暂存区。" : "一次最多暂存 \(Limits.count) 项，本批未保存。", error: true)
            return
        }
        enqueue(inputs, destination: .inboxPaste)
    }

    func inboxFeedback(_ text: String, error: Bool) {
        guard let host, !host.suspended else { return }
        host.inboxReceipt.show(text, error: error)
    }

    private func enqueue(_ inputs: [Incoming], destination: ImportDestination) {
        guard !inputs.isEmpty else { return }
        guard importing == 0 else {
            queuedBatches.append((inputs, destination))
            return
        }
        let intake = Intake(paths: paths)
        let operation = UUID()
        importID = operation
        importing = inputs.count
        importDone = 0
        if !destination.isInboxPaste {
            clearNotice()
            host?.updateProgress()
        }
        let progress = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            guard let self, self.importID == operation else { return }
            self.showImportProgress = true
        }
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let prep = try intake.prepare(
                inputs, isCancelled: { Task.isCancelled },
                progress: { count in
                    Task { @MainActor [weak self] in
                        guard let self, self.importID == operation, count > self.importDone else { return }
                        self.importDone = count
                    }
                })
            return prep
        }
        importTask = Task { [weak self] in
            guard let self else { return }
            defer {
                progress.cancel()
                self.importID = nil
                if self.showImportProgress { self.showImportProgress = false }
                self.importing = 0
                self.importTask = nil
                if !destination.isInboxPaste { self.host?.updateProgress() }
                if !self.queuedBatches.isEmpty {
                    let next = self.queuedBatches.removeFirst()
                    self.enqueue(next.inputs, destination: next.destination)
                }
            }
            do {
                var prep = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
                if destination.sample != nil {
                    if !prep.failures.isEmpty || prep.cancelled > 0 {
                        prep.discard()
                        throw LayerError("示例未完整写入，原有资料未改变。")
                    }
                    if let i = prep.accepted.firstIndex(where: { $0.card.kind == .link }) {
                        prep.accepted[i].card.title = "影展排期与场地"
                    }
                }
                self.commit(prep, destination: destination)
            } catch {
                if destination.isInboxPaste {
                    self.inboxFeedback("暂存失败 \(inputs.count) 项。\(error.localizedDescription)", error: true)
                } else { self.warn(error) }
            }
        }
    }
    private func commit(_ prep: Preparation, destination: ImportDestination, forced: Bool = false) {
        let target = destination.folderID, point = destination.point, sample = destination.sample
        let firstAddition = sample == nil && target == currentID && items.isEmpty && point == nil
        do {
            let viewport = destination.isInboxPaste && target == currentID ? visibleRegion : destination.viewport
            let result = try library.insert(
                prep, into: target, allowDuplicates: forced, viewport: viewport, point: point,
                creating: sample, firstEntry: sample == nil ? nil : "试试只留一个入口")
            if !result.repaired.isEmpty {
                clearVisualCaches()
            }
            if destination.isInboxPaste {
                // Keep the user's editor, search cursor, selection, camera and
                // last-opened folder intact, including while Layer is inactive.
                if result.needsReview { saveReport(ImportReport(destination: destination, batch: result)) }
                if !result.added.isEmpty || !result.repaired.isEmpty {
                    if currentID == target { items = state.onBoard(target) }
                    revision &+= 1
                    host?.edges?.update()
                }
                let repair = result.repaired.isEmpty ? "" : " · 已修复图片副本"
                var message = "暂存区 · " + result.summary + storageDetail(result) + repair
                if result.failures.count == 1, let failure = result.failures.first {
                    // System errors can contain private paths. Keep those in the detailed report.
                    if case .file(let url, _) = failure.input, DocumentKind(url.lastPathComponent) == .photo {
                        message += "。图片不可用，请在原应用中复制图片内容后重试。"
                    } else {
                        message += "。可从菜单栏「投放详情」查看原因。"
                    }
                }
                inboxFeedback(message, error: !result.failures.isEmpty)
                return
            }
            if sample != nil {
                dismissIntroduction()
                if surface != .hidden, destination.origin == .folder(currentID) { open(target, as: surface) }
            }
            if sample == nil, target == currentID, surface == .tray, !result.added.isEmpty {
                arrivals = (Set(result.added), ProcessInfo.processInfo.systemUptime)
            }
            refresh()
            let hit = result.added.first ?? result.duplicateIDs.first
            if currentID == target, surface != .hidden, let hit {
                if sample == nil {
                    select(hit)
                    if surface == .board { ensureBoard() }
                    if firstAddition && surface == .board { fitBoard() } else if point == nil { reveal(hit) }
                }
            }
            if surface == .hidden, target == Folder.inboxID, let hit, var stored = state.folder(target)?.position {
                stored.selection = [hit]
                if !result.added.isEmpty { stored.scrollY = 0 }
                try? library.savePosition(stored, in: target)
            }
            quickCard = hit.flatMap { state.cards[$0] }
            let storage = storageDetail(result)
            if result.needsReview {
                saveReport(ImportReport(destination: destination, batch: result))
                let single = result.added.isEmpty && result.failures.isEmpty && result.duplicates.count == 1
                let duplicateText =
                    !result.repaired.isEmpty
                    ? "已修复图片副本，保留原条目" : (surface != .hidden && currentID == target ? "已有相同内容，已定位原条目" : "已有相同内容，未重复添加")
                let msg = single ? duplicateText : result.summary + storage
                inform(msg, error: !result.failures.isEmpty, action: .report)
            } else if !result.added.isEmpty {
                let to = state.folder(target)?.name ?? "暂存区"
                let message: String
                if sample != nil {
                    message = preferences.taught ? "示例已存为独立工作夹" : "示例已存好。选中卡片后按 ⌘C 复制。"
                } else if result.cancelled > 0 || !storage.isEmpty {
                    message = result.summary + storage
                } else if !preferences.taught && surface != .hidden {
                    message = "选中卡片后按 ⌘C 复制，或从取用箭头拖出。"
                } else {
                    message = result.added.count > 1 ? "已将 \(result.added.count) 项放入\(to)" : "已放入\(to)"
                }
                inform(message, action: .undo)
            } else {
                inform("已取消，未添加资料")
            }
        } catch {
            saveReport(ImportReport(destination: destination, batch: BatchResult(), pending: prep))
            if destination.isInboxPaste {
                let failed = prep.accepted.count + prep.failures.count
                inboxFeedback("暂存区 · 已收 0 项，失败 \(failed) 项。可从菜单栏「投放详情」重试。", error: true)
            } else {
                inform("未能保存。\(error.localizedDescription)", error: true, action: .report)
            }
        }
    }
    private func storageDetail(_ result: BatchResult) -> String {
        // A duplicate, repair or failed decode has no new local copy.
        var copies = 0, references = 0
        for id in result.added {
            switch state.cards[id]?.kind {
            case .image: copies += 1
            case .file: references += 1
            default: break
            }
        }
        var storage = ""
        if copies > 0 { storage += " · \(copies) 份副本" }
        if references > 0 { storage += " · \(references) 项仅引用" }
        return storage
    }
    private func saveReport(_ value: ImportReport) {
        if let report { reportHistory.append(report) }
        // Keep recent optional reviews bounded. A failed write may be the only copy of
        // a paste, so a report with pending data must never be evicted.
        while reportHistory.count >= Limits.history,
            let i = reportHistory.firstIndex(where: { $0.pending == nil })
        {
            reportHistory.remove(at: i).batch.duplicates.forEach { $0.discard() }
        }
        report = value
    }
    func releaseReports() {
        for item in reportHistory + [report].compactMap({ $0 }) {
            item.batch.duplicates.forEach { $0.discard() }
            item.pending?.discard()
        }
        report = nil
        reportHistory.removeAll()
        queuedBatches.removeAll()
    }
    func dismissReport() {
        guard let report else { return }
        report.pending?.discard()
        report.batch.duplicates.forEach { $0.discard() }
        self.report = reportHistory.popLast()
        if self.report == nil && page == .report { back() }
    }
    func retry() {
        guard let issue = report else { return }
        if let pending = issue.pending {
            report = reportHistory.popLast()
            if page == .report { back() }
            commit(pending, destination: issue.destination)
        } else {
            let failures = issue.batch.failures.map(\.input)
            report?.batch.failures.removeAll()
            if issue.batch.duplicates.isEmpty { dismissReport() }
            enqueue(failures, destination: issue.destination)
        }
    }
    func forceDuplicates() {
        guard let issue = report else { return }
        var prep = Preparation()
        prep.accepted = issue.batch.duplicates
        report?.batch.duplicates = []
        report?.batch.duplicateIDs = []
        if issue.batch.failures.isEmpty { dismissReport() }
        commit(prep, destination: issue.destination, forced: true)
    }
    func referenceInstead(_ failure: InputIssue) {
        guard let issue = report, case .file(let url, _) = failure.input else { return }
        report?.batch.failures.removeAll { $0.id == failure.id }
        if report?.batch.needsReview == false { dismissReport() }
        enqueue([.file(url, referenceOnly: true)], destination: issue.destination)
    }
    func addFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "放入"
        panel.message = "添加到「\(current.name)」。PNG、JPEG、HEIC/HEIF 默认保存副本，其他文件仅引用原件。"
        host?.runPanel(panel) { [weak self] in self?.collect(panel.urls.map { .file($0) }) }
    }
    func checkOriginals() {
        checkTask?.cancel()
        let cards = items.filter { $0.kind == .file }
        let known = Set(cards.map(\.id))
        offline.formIntersection(known)
        guard !cards.isEmpty else { return }
        checkTask = Task { [weak self] in
            let task = Task.detached(priority: .utility) { () -> (Set<UUID>, [UUID: Original]) in
                var lost = Set<UUID>(), updated = [UUID: Original]()
                for card in cards {
                    if Task.isCancelled { break }
                    if let lease = References.resolve(card.original) {
                        let details = try? References.regular(lease.url)
                        if lease.stale || lease.url.lastPathComponent != card.original?.name
                            || (details?.contentModificationDate != nil
                                && details?.contentModificationDate != card.original?.modified)
                            || details?.fileSize.map({ Int64($0) }) != card.original?.size
                        {
                            updated[card.id] = try? References.make(lease.url)
                        } else if var original = card.original, original.pixels == nil,
                            card.documentKind == .photo, let pixels = Media.pixelSize(lease.url)
                        {
                            original.pixels = pixels
                            updated[card.id] = original
                        }
                        withExtendedLifetime(lease) {}
                    } else {
                        lost.insert(card.id)
                    }
                }
                return (lost, updated)
            }
            let (lost, metadata) = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            if self.offline != lost { self.offline = lost }
            // The live editor may still have a pending autosave with the old
            // title and revision. Recheck its file once editing has ended.
            var updated = metadata
            if let editor = self.editor, editor.purpose == .editCard { updated[editor.id] = nil }
            guard !updated.isEmpty else { return }
            do {
                try self.library.refreshReferences(updated, matching: cards)
                self.items = self.state.onBoard(self.currentID)
                self.revision &+= 1
            } catch { self.warn(error) }
        }
    }
    func reconnect(_ id: UUID) {
        guard let card = state.cards[id] else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "重新定位"
        panel.message = "选择「\(card.filename)」的原件"
        host?.runPanel(panel) { [weak self] in
            guard let self, let url = panel.url else { return }
            do {
                let replacement = try References.make(url)
                if replacement.identity == nil || replacement.identity != card.original?.identity {
                    guard
                        self.host?.confirm(
                            "改为引用「\(replacement.name)」？",
                            detail: "无法确认它与原来的「\(card.filename)」是同一份文件。只修改 Layer 的引用，不改动磁盘上的文件。", action: "替换引用") == true
                    else { return }
                }
                try self.library.relink(id, to: replacement)
                self.refresh()
                self.inform("已重新定位原件", action: .undo)
            } catch { self.warn(error) }
        }
    }
    func openItem(_ card: Card, inFinder: Bool = false) {
        switch card.kind {
        case .image, .quote, .note: look(card.id)
        case .link:
            guard let url = Addresses.web(card.body), NSWorkspace.shared.open(url) else {
                inform("无法打开网址，请复制后重试。", error: true)
                return
            }
            finishLesson()
        case .file:
            guard let lease = References.resolve(card.original) else {
                offline.insert(card.id)
                inform("原件暂不可用，文件名已保留", error: true, action: .relink(card.id))
                return
            }
            if inFinder {
                NSWorkspace.shared.activateFileViewerSelecting([lease.url])
            } else {
                NSWorkspace.shared.open(lease.url, configuration: .init()) { [weak self, lease] _, error in
                    withExtendedLifetime(lease) {}
                    if let error { Task { @MainActor in self?.warn(error) } }
                }
            }
            finishLesson()
        }
    }
    func copy(_ cards: [Card]) {
        guard !cards.isEmpty else { return }
        if cards.contains(where: { $0.kind.isAttachment }) && cards.contains(where: { !$0.kind.isAttachment }) {
            makeChecklist(cards)
            return
        }
        deliverCopy(cards, to: .general)
    }

    /// The multi-select tray already shows the chosen items. Copy its exact
    /// selection, including mixed payloads, without opening a second tray.
    func deliverCopy(_ cards: [Card], to board: NSPasteboard) {
        guard !cards.isEmpty else { return }
        do {
            try Exchange.send(cards, paths: paths, to: board)
            rememberTransfer(cards[0].folderID)
            finishLesson()
            let single = state.entries[cards[0].id] == nil ? cards[0].kind.label : "续记"
            let format = cards.count == 1 ? single : (cards[0].kind.isAttachment ? "文件" : "纯文本")
            if page == .checklist {
                inform(cards.count == 1 ? "已复制" + single : "已复制 \(cards.count) 项", seconds: 1.45)
            } else {
                inform("已复制 \(cards.count) 项 · \(format)")
            }
        } catch {
            checkOriginals()
            warn(error)
        }
    }
    func copyChecklist(to board: NSPasteboard? = nil) {
        guard page == .checklist else { return }
        let values = takeoutSubset(inChecklist)
        guard !values.isEmpty else { return }
        do {
            try Exchange.copyString(TransferSelection(values).fullList, to: takeoutDestination(board))
            rememberTransfer(values[0].folderID)
            finishLesson()
            inform("已复制 \(values.count) 项清单")
        } catch { warn(error) }
    }
    func sampleFolder() {
        guard importing == 0 else { return }
        guard let poster = Bundle.main.url(forResource: "Tide", withExtension: "png"),
            let manual = Bundle.main.url(forResource: "Guide", withExtension: "pdf")
        else {
            inform("找不到随附的示例资料，请使用完整的 Layer.app。", error: true)
            return
        }
        do {
            let resources = home.root.appendingPathComponent("Examples", isDirectory: true)
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            let cover = resources.appendingPathComponent("海面余晖.png"), pdf = resources.appendingPathComponent("放映手册.pdf")
            if !FileManager.default.fileExists(atPath: cover.path) {
                try FileManager.default.copyItem(at: poster, to: cover)
            }
            if !FileManager.default.fileExists(atPath: pdf.path) { try FileManager.default.copyItem(at: manual, to: pdf) }
            let folder = Folder(name: state.suggestedName(base: "潮汐影展"))
            collect(
                [
                    .file(cover), .text("把「今晚场次」放到首屏。"),
                    .web("https://tide.example", title: "影展排期与场地"), .file(pdf)
                ], destination: folder.id, sample: folder)
        } catch { warn(error) }
    }
}
