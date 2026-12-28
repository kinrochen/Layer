#if DEBUG || LAYER_QA
import AppKit
import Carbon.HIToolbox
import LayerCore

extension AppDelegate {
    func inspectPastePermission() async throws {
        guard interactiveTest else { throw LayerError("需要独立的剪贴板测试环境") }
        let paste = NSPasteboard.withUniqueName()
        var allowed = false, global = false
        var requests = 0, visits = 0, posts = 0
        let events = ClipboardPasteEvents(hasAccess: { allowed }, requestAccess: { requests += 1 },
            openURL: { _ in visits += 1; return true }, post: { _, _ in posts += 1 }, hasGlobalControl: { global })
        let history = ClipboardHistory(board: paste)
        clipboard = ClipboardController(host: self, history: history, testEvents: events)
        defer { clipboard.reset(); paste.releaseGlobally() }
        func wait(_ expected: ClipboardController.PasteStatus) async throws {
            for _ in 0..<80 {
                if clipboard.pasteStatus == expected { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw LayerError("未自动切换到预期权限状态 " + String(describing: expected))
        }
        history.start()
        clipboard.refreshPastePermission()
        guard clipboard.pasteStatus == .needsPermission, requests == 0, visits == 0,
              clipboard.openPasteSettings() else { throw LayerError("被动检测触发权限请求或授权入口不可用") }
        global = true
        try await wait(.checking)
        try await wait(.restartSuggested)
        guard !clipboard.canPasteAcrossApps else { throw LayerError("误用辅助功能权限发送按键") }
        allowed = true
        try await wait(.ready)
        allowed = false
        clipboard.refreshPastePermission(afterRestart: true)
        try await wait(.unavailableAfterRestart)
        clipboard.refreshPastePermission()
        guard clipboard.pasteStatus == .unavailableAfterRestart else { throw LayerError("重复建议重启") }
        allowed = true
        clipboard.refreshPastePermission(afterRestart: true)
        guard clipboard.pasteStatus == .ready, requests == 1, visits == 1, posts == 0 else {
            throw LayerError("复检重复申请或自动发送了按键")
        }
        print("QA clipboard passive checks, delayed grant, restart suggestion, recheck and no replay passed")
    }

    /// Exercise the same command as Carbon without installing a system binding
    /// or touching the general pasteboard in the automated test process.
    func inspectClipboardShortcut() async throws {
        guard let model, interactiveTest, shortcut == nil, clipboardShortcut == nil else {
            throw LayerError("剪贴板历史测试需要独立工作区")
        }
        func check(_ condition: Bool, _ detail: String) throws {
            if !condition { throw LayerError("剪贴板历史 · " + detail) }
        }
        func settle() async {
            while let task = model.importTask { await task.value }
        }
        guard let root = testRoot else { throw LayerError("缺少测试目录") }
        try await ClipboardHistory.inspect()
        let paste = NSPasteboard.withUniqueName()
        clipboard = ClipboardController(host: self, history: ClipboardHistory(board: paste))
        let history = clipboard.history
        defer {
            clipboard.reset()
            paste.releaseGlobally()
            inboxReceipt.hide()
        }
        func press() { performShortcut(.clipboard) }
        func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [],
                 type: NSEvent.EventType = .keyDown, repeating: Bool = false,
                 timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime, line: Int = #line) throws {
            guard let window = clipboard.panel,
                let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                    timestamp: timestamp, windowNumber: window.windowNumber, context: nil,
                    characters: chars, charactersIgnoringModifiers: chars, isARepeat: repeating, keyCode: code)
            else { throw LayerError("未能向剪贴板小窗发送按键 · 第 \(line) 行") }
            window.sendEvent(event)
        }
        var legacy = Preferences()
        legacy.width = 375
        var oldKey = Shortcut.clipboardDefault
        oldKey.enabled = true
        oldKey.code = 8
        oldKey.key = "C"
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as! [String: Any]
        object["storedInboxShortcut"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(oldKey))
        model.defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: Preferences.defaultsKey)
        model.preferences = Preferences.load(model.defaults)
        let toggle = model.preferences.shortcut
        try check(model.preferences.width == 375 && !model.preferences.clipboardShortcut.enabled
            && model.preferences.clipboardShortcut.combination == oldKey.combination, "旧偏好升级误启用或丢失设置")
        try Exchange.copyString("开启之前的内容", to: paste)
        press()
        try check(!history.isRecording && clipboard.panel == nil, "未开启时记录了剪贴板")
        clipboard.showOrAdvance()
        try check(clipboard.panel != nil && !history.isRecording, "菜单入口自动开启了历史")
        try await trayShot("clipboard-welcome", window: clipboard.panel, root: root)
        clipboard.enable()
        clipboard.dismiss()
        history.capture()
        try check(history.isRecording && history.entries.isEmpty, "开启时回溯了旧内容")
        let prior = model.preferences.clipboardShortcut
        beginShortcutRecording(.clipboard)
        press()
        cancelShortcutRecording()
        suspended = true
        press()
        suspended = false
        model.enteringSheet = true
        press()
        model.enteringSheet = false
        try check(clipboard.panel == nil && !model.captureKey && model.importTask == nil, "关闭、录制、睡眠或模态期间读取了剪贴板")

