#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    /// Only switch between this disposable process and the matching QA partner.
    /// Desktop and session notifications below are local to this process.
    func inspectBoardFocus() async throws {
        let env = ProcessInfo.processInfo.environment
        guard interactiveTest, handlesDesktopEvents, let model, let token = env["LAYER_QA_TOKEN"],
            let pid = pid_t(env["LAYER_QA_PARTNER"] ?? ""), let partner = NSRunningApplication(processIdentifier: pid),
            partner.bundleIdentifier == "cn.chenstudio.Layer.partner.\(token)", let screen = NSScreen.main
        else { throw LayerError("未找到配对的焦点测试窗口") }
        func check(_ value: Bool, _ message: String) throws {
            if !value { throw LayerError("空间焦点 · " + message) }
        }
        func wait(_ message: String, until ready: () -> Bool) async throws {
            for _ in 0..<160 {
                if ready() { return }
                try await waitForTray(25)
            }
            if !ready() {
                print("QA timeout", model.surface, "active", NSApp.isActive, "partner", partner.isActive,
                      "board", board.isVisible, board.isKeyWindow, "preview", quickPanel?.isKeyWindow == true)
            }
            try check(ready(), message)
        }
        func escape() async throws {
            guard let window = NSApp.keyWindow,
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53)
            else { throw LayerError("无法向测试窗口发送 Esc") }
            NSApp.postEvent(event, atStart: false)
            try await waitForTray(240)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        // Sample only the centre of the partner's own window (Scripts/DragPartner.swift).
        let frame = screen.visibleFrame
        let point = NSPoint(x: max(frame.minX + 10, frame.maxX - 860) + 207, y: frame.midY)
        func hit() -> Int { NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) }
        guard let destination = Int(env["LAYER_QA_DESTINATION"] ?? "") else { throw LayerError("目标窗口缺失") }
        func activatePartner() async throws {
            if !partner.isActive { try check(partner.activate(options: []), "无法激活目标应用") }
            try await wait("目标窗口未收到焦点或被遮挡") { partner.isActive && !NSApp.isActive && hit() == destination }
            try await waitForTray(250)
        }
        func switchAway() async throws {
            try await wait("切出前空间未在前台") {
                NSApp.isActive && (hit() == self.board.windowNumber || hit() == self.quickPanel?.windowNumber)
            }
            try await activatePartner()
            try check(boardInBackground && board.isVisible && !tray.isVisible && hit() == destination, "切走后空间被关闭或遮挡目标")
            try check(previousApp == nil && statusHint.contains("回到空间"), "后台唤回提示或焦点来源错误")
        }

        makeMenus()
        guard let button = status?.button else { throw LayerError("未创建测试菜单栏图标") }
        defer { if let status { NSStatusBar.system.removeStatusItem(status) } }
        model.finishLesson()
        let folder = try model.library.createFolder("保持打开")
        let batch = try Intake(paths: model.paths).prepare([.text("工作台焦点验证")])
        try model.library.insert(batch, into: folder)
        // Wait for launch-time focus changes before beginning the first round trip.
        try await waitForTray(350)
        try await activatePartner()
        model.open(folder, as: .board, screen: screen)
        NSApp.activate()
        board.makeKey()
        try await wait("空间未激活") { NSApp.isActive && self.board.isKeyWindow && self.model.canvas != nil }
        try check(board.level == .normal && !board.hidesOnDeactivate && board.collectionBehavior.contains(.managed), "窗口层级错误")
        guard let id = model.items.first?.id else { throw LayerError("测试卡片缺失") }
        model.select(id)
        model.zoom(1.08)
        try await waitForTray()
        let view = model.position
        let original = board.windowNumber
        model.beginSearch()
        model.search.word = "焦点"
        model.query()
        try await waitForSearch()
        model.look(id)
        try await wait("预览未获得焦点") { self.quickPanel?.isKeyWindow == true }
        guard let preview = quickPanel else { throw LayerError("未打开测试预览") }
        try await switchAway()
        workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        try check(model.pages == [.search, .preview(id)] && quickPanel === preview && preview.isVisible, "换桌面后丢失预览")
        button.performClick(nil)
        try await wait("菜单栏未唤回原预览") { NSApp.isActive && preview.isKeyWindow && self.quickPanel === preview }
        try check(board.windowNumber == original && model.currentID == folder && model.position == view, "工作夹、选中项或视口改变")
        showSettings()
        try await wait("设置未激活") { self.settings?.isKeyWindow == true }
        try await escape()
        try check(preview.isKeyWindow && quickPanel === preview, "关闭设置未返回预览")
        board.makeKey()
        try check(board.isKeyWindow, "父窗口未获得焦点")
        try await escape()
        try check(quickPanel == nil && model.page == .search && model.search.word == "焦点", "第一次 Esc 未返回搜索")
        try await escape()
        try check(model.surface == .board && model.page == nil, "第二次 Esc 未返回工作台")
        print("QA board focus: partner frontmost and hittable, local Space change, menu recall, preview, search, selection and zoom passed")

        model.startEdit(.addNote)
        model.edit(\.body, "保留未提交的草稿")
        try await waitForTray()
        let draft = model.editor
        try await switchAway()
        let originalKey = model.preferences.inboxShortcut
        model.preferences.inboxShortcut.enabled = true
        performShortcut(.inbox) { [.text("后台暂存，继续写作")] }
        await model.importTask?.value
        model.preferences.inboxShortcut = originalKey
        try await waitForTray(120)
        try check(partner.isActive && !NSApp.isActive && hit() == destination && boardInBackground
            && model.page == .draft && model.editor == draft && model.currentID == folder
            && model.state.list(Folder.inboxID).first?.body == "后台暂存，继续写作", "后台暂存抢占焦点或切换了工作夹")
        print("QA inbox shortcut preserved partner focus, background board and draft passed")
        model.toggle(screen: screen)
        try await wait("快捷键未唤回空间") { NSApp.isActive && self.board.isKeyWindow }
        try check(previousApp?.processIdentifier == pid, "未记录刚刚离开的目标应用")
        try await switchAway()
        model.chooseMode(.board, on: screen)
        try await wait("进入空间未唤回原窗口") { NSApp.isActive && self.board.isKeyWindow }
        try check(model.page == .draft && model.editor == draft && draft != nil, "重新唤回丢失草稿")
        try await escape()
        try check(model.surface == .board && model.page == nil, "退出编辑时误关空间")
        try await escape()
        try await wait("最后一层 Esc 未关闭并交回焦点") { model.surface == .hidden && !self.board.isVisible && partner.isActive }
        print("QA board focus: shortcut and same-mode recall, draft, layered Esc and previous app passed")

        model.open(folder, as: .board, screen: screen)
        NSApp.activate()
        board.makeKey()
        try await wait("再次打开未激活") { NSApp.isActive && self.board.isKeyWindow }
        let drag = CardDrag()
        drag.model = model
        model.outgoing = true
        board.alphaValue = 0
        board.ignoresMouseEvents = true
        drag.finish(.copy, from: folder)
        // The simulated drop does not send a click to the destination app.
        // Check window ordering and key focus even if macOS leaves Layer active.
        try await wait("拖出后工作台仍遮挡目标") { self.boardInBackground && !self.board.isKeyWindow && hit() == destination }
        try check(board.isVisible && board.alphaValue == 1 && !board.ignoresMouseEvents && model.surface == .board, "拖出后空间不可用")
        // Simulate a user requesting a reopen only after the destination has finished activating.
        try await activatePartner()
        _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)
        try await wait("重开未激活原窗口") { NSApp.isActive && self.board.isKeyWindow && hit() == original }
        model.toggle()
        try await wait("前台快捷键未收起") { model.surface == .hidden && !self.board.isVisible }
        model.open(as: .board)
        try check(!windowShouldClose(board) && model.surface == .hidden, "手动关闭无效")
        model.open(as: .board)
        model.changeSurface()
        model.pinned = true
        workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        try check(model.surface == .tray && tray.isVisible && model.pinned, "置顶托盘误关")
        model.pinned = false
        workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        try check(model.surface == .hidden && !tray.isVisible, "普通托盘未按原规则收起")
        print("QA board focus: drag completion, reopen, foreground toggle, close, tray switch and pin passed")

        model.open(folder, as: .board)
        model.look(id)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        try check(suspended && model.surface == .hidden && !board.isVisible && quickPanel == nil, "会话失活未立即隐藏")
        model.toggle()
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        try check(!suspended && model.surface == .hidden && !board.isVisible, "会话恢复时泄露空间")
        model.open(folder, as: .board)
        model.startEdit(.addNote)
        model.edit(\.body, "睡眠前最后一次输入")
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        try check(model.surface == .hidden && !board.isVisible && !suspended, "睡眠或唤醒时泄露空间")
        try check(model.state.drafts.values.contains { $0.body == "睡眠前最后一次输入" }, "睡眠前草稿未保存")
        print("QA board focus: local session, sleep and wake notifications, preview concealment and draft flush passed")
    }
}
#endif
