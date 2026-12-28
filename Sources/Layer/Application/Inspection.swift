#if DEBUG || LAYER_QA
import SwiftUI
import AppKit
import LayerCore

/// Local visual regression runner. Compiled out of release builds and never uses the user's library or pasteboard.
extension AppDelegate {
    func waitForSearch() async throws {
        let start = ProcessInfo.processInfo.systemUptime
        while model?.search.busy == true {
            guard ProcessInfo.processInfo.systemUptime - start < 3 else { throw LayerError("检索没有结束") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    func configureTesting() {
        guard let root = testRoot else { return }
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                if ProcessInfo.processInfo.environment["LAYER_QA_LIVE"] != nil {
                    makeMenus()
                    installShortcuts()
                    edges = EdgeController(model: model)
                    edges?.rebuild()
                    model.quickNotice = { [weak controller = self.edges] msg in controller?.notice(msg) }
                    model.open(as: .tray)
                    NSApp.activate()
                    return
                }
                switch ProcessInfo.processInfo.environment["LAYER_QA_WORKLOAD"] {
                case "board-focus": try await inspectBoardFocus()
                case "folder-choose", "folder-board", "folder-tray", "folder-inbox", "folder-upgrade":
                    try await inspectOpeningFolder(
                        root, stage: ProcessInfo.processInfo.environment["LAYER_QA_WORKLOAD"] ?? "")
                case "plugins": try await inspectPlugins(root)
                case "takeout": try await inspectWorkflow(root, takeoutOnly: true)
                case "workflow": try await inspectWorkflow(root)
                case "search-editing": try await inspectSearchEditing()
                case "search-scope": try await inspectSearchScope()
                case "image-search": try await inspectImageSearch(root)
                case "export-preview": try inspectExportPreview()
                case "pdf-excerpt": try await inspectPDFExcerpt(root)
                case "shortcut": try inspectShortcutRecording()
                case "clipboard-save": try await inspectClipboardArchive(root, reopen: false)
                case "clipboard-restart":
                    guard Bundle.main.bundleIdentifier?.hasPrefix("cn.chenstudio.Layer.historyqa.restart.") == true,
                          !FileManager.default.fileExists(atPath: root.appendingPathComponent("owner").path)
                    else { throw LayerError("重启测试应用标识重复或交接失败") }
                    try String(getpid()).write(to: root.appendingPathComponent("owner"), atomically: true, encoding: .utf8)
                    try await inspectClipboardArchive(root, reopen: false)
                    model.preferences.clipboardShortcut.enabled = true
                    try await restartForClipboard()
                    throw LayerError("未能退出测试应用")
                case "clipboard-reopen": try await inspectClipboardArchive(root, reopen: true)
                case "clipboard-permission": try await inspectPastePermission()
                case "clipboard-history", "inbox-shortcut": try await inspectClipboardShortcut()
                case "note-editor": try await inspectNoteEditor(root)
                case "intake": try await inspectIntake()
                case "draft-undo": try inspectPendingDraft()
                case "first-use": try await inspectFirstUse()
                case "workflow-reopen": try await inspectWorkflowUpgrade()
                case "studio": try await inspectStudio(root)
                case "backgrounds", "backgrounds-reopen", "backgrounds-removed", "backgrounds-visual":
                    try await inspectBackgrounds(
                        root, stage: ProcessInfo.processInfo.environment["LAYER_QA_WORKLOAD"] ?? "")
                case "mouse": try await inspectMouse(root)
                case "mouse-reopen": try inspectMouseReopen()
                case "cards": try await inspectCardsAndTray(root)
                case "tray-reopen": try await inspectTrayReopen(root)
                case "tray-last": try await inspectLastMode()
                case "idle": try await inspectIdle()
                case "metrics": try await inspectPerformance(root)
                case "interrupt": try prepareInterruption(root)
                case "reopen": try verifyRelaunch(root)
                case "exchange": try exchangeInspection(verifyOnly: false)
                case "persisted": try exchangeInspection(verifyOnly: true)
                default: try await inspectApp(at: root)
                }
                try "ok\n".write(to: root.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
                print("QA finished")
                NSApp.terminate(nil)
            } catch {
                try? error.localizedDescription.write(
                    to: root.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8)
                FileHandle.standardError.write(Data(("QA error " + error.localizedDescription + "\n").utf8))
                NSApp.terminate(nil)
            }
        }
    }
    func inspectFirstUse() async throws {
        guard let model else { throw LayerError("未启动工作区") }
        model.preferences = Preferences()
        model.open(as: .board)
        model.introduction = true
        model.sampleFolder()
        await model.importTask?.value
        guard !model.introduction, !model.preferences.taught, let quote = model.items.first(where: { $0.kind == .quote })
        else { throw LayerError("打开示例后提前结束首次取用提示") }
        let drag = CardDrag()
        drag.model = model
        model.closeAfterDrag = true
        drag.finish([], from: model.currentID)
        guard !model.preferences.taught else { throw LayerError("取消拖动被当成成功取用") }
        model.open(as: .tray)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        model.deliverCopy([quote], to: board)
        guard model.preferences.taught, board.string(forType: .string) == quote.body else { throw LayerError("成功取用后引导未结束") }
        print("QA first use, cancelled drag and successful copy passed")
    }

    func inspectPendingDraft() throws {
        guard let model else { throw LayerError("未启动工作区") }
        let folder = try model.library.createFolder("撤销前编辑")
        model.open(folder, as: .tray)
        model.startEdit(.addEntry)
        model.edit(\.body, "尚未自动保存的续记")
        guard let draft = model.editor, model.state.drafts[draft.key] == nil else { throw LayerError("草稿样例未就绪") }
        model.undo()
        guard model.state.folder(folder) != nil, model.state.drafts[draft.key]?.body == draft.body,
            model.editor?.body == draft.body else { throw LayerError("撤销漏掉了尚未自动保存的草稿") }
        model.discardEditor()
        model.undo()
        guard model.state.folder(folder) == nil else { throw LayerError("主动丢弃后无法重试撤销") }
        print("QA draft autosave, blocked undo and retry passed")
    }

    func inspectIntake() async throws {
        guard let model, let png = Bundle.main.url(forResource: "Tide", withExtension: "png"),
            let pdf = Bundle.main.url(forResource: "Guide", withExtension: "pdf") else { throw LayerError("缺少导入样例") }
        let webp = Bundle.main.url(forResource: "image", withExtension: "webp")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Tests/Fixtures/portrait.webp")
        model.open(as: .tray)
        model.collect([.file(png), .file(webp), .file(pdf)])
        await model.importTask?.value
        guard model.items.count == 3, model.notice?.text == "已收 3 项 · 1 份副本 · 2 项仅引用" else {
            throw LayerError("混合导入未说明副本和引用数量，\(model.notice?.text ?? "无提示")")
        }
        model.collect([.file(png), .file(pdf), .text("新增纯文字"), .unsupported("故意失败")])
        await model.importTask?.value
        guard model.notice?.text == "已收 1 项，重复 2 项，失败 1 项" else { throw LayerError("重复或失败项被计入新增附件") }
        print("QA intake PNG, WebP, PDF, duplicate and failure counts passed")
    }

    func inspectShortcutRecording() throws {
        guard let model else { throw LayerError("未启动工作区") }
        let prior = model.preferences.shortcut
        var candidate = prior
        candidate.code = 8
        candidate.key = "C"
        var attempts: [Shortcut] = []
        model.captureKey = true
        finishShortcutRecording(candidate) {
            attempts.append($0)
            return $0 == prior
        }
        guard attempts == [candidate, prior], !model.captureKey, !model.keyConflict, model.keyHint != nil,
            model.preferences.shortcut == prior, Preferences.load(model.defaults).shortcut == prior
        else { throw LayerError("冲突时没有保留原快捷键") }
        model.captureKey = true
        finishShortcutRecording(candidate) { _ in false }
        guard model.keyConflict, model.preferences.shortcut == prior else { throw LayerError("原快捷键恢复失败时未提示") }
        model.captureKey = true
        finishShortcutRecording(candidate) { _ in true }
        guard !model.keyConflict, model.keyHint == nil, Preferences.load(model.defaults).shortcut == candidate
        else { throw LayerError("新快捷键未保存") }
        print("QA shortcut conflict, restore failure and successful registration passed")
    }

    func inspectApp(at root: URL) async throws {
        guard let model else { return }
        func wait(_ ms: UInt64 = 220) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
        func shot(_ name: String, _ window: NSWindow? = nil) async throws {
            await wait(330)
            guard let view = (window ?? quickPanel ?? mainWindow)?.contentView else { throw LayerError("没有窗口 " + name) }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw LayerError("无法建立预览 " + name)
            }
            view.cacheDisplay(in: view.bounds, to: image)
            guard let data = image.representation(using: .png, properties: [:]) else { throw LayerError("预览写入失败") }
            try data.write(to: root.appendingPathComponent(name + ".png"))
            print("QA \(name) · \(view.bounds) · \(data.count) bytes")
        }
        func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
            if !condition() { throw LayerError(reason) }
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        model.preferences = Preferences()
        model.introduction = true
        model.toggle()
        try check(model.surface == .board && board.isVisible && !tray.isVisible, "首次进入工作空间失败")
        try await shot("45-welcome")
        model.open(as: .tray)
        try await shot("01-empty")
        model.sampleFolder()
        for _ in 0..<180 where model.importing > 0 { await wait(50) }
        try check(model.items.count == 4 && !model.current.isInbox, "示例无法完整放入 " + (model.notice?.text ?? ""))
        let folder = model.currentID
        model.clearNotice()
        try await shot("02-tray")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("03-tray-dark")
        model.preferences.width = 320
        model.select(model.items[0].id)
        try await shot("04-narrow")
        model.preferences.width = 440
        try await shot("05-wide")
        model.preferences.width = 360
        NSApp.appearance = NSAppearance(named: .aqua)
        model.changeSurface()
        await wait(270)
        try check(model.surface == .board && model.items.allSatisfy({ $0.placement != nil }), "未成功摊开")
        try await shot("06-board")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("07-board-dark")
        NSApp.appearance = NSAppearance(named: .aqua)
        model.beginSearch()
        model.search.word = "场次"
        model.query()
        try await waitForSearch()
        try await shot("08-search")
        guard let result = model.search.results.first else { throw LayerError("检索未返回条目") }
        model.selectResult(result)
        try check(model.selection.contains(result.id), "搜索未能定位")
        model.resumeSearch()
        try check(model.search.word == "场次", "未保留搜索词")
        model.back()
        model.push(.timeline)
        try await shot("09-timeline")
        model.startEdit(.addEntry)
        model.edit(\.body, "把入口放在日期下面，窄屏用短标题。")
        try await shot("10-editor")
        model.submitEditor()
        try check(model.currentNotes.count == 2, "追加续记失败")
        model.clearPages()
        model.changeSurface()
        await wait(400)
        model.push(.folders)
        try await shot("11-folders")
        model.back()
        model.makeChecklist(model.items)
        try await shot("12-checklist")
        let list = NSPasteboard.withUniqueName()
        defer { list.releaseGlobally() }
        model.chosen.removeLast()
        let expected = model.inChecklist.map(\.listText).joined(separator: "\n\n")
        model.copyChecklist(to: list)
        try check(
            list.string(forType: .string) == expected && !expected.contains("放映手册") && !expected.contains(root.path)
                && !expected.contains("试试只留一个入口") && model.items.count == 4,
            "移除附件后的清单与纯文本不一致")
        model.clearNotice()
        try check(model.page == .checklist, "复制后没有保留清单")
        model.back()
        print("QA checklist matches preview after removing one attachment")
        if let photo = model.items.first(where: { $0.kind == .image }) {
            model.push(.preview(photo.id))
            try await shot("13-preview")
            model.back()
        }
        model.push(.guide)
        try await shot("14-help")
        model.back()
        model.preferences.textScale = 2
        model.preferences.width = 320
        try await shot("15-large-text")
        model.preferences.textScale = 1
        model.preferences.width = 360
        showSettings(tab: 1)
        try await shot("16-settings", settings)
        settings?.performClose(nil)
        model.open(Folder.inboxID, as: .tray)
        try await shot("17-tray-new")
        model.collect([.text("暂存区的第一项")])
        for _ in 0..<120 where model.importing > 0 { await wait(40) }
        try check(model.items.count == 1 && model.current.isInbox && model.quickCard?.body == "暂存区的第一项", "托盘目标或预览不正确")
        try await shot("18-tray-saved")
        model.open(folder, as: .tray)
        try check(model.items.count == 4, "原工作夹受到影响")
        model.push(.gallery)
        try await shot("19-gallery")
        model.back()
        try await inspectDrops(root)
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        for card in model.items {
            try Exchange.send([card], paths: model.paths, to: pb)
            let data = try Exchange.read(pb)
            try check(data.count == 1, "多格式输入重复收取")
            let result = try Intake(paths: model.paths).prepare(data)
            try check(result.accepted.first?.card.kind == card.kind, "取用格式不正确 \(card.kind.rawValue)")
            result.discard()
        }
        try await inspectWorkspace(at: root)
        try await inspectInteractions()
        for other in model.state.collections() where other.id != folder {
            try model.library.archive(other.id, archived: true)
        }
        for (resource, title, note) in [("BlueHour", "蓝调时刻", "挑一张做节目封面"), ("Dawn", "周末的海边", "确认潮汐和返程时间")] {
            guard let image = Bundle.main.url(forResource: resource, withExtension: "png") else {
                throw LayerError("缺少全景测试图片")
            }
            let id = try model.library.createFolder(title)
            let batch = try Intake(paths: model.paths).prepare([
                .file(image), .text(note), .web("https://tide.example", title: "潮汐")
            ])
            try model.library.insert(batch, into: id, firstEntry: note)
        }
        var entry = Draft(id: folder, folderID: folder, purpose: .addEntry)
        entry.body = "试试只留一个入口"
        _ = try model.library.submit(entry)
        model.refresh()
        model.open(folder, as: .board)
        model.push(.gallery)
        try check(model.state.overview().count == 3, "全景没有正确过滤归档和暂存区")
        let guardedMenu = NSMenu(title: "排列")
        menuNeedsUpdate(guardedMenu)
        try check(guardedMenu.items.isEmpty, "全景仍允许更改背后的工作台布局")
        try await shot("41-gallery-board")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("42-gallery-dark")
        model.go(to: .months)
        await wait(180)
        try await shot("46-months")
        model.go(to: .years)
        await wait(180)
        try await shot("47-years")
        model.go(to: .folders)
        await wait(240)
        board.setFrame(CGRect(origin: board.frame.origin, size: CGSize(width: 610, height: 465)), display: true)
        try await shot("43-gallery-small")
        model.beginSearch()
        model.back()
        try check(model.page == .gallery, "从全局搜索未能返回全景")
        model.back()
        try check(model.page == nil && model.currentID == folder && model.surface == .board, "关闭全景后没有回到原工作台")
        print("QA gallery layout and search return passed")
        NSApp.appearance = NSAppearance(named: .aqua)
        showOrdinary()
        guard let ordinary = plainWindow, ordinary.isVisible, !tray.isVisible, !board.isVisible,
            model.currentID == folder
        else { throw LayerError("普通窗口没有保留当前工作夹") }
        try await shot("44-window", ordinary)
        model.open(Folder.inboxID, as: .tray)
        try check(ordinary === plainWindow && !tray.isVisible && ordinary.isVisible, "普通窗口切换工作夹后意外变为浮层")
        model.collapse(restoreFocus: false, immediately: true)
        try check(plainWindow == nil && tray.contentView != nil, "关闭普通窗口后无法恢复托盘内容")
        model.open(folder, as: .tray)
        try check(tray.isVisible && !board.isVisible && model.items.count == 4, "普通窗口返回托盘未显示资料")
        print("QA ordinary window preserves folder and restores tray passed")
        for delay in [15, 45, 72, 115] {
            model.collapse(restoreFocus: false)
            await wait(UInt64(delay))
            model.open(folder, as: .tray)
            await wait(245)
            let opacity = tray.contentView?.layer?.presentation()?.opacity ?? tray.contentView?.layer?.opacity ?? 0
            try check(
                tray.isVisible && !tray.ignoresMouseEvents && tray.alphaValue > 0.99 && opacity > 0.99,
                "打断收起后托盘不可操作（\(delay) ms，\(tray.isVisible)，\(tray.ignoresMouseEvents)，\(tray.alphaValue)，\(opacity)）")
        }
        model.open(folder, as: .board)
        model.collapse(restoreFocus: false)
        await wait(45)
        sleep()
        try check(!tray.isVisible && !board.isVisible && !transitionManager.testingVisible, "休眠时仍有可见窗口")
        wake()
        print("QA interrupted tray hide and immediate session sleep passed")
        model.collapse(restoreFocus: false, immediately: true)
    }
}
#endif
