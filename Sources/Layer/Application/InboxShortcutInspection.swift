#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    /// Exercise the same command as Carbon without installing a system binding
    /// or touching the general pasteboard in the automated test process.
    func inspectInboxShortcut() async throws {
        guard let model, interactiveTest, shortcut == nil, inboxShortcut == nil else {
            throw LayerError("暂存快捷键测试需要独立工作区")
        }
        func check(_ condition: Bool, _ detail: String) throws {
            if !condition { throw LayerError("暂存快捷键 · " + detail) }
        }
        func settle() async {
            while let task = model.importTask { await task.value }
        }
        let clipboard = NSPasteboard.withUniqueName()
        defer {
            clipboard.releaseGlobally()
            inboxReceipt.hide()
        }
        var reads = 0
        func read() throws -> [Incoming] {
            reads += 1
            return try Exchange.read(clipboard)
        }
        func press() { performShortcut(.inbox, read: read) }

        var legacy = Preferences()
        legacy.width = 375
        legacy.save(model.defaults)
        model.preferences = Preferences.load(model.defaults)
        let toggle = model.preferences.shortcut
        try check(model.preferences.width == 375 && !model.preferences.inboxShortcut.enabled, "旧偏好升级误启用或丢失设置")
        try Exchange.copyString("未主动暂存", to: clipboard)
        press()
        model.preferences.inboxShortcut.enabled = true
        let prior = model.preferences.inboxShortcut
        beginShortcutRecording(.inbox)
        press()
        cancelShortcutRecording()
        suspended = true
        press()
        suspended = false
        model.enteringSheet = true
        press()
        model.enteringSheet = false
        try check(reads == 0 && !model.captureKey && model.importTask == nil, "关闭、录制、睡眠或模态期间读取了剪贴板")

        var candidate = prior
        candidate.code = 8
        candidate.key = "C"
        var attempts: [Shortcut] = []
        beginShortcutRecording(.inbox)
        finishShortcutRecording(candidate) {
            attempts.append($0)
            return $0 == prior
        }
        try check(attempts == [candidate, prior] && !settingsNavigation.inboxKeyConflict && model.keyHint != nil
            && Preferences.load(model.defaults).inboxShortcut == prior, "冲突后未恢复原键")
        attempts.removeAll()
        beginShortcutRecording(.inbox)
        finishShortcutRecording(toggle) { attempts.append($0); return true }
        try check(attempts == [prior] && model.preferences.shortcut == toggle && !model.keyConflict, "覆盖了唤起键")
        beginShortcutRecording(.inbox)
        finishShortcutRecording(candidate) { _ in false }
        press()
        try check(settingsNavigation.inboxKeyConflict && !model.keyConflict && reads == 0, "恢复失败误报或读取了剪贴板")
        beginShortcutRecording(.inbox)
        finishShortcutRecording(candidate) { _ in true }
        try check(!settingsNavigation.inboxKeyConflict && Preferences.load(model.defaults).inboxShortcut == candidate,
            "新暂存键没有保存")
        print("QA inbox shortcut opt-in, isolation, collision, rollback and persistence passed")

        let folder = try model.library.createFolder("正在写作")
        let batch = try Intake(paths: model.paths).prepare([.text("写作中的选中项")])
        let inserted = try model.library.insert(batch, into: folder)
        model.open(folder, as: .tray)
        model.selection = Set(inserted.added)
        model.collapse(restoreFocus: false, immediately: true)
        let before = model.state.list(Folder.inboxID).count
        let contents = ["按下时的第一条", "按下时的第二条", "按下时的第三条"]
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for item in contents {
            try Exchange.copyString(item, to: clipboard)
            let count = clipboard.changeCount
            press()
            try check(clipboard.changeCount == count, "按键改写了剪贴板")
        }
        try Exchange.copyString("之后复制但没有按键", to: clipboard)
        let finalCount = clipboard.changeCount
        try check(reads == 3 && model.queuedBatches.count == 2, "没有逐次快照并排队")
        await settle()
        let inbox = model.state.list(Folder.inboxID)
        try check(inbox.count == before + 3 && inbox.prefix(3).map(\.body) == Array(contents.reversed()),
            "排队期间重读或漏收了剪贴板")
        try check(reads == 3 && clipboard.changeCount == finalCount && model.surface == .hidden
            && model.currentID == folder && model.history.lastOpenedID == folder && !tray.isVisible && !board.isVisible,
            "收起期间出现窗口、切夹或再次读取")
        try check(NSWorkspace.shared.frontmostApplication?.processIdentifier == front
            && inboxReceipt.panel?.isKeyWindow == false && inboxReceipt.panel?.ignoresMouseEvents == true
            && inboxReceipt.panel?.styleMask.contains(.nonactivatingPanel) == true, "回执抢占焦点或拦截点击")
        print("QA inbox shortcut three snapshots, queued import, unchanged clipboard and hidden surface passed")

        model.open(folder, as: .tray)
        model.pinned = true
        let selected = model.selection
        let mixed = [NSPasteboardItem(), NSPasteboardItem(), NSPasteboardItem()]
        mixed[0].setString(contents[0], forType: .string)
        mixed[1].setString("置顶时主动暂存", forType: .string)
        mixed[2].setData(Data([1]), forType: .init("org.layer.qa.unsupported"))
        clipboard.clearContents()
        try check(clipboard.writeObjects(mixed), "准备混合剪贴板失败")
        press()
        await settle()
        try check(model.surface == .tray && model.pinned && model.currentID == folder && model.selection == selected
            && model.items.count == 1 && model.report?.target == Folder.inboxID && reads == 4, "置顶托盘状态或目标错误")
        try check(inboxReceipt.recent.last?.text == "暂存区 · 已收 1 项，重复 1 项，失败 1 项"
            && inboxReceipt.recent.last?.error == true && model.state.list(Folder.inboxID).count == before + 4,
            "混合批次计数不正确")
        model.open(folder, as: .board)
        model.startEdit(.addNote)
        model.edit(\.body, "未提交的草稿")
        try await waitForTray()
        let draft = model.editor, position = model.position
        let key = NSApp.keyWindow
        let responder = key?.firstResponder
        try Exchange.copyString(contents[0], to: clipboard)
        press()
        await settle()
        try check(model.surface == .board && model.currentID == folder && model.position == position
            && model.page == .draft && model.editor == draft && NSApp.keyWindow === key && key?.firstResponder === responder,
            "工作台的编辑、选择或焦点改变")
        try check(inboxReceipt.recent.last?.text == "暂存区 · 已收 0 项，重复 1 项" && reads == 5, "重复项误计为新增")
        clipboard.clearContents()
        press()
        try check(reads == 6 && inboxReceipt.recent.last?.error == true && model.importTask == nil, "空剪贴板未明确报错")
        model.preferences.inboxShortcut.enabled = false
        try Exchange.copyString("菜单粘贴", to: clipboard)
        press()
        pasteIntoInbox(read: read)
        await settle()
        try check(reads == 7 && !Preferences.load(model.defaults).inboxShortcut.enabled
            && model.state.list(Folder.inboxID).first?.body == "菜单粘贴" && model.preferences.shortcut == toggle,
            "停用后仍响应按键、菜单不可用或原唤起键变化")
        print("QA inbox shortcut pinned tray, editor, duplicate and failure counts, empty paste and menu passed")
    }
}
#endif
