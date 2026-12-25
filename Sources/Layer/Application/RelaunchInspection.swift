#if DEBUG || LAYER_QA
import Foundation
import AppKit
import Darwin
import LayerCore

extension AppDelegate {
    /// Each stage starts a fresh app process sharing just its sandbox test
    /// library and preferences. Store the expected viewport independently.
    func inspectOpeningFolder(_ root: URL, stage: String) async throws {
        guard interactiveTest, let model, model.surface == .hidden else { throw LayerError("启动状态异常") }
        let name = "12 月 25 日 2"
        let snapshot = root.appendingPathComponent("expected-view.json")
        func check(_ condition: Bool, _ message: String) throws {
            if !condition { throw LayerError("空间恢复 · " + message) }
        }
        func hide() { model.collapse(restoreFocus: false, immediately: true) }
        func settle() async throws {
            for _ in 0..<400 where model.importing > 0 { try await waitForTray(20) }
            try check(model.importing == 0, "测试资料写入超时")
            model.clearNotice()
        }
        func command(_ text: String) throws {
            if statusMenu == nil { makeMenus() }
            guard let menu = statusMenu else { throw LayerError("未创建状态菜单") }
            menuNeedsUpdate(menu)
            let index = menu.indexOfItem(withTitle: text)
            try check(index >= 0, "菜单没有「" + text + "」")
            menu.performActionForItem(at: index)
        }
        presentInitialSurface(automatic: true)
        try check(model.surface == .hidden && !board.isVisible && !tray.isVisible, "登录时显示窗口")
        if stage == "folder-upgrade" {
            guard let project = model.previousFolder else { throw LayerError("旧版本没有可恢复的工作夹") }
            presentInitialSurface(automatic: false)
            try check(model.currentID == project.id && !model.current.isInbox, "旧版本的继续上次未自动恢复")
            print("QA folder upgrade from 1.3.3 recent project passed")
            return
        }
        if stage == "folder-choose" {
            model.preferences = Preferences()
            presentInitialSurface(automatic: false)
            try check(model.current.isInbox && model.surface == .board, "全新资料库入口错误")
            model.finishLesson()
            model.sampleFolder()
            try await settle()
            let chosen = model.currentID
            try check(!model.current.isInbox && model.items.count == 4, "示例工作夹未创建")
            model.folderForm(.new)
            model.formName = "另一项工作"
            model.submitFolder(.new)
            let other = model.current
            hide()
            model.toggle()
            try check(!other.isInbox && model.currentID == other.id && model.items.isEmpty, "空工作夹未恢复")
            model.enterStudio(chosen)
            model.folderForm(.rename)
            model.formName = name
            model.submitFolder(.rename)
            try check(model.current.name == name && model.currentID == chosen, "重命名改变了工作夹")
            model.clearNotice()
            model.select(model.items[0].id)
            model.zoom(1.08)
            let view = model.position
            try JSONEncoder().encode(view).write(to: snapshot)
            hide()
            model.collect([.text("屏边收起投放")])
            try await settle()
            try check(model.surface == .hidden && model.state.list(Folder.inboxID).count == 1, "收起时投放去向异常")
            model.toggle()
            try check(model.currentID == chosen && model.position == view, "快捷键呼出未恢复工作夹视口或选中项")
            try await trayShot("31-return-board", window: board, root: root)
            model.history.togglePin(other)
            model.rememberTransfer(other.id)
            try check(model.previousFolder?.id == other.id && model.history.lastOpenedID == chosen, "取用覆盖打开记录")
            // Quit with the board visible to exercise the normal termination flush.
            print("QA folder empty, rename, switch, hidden drop, toggle, viewport, selection and recency isolation passed")
            return
        }
        guard let project = model.state.collections().first(where: { $0.name == name }) else {
            throw LayerError("没有找到之前进程的工作夹")
        }
        if stage == "folder-board" {
            let expected = try JSONDecoder().decode(ReadingPosition.self, from: Data(contentsOf: snapshot))
            try check(model.currentID == project.id && model.items.count == 4, "初始化时选中了错误的空间")
            try check(model.previousFolder?.id != project.id, "最近使用顺序未保留")
            presentInitialSurface(automatic: false)
            try await waitForTray()
            try check(model.surface == .board && board.isVisible && model.position == expected, "重启后的工作台发生跳转")
            try await trayShot("32-relaunch-board", window: board, root: root)
            hide()
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            try check(model.currentID == project.id && model.position == expected, "重新打开未保留视口")
            hide()
            showOrdinary()
            try check(plainWindow?.isVisible == true && model.currentID == project.id, "普通窗口未回到原工作夹")
            hide()
            presentPage(.search)
            model.back()
            try check(model.currentID == project.id && model.page == nil, "关闭搜索后丢失原工作夹")
            hide()
            try command("打开托盘")
            try check(model.currentID == project.id && model.surface == .tray, "菜单托盘打开了暂存区")
            try command("进入空间")
            try check(model.currentID == project.id && model.surface == .board, "菜单切换模式丢失项目")
            model.preferences.openTrayFirst = true
            hide()
            print("QA folder restored board on launch, Dock, ordinary window, search, status menu and mode change passed")
            return
        }
        presentInitialSurface(automatic: false)
        try await waitForTray()
        try check(model.surface == .tray && tray.isVisible, "重启未使用固定托盘")
        if stage == "folder-tray" {
            try check(model.currentID == project.id && model.items.count == 4, "固定托盘丢失上次工作夹")
            try await trayShot("33-relaunch-tray", window: tray, root: root)
            hide()
            try command("打开暂存区")
            try check(model.current.isInbox && model.items.first?.body == "屏边收起投放", "手动切回暂存区失败")
            hide()
            print("QA folder fixed tray preserved project, direct inbox returned hidden drop passed")
            return
        }
        try check(model.current.isInbox && model.resumeFolder?.id == project.id, "没有记住手动返回暂存区")
        try await trayShot("34-explicit-inbox", window: tray, root: root)
        model.resumeWork()
        try check(model.currentID == project.id, "暂存区无法继续项目")
        model.archive(project.id, true)
        hide()
        model.toggle()
        try check(model.current.isInbox, "打开了已归档空间")
        model.archive(project.id, false)
        model.open(project.id)
        model.askRemoval(.folder(project.id))
        model.removeConfirmed()
        hide()
        model.toggle()
        try check(model.current.isInbox, "打开了已删除空间")
        model.undo()
        try check(model.current.isInbox && model.state.folder(project.id) != nil, "撤销恢复时改变当前空间")
        model.open(project.id)
        hide()
        let independent = try Library(paths: model.home.paths(for: UUID()))
        let fresh = Workspace(home: model.home, library: independent, defaults: model.defaults)
        try check(fresh.current.isInbox && fresh.historyKey != model.historyKey, "资料库间共用了打开记录")
        let second = try independent.createFolder("独立项目")
        fresh.open(second, as: .tray)
        model.loadHistory()
        model.toggle()
        try check(model.currentID == project.id && fresh.currentID == second, "新资料库覆盖了原库")
        hide()
        print("QA folder explicit inbox relaunch, resume shortcut, archive, deletion, undo and library isolation passed")
    }

