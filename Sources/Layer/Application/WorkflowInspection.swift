#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    /// Read the completed 1.3 scenario with a later binary. The archived
    /// project, both sides of each journal link, and the inbox must survive.
    func inspectWorkflowUpgrade() async throws {
        guard let model, let folder = model.state.collections(archived: true).first,
            let entry = model.state.notes(folder.id).first(where: { $0.cardIDs?.count == 2 }),
            let links = entry.cardIDs, links.allSatisfy({ model.state.referencing($0).contains(entry) }),
            model.state.list(folder.id).count == 4, model.state.list(Folder.inboxID).count == 34
        else { throw LayerError("1.3 写入的工作夹、整理记录或双向续记不完整") }
        model.archive(folder.id, false)
        model.open(folder.id, as: .tray)
        model.viewLinks(entry.id)
        model.previewWorkflow(links[0])
        guard model.previewID == links[0], quickPanel?.parent === tray else { throw LayerError("升级后无法从续记打开海报") }
        model.previewStep(1)
        guard model.previewID == links[1], model.state.activeCard(links[1])?.documentKind == .pdf else {
            throw LayerError("升级后未能翻到关联的手册")
        }
        model.back()
        model.back()
        model.makeChecklist(model.items)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        model.copyTakeout(TransferSelection(model.inChecklist).text, to: board)
        guard board.string(forType: .string)?.contains("tide.example") == true,
            TransferSelection(model.inChecklist).attachments.count == 2
        else { throw LayerError("升级后多选托盘内容错误") }
        model.back()
        model.open(Folder.inboxID, as: .tray)
        guard model.resumeFolder?.id == folder.id else { throw LayerError("升级后未能继续项目") }
        model.showOrganizer()
        model.inboxFilter = .link
        model.previewWorkflow()
        guard let id = model.previewID, model.state.activeCard(id)?.kind == .link else {
            throw LayerError("升级后整理暂存区无法预览网址")
        }
        model.back()
        model.back()
        model.beginSearch()
        model.search.word = "以手册为准"
        model.query()
        try await waitForSearch()
        model.copySearchResult(entry.id, to: board)
        guard board.string(forType: .string) == entry.body else { throw LayerError("升级后未能取用原来的续记") }
        model.collapse(restoreFocus: false, immediately: true)
        print(
            "QA workflow upgrade passed archived project=4 inbox=34 entry links=2 preview, takeout, resume, organizer and search"
        )
    }

    /// Exercise the field editor on both surfaces, including its lifetime
    /// across immediate dismissal and a round trip to an independent preview.
    func inspectSearchEditing() async throws {
        guard let model else { throw LayerError("未启动工作区") }
        model.preferences = Preferences()
        model.finishLesson()
        model.open(as: .tray)
        model.collect([.text("放映场次和地点")])
        for _ in 0..<160 where model.importing > 0 { try await waitForTray(20) }
        guard model.items.count == 1, let id = model.items.first?.id else { throw LayerError("搜索测试资料未就绪") }
        func field(in window: NSWindow) async throws -> NSTextView {
            for _ in 0..<100 {
                if let editor = window.firstResponder as? NSTextView, editor.isEditable, editor.window === window {
                    return editor
                }
                try await waitForTray(20)
            }
            throw LayerError("搜索框未获得焦点")
        }
        func key(_ window: NSWindow, _ code: UInt16, _ value: String, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
            guard
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: value, charactersIgnoringModifiers: value,
                    isARepeat: false, keyCode: code)
            else { throw LayerError("无法创建窗口内按键") }
            return routeKey(event, in: window)
        }
        for i in 0..<12 {
            model.open(as: i.isMultiple(of: 2) ? .tray : .board)
            guard let window = mainWindow else { throw LayerError("窗口未显示") }
            model.beginSearch()
            let editor = try await field(in: window)
            if i < 2 {
                editor.setMarkedText(
                    "changci", selectedRange: NSRange(location: 7, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0))
                guard editor.hasMarkedText(), try !key(window, 49, " "), try !key(window, 36, "\r"),
                    model.previewID == nil, model.page == .search
                else { throw LayerError("选词被空格或回车打断") }
                editor.insertText("场次", replacementRange: editor.markedRange())
                for _ in 0..<60 where model.search.word != "场次" { try await waitForTray(15) }
                guard model.search.word == "场次" else { throw LayerError("选词未提交到搜索框") }
            } else {
                model.search.word = "场次"
                model.query()
            }
            try await waitForSearch()
            guard model.search.results.first?.id == id else { throw LayerError("未返回当前搜索结果") }
            if i % 3 == 0 {
                guard try key(window, 16, "y", .command), model.previewID == id, let panel = quickPanel else {
                    throw LayerError("未能从搜索框打开预览")
                }
                try await waitForTray(90)
                guard try key(panel, 49, " "), model.page == .search, model.search.word == "场次" else {
                    throw LayerError("关闭预览后未保留查询")
                }
                _ = try await field(in: window)
            }
            switch i % 3 {
            case 0: model.back()
            case 1: model.collapse(restoreFocus: false, immediately: true)
            default: model.openFocusedResult()
            }
            try await waitForTray(65)
            guard model.page == nil, (window.firstResponder as? NSTextView)?.isEditable != true else {
                throw LayerError("关闭搜索后输入焦点没有释放")
            }
            model.collapse(restoreFocus: false, immediately: true)
        }
        print("QA search focus passed 12 cycles, marked text, preview return, back, collapse and open result")
        model.open(as: .board)
        model.collect([.text("放映甲"), .text("放映乙"), .text("放映丙")])
        for _ in 0..<160 where model.importing > 0 { try await waitForTray(20) }
        guard model.items.count == 4, let canvas = model.canvas else { throw LayerError("画布搜索样例未就绪") }
        let cards = model.items, ids = cards.map(\.id)
        model.fitBoard()
        canvas.sync()
        let hidden = CanvasCardElement(ids[1], in: canvas)
        try model.library.makeStack([ids[1], ids[3]], in: model.currentID, top: ids[3])
        model.refresh()
        canvas.sync()
        model.select(ids[0])
        model.step(1, extend: true)
        guard model.selection == [ids[0], ids[2]], !hidden.isAccessibilityElement(),
            !hidden.accessibilityPerformPress() else { throw LayerError("连选或读屏操作越过了可见范围") }
        model.select(ids[3])
        guard model.selection == [ids[1], ids[3]] else { throw LayerError("主动点叠顶未选中整叠") }
        model.beginSearch()
        model.search.word = cards[1].body
        model.query()
        try await waitForSearch()
        model.openFocusedResult()
        try await waitForTray(120)
        canvas.sync()
        let top = CanvasCardElement(ids[3], in: canvas)
        guard model.selection == [ids[1]], model.selected.map(\.id) == [ids[1]], top.isAccessibilitySelected(),
            top.accessibilityLabel()?.contains("已选 1 项") == true, canvas.accessibilitySelectedChildren()?.count == 1
        else { throw LayerError("搜索叠内单项后选区或读屏范围不正确") }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        model.deliverCopy(model.selected, to: pasteboard)
        guard pasteboard.string(forType: .string) == cards[1].body else { throw LayerError("叠内复制带出了其他卡片") }
        model.back()
        try await waitForSearch()
        guard model.page == .search, model.search.word == cards[1].body,
            model.stacks.cover(ids[1]) == ids[3] else { throw LayerError("返回时丢失检索或改动了叠放") }
        print("QA folded search selection, private copy, visible range, accessibility and return passed")
        guard let window = mainWindow else { throw LayerError("搜索框窗口已关闭") }
        model.search.word = "放映"
        model.query()
        guard try key(window, 125, "\u{f701}") else { throw LayerError("检索期间没有收到方向键") }
        try await waitForSearch()
        guard model.search.results.count == 4, model.search.focus == 1 else { throw LayerError("结果增多时焦点未移动") }
        model.search.word = "场次"
        model.query()
        guard try key(window, 125, "\u{f701}"), try key(window, 36, "\r") else { throw LayerError("未收到连续检索按键") }
        try await waitForSearch()
        guard model.page == nil, model.selection == [id] else { throw LayerError("快速改词后回车没有打开唯一命中") }
        model.back()
        model.search.word = "不匹配任何放映资料"
        model.query()
        model.stepSearch(1)
        model.openFocusedResult()
        try await waitForSearch()
        guard model.page == .search, model.search.results.isEmpty, model.search.focus == 0 else {
            throw LayerError("空结果打开了旧条目或焦点越界")
        }
        print("QA changing query with arrows and Return passed for 4, 1 and 0 results")
        model.back()
        let destination = try model.library.createFolder("移动目标")
        guard let folder = model.state.folder(destination) else { throw LayerError("缺少移动目标") }
        for expected: Set<UUID> in [[ids[1]], [ids[3]], [ids[0], ids[2]]] {
            if expected.count == 1, let target = expected.first, let card = model.state.cards[target] {
                model.beginSearch()
                model.search.word = card.body
                model.query()
                try await waitForSearch()
                model.openFocusedResult()
            } else {
                model.select(ids[0])
                model.step(1, extend: true)
            }
            guard model.selection == expected else { throw LayerError("移动前选区已扩大") }
            model.moveForm(model.selected)
            model.move(to: folder)
            guard Set(model.state.list(destination).map(\.id)) == expected else { throw LayerError("移动范围错误") }
            model.undo()
            guard model.items.count == 4, model.stacks.cover(ids[1]) == ids[3] else { throw LayerError("撤销移动后叠放未恢复") }
            model.selection = expected
            model.preferences.firstDelete = true
            model.askRemoval(.items(model.selected.map(\.id)))
            model.removeConfirmed()
            guard Set(ids.filter { model.state.activeCard($0) == nil }) == expected else { throw LayerError("移除范围错误") }
            model.undo()
            guard model.items.count == 4, model.stacks.cover(ids[1]) == ids[3] else { throw LayerError("撤销移除后叠放未恢复") }
        }
        print("QA move, remove and undo passed for hidden hit, cover hit and visible range")
    }

    private func inspectBoardButtons(_ root: URL) async throws {
        guard let model, let view = board.contentView else { throw LayerError("没有工作台") }
        func findButton(_ kind: BoardMenu, in view: NSView) -> BoardPopupButton? {
            if let button = view as? BoardPopupButton, button.kind == kind,
                !button.isHiddenOrHasHiddenAncestor
            {
                return button
            }
            for child in view.subviews {
                if let button = findButton(kind, in: child) { return button }
            }
            return nil
        }
        func checkButton(_ kind: BoardMenu) async throws {
            let title = kind.rawValue
            guard let button = findButton(kind, in: view), button.bounds.width == 38,
                button.bounds.height >= 36
            else { throw LayerError("工具栏按钮缺失或过小 · " + title) }
            var opened = 0
            let token = NotificationCenter.default.addObserver(
                forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
            ) { note in
                MainActor.assumeIsolated {
                    guard let menu = note.object as? NSMenu else { return }
                    if menu.title == title { opened += 1 }
                    RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                        MainActor.assumeIsolated { menu.cancelTrackingWithoutAnimation() }
                    }
                }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            for x in [5, button.bounds.midX, button.bounds.maxX - 5] {
                let local = CGPoint(x: x, y: button.bounds.midY)
                guard view.hitTest(button.convert(local, to: view.superview)) === button else {
                    throw LayerError("工作台按钮被挡住 · \(title) · \(x)")
                }
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard
                        let event = NSEvent.mouseEvent(
                            with: type, location: button.convert(local, to: nil), modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: board.windowNumber,
                            context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                    else { throw LayerError("无法点击工作台按钮") }
                    NSApp.postEvent(event, atStart: false)
                }
                try await waitForTray(230)
            }
            guard opened == 3 else { throw LayerError("工具栏菜单没有打开 · \(title) · \(opened)/3") }
            print("QA board \(title) left, center, right opened native menu passed")
        }
        let selection = model.selection
        model.selection = []
        try await trayShot("flow-board-add", window: board, root: root)
        try await checkButton(.add)
        guard let add = footerMenu(.add), add.item(withTitle: "添加文件…")?.keyEquivalent == "o",
              add.item(withTitle: "插件")?.submenu?.item(withTitle: "插件库…") != nil
        else { throw LayerError("添加菜单缺少文件或插件入口") }
        model.selection = selection
        try await trayShot("flow-board-menu", window: board, root: root)
        try await checkButton(.layout)
        try await checkButton(.more)
        guard let more = footerMenu(.more), more.item(withTitle: "打开多选托盘") != nil,
            more.item(withTitle: "导出所选…") != nil
        else { throw LayerError("更多菜单缺少托盘或导出入口") }
        func choose(_ title: String) throws {
            guard let menu = footerMenu(.layout), let item = menu.item(withTitle: title), item.isEnabled else {
                throw LayerError("不可用的排列命令 · \(title) · 已选 \(model.selection.count)，共 \(model.items.count)")
            }
            menu.performActionForItem(at: menu.index(of: item))
        }
        let originals = model.items
        try choose("叠放所选 \(originals.count) 项")
        guard model.selectionInStack, model.spread.count == 1, model.items.count == originals.count else {
            throw LayerError("叠放失败")
        }
        try await trayShot("flow-stack", window: board, root: root)
        try choose("拆开叠放")
        guard !model.selectionInStack, model.spread.count == originals.count, model.selection.count == originals.count,
            originals.allSatisfy({ model.state.cards[$0.id]?.placement?.rect == $0.placement?.rect })
        else { throw LayerError("没有还原叠放前的位置") }
        try choose("全部按网格排列")
        guard model.spread.count == originals.count, !model.selectionInStack else {
            throw LayerError("网格排列不应折叠卡片")
        }
        model.clearNotice()
        print("QA board stack, restore placement and arrange without folding passed")
    }

    /// All operations use an isolated QA library, a private pasteboard and a synthetic drag result.
    func inspectWorkflow(_ root: URL, takeoutOnly: Bool = false) async throws {
        guard let model else { throw LayerError("未启动工作区") }
        func check(_ value: @autoclosure () -> Bool, _ name: String) throws {
            if !value() { throw LayerError("工作流程检查失败 · " + name) }
        }
        func settle() async throws {
            for _ in 0..<240 where model.importing > 0 { try await Task.sleep(nanoseconds: 40_000_000) }
            try check(model.importing == 0, "导入未结束")
        }
        func shot(_ name: String) async throws {
            try await trayShot("flow-" + name, window: mainWindow, root: root)
        }
        func press(
            _ code: UInt16 = 49, _ value: String = " ", flags: NSEvent.ModifierFlags = [],
            repeating: Bool = false, handled: Bool = true
        ) throws {
            guard let window = quickPanel ?? mainWindow,
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: value, charactersIgnoringModifiers: value, isARepeat: repeating, keyCode: code),
                routeKey(event, in: window) == handled
            else { throw LayerError("取用流程按键处理不符预期 · \(code)") }
        }
        func handleFor(_ cards: [Card]) -> PickUpArea.HitView? {
            guard let rootView = mainWindow?.contentView else { return nil }
            let ids = Set(cards.map(\.id))
            func match(_ view: NSView) -> PickUpArea.HitView? {
                if let handle = view as? PickUpArea.HitView, let group = handle.transfer,
                    Set(group.map(\.id)) == ids, !handle.isHiddenOrHasHiddenAncestor
                {
                    let visible = handle.bounds.intersection(handle.visibleRect)
                    guard visible.width >= 16, visible.height >= 16 else { return nil }
                    let point = NSPoint(x: visible.midX, y: visible.midY)
                    if rootView.hitTest(handle.convert(point, to: rootView.superview)) === handle { return handle }
                }
                for child in view.subviews {
                    if let found = match(child) { return found }
                }
                return nil
            }
            return match(rootView)
        }
        func hasHandle(_ cards: [Card]) -> Bool { handleFor(cards) != nil }
        let paste = NSPasteboard.withUniqueName()
        func click(_ cards: [Card], flags: NSEvent.ModifierFlags = [], dragTypes: [NSPasteboard.PasteboardType] = []) async throws
        {
            guard let hit = handleFor(cards), let window = hit.window else {
                throw LayerError("托盘条目不可点击 · \(cards.map(\.title).joined(separator: "、"))")
            }
            var point = hit.convert(NSPoint(x: hit.bounds.midX, y: hit.bounds.midY), to: nil)
            let count = paste.changeCount
            var captured: [NSPasteboardItem] = []
            hit.testDrag = { captured += $0.items }
            defer { hit.testDrag = nil }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                if type == .leftMouseDragged { point.x += dragTypes.isEmpty ? 1 : 12 }
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                    )
                else { throw LayerError("不能构造点按事件") }
                switch type {
                case .leftMouseDown: hit.mouseDown(with: event)
                case .leftMouseDragged:
                    hit.mouseDragged(with: event)
                    if !dragTypes.isEmpty {
                        for _ in 0..<200 where captured.isEmpty { try await waitForTray(15) }
                    }
                default: hit.mouseUp(with: event)
                }
            }
            try check(captured.count == dragTypes.count, "拖出数量不对或点按触发拖动")
            for (item, kind) in zip(captured, dragTypes) {
                try check(item.types.contains(kind), "拖出内容类型不正确")
            }
            try check(dragTypes.isEmpty || paste.changeCount == count, "拖动触发重复复制")
        }
        defer { paste.releaseGlobally() }
        NSApp.appearance = NSAppearance(named: .aqua)
        model.preferences = Preferences()
        model.preferences.width = 360
        if takeoutOnly {
            // Only scripted events and fixtures should enter these windows.
            board.contentView?.unregisterDraggedTypes()
            tray.contentView?.unregisterDraggedTypes()
        }
        model.chooseMode(.board, on: Self.pointerScreen)
        model.sampleFolder()
        try await settle()
        let folder = model.current
        let cards = model.items
        guard let photo = cards.first(where: { $0.kind == .image }),
            let pdf = cards.first(where: { $0.kind == .file }),
            let quote = cards.first(where: { $0.kind == .quote })
        else { throw LayerError("示例资料不全") }
        model.selection = Set(cards.map(\.id))
        model.clearNotice()
        if takeoutOnly { try await inspectBoardButtons(root) }
        let originalView = model.position
        model.takeoutTestBoard = paste
        defer { model.takeoutTestBoard = nil }
        model.makeChecklist(cards)
        try check(model.surface == .tray && model.keepsTrayOpen && !board.isVisible, "工作台切换到多选托盘")
        try await shot("batch")
        try check(hasHandle([photo, pdf]) && hasHandle([photo]) && hasHandle([pdf]), "整组或单项拖出区域不可用")
        if takeoutOnly {
            let twoText = TransferSelection(cards).text
            let h = tray.frame.height
            try await click([quote])
            try check(paste.string(forType: .string) == quote.body && tray.frame.height == h, "文字点击复制或窗口跳动")
            try await click([quote], dragTypes: [.string])
            try await click(twoText, dragTypes: [.string])
            try await click([photo, pdf], dragTypes: [.fileURL, .fileURL])
            try await click(twoText)
            try check(paste.string(forType: .string) == twoText.map(\.body).joined(separator: "\n\n"), "整组文字复制")
            try await click([photo])
            try check(paste.data(forType: .png) != nil, "图片点击复制")
            try await click([pdf])
            try check(paste.string(forType: .fileURL) != nil, "文件点击复制")
            let count = paste.changeCount
            try await click([pdf], flags: .command)
            try await click([photo], flags: .command)
            try check(model.takeoutSelection == Set([photo.id, pdf.id]) && paste.changeCount == count, "选择时改写剪贴板")
            try await click([photo], dragTypes: [.fileURL, .fileURL])
            try await click([quote], dragTypes: [.string])
            try await click([pdf])
            try check(paste.pasteboardItems?.count == 2, "多选复制")
            try await shot("selected")
            try await click([quote], flags: .shift)
            try check(model.takeoutSelection?.contains(quote.id) == true && model.takeoutSelection?.contains(photo.id) == true, "连续选择")
            try press(0, "a", flags: .command)
            try await click([quote], dragTypes: [.string, .URL, .fileURL, .fileURL])
            try press(8, "c", flags: .command)
            try check(paste.pasteboardItems?.count == cards.count && model.page == .checklist, "混合复制触发重复面板")
            let partial = Set([quote.id, pdf.id])
            for card in cards where !partial.contains(card.id) { try await click([card], flags: .command) }
            try press(36, "\r", flags: .command)
            let expected = Portable.checklist(cards.filter { partial.contains($0.id) })
            try check(paste.string(forType: .string) == expected, "清单包含未选资料或顺序改变")
            // The text header had no hit view when only attachments were marked.
            for _ in 0..<50 where !hasHandle(twoText) { try await waitForTray(20) }
            try await click(twoText, dragTypes: [.string])
            try await click(twoText)
            try check(paste.string(forType: .string) == quote.body, "组标题带出了其他文字")
            try await click([photo, pdf], dragTypes: [.fileURL])
            try await click([photo, pdf])
            try check(paste.string(forType: .fileURL) != nil && paste.pasteboardItems?.count == 1, "附件组多带未选资料")
            try await click([quote], flags: .command)
            try await click([pdf], flags: .command)
            let untouched = paste.changeCount
            for hovered in [quote.id, nil] {
                model.workflowHover = hovered
                try press(8, "c", flags: .command)
                try press(36, "\r", flags: .command)
            }
            try await waitForTray(120)
            try check(paste.changeCount == untouched, "取消全部勾选后改写了剪贴板")
            try check(!hasHandle(twoText) && !hasHandle([photo, pdf]), "空选区仍可拖出整组")
            try check(model.takeoutItems(twoText).isEmpty, "清零后过期的组标题仍可取用")
            try await click([quote])
            try check(paste.string(forType: .string) == quote.body, "清零后不能单独点取")
            model.takeoutSelection = nil
            model.clearNotice()
            print("QA takeout click text, section, image, file, multi-select, mixed copy and stable height passed")

            let beforePreview = paste.changeCount, canvasSelection = model.selection
            model.previewWorkflow(photo.id)
            let order = model.previewSequence
            try press(46, "m", flags: .command, handled: false)
            try check(model.takeoutSelection == nil && model.previewMarks(for: photo.id)?.isEmpty == true, "预览自动勾选")
            try press(46, "m")
            try press(46, "m", repeating: true)
            try await trayShot("flow-preview-mark", window: quickPanel, root: root)
            try press(124, "\u{f703}")
            try press(125, "\u{f701}")
            model.togglePreviewMark(photo.id)
            try check(model.previewID == pdf.id && model.takeoutSelection == [photo.id], "连发、翻页或过期按钮改动了勾选")
            try press(46, "m")
            try check(model.previewSequence == order && model.takeoutAnchor == pdf.id, "预览勾选改变了顺序或连选起点")
            try press()
            try check(
                model.page == .checklist && model.takeoutItems().map(\.id) == [photo.id, pdf.id]
                    && model.selection == canvasSelection && paste.changeCount == beforePreview,
                "预览勾选没有回到原托盘，或改写了画布和剪贴板")
            try press(8, "c", flags: .command)
            try check(paste.pasteboardItems?.count == 2, "预览选出的附件未能批量复制")
            let afterCopy = paste.changeCount
            model.previewWorkflow(pdf.id)
            try press(46, "m")
            try press(123, "\u{f702}")
            try press(46, "m")
            try press()
            try press(8, "c", flags: .command)
            try check(
                model.takeoutSelection?.isEmpty == true && model.takeoutItems().isEmpty && paste.changeCount == afterCopy,
                "预览清零后误取整盘")
            model.takeoutSelection = nil
            model.takeoutAnchor = nil
            // Allow SwiftUI to reattach the tray grip after closing the preview.
            try await waitForTray()
            print("QA takeout preview marks, repeat, paging, batch copy and explicit empty selection passed")
        }
        guard let screen = tray.screen else { throw LayerError("找不到多选托盘窗口") }
        let target = CGPoint(x: screen.visibleFrame.midX - 120, y: screen.visibleFrame.midY - 280)
        try useGrip(tray, to: target)
        let freePosition = model.preferences.trayPosition
        try check(freePosition != nil && model.openingSurface == .board, "临时托盘意外更改默认模式")
        let originalIDs = model.selection
        let originalChecklist = model.inChecklist
        let beforePaging = paste.changeCount
        model.workflowHover = photo.id
        try press()
        try check(model.previewID == photo.id && quickPanel?.parent === tray && model.keepsTrayOpen, "清单空格预览")
        try press(124, "\u{f703}")
        try check(model.previewID == pdf.id, "清单翻页次序")
        try press()
        try check(
            model.page == .checklist && model.inChecklist == originalChecklist && model.selection == originalIDs
                && model.takeoutSelection == nil && paste.changeCount == beforePaging,
            "单纯翻页改变了选中项或剪贴板")
        try check(
            model.preferences.trayPosition == freePosition && model.openingSurface == .board,
            "清单预览改变托盘位置或默认模式")
        model.workflowHover = quote.id
        try press(16, "y", flags: .command)
        try check(model.previewID == quote.id, "取用列表的文字预览")
        model.yieldToDestination()
        try check(
            model.page == .checklist && model.surface == .tray && quickPanel == nil && tray.isVisible,
            "切换应用后预览遮住目标窗口或清单丢失")
        model.copyTakeout(TransferSelection(model.inChecklist).text, to: paste)
        let text = paste.string(forType: .string) ?? ""
        try check(
            text.contains(quote.body) && text.contains("tide.example") && !text.contains(pdf.filename)
                && !text.contains(photo.filename) && !text.contains(root.path), "纯文字混入附件")
        let attachments = TransferSelection(model.inChecklist).attachments
        let payload = try Exchange.representations(attachments, paths: model.paths, dragging: true)
        try check(
            payload.items.count == 2 && payload.items.allSatisfy { $0.string(forType: .fileURL) != nil },
            "附件拖出格式错误")
        let drag = CardDrag()
        drag.model = model
        drag.finish([], from: folder.id)
        drag.finish(.copy, from: folder.id)
        try check(model.page == .checklist && model.inChecklist == cards, "多选托盘意外关闭")
        model.preferences.width = 320
        NSApp.appearance = NSAppearance(named: .darkAqua)
        model.excludeTakeout(pdf.id)
        model.previewWorkflow(pdf.id)
        try check(model.previewID == nil, "过期的清单按钮不能开启别的资料")
        model.workflowHover = pdf.id
        try press()
        try check(model.previewID == photo.id && !model.previewSequence.contains(pdf.id), "减号移除的附件仍在预览")
        try press()
        model.copyChecklist(to: paste)
        try check(paste.string(forType: .string) == Portable.checklist(cards.filter { $0.id != pdf.id }), "清单过滤错误")
        try await shot("batch-narrow")
        model.back()
        model.clearNotice()
        try check(model.surface == .board && model.position == originalView, "取用后视口变化")
        try check(
            model.preferences.lastModeIsTray == false && model.preferences.openTrayFirst == nil,
            "临时托盘覆盖了手动模式")
        print("QA checklist grip, temporary tray, Space, Cmd-Y, paging, exclusions and mode preservation passed")
        print("QA mixed text, links, file URLs, retry and original board passed")
        if takeoutOnly {
            guard let url = Bundle.main.url(forResource: "image", withExtension: "webp") else {
                throw LayerError("缺少测试图片")
            }
            model.collect([.file(url)])
            try await settle()
            guard let image = model.items.first(where: { $0.filename == "image.webp" }) else {
                throw LayerError("WebP 未保存")
            }
            model.clearNotice()
            model.preferences.width = 380
            model.makeChecklist([quote, image])
            try await shot("pair-dark")
            try check(tray.frame.height < 328 && hasHandle([image]) && hasHandle([quote]), "两项时托盘没有收紧")
            NSApp.appearance = NSAppearance(named: .aqua)
            try await shot("pair")
            try await click([image], dragTypes: [.fileURL])
            print("QA takeout drag gestures for row, section, selection, mixed data and WebP without copying passed")
            try await click([image])
            try check(paste.string(forType: .fileURL)?.contains("image.webp") == true, "WebP 复制错误")
            model.workflowHover = image.id
            try press()
            try check(model.previewID == image.id, "WebP 空格预览")
            try press()
            model.chooseTakeout(image.id, flags: .command)
            model.excludeTakeout(image.id)
            try await waitForTray(200)
            try check(model.inChecklist.count == 1 && model.state.activeCard(image.id) != nil, "排除波及原件")
            try check(model.takeoutItems().isEmpty && model.takeoutSubset(model.inChecklist).isEmpty, "排除唯一勾选项后误取其余资料")
            model.excludeTakeout(quote.id)
            try await shot("empty")
            try check(model.inChecklist.isEmpty && model.state.activeCard(quote.id) != nil, "排除最后一项")
            model.back()
            try check(model.surface == .board && model.page == nil, "完成后没有回到工作台")
            print("QA takeout pair compact, WebP click, Space, remove without deleting original and return passed")

            model.look(photo.id)
            try press(46, "m", handled: false)
            try press()
            model.open(Folder.inboxID, as: .board)
            model.collect([.text("展映甲"), .text("展映乙"), .web("https://show.example", title: "影展")])
            try await settle()
            guard let link = model.items.first(where: { $0.kind == .link }) else { throw LayerError("缺少整理样例") }
            model.select(link.id)
            model.showOrganizer()
            model.inboxFilter = .quote
            let beforePreview = paste.changeCount
            model.previewWorkflow()
            let order = model.previewSequence
            try check(order.count == 2 && !order.contains(link.id), "整理预览未按类型筛选")
            for _ in 0..<100 where model.previewControls.textSearch?.textView == nil { try await waitForTray(20) }
            guard let body = model.previewControls.textSearch?.textView, quickPanel?.makeFirstResponder(body) == true else {
                throw LayerError("整理预览正文未就绪")
            }
            body.setSelectedRange(NSRange(location: 0, length: 1))
            try press(46, "m", handled: false)
            body.setSelectedRange(NSRange(location: 0, length: 0))
            try press(3, "f", flags: .command)
            try press(46, "m", handled: false)
            try press(53, "\u{1b}")
            try press(46, "m")
            try press(124, "\u{f703}")
            try check(
                model.previewID == order[1] && model.previewMarks(for: order[1]) == [link.id, order[0]],
                "整理预览翻页丢失其他类型的勾选或自动勾选")
            try press(46, "m")
            try press(123, "\u{f702}")
            try press(46, "m")
            try check(model.previewSequence == order && model.organizingIDs == [link.id, order[1]], "取消勾选重排了预览")
            try press()
            try check(
                model.page == .organize && model.inboxFilter == .quote && model.selection == [link.id]
                    && paste.changeCount == beforePreview, "整理预览改动了筛选、画布或剪贴板")
            model.move(model.items.filter { model.organizingIDs.contains($0.id) }, directlyTo: folder)
            try check(model.items.map(\.id) == [order[0]], "预览后批量移动的范围错误")
            print("QA takeout organizer preview marks, text selection, find, filtered paging and move passed")
            return
        }

        NSApp.appearance = NSAppearance(named: .aqua)
        model.preferences.width = 360
        model.writeAbout([photo, pdf])
        model.edit(\.body, "首屏保留海报，放映时间以手册为准。")
        try await shot("draft")
        model.back()
        model.startEdit(.addEntry)
        try check(model.editor?.cardIDs == [photo.id, pdf.id], "草稿丢失关联")
        model.submitEditor()
        guard let entry = model.currentNotes.first else { throw LayerError("续记未保存") }
        try check(entry.cardIDs == [photo.id, pdf.id] && model.state.referencing(pdf.id).first == entry, "双向关联错误")
        model.clearNotice()
        try await shot("timeline")
        model.viewLinks(entry.id)
        try await shot("related")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("related-dark")
        NSApp.appearance = NSAppearance(named: .aqua)
        guard let links = LinkedTakeout(entry.id, in: model.state) else { throw LayerError("续记关联不可用") }
        let beforeTakeout = model.selection
        let available = [photo.id: true, pdf.id: true]
        let defaults = links.defaults(available)
        try check(defaults == [photo.id, pdf.id] && Set(model.chosen) == defaults, "续记没有预选原工作夹的资料")
        let offline = await model.takeLinkedCards(links, selection: defaults, checks: available)
        try check(
            offline.isEmpty && model.page == .checklist && model.inChecklist.map(\.id) == [photo.id, pdf.id]
                && model.selection == beforeTakeout, "从续记放入托盘时丢失顺序或更改了画布选择")
        model.back()
        try check(model.page == .linked(entry.id) && model.position == originalView, "完成取用后没有回到原续记")
        print("QA linked takeout, original order, canvas selection and return passed")
        model.workflowHover = photo.id
        try press()
        try check(model.previewID == photo.id, "续记关联无法按空格打开")
        model.previewStep(1)
        try check(model.previewID == pdf.id, "关联翻页越界")
        model.back()
        model.back()
        model.back()
        try check(model.page == nil && model.position == originalView, "查看关联修改工作台")
        model.push(.references(photo.id))
        try await shot("reverse")
        try press()
        try check(model.previewID == entry.id, "反查续记无法按空格打开")
        try press()
        model.back()
        print("QA draft, entry links, reverse navigation and view preservation passed")

        model.zoom(1.08)
        let saved = model.position
        model.collapse(restoreFocus: false, immediately: true)
        model.collect([.text("影展票务链接记得更新"), .web("https://book.example", title: "影展预约")])
        try await settle()
        model.open(as: .board)
        try check(model.currentID == folder.id && model.position == saved, "隐藏投放覆盖了上次打开的工作夹")
        model.open(Folder.inboxID, as: .tray)
        model.clearNotice()
        try check(model.resumeFolder?.id == folder.id && model.items.count == 2, "隐藏投放影响上次项目")
        try await shot("resume")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("resume-dark")
        NSApp.appearance = NSAppearance(named: .aqua)
        model.loadHistory()
        model.resumeWork()
        try check(model.currentID == folder.id && model.surface == .board && model.position == saved, "恢复项目视口")
        drag.finish(.copy, from: folder.id)
        try check(model.surface == .board && board.isVisible && model.position == saved, "拖出后工作台或视口丢失")
        model.chooseMode(.board, on: Self.pointerScreen)
        try await shot("board")
        try check(model.currentID == folder.id && model.surface == .board, "普通呼出没有回到拖出前的工作夹")
        model.open(Folder.inboxID, as: .board)
        model.resumeWork()
        try check(model.currentID == folder.id && model.surface == .tray, "拖出后续取未进入托盘")
        print("QA hidden drop, resume, stored viewport and post-drag tray passed")

        model.open(Folder.inboxID, as: .board)
        let inbox = model.items
        model.showOrganizer()
        try await shot("organize")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("organize-dark")
        NSApp.appearance = NSAppearance(named: .aqua)
        model.organizingIDs = Set(inbox.map(\.id))
        model.inboxFilter = .link
        model.workflowHover = inbox.first(where: { $0.kind != .link })?.id
        try press()
        try check(
            model.previewID == inbox.first(where: { $0.kind == .link })?.id && model.previewSequence.count == 1,
            "预览应只包含当前筛选的资料")
        try press()
        try check(
            model.page == .organize && model.inboxFilter == .link && model.organizingIDs.count == 2,
            "整理预览改变了筛选或勾选")
        model.inboxFilter = nil
        model.back()
        print("QA journal links, reverse entries and organizer Space previews with filtered selection passed")
        model.history.togglePin(folder)
        model.moveForm(inbox)
        try await shot("move")
        model.back()
        model.move(inbox, directlyTo: folder)
        try check(model.items.isEmpty && model.state.list(folder.id).count == 6, "快速移动归属错误")
        model.undo()
        try check(model.items.map(\.id) == inbox.map(\.id), "撤销移动顺序错误")
        model.open(as: .tray)
        model.select(inbox[0].id)
        model.preferences.width = 320
        try await shot("narrow")
        model.open(as: .board)
        print("QA inbox organization, pin, move and undo passed")

        model.beginSearch()
        model.search.word = "影展"
        model.query()
        try await waitForSearch()
        try await shot("search")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("search-dark")
        NSApp.appearance = NSAppearance(named: .aqua)
        guard let hit = model.search.results.first(where: { $0.folderID == folder.id && $0.category == .link })
        else { throw LayerError("没有找到跨夹网址") }
        if let item = model.previewContent(hit.id) {
            try check(hasHandle([item]), "搜索结果拖出区域不可用")
        }
        let before = model.search.position
        let first = model.search.results.first
        model.copySearchResult(UUID(), to: paste)
        try check(!model.takingSearchResult && first != nil, "失效结果不能复制为另一项")
        model.copySearchResult(hit.id, to: paste)
        try check(
            paste.string(forType: .string)?.contains("tide.example") == true && model.current.isInbox
                && model.page == .search && model.search.word == "影展" && model.search.position == before, "复制导致搜索状态变化")
        drag.finish([], from: folder.id)
        try check(model.page == .search && model.surface == .board, "取消拖出后关闭了搜索")
        drag.finish(.copy, from: folder.id)
        try check(
            model.page == .search && model.keepsTrayOpen && model.surface == .tray
                && model.search.word == "影展", "拖出后未保留搜索")
        model.clearNotice()
        try await shot("search-tray")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await shot("search-tray-dark")
        NSApp.appearance = NSAppearance(named: .aqua)
        try check(
            model.preferences.trayPosition == freePosition && model.openingSurface == .board,
            "搜索拖出不应覆盖自由位置或默认模式")
        model.previewResult(hit.id)
        try check(model.previewID == hit.id && model.keepsTrayOpen, "预览未保留搜索托盘")
        try press()
        try check(model.page == .search && model.search.word == "影展", "预览未保留搜索条件")
        model.search.word = "以手册为准"
        model.query()
        try await waitForSearch()
        model.copySearchResult(to: paste)
        try check(paste.string(forType: .string) == entry.body && model.current.isInbox, "取用续记跳转了工作夹")
        model.back()
        try check(model.surface == .board && model.current.isInbox && model.page == nil, "未返回搜索前的画布")

        model.collect((1...32).map { .text("样片清点表 第 \($0) 组") })
        try await settle()
        model.beginSearch()
        model.search.word = "样片清点表"
        model.query()
        try await waitForSearch()
        try await waitForTray(350)
        guard model.search.results.count == 32, let scroll = model.searchScroll else {
            throw LayerError("未生成长搜索结果")
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 470))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await waitForTray(180)
        let offset = model.search.position
        try check(offset > 300, "未保存搜索滚动位置")
        let item = model.search.results[7]
        model.copySearchResult(item.id, to: paste)
        try await waitForTray(150)
        try check(abs(scroll.contentView.bounds.minY - offset) < 2, "复制后跳回列表顶部")
        drag.finish(.copy, from: model.currentID)
        try await waitForTray(420)
        guard let next = model.searchScroll, next.window === mainWindow else { throw LayerError("未恢复搜索列表") }
        try check(abs(next.contentView.bounds.minY - offset) < 2, "拖出后搜索位置丢失")
        print("QA copied and dragged from scrolled search results, offset preserved", offset)
        model.back()
        model.archive(folder.id, true)
        try check(model.previousFolder == nil && !model.history.pinned.contains(folder.id), "归档后仍显示旧入口")
        print("QA search direct transfer, preserved query, cancellation and archived project cleanup passed")
        model.archive(folder.id, false)
        model.open(folder.id, as: .board)
        model.collapse(restoreFocus: false, immediately: true)
        model.preferences.openTrayFirst = true
        model.toggle()
        try check(
            model.currentID == folder.id && model.surface == .tray && model.preferences.trayPosition == freePosition,
            "指定托盘模式后没有直接回到上次工作夹")
        model.makeChecklist(model.items)
        try check(model.surface == .tray && model.transferFromBoard == nil, "托盘来源被误认成工作台")
        model.back()
        try check(model.surface == .tray && model.page == nil && model.openingSurface == .tray, "多选托盘后意外切回工作台")
        model.open(Folder.inboxID, as: .board)
        model.archive(folder.id, true)
        model.collapse(restoreFocus: false, immediately: true)
        print("QA fixed tray, resume from saved board, free position and takeout return passed")
    }
}
#endif
