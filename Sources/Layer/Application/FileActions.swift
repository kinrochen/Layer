import AppKit
import LayerCore
import SwiftUI

extension AppDelegate {
    func runPanel(_ panel: NSOpenPanel, action: () -> Void) {
        guard !model.enteringSheet else { return }
        model.enteringSheet = true
        edges?.update()
        NSApp.activate()
        panel.level = .modalPanel
        let decision = panel.runModal()
        model.enteringSheet = false
        edges?.update()
        if decision == .OK, !suspended { action() }
    }
    func directory(message: String, prompt: String, create: Bool = true, action: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = prompt
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = create
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        runPanel(panel) { if let url = panel.url { action(url) } }
    }
    func confirm(_ title: String, detail: String, action: String) -> Bool {
        let old = model?.enteringSheet ?? false
        model?.enteringSheet = true
        defer { model?.enteringSheet = old }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: action)
        alert.window.level = .modalPanel
        return alert.runModal() == .alertSecondButtonReturn
    }
    func showProblem(_ error: Error) {
        let old = model?.enteringSheet ?? false
        model?.enteringSheet = true
        defer { model?.enteringSheet = old }
        let alert = NSAlert()
        alert.messageText = "无法完成操作"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "知道了")
        alert.window.level = .modalPanel
        alert.runModal()
    }
    func recoverLaunch(home: LibraryHome, problem: Error) throws -> Library? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "未打开资料库"
        alert.informativeText = problem.localizedDescription + "\n原有资料不会被覆盖。"
        alert.addButton(withTitle: "退出")
        alert.addButton(withTitle: "从备份恢复…")
        let others = home.available.filter { $0.id != home.currentID }
        if !others.isEmpty { alert.addButton(withTitle: "打开其他资料库…") }
        NSApp.activate()
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            let panel = NSOpenPanel()
            panel.message = "选择完整的 Layer 备份文件夹，资料会还原到一个独立的新库。"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let source = panel.url else { return nil }
            let id = try Portable.restore(source, home: home)
            let db = try Library(paths: home.paths(for: id))
            try home.select(id)
            return db
        case .alertThirdButtonReturn:
            let pick = NSAlert()
            let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 290, height: 30), pullsDown: false)
            menu.addItems(withTitles: others.map { $0.date.exact + " · " + String($0.id.uuidString.prefix(6)) })
            pick.messageText = "选择资料库"
            pick.accessoryView = menu
            pick.addButton(withTitle: "打开")
            pick.addButton(withTitle: "取消")
            guard pick.runModal() == .alertFirstButtonReturn else { return nil }
            let id = others[menu.indexOfSelectedItem].id
            let db = try Library(paths: home.paths(for: id))
            try home.select(id)
            return db
        default: return nil
        }
    }
}

