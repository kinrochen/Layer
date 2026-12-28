#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    /// Only switch between this disposable process and the matching QA partners.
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
        func activatePartner(_ app: NSRunningApplication, window: Int) async throws {
            // The disposable partners yield activation to this test process.
            // macOS may otherwise ignore a background request to switch peers.
            if !app.isActive && !NSApp.isActive,
               let front = NSWorkspace.shared.frontmostApplication,
               front == partner || front.bundleIdentifier == "cn.chenstudio.Layer.secondpartner.\(token)" {
                NSApp.activate()
                try await wait("测试应用未收到焦点") { NSApp.isActive }
            }
            if !app.isActive { try check(app.activate(options: []), "无法激活目标应用") }
            if env["LAYER_QA_CLIPBOARD_ONLY"] != "1" { try await waitForTray(250) }
            try await wait("目标窗口未收到焦点或被遮挡") {
                app.isActive && !NSApp.isActive && NSWorkspace.shared.frontmostApplication == app && hit() == window
            }
        }
        func switchAway() async throws {
            try await wait("切出前空间未在前台") {
                NSApp.isActive && (hit() == self.board.windowNumber || hit() == self.quickPanel?.windowNumber)
            }
            try await activatePartner(partner, window: destination)
            try check(boardInBackground && board.isVisible && !tray.isVisible && hit() == destination, "切走后空间被关闭或遮挡目标")
            try check(previousApp == nil && statusHint.contains("回到空间"), "后台唤回提示或焦点来源错误")
        }

        func checkHistory() async throws {
            let paste = NSPasteboard.withUniqueName()
            var events: [(CGEvent, pid_t)] = []
            var permitted = true
            var requests = 0
            var opened = [URL]()
            let sink = ClipboardPasteEvents(hasAccess: { permitted }, requestAccess: { requests += 1 },
                                           openURL: { opened.append($0); return true },
                                           post: { events.append(($0, $1)) })
            clipboard = ClipboardController(host: self, history: ClipboardHistory(board: paste), testEvents: sink)
            let originalKey = model.preferences.clipboardShortcut
            defer {
                model.preferences.clipboardShortcut = originalKey
                clipboard.reset()
                paste.releaseGlobally()
            }
            let previous = model.surface
            model.preferences.clipboardShortcut.enabled = true
            if env["LAYER_QA_CLIPBOARD_ONLY"] == "1" {
                // Click the second row of the actual panel while the first is selected.
                // Mouse events stay local to this disposable app, like the Return test.
                func clickSecondRow(x: CGFloat) async throws {
                    let expectedEvents = events.count + 2
                    performShortcut(.clipboard)
                    try await wait("鼠标测试小窗未显示") { self.clipboard.panel?.isKeyWindow == true }
                    try await waitForTray(90)
                    guard let window = clipboard.panel, clipboard.results.count >= 2,
                          clipboard.selected(in: clipboard.results)?.id == clipboard.results.first?.id
                    else { throw LayerError("鼠标测试没有默认选中首项") }
                    let point = CGPoint(x: x, y: window.contentLayoutRect.height - 172)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        guard let mouse = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                        else { throw LayerError("无法生成历史记录单击") }
                        NSApp.postEvent(mouse, atStart: false)
                    }
                    try await wait("单击未关闭小窗或没有生成粘贴指令") { events.count >= expectedEvents }
                    try check(clipboard.panel == nil && events.count == expectedEvents && requests == 0 && opened.isEmpty
                              && events.suffix(2).map { $0.0.type } == [.keyDown, .keyUp]
                              && events.suffix(2).allSatisfy { $0.1 == pid && $0.0.flags == .maskCommand
                                  && $0.0.getIntegerValueField(.keyboardEventKeycode) == 9 },
                              "单击重复粘贴、请求授权或发往错误应用")
                }
                guard let url = Bundle.main.url(forResource: "Ridge", withExtension: "png")
                else { throw LayerError("未找到图片样本") }
                let bytes = try Data(contentsOf: url)
                paste.clearContents()
                try check(paste.setData(bytes, forType: .png), "未能准备图片")
                clipboard.history.capture()
                try Exchange.copyString("单击文字样本", to: paste)
                try await clickSecondRow(x: 42)
                try check(paste.data(forType: .png) == bytes, "单击缩略图粘贴了其他内容")
                try await clickSecondRow(x: 175)
                try check(paste.string(forType: .string) == "单击文字样本", "单击正文粘贴了其他内容")
                print("QA clipboard single click on unselected image and text rows passed")
                events.removeAll()
                clipboard.clear()
            }
            try Exchange.copyString("后台暂存，继续写作", to: paste)
            let change = paste.changeCount
            func focusState(_ when: String) {
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                print("QA clipboard", when, "frontmost partner", front == pid, "partner", partner.isActive,
                      "Layer", NSApp.isActive, "nonactivating", clipboard.panel?.styleMask.contains(.nonactivatingPanel) == true,
                      "surface", model.surface, "board key", board.isKeyWindow, "tray", tray.isVisible)
            }
            try await wait("打开剪贴板前目标应用未就绪") { partner.isActive && !NSApp.isActive }
            focusState("before")
            performShortcut(.clipboard)
            try await wait("剪贴板小窗没有获得键盘焦点") { self.clipboard.panel?.isKeyWindow == true }
            focusState("opened")
            try check(clipboard.panel?.styleMask.contains(.nonactivatingPanel) == true
                && !board.isKeyWindow && !tray.isVisible && model.surface == previous, "剪贴板小窗唤回了工作台")
            try await wait("搜索框无法接收键盘输入") { self.clipboard.panel?.firstResponder is NSTextView }
            try await wait("剪贴板小窗切换了前台应用") {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && self.clipboard.panel?.isKeyWindow == true
            }
            focusState("typing")
            clipboard.saveToInbox()
            await model.importTask?.value
            try await wait("暂存后剪贴板小窗未关闭或未交回焦点") {
                self.clipboard.panel == nil && partner.isActive && !NSApp.isActive && hit() == destination
            }
            try check(paste.changeCount == change && model.surface == previous && !tray.isVisible
                && model.state.list(Folder.inboxID).first?.body == "后台暂存，继续写作", "历史暂存改写了剪贴板或改变工作区")
            // Use real focus changes and a private pasteboard, intercepting before posting to macOS.
            func enter() async throws {
                performShortcut(.clipboard)
                try await wait("粘贴小窗未准备好") {
                    self.clipboard.panel?.isKeyWindow == true && self.clipboard.panel?.firstResponder is NSTextView
                }
                guard let window = clipboard.panel, let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                    isARepeat: false, keyCode: 36) else { throw LayerError("无法发送回车") }
                clipboard.query = "继续写作"
                window.sendEvent(key)
                try check(permitted ? clipboard.panel == nil : clipboard.showingPasteHelp && clipboard.panel != nil,
                          "回车后小窗或授权引导状态错误")
            }
            func checkPaste(to target: NSRunningApplication, expectedRequests: Int) async throws {
                let before = events.count
                try check(target.isActive, "打开剪贴板前目标已失去焦点")
                try await enter()
                try await wait("回车未生成定向粘贴") { events.count >= before + 2 }
                let pair = events.dropFirst(before)
                try check(pair.map { $0.0.type } == [.keyDown, .keyUp] && pair.allSatisfy { event, destination in
                    destination == target.processIdentifier && event.getIntegerValueField(.keyboardEventKeycode) == 9
                        && event.flags == .maskCommand
                } && paste.string(forType: .string) == "后台暂存，继续写作" && target.isActive
                    && requests == expectedRequests && opened.count == expectedRequests,
                    "粘贴指令、目标进程、所选内容或授权次数错误")
            }
            try Exchange.copyString("另一条记录", to: paste)
            try await checkPaste(to: partner, expectedRequests: 0)
            try await enter()
            try Exchange.copyString("切勿误粘贴", to: paste)
            try await waitForTray(160)
            try check(events.count == 2 && paste.string(forType: .string) == "切勿误粘贴", "内容已变更仍发出粘贴")
            permitted = false
            try await enter()
            try check(events.count == 2 && paste.string(forType: .string) == "后台暂存，继续写作"
                && requests == 0 && opened.isEmpty, "无权限时未保留复制结果或主动请求了权限")
            if let testRoot { try await trayShot("clipboard-permission", window: clipboard.panel, root: testRoot) }
            focusState("permission guide")
            try check(clipboard.panel?.isKeyWindow == true && clipboard.showingPasteHelp, "权限提示未保持可交互")
            try await escape()
            try check(clipboard.panel == nil && requests == 0 && opened.isEmpty, "手动粘贴仍申请了权限")
            try await enter()
            try check(clipboard.openPasteSettings() && clipboard.panel == nil && requests == 1
                      && opened.count == 1 && opened.first?.query == "Privacy_Accessibility", "权限按钮未打开对应设置")
            permitted = true
            try await waitForTray(150)
            try check(clipboard.canPasteAcrossApps && events.count == 2, "未识别授权或自动重放了粘贴")
            try await checkPaste(to: partner, expectedRequests: 1)
            if env["LAYER_QA_CLIPBOARD_ONLY"] == "1" {
                guard let secondID = pid_t(env["LAYER_QA_SECOND_PARTNER"] ?? ""), secondID != pid,
                      let second = NSRunningApplication(processIdentifier: secondID),
                      second.bundleIdentifier == "cn.chenstudio.Layer.secondpartner.\(token)",
                      let secondWindow = Int(env["LAYER_QA_SECOND_DESTINATION"] ?? "")
                else { throw LayerError("未找到第二个配对的粘贴测试窗口") }
                try await activatePartner(second, window: secondWindow)
                try await checkPaste(to: second, expectedRequests: 1)
                try await activatePartner(partner, window: destination)
                try await checkPaste(to: partner, expectedRequests: 1)
                permitted = false
                try await enter()
                try await escape()
                try check(!clipboard.canPasteAcrossApps && events.count == 8 && requests == 1 && opened.count == 1,
                          "撤销权限后仍粘贴或重复请求授权")
                print("QA clipboard one grant across two apps and revocation passed")
            }
            print("QA clipboard Return directed Command-V, changed pasteboard cancellation and permission guide passed")
            print("QA clipboard history panel preserved partner focus, clipboard and original surface passed")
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
        try await activatePartner(partner, window: destination)
        if env["LAYER_QA_CLIPBOARD_ONLY"] == "1" {
            try check(model.surface == .hidden && !board.isVisible, "测试前工作区未隐藏")
            try await checkHistory()
            try check(!board.isVisible, "暂存后打开了工作台")
            return
        }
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
        try await checkHistory()
        try check(boardInBackground && !tray.isVisible && model.page == .draft && model.editor == draft
            && model.currentID == folder, "历史暂存改变了后台工作台或草稿")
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
        try await activatePartner(partner, window: destination)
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