        var candidate = prior
        candidate.code = 9
        candidate.key = "V"
        candidate.modifiers = UInt32(controlKey | optionKey)
        var attempts: [Shortcut] = []
        beginShortcutRecording(.clipboard)
        finishShortcutRecording(candidate) {
            attempts.append($0)
            return $0 == prior
        }
        try check(attempts == [candidate, prior] && !settingsNavigation.clipboardKeyConflict && model.keyHint != nil
            && Preferences.load(model.defaults).clipboardShortcut == prior, "冲突后未恢复原键")
        attempts.removeAll()
        beginShortcutRecording(.clipboard)
        finishShortcutRecording(toggle) { attempts.append($0); return true }
        try check(attempts == [prior] && model.preferences.shortcut == toggle && !model.keyConflict, "覆盖了唤起键")
        beginShortcutRecording(.clipboard)
        finishShortcutRecording(candidate) { _ in false }
        press()
        try check(settingsNavigation.clipboardKeyConflict && !model.keyConflict && clipboard.panel == nil, "恢复失败误报或读取了剪贴板")
        beginShortcutRecording(.clipboard)
        finishShortcutRecording(candidate) { _ in true }
        try check(!settingsNavigation.clipboardKeyConflict && Preferences.load(model.defaults).clipboardShortcut == candidate,
            "新历史快捷键没有保存")
        print("QA clipboard shortcut opt-in, isolation, collision, rollback and persistence passed")