    /// End only this isolated runner without calling applicationWillTerminate.
    /// The next process must recover the committed WAL and discard only uncommitted staging.
    func prepareInterruption(_ root: URL) throws {
        guard interactiveTest, let model,
            model.home.root.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
            let poster = Bundle.main.url(forResource: "Tide", withExtension: "png"),
            let guide = Bundle.main.url(forResource: "Guide", withExtension: "pdf")
        else { throw LayerError("恢复测试的前置条件不足。") }
        let source = root.appendingPathComponent("原图.png")
        let book = root.appendingPathComponent("手册.pdf")
        try FileManager.default.copyItem(at: poster, to: source)
        try FileManager.default.copyItem(at: guide, to: book)
        let folder = try model.library.createFolder("复查")
        let input = Intake(paths: model.paths)
        let prep = try input.prepare([
            .file(source), .web("https://tide.example/path", title: "网址"), .text("场次\n保留换行"), .file(book)
        ])
        let result = try model.library.insert(prep, into: folder)
        guard result.added.count == 4 else { throw LayerError("四种资料保存不完整。") }
        try model.library.ensureLayout(folder, in: CGSize(width: 1040, height: 592))
        var view = ReadingPosition()
        view.onBoard = true
        view.camera = Camera(x: 82, y: 91, zoom: 1.2)
        view.selection = [result.added[2]]
        view.scrollY = 28
        try model.library.savePosition(view, in: folder)
        var entry = Draft(id: folder, folderID: folder, purpose: .addEntry)
        entry.body = "场次的次序"
        try model.library.submit(entry)
        entry.modified = Date()
        entry.body = "私有草稿"
        try model.library.saveDraft(entry)
        model.preferences.openTrayFirst = true
        model.defaults.synchronize()
        let uncommitted = try input.prepareOne(.file(source))
        guard let temporary = uncommitted.temporary, FileManager.default.fileExists(atPath: temporary.path) else {
            throw LayerError("未准备好未提交副本")
        }
        try FileManager.default.removeItem(at: source)
        FileHandle.standardOutput.write(Data("QA interrupted with pending data\n".utf8))
        Darwin._exit(0)
    }

    func verifyRelaunch(_ root: URL) throws {
        guard let model, model.defaults.object(forKey: "layer.concealed") == nil, model.surface == .hidden,
            model.library.recovered == 1,
            let folder = model.state.collections().first
        else { throw LayerError("旧设置没有迁移或暂存记录数不正确") }
        let cards = model.state.list(folder.id)
        guard cards.map(\.kind) == [.image, .link, .quote, .file], let image = cards[0].image,
            !FileManager.default.fileExists(atPath: root.appendingPathComponent("原图.png").path),
            Media.checksum(try Data(contentsOf: model.paths.url(image))) == image.hash,
            cards[2].body == "场次\n保留换行", cards.allSatisfy({ $0.placement != nil }),
            folder.position.onBoard, folder.position.camera == Camera(x: 82, y: 91, zoom: 1.2),
            folder.position.scrollY == 28, folder.position.selection == [cards[2].id],
            model.state.notes(folder.id).count == 1, model.state.drafts.count == 1,
            model.library.index.find("场次", current: folder.id).count == 2,
            model.library.index.find("私有草稿", current: folder.id).isEmpty,
            let lease = References.resolve(cards[3].original), FileManager.default.isReadableFile(atPath: lease.url.path)
        else { throw LayerError("已保存内容、书签、视口或检索重建失败。") }
        model.open(folder.id, as: .board)
        guard model.currentID == folder.id, model.items.count == 4, model.surface == .board else {
            throw LayerError("升级后无法访问工作夹")
        }
        model.select(cards[0].id)
        model.push(.preview(cards[0].id))
        guard model.previewID == cards[0].id && quickPanel != nil else { throw LayerError("升级后无法打开预览") }
        model.collapse(restoreFocus: false, immediately: true)
        print("QA relaunch retired preferences cleared, workspace and preview reachable")
        print("QA relaunch passed saved=4 interrupted=1 entries=1 privateDraft=1 bookmarks=1")
    }
}
#endif