extension Workspace {
    func export(_ cards: [Card]) {
        guard !cards.isEmpty, busyMessage == nil, !enteringSheet, let host, !host.suspended else { return }
        let root = paths, name = current.name
        do {
            let draft = try ExternalExport.Draft(cards, paths: root)
            guard let choice = host.chooseExport(draft), busyMessage == nil else { return }
            switch choice {
            case .external(let preview):
                let message = "对外导出 · \(preview.summary)\n将按预览新建「\(ExternalExport.folderName)」文件夹，重名时自动加序号。"
                host.directory(message: message, prompt: "按预览导出") { [weak self] folder in
                    self?.output("正在对外导出…", at: folder) { try Portable.export(preview, into: folder) }
                }
            case .personal:
                let message = "个人留存 · \(cards.count) 项资料的 Markdown、图片和缺失引用清单。\n包含工作夹名、全部来源和备注。\n\(Portable.omissions)"
                host.directory(message: message, prompt: "导出个人副本") { [weak self] folder in
                    self?.output("正在导出…", at: folder) { try Portable.export(cards, title: name, paths: root, into: folder) }
                }
            }
        } catch {
            host.showProblem(error)
        }
    }
    func backup() {
        guard busyMessage == nil, importing == 0 else { return }
        flush()
        host?.directory(message: "备份所有未删除的资料、工作台布局与已提交的续记。\n\(Portable.omissions)", prompt: "备份到此处") { [weak self] folder in
            guard let self else { return }
            let root = self.paths, data = self.state
            self.output("正在备份资料库…", at: folder) { try Portable.backup(data, paths: root, into: folder) }
        }
    }
    func savePending(_ pending: Preparation) {
        guard busyMessage == nil else { return }
        host?.directory(message: "把尚未写入的文字和图片另存到可信位置。引用文件仅列出名称。", prompt: "另存") { [weak self] folder in
            self?.output("正在另存…", at: folder) {
                let dir = folder.appendingPathComponent("Layer 未保存的资料 " + UUID().uuidString.prefix(8), isDirectory: true)
                let stage = folder.appendingPathComponent(".Layer-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
                defer {
                    if FileManager.default.fileExists(atPath: stage.path) { try? FileManager.default.removeItem(at: stage) }
                }
                try Portable.checklist(pending.accepted.map(\.card)).write(
                    to: stage.appendingPathComponent("资料.txt"), atomically: true, encoding: .utf8)
                for (n, input) in pending.accepted.enumerated() {
                    try Task.checkCancellation()
                    if let tmp = input.temporary, let image = input.card.image {
                        try FileManager.default.copyItem(
                            at: tmp, to: stage.appendingPathComponent("图片 \(n+1).\(image.format)"))
                    }
                }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: stage, to: dir)
                return dir
            }
        }
    }
    nonisolated private static func runTransfer<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) { try work() }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
    private func output(_ message: String, at folder: URL, work: @escaping @Sendable () throws -> URL) {
        busyMessage = message
        statusInfo = nil
        let lease = FileLease(folder)
        fileOperation = Task { [weak self] in
            defer {
                self?.busyMessage = nil
                self?.fileOperation = nil
                withExtendedLifetime(lease) {}
            }
            do {
                let output = try await Self.runTransfer(work)
                guard let self, self.host?.suspended == false else { return }
                self.statusInfo = "已保存到「\(output.lastPathComponent)」"
                if self.host?.showingSettings != true { self.inform("已导出 \(output.lastPathComponent)") }
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch is CancellationError {
                self?.statusInfo = "已取消，未生成新的文件。"
            } catch {
                guard let self, self.host?.suspended == false else { return }
                self.statusInfo = "未保存。\(error.localizedDescription)"
                self.host?.showProblem(error)
            }
        }
    }
    func restoreBackup() {
        guard busyMessage == nil, importing == 0 else { return }
        host?.directory(message: "选择完整的 Layer 备份文件夹。将先校验清单和图片，再恢复到新资料库。", prompt: "校验备份", create: false) {
            [weak self] folder in
            guard let self else { return }
            let lease = FileLease(folder)
            let home = self.home
            self.busyMessage = "正在校验备份…"
            self.statusInfo = nil
            self.fileOperation = Task {
                defer {
                    self.busyMessage = nil
                    self.fileOperation = nil
                    withExtendedLifetime(lease) {}
                }
                do {
                    let review = try await Self.runTransfer { try Portable.review(folder) }
                    let counts = review.counts
                    guard !Task.isCancelled, self.host?.suspended == false else { return }
                    guard
                        self.host?.confirm(
                            "恢复到新资料库？", detail: counts.summary + "。\n引用文件需要重新定位。当前资料库仍会保留，可随时切换回来。", action: "恢复并切换")
                            == true
                    else { return }
                    self.busyMessage = "正在恢复到新资料库…"
                    let next = try await Self.runTransfer { try Portable.restore(folder, home: home, reviewed: review) }
                    guard !Task.isCancelled, self.host?.suspended == false else { return }
                    try self.changeLibrary(to: next)
                    self.statusInfo = "已恢复 \(counts.summary)。引用文件请重新定位。"
                } catch is CancellationError {
                    self.statusInfo = "已取消，当前资料库未改变。"
                } catch {
                    guard self.host?.suspended == false else { return }
                    self.statusInfo = "无法导入，现有资料未改变。\(error.localizedDescription)"
                    self.host?.showProblem(LayerError(self.statusInfo!))
                }
            }
        }
    }
    func switchLibrary(_ id: UUID) {
        guard busyMessage == nil, importing == 0, home.currentID != id else { return }
        guard host?.confirm("切换资料库？", detail: "当前资料库将保留，未提交的草稿仍留在原库。切换后撤销记录会清空。", action: "切换") == true else { return }
        do {
            try changeLibrary(to: id)
            statusInfo = "已切换资料库"
        } catch { host?.showProblem(error) }
    }
    private func changeLibrary(to id: UUID) throws {
        guard importing == 0, report?.pending == nil, !reportHistory.contains(where: { $0.pending != nil }) else {
            throw LayerError("仍有未完成的投放，请先处理投放详情。")
        }
        flush()
        guard editorError == nil, interruptedDraft == nil else { throw LayerError("请先保存当前草稿。") }
        let fresh = try Library(paths: home.paths(for: id))
        try home.select(id)
        floatingPrompter?.close()
        collapse(restoreFocus: false, immediately: true)
        clearNotice()
        releaseReports()
        library.endSession()
        library = fresh
        reloadPlugins()
        loadHistory()
        clearVisualCaches()
        currentID = history.lastOpenedID
        selection = []
        offline = []
        camera = Camera()
        scrollY = 0
        search = SearchData()
        returnToSearch = nil
        capturedDraft = nil
        refresh()
    }
}