        let folder = try model.library.createFolder("正在写作")
        let batch = try Intake(paths: model.paths).prepare([.text("写作中的选中项")])
        let inserted = try model.library.insert(batch, into: folder)
        model.open(folder, as: .tray)
        model.selection = Set(inserted.added)
        model.collapse(restoreFocus: false, immediately: true)
        let before = model.state.list(Folder.inboxID).count
        let contents = ["放映厅的灯光在开场前十分钟调暗", "https://developer.apple.com/swift/",
                        "周五 14:30  ·  确认海报印刷样张", "主色  #394F6B    背景  #F3EBDD"]
        for text in contents {
            try Exchange.copyString(text, to: paste)
            history.capture()
        }
        if let path = Bundle.main.url(forResource: "Ridge", withExtension: "png") {
            paste.clearContents()
            paste.setData(try Data(contentsOf: path), forType: .png)
            history.capture()
        }
        let latest = "放映手册第 12 页需要补充观众入场路线"
        try Exchange.copyString(latest, to: paste)
        try await waitForTray(650)
        try check(history.entries.first?.title == latest, "定时采集未运行")
        let change = paste.changeCount
        press()
        try await trayShot("clipboard-history", window: clipboard.panel, root: root)
        try check(clipboard.panel?.isVisible == true && history.entries.count >= 5 && !tray.isVisible && !board.isVisible && model.surface == .hidden
            && model.importTask == nil && paste.changeCount == change, "快捷键误打开工作台、暂存或改写内容")
        press()
        try check(clipboard.selection == history.entries[1].id, "重复按键未切换")
        try key(126, "\u{f700}")
        try check(clipboard.selection == history.entries[0].id, "向上选择错误")
        clipboard.query = "放映"
        try check(clipboard.results.count == 2, "搜索结果不正确")
        // Exercise both delivery routes with no system-wide registration.
        do {
            let binding = GlobalShortcut(.clipboard)
            clipboardShortcut = binding
            defer { clipboardShortcut = nil }
            binding.onPress = { [weak self] in self?.performShortcut(.clipboard) }
            let window = clipboard.panel
            let time = ProcessInfo.processInfo.systemUptime
            let flags: NSEvent.ModifierFlags = [.control, .option]
            binding.press(at: time)
            try key(9, "v", flags, timestamp: time)
            try key(9, "v", flags, repeating: true)
            try check(clipboard.selection == clipboard.results.last?.id, "同一次按下或长按跳过了记录")
            try key(9, "v", flags, type: .keyUp)
            binding.press(at: ProcessInfo.processInfo.systemUptime)
            try check(clipboard.selection == clipboard.results.first?.id, "小窗松键后再次按下未循环")
            try key(9, "v", flags)
            clipboard.query = "放映"
            try await waitForTray(80)
            try check(clipboard.panel === window && clipboard.query == "放映" && paste.changeCount == change
                      && clipboard.selection == clipboard.results.last?.id, "连按快捷键改变了搜索、窗口或剪贴板")
            try key(9, "v", flags, type: .keyUp)
            try key(9, "v", flags)
            try check(clipboard.selection == clipboard.results.first?.id, "过滤后未回到第一条")
            print("QA clipboard custom hotkey, repeat suppression, panel release and filtered wrap passed")
        }
        try key(125, "\u{f701}")
        try check(clipboard.selected(in: clipboard.results)?.title == contents[0], "暂存前方向键未选中目标")
        try key(36, "\r", .command)
        try check(clipboard.panel == nil, "暂存快捷键未关闭历史小窗")
        print("QA clipboard sent selected history to inbox")
        await settle()
        try check(model.state.list(Folder.inboxID).first?.body == contents[0], "暂存区未收到所选历史")
        try check(model.currentID == folder && model.history.lastOpenedID == folder && model.surface == .hidden,
                  "暂存改变了原工作夹或工作台可见性")
        try check(paste.changeCount == change && paste.string(forType: .string) == latest, "暂存覆盖新复制内容")
        try check(inboxReceipt.panel?.isKeyWindow == false && inboxReceipt.panel?.ignoresMouseEvents == true,
                  "回执抢占输入")
        press()
        clipboard.query = "印刷"
        try await waitForTray(120)
        try key(36, "\r")
        if clipboard.showingPasteHelp { try key(53, "\u{1b}") }
        history.capture()
        try check(clipboard.panel == nil && paste.string(forType: .string) == contents[2]
            && history.entries.filter({ $0.title == contents[2] }).count == 1, "恢复复制失败或产生了回环")
        press()
        try key(19, "2", .command)
        try check(clipboard.panel == nil && paste.string(forType: .string) == latest, "数字键没有取回第二项")
        var numberKey = toggle
        numberKey.key = "1"
        numberKey.code = 18
        numberKey.modifiers = UInt32(cmdKey)
        model.preferences.shortcut = numberKey
        press()
        try await waitForTray(150)
        performShortcut(.toggle)
        try check(clipboard.panel == nil && model.surface == .hidden && !board.isVisible
            && paste.string(forType: .string) == latest, "全局 ⌘1 在历史窗口中误唤起 Layer")
        model.preferences.shortcut = toggle
        press()
        try key(53, "\u{1b}")
        for _ in 0..<5 {
            press()
            try await waitForTray(90)
            try key(53, "\u{1b}")
        }
        try check(clipboard.panel == nil && model.state.list(Folder.inboxID).count == before + 1,
                  "退出小窗影响了资料库")
        print("QA clipboard timer, standalone panel, cycling, search, arrow keys, inbox, restore, number and Esc passed")

