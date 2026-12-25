#if DEBUG || LAYER_QA
import AppKit
import LayerCore

/// These are direct calls to our own view's handlers with local fixture events.
/// No CGEvent, NSApp.postEvent, Accessibility automation or general pasteboard access.
extension AppDelegate {
    func inspectInteractions() async throws {
        guard let model else { throw LayerError("没有打开工作区") }
        func check(_ value: @autoclosure () -> Bool, _ name: String) throws {
            if !value() { throw LayerError("交互检查未通过" + name) }
        }
        func pause(_ delay: UInt64 = 150) async { try? await Task.sleep(nanoseconds: delay * 1_000_000) }
        let original = model.currentID
        let initial = model.items
        model.open(original, as: .board)
        await pause(230)
        guard let canvas = model.canvas, let poster = model.items.first, let start = poster.placement else {
            throw LayerError("找不到画布或主图")
        }
        func mouse(_ kind: NSEvent.EventType, _ local: CGPoint, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            guard
                let event = NSEvent.mouseEvent(
                    with: kind, location: canvas.convert(local, to: nil), modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: board.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)
            else { throw LayerError("测试鼠标事件无法生成") }
            return event
        }
        model.selection = []
        model.camera = Camera()
        canvas.sync()
        guard let cards = canvas.accessibilityChildren() as? [CanvasCardElement], let hero = cards.first else {
            throw LayerError("画布没有向辅助功能提供资料")
        }
        let label = hero.accessibilityLabel() ?? ""
        let frame = hero.accessibilityFrame()
        let hit = canvas.accessibilityHitTest(CGPoint(x: frame.midX, y: frame.midY)) as? CanvasCardElement
        try check(cards.count == initial.count && hit === hero && !frame.isEmpty, "画布辅助功能的元素与命中框")
        try check(label.contains(poster.title) && label.contains(model.current.name), "画布辅助功能缺少标题或位置")
        try check(hero.accessibilityPerformPress() && hero.isAccessibilitySelected(), "画布辅助功能选中")
        try check(canvas.accessibilitySelectedChildren()?.count == 1, "画布辅助功能选择数量")
        model.push(.preview(poster.id))
        try check(
            canvas.accessibilityChildren()?.isEmpty == true && hero.accessibilityLabel() == nil
                && !hero.accessibilityPerformPress(), "预览内泄露或激活底层画布")
        model.back()
        model.collapse(restoreFocus: false, immediately: true)
        try check(
            !hero.isAccessibilityElement() && hero.accessibilityLabel() == nil && hero.accessibilityFrame() == .zero
                && !hero.accessibilityPerformPress(), "窗口收起后旧的辅助功能引用仍然有效")
        model.open(original, as: .board)
        await pause(200)
        model.selection = []
        model.camera = Camera()
        canvas.sync()
        print("QA canvas accessibility labels, selection, hit testing and dismissal passed")
        let box = CGRect(x: 0, y: 0, width: canvas.bounds.width - 8, height: canvas.bounds.height - 55)
        canvas.mouseDown(with: try mouse(.leftMouseDown, box.origin))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: box.maxX, y: box.maxY)))
        canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: box.maxX, y: box.maxY)))
        try check(model.selection.count == initial.count, "框选")
        model.select(poster.id)
        canvas.sync()
        let center = CGPoint(x: start.rect.midX, y: start.rect.midY)
        canvas.mouseMoved(with: try mouse(.mouseMoved, center))
        canvas.displayIfNeeded()
        guard let controls = canvas.subviews.first(where: { $0 is BoardActionView && !$0.isHidden }),
            start.rect.contains(controls.frame)
        else { throw LayerError("图片的悬停操作区不可见") }
        let eye = CGPoint(x: controls.frame.minX + 17, y: controls.frame.midY)
        canvas.mouseMoved(with: try mouse(.mouseMoved, eye))
        canvas.mouseDown(with: try mouse(.leftMouseDown, eye))
        try check(model.previewID == poster.id && quickPanel?.isVisible == true, "画布悬停预览按钮无效")
        model.back()
        canvas.mouseMoved(with: try mouse(.mouseMoved, center))
        let moved = CGPoint(x: center.x + 34, y: center.y + 28)
        canvas.mouseDown(with: try mouse(.leftMouseDown, center))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, moved, .option))
        canvas.mouseUp(with: try mouse(.leftMouseUp, moved, .option))
        canvas.sync()
        guard let next = model.state.cards[poster.id]?.placement else { throw LayerError("图片移动后缺少坐标") }
        try check(abs(next.x - start.x - 34) < 0.01 && abs(next.y - start.y - 28) < 0.01, "移动偏差")
        let bottom = CGPoint(x: next.rect.maxX + 3.5, y: next.rect.maxY + 3.5)
        let end = CGPoint(x: bottom.x + 48, y: bottom.y + 29)
        canvas.mouseDown(with: try mouse(.leftMouseDown, bottom))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, end))
        canvas.mouseUp(with: try mouse(.leftMouseUp, end))
        canvas.sync()
        guard let after = model.state.cards[poster.id]?.placement else { throw LayerError("缩放后没有位置") }
        try check(
            after.width > next.width && abs(after.height - BoardLayout.height(for: poster, width: after.width)) < 0.01,
            "图片等比调整")
        model.arrange(.front)
        model.arrange(.grid)
        model.undo()
        try check(model.state.cards[poster.id]?.placement?.width == after.width, "重新排列撤销")
        model.undo()
        model.undo()
        model.undo()
        model.clearNotice()
        canvas.sync()
        try check(model.state.cards[poster.id]?.placement == start, "还原层级和坐标")
        canvas.mouseDown(with: try mouse(.leftMouseDown, center))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, moved))
        try check(canvas.cancelInteraction(), "取消移动")
        canvas.mouseUp(with: try mouse(.leftMouseUp, moved))
        try check(model.state.cards[poster.id]?.placement == start && model.items.map(\.id) == initial.map(\.id), "取消改变了内容")
        model.open(original, as: .tray)
        await pause()
        func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
            guard let w = mainWindow,
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                    characters: chars,
                    charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
            else { throw LayerError("无法创建本机按键样本") }
            return routeKey(event, in: w)
        }
        model.select(poster.id)
        _ = try key(125, "\u{f701}", .shift)
        try check(model.selection.count == 2, "Shift 连选")
        _ = try key(49, " ")
        try check(model.page == .preview(initial[1].id), "空格预览")
        _ = try key(53, "\u{1b}")
        _ = try key(1, "s", .command)
        try check(model.page == .folderForm(.save) && model.chosen.count == 2, "键盘保存所选")
        _ = try key(53, "\u{1b}")
        _ = try key(15, "r", .command)
        _ = try key(36, "\r", .command)
        await pause()
        try check(model.page == .draft, "键盘追加续记")
        model.edit(\.body, "用键盘提交的续记")
        let before = model.currentNotes.count
        if let editor = mainWindow?.firstResponder as? NSTextView {
            editor.setMarkedText(
                "changci", selectedRange: NSRange(location: 7, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0))
            if editor.hasMarkedText() {
                let intercepted = try key(36, "\r", .command)
                try check(!intercepted && model.currentNotes.count == before, "选词期间误提交")
                print("QA composition guard passed")
            }
            editor.unmarkText()
        }
        model.edit(\.body, "用键盘提交的续记")
        _ = try key(36, "\r", .command)
        try check(model.currentNotes.count == before + 1 && model.page == .timeline, "续记提交")
        _ = try key(53, "\u{1b}")
        _ = try key(3, "f", .command)
        model.search.word = "场次"
        model.query()
        _ = try key(36, "\r")
        model.search.word = "马上换词，取消原来的回车"
        model.query()
        try await waitForSearch()
        try check(model.page == .search && model.search.results.isEmpty, "换词后打开了上一次搜索")
        model.search.word = "用键盘提交"
        model.query()
        _ = try key(36, "\r")
        try await waitForSearch()
        try check(model.page == .timeline && model.foundEntry == model.currentNotes.first?.id, "搜索回车定位")
        print("QA immediate Return and changed search cancellation passed")
        _ = try key(53, "\u{1b}")
        _ = try key(53, "\u{1b}")
        try check(model.page == .search && model.search.word == "用键盘提交", "Esc 返回搜索")
        _ = try key(53, "\u{1b}")
        _ = try key(6, "z", .command)
        try check(model.currentNotes.count == before, "撤销本次续记")
        _ = try key(6, "z", [.command, .shift])
        try check(model.currentNotes.count == before + 1, "重做本次续记")
        model.undo()
        model.clearNotice()
        model.open(original, as: .tray)
        print("QA marquee, move, resize, cancel, undo, keyboard routing passed")
    }
}
#endif