        showSettings(tab: 1)
        try await trayShot("clipboard-settings", window: settings, root: root)
        settings?.performClose(nil)
        model.open(folder, as: .tray)
        model.pinned = true
        let selected = model.selection
        for text in contents.suffix(3) {
            try Exchange.copyString(text, to: paste)
            press()
            clipboard.saveToInbox()
        }
        try check(model.queuedBatches.count == 2, "未按顺序排队")
        await settle()
        try check(model.state.list(Folder.inboxID).count == before + 4 && model.currentID == folder
            && model.surface == .tray && model.pinned && model.selection == selected, "多次暂存影响了置顶托盘")
        model.open(folder, as: .board)
        model.startEdit(.addNote)
        model.edit(\.body, "未提交的草稿")
        let draft = model.editor, position = model.position
        press()
        clipboard.saveToInbox()
        await settle()
        try check(model.position == position && model.page == .draft && model.editor == draft
            && inboxReceipt.recent.last?.text == "暂存区 · 已收 0 项，重复 1 项", "重复存入影响草稿或未提示")
        guard let sample = Bundle.main.url(forResource: "Tide", withExtension: "png"),
              let photo = NSBitmapImageRep(data: try Data(contentsOf: sample)),
              let jpeg = photo.representation(using: .jpeg, properties: [.compressionFactor: 0.88])
        else { throw LayerError("缺少剪贴板图片样例") }
        let file = root.appendingPathComponent("山间放映会 · 海报背景.jpg")
        try jpeg.write(to: file)
        paste.clearContents()
        try check(paste.writeObjects([file as NSURL]), "无法复制临时 JPEG")
        history.capture()
        try FileManager.default.removeItem(at: file)
        try Exchange.copyString("明天 10:00 确认会场尺寸", to: paste)
        press()
        guard let image = history.entries.first(where: { $0.title == file.lastPathComponent }), image.thumbnail != nil
        else { throw LayerError("历史记录没有显示 JPEG 预览") }
        try key(125, "\u{f701}")
        try check(clipboard.selected(in: clipboard.results)?.id == image.id, "方向键未选中图片供预览")
        try key(35, "p", .command)
        try check(history.entries.first?.id == image.id && history.entries[0].isPinned
                  && clipboard.selection == image.id, "快捷键未置顶图片")
        let newCopy = "片头字幕改用浅色版本"
        try Exchange.copyString(newCopy, to: paste)
        history.capture()
        try check(history.entries.first?.id == image.id && history.entries[1].title == newCopy,
                  "新内容打乱了置顶记录")
        try await trayShot("clipboard-photo", window: clipboard.panel, root: root)
        clipboard.query = "海报背景"
        try key(35, "p", .command)
        try check(clipboard.results.first?.isPinned == false && clipboard.selection == image.id,
                  "在搜索结果取消置顶时丢失选中项")
        try key(36, "\r", .command)
        await settle()
        guard let stored = model.state.list(Folder.inboxID).first(where: { $0.title == image.title })?.image,
              stored.format == "jpg", try model.paths.checkedImage(stored) == jpeg,
              paste.string(forType: .string) == newCopy, model.editor == draft else {
            throw LayerError("原件删除后未保存原始 JPEG，或暂存覆盖了剪贴板和便笺")
        }
        print("QA clipboard image preview and inbox after deleting temporary JPEG passed")
        // An isolated app normally avoids activating its board. For local paste,
        // establish the same keyboard focus as a user typing into a Layer note.
        NSApp.activate()
        board.makeKeyAndOrderFront(nil)
        func noteField(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.identifier?.rawValue == "LayerNoteSource" { return text }
            for child in view.subviews {
                if let field = noteField(child) { return field }
            }
            return nil
        }
        for _ in 0..<80 {
            if NSApp.keyWindow === board && board.isKeyWindow,
               let root = board.contentView, let field = noteField(root), board.makeFirstResponder(field) { break }
            try await waitForTray(25)
        }
        guard NSApp.keyWindow === board, board.isKeyWindow, let input = board.firstResponder as? NSTextView,
              input.isEditable, input.string == draft?.body else {
            throw LayerError("便笺正文未取得本地粘贴焦点")
        }
        input.setSelectedRange(NSRange(location: 0, length: input.string.utf16.count))
        press()
        clipboard.query = "确认会场"
        try key(36, "\r")
        for _ in 0..<80 {
            if input.string == "明天 10:00 确认会场尺寸" { break }
            try await waitForTray(25)
        }
        print("QA clipboard local paste", "key", board.isKeyWindow, "editor", board.firstResponder === input,
              "length", input.string.count, "manual", inboxReceipt.recent.last?.text.contains("⌘V") == true)
        try check(input.string == "明天 10:00 确认会场尺寸" && clipboard.panel == nil,
                  "按回车没有将选中历史粘贴到原便笺")
        print("QA clipboard Return inserted selection into original Layer note passed")
        press()
        let count = history.entries.count
        try key(51, "\u{7f}", .command)
        try check(history.entries.count == count - 1, "删除单条记录失败")
        if let last = history.entries.last {
            try key(126, "\u{f700}")
            try check(clipboard.selection == last.id, "向上选择未循环至末项")
            history.remove(last.id)
            let unchanged = paste.changeCount
            try key(36, "\r")
            try check(clipboard.panel != nil && paste.changeCount == unchanged, "失效选区误粘贴了其他记录")
            try key(125, "\u{f701}")
            try check(clipboard.selection == history.entries.first?.id, "选区失效后无法继续选择")
        }
        clipboard.clear()
        history.capture()
        try check(history.entries.isEmpty, "清空后旧记录重新进入列表")
        try Exchange.copyString("锁屏之前", to: paste)
        history.capture()
        if let first = history.entries.first { history.togglePin(first.id) }
        let pinned = history.entries.first?.id
        sleep(.screenLock)
        sleep()
        try check(clipboard.panel == nil && !history.isRecording && history.entries.count == 1
                  && history.entries.first?.isPinned == true, "锁屏未暂停记录或丢失置顶项")
        try Exchange.copyString("锁屏期间", to: paste)
        wake()
        try check(!history.isRecording && suspended, "唤醒但未解锁时提前恢复记录")
        wake(.screenLock)
        history.capture()
        try check(history.isRecording && history.entries.map(\.id) == [pinned], "唤醒时读取了锁屏期间的内容")
        try Exchange.copyString("关闭之前", to: paste)
        press()
        model.preferences.clipboardShortcut.enabled = false
        try check(!history.isRecording && history.entries.count == 2 && clipboard.panel == nil
            && !Preferences.load(model.defaults).clipboardShortcut.enabled && model.preferences.shortcut == toggle,
            "停用后历史丢失或改变了 Layer 唤起键")
        clipboard.showOrAdvance()
        try key(51, "\u{7f}", .command)
        try check(history.entries.count == 2 && history.entries.first?.id == pinned, "暂停页误删不可见的记录")
        clipboard.dismiss()
        try Exchange.copyString("关闭期间", to: paste)
        model.preferences.clipboardShortcut.enabled = true
        history.capture()
        try check(history.entries.count == 2 && history.entries.first?.id == pinned
            && history.entries.last?.title == "关闭之前", "重新启用时补录或置顶项顺序变化")
        model.preferences.clipboardShortcut.enabled = false
        clipboard.clear()
        try check(!history.isRecording && history.entries.isEmpty, "关闭后不能主动清空")
        print("QA clipboard queue, pinned tray, draft, duplicate, deletion, clear, lock, wake and opt-out passed")
    }
}
#endif
