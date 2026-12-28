import AppKit
import LayerCore

/// The two panes of the app icon, separated by a gap for the monochrome menu bar.
enum LayerMenuMark {
    static var image: NSImage {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context)
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "Layer"
        return icon
    }

    static func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(NSColor.black.cgColor)
        func pane(at x: CGFloat) -> CGPath {
            var skew = CGAffineTransform(a: 1, b: -0.47, c: 0, d: 1, tx: x, ty: 5.5)
            return CGPath(
                roundedRect: CGRect(x: 0, y: 0, width: 9, height: 11.25),
                cornerWidth: 2, cornerHeight: 2, transform: &skew)
        }
        let front = pane(at: 8)
        context.addPath(pane(at: 1))
        context.fillPath()
        context.setBlendMode(.clear)
        context.addPath(front)
        context.setLineWidth(2.75)
        context.strokePath()
        context.setBlendMode(.normal)
        context.addPath(front)
        context.fillPath()
    }
}

@MainActor
private final class MenuCommand: NSMenuItem {
    private var callback: () -> Void
    init(_ title: String, _ key: String = "", run: @escaping () -> Void) {
        callback = run
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError("Layer menus are built in code") }
    @objc func invoke() { callback() }
}

@MainActor
extension NSMenu {
    @discardableResult
    func command(
        _ title: String, _ key: String = "", symbol: String? = nil, enabled: Bool = true, mark: Bool = false,
        run: @escaping () -> Void
    ) -> NSMenuItem {
        let item = MenuCommand(title, key, run: run)
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        item.isEnabled = enabled
        item.state = mark ? .on : .off
        addItem(item)
        return item
    }
    func split() { addItem(.separator()) }
    func child(_ name: String) -> NSMenu {
        let sub = NSMenu(title: name)
        sub.autoenablesItems = false
        let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        item.submenu = sub
        addItem(item)
        return sub
    }
}

extension AppDelegate {
    func clearMenuContents() {
        statusMenu?.cancelTrackingWithoutAnimation()
        statusMenu?.removeAllItems()
        for item in NSApp.mainMenu?.items.dropFirst() ?? [] {
            item.submenu?.cancelTrackingWithoutAnimation()
            item.submenu?.removeAllItems()
        }
    }
    func makeMenus() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = LayerMenuMark.image
        item.button?.toolTip = statusHint
        item.button?.setAccessibilityLabel("Layer")
        item.button?.setAccessibilityHelp("单击打开或收起，右键或按住 Control 点按查看菜单")
        item.button?.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "显示 Layer 菜单") { [weak self] in
                guard let self, let button = self.status?.button else { return false }
                self.showStatusMenu(from: button)
                return true
            }
        ])
        item.button?.target = self
        item.button?.action = #selector(statusPressed(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let extra = NSMenu(title: "Layer.MenuBar")
        extra.delegate = self
        extra.autoenablesItems = false
        statusMenu = extra
        status = item
        let main = NSMenu()
        let app = main.child("Layer")
        app.command("关于 Layer") { NSApp.orderFrontStandardAboutPanel(nil) }
        app.split()
        app.command("设置…", ",") { [weak self] in self?.showSettings() }
        app.split()
        app.command("退出 Layer", "q") { NSApp.terminate(nil) }
        for title in ["文件", "编辑", "显示", "排列", "窗口", "帮助"] { main.child(title).delegate = self }
        NSApp.mainMenu = main
    }
    var statusHint: String {
        let action: String
        switch model.surface {
        case .hidden: action = model.openingSurface == .tray ? "打开托盘" : "进入空间"
        case .board where boardInBackground: action = "回到空间"
        default: action = "收起"
        }
        let state = model.preferences.paused ? " · 边缘已暂停" : ""
        return "Layer\(state) · 单击\(action)，右键查看菜单"
    }
    var pointerOverStatusItem: Bool {
        guard let button = status?.button, let window = button.window, window.isVisible else { return false }
        return window.convertToScreen(button.convert(button.bounds, to: nil)).contains(NSEvent.mouseLocation)
    }
    static func requestsStatusMenu(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        return event.type == .rightMouseUp || event.type == .rightMouseDown
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
    }
    @objc private func statusPressed(_ sender: NSStatusBarButton) {
        guard let model, !suspended, !trackingStatusMenu, !model.enteringSheet, !model.outgoing else { return }
        guard Self.requestsStatusMenu(NSApp.currentEvent) else {
            if !model.captureKey { model.toggle(screen: Self.pointerScreen) }
            return
        }
        showStatusMenu(from: sender)
    }
    private func showStatusMenu(from sender: NSStatusBarButton) {
        guard let statusMenu, !trackingStatusMenu, !suspended, !model.enteringSheet, !model.outgoing else { return }
        trackingStatusMenu = true
        edges?.update(force: true)
        sender.highlight(true)
        defer {
            sender.highlight(false)
            trackingStatusMenu = false
            edges?.update(force: true)
        }
        let point = NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY + 3 : sender.bounds.minY - 3)
        statusMenu.popUp(positioning: nil, at: point, in: sender)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let model else { return }
        menu.removeAllItems()
        guard !suspended else { return }
        if menu === statusMenu {
            let modes: [Surface] = model.openingSurface == .tray ? [.tray, .board] : [.board, .tray]
            for mode in modes {
                let tray = mode == .tray
                menu.command(tray ? "打开托盘" : "进入空间", symbol: tray ? "tray" : "rectangle.3.group") {
                    model.chooseMode(mode, on: AppDelegate.pointerScreen)
                }
            }
            if model.surface != .hidden { menu.command("收起", symbol: "chevron.right") { model.collapse() } }
            menu.command("在普通窗口中打开", symbol: "macwindow") { [weak self] in self?.showOrdinary() }
            let history = model.preferences.clipboardShortcut
            let hint = history.enabled && !settingsNavigation.clipboardKeyConflict ? "    " + history.label : ""
            menu.command(ShortcutAction.clipboard.title + hint, symbol: "doc.on.clipboard", enabled: !model.captureKey) {
                [weak self] in
                // Let the status menu finish tracking before the panel takes keyboard focus.
                DispatchQueue.main.async { [weak self] in self?.clipboard.showOrAdvance() }
            }
            menu.command("打开暂存区", symbol: "tray.and.arrow.down") {
                model.open(Folder.inboxID, screen: AppDelegate.pointerScreen)
            }
            if let folder = model.previousFolder {
                menu.command("继续上次 · " + folder.name, symbol: "arrow.uturn.forward") { model.resumeWork() }
            }
            let recent = model.orderedFolders.prefix(8)
            if !recent.isEmpty {
                let projects = menu.child("最近工作夹")
                for folder in recent {
                    let item = projects.command(folder.name) {
                        model.open(folder.id, screen: AppDelegate.pointerScreen)
                    }
                    item.toolTip = model.state.notes(folder.id).first?.body
                }
            }
            menu.command("全部工作夹…", symbol: "square.grid.2x2") { [weak self] in self?.presentPage(.gallery, board: true)
            }
            menu.command("搜索…", symbol: "magnifyingglass") { [weak self] in self?.presentPage(.search) }
            if model.report != nil {
                menu.command("投放详情…", symbol: "exclamationmark.circle") { [weak self] in self?.presentPage(.report) }
            }
            if model.surface != .hidden && model.page == nil {
                let actions = menu.child("当前操作")
                actions.command(model.surface == .tray ? "摊开工作台" : "返回托盘列表") { model.changeSurface() }
                if model.surface == .tray { actions.command("固定托盘", mark: model.pinned) { model.pinned.toggle() } }
                actions.command("添加文件…") { model.addFiles() }
                actions.command("粘贴") { model.accept(.general) }
                actions.command("新建便笺…") { model.startEdit(.addNote) }
                actions.command("存为工作夹…", enabled: !model.items.isEmpty) { model.folderForm(.save) }
                actions.command("续记…") { model.push(.timeline) }
                if model.surface == .board { populateLayout(actions.child("排列")) }
                if !model.selected.isEmpty { populateItems(actions.child("所选资料"), cards: model.selected) }
            }
            menu.split()
            if let undo = model.library.undoName { menu.command("撤销「\(undo)」") { model.undo() } }
            if let redo = model.library.redoName { menu.command("重做「\(redo)」") { model.undo(true) } }
            menu.command("最近删除…", symbol: "trash") { [weak self] in self?.presentPage(.trash) }
            menu.split()
            menu.command("把手位置与唤起…", symbol: "slider.horizontal.3") { [weak self] in
                self?.showSettings(tab: 1)
            }
            menu.command("暂停边缘", mark: model.preferences.paused) { model.preferences.paused.toggle() }
            menu.command("设置…", ",", symbol: "gearshape") { [weak self] in self?.showSettings() }
            menu.command("使用帮助…", symbol: "questionmark.circle") { [weak self] in self?.presentPage(.guide) }
            if model.keyConflict { menu.command("快捷键冲突，重新设置…") { [weak self] in self?.showSettings(tab: 1) } }
            if settingsNavigation.clipboardKeyConflict {
                menu.command("剪贴板快捷键冲突，重新设置…") { [weak self] in self?.showSettings(tab: 1) }
            }
            menu.split()
            menu.command("退出 Layer", "q") { NSApp.terminate(nil) }
            return
        }
        let history = clipboard.panel?.isKeyWindow == true
        let floating = model.floatingPrompter?.panel.isKeyWindow == true
        if menu.title == "编辑", history || floating || model.canvas?.editingPlugin == true {
            for (label, name, key) in [("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"),
                                       ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
                menu.addItem(withTitle: label, action: NSSelectorFromString(name), keyEquivalent: key)
            }
            return
        }
        if history { return }
        if floating {
            if menu.title == "文件" {
                menu.command("收回提词器", "w") { [weak model] in model?.floatingPrompter?.requestClose() }
            }
            return
        }
        if menu.title == "编辑", let field = NSApp.keyWindow?.firstResponder as? NSTextView {
            menu.command("撤销", "z", enabled: field.undoManager?.canUndo == true) { [weak field] in
                field?.undoManager?.undo()
            }
            menu.command("重做", "Z", enabled: field.undoManager?.canRedo == true) { [weak field] in
                field?.undoManager?.redo()
            }
            menu.split()
            menu.command("剪切", "x", enabled: field.isEditable) { [weak field] in field?.cut(nil) }
            if model.page == .search && field.selectedRange().length == 0 && NSApp.keyWindow === mainWindow {
                menu.command("复制搜索结果", "c", enabled: model.canCopySearchResult) { model.copySearchResult() }
            } else {
                menu.command("复制", "c") { [weak field] in field?.copy(nil) }
            }
            menu.command("粘贴", "v", enabled: field.isEditable) { [weak field] in field?.paste(nil) }
            menu.command("全选", "a") { [weak field] in field?.selectAll(nil) }
            return
        }
        // Never apply a menu command to an obscured canvas selection.
        if menu.title != "帮助", model.surface == .hidden || showingSettings {
            if menu.title == "窗口" || menu.title == "文件" {
                if showingSettings {
                    menu.command("关闭设置", "w") { [weak self] in self?.settings?.performClose(nil) }
                } else {
                    menu.command(model.openingSurface == .tray ? "打开托盘" : "进入空间") {
                        model.open(as: model.openingSurface, screen: AppDelegate.pointerScreen)
                    }
                }
            }
            return
        }
        if let page = model.page, menu.title != "帮助" {
            switch menu.title {
            case "文件", "窗口":
                menu.command("返回", "w") { model.back() }
                if page == .gallery || page == .folders {
                    menu.command("新建工作夹…", "N") { model.folderForm(.new) }
                }
            case "编辑":
                if case .preview(let id) = page, let card = model.previewContent(id) {
                    menu.command("复制", "c") { model.copy([card]) }
                } else if page == .search {
                    menu.command("复制搜索结果", "c", enabled: model.canCopySearchResult) { model.copySearchResult() }
                } else if page == .checklist {
                    menu.command("复制", "c", enabled: !model.takeoutItems().isEmpty) { model.copyTakeout() }
                    menu.command("全选", "a", enabled: !model.inChecklist.isEmpty) { model.selectTakeoutAll() }
                } else if page == .timeline || page == .folders || page == .gallery {
                    menu.command("搜索…", "f") { model.beginSearch() }
                }
            case "显示":
                if model.canPreviewWorkflow {
                    menu.command("快速查看", "y") { model.previewWorkflow() }
                }
                menu.command("返回") { model.back() }
            default: break
            }
            return
        }
        switch menu.title {
        case "文件":
            menu.command("添加文件…", "o") { model.addFiles() }
            model.populatePlugins(menu.child("插件"))
            menu.command("新建便笺…", "n") { model.startEdit(.addNote) }
            menu.command("新建工作夹…", "N") { model.folderForm(.new) }
            menu.command("存为工作夹…", "s", enabled: !model.items.isEmpty) { model.folderForm(.save) }
            menu.command("导出所选…", enabled: !model.selection.isEmpty) { model.export(model.selected) }
            menu.command("备份资料库…") { model.backup() }
            menu.split()
            menu.command("关闭", "w") { model.back() }
        case "编辑":
            menu.command("撤销" + (model.library.undoName ?? ""), "z", enabled: model.library.undoName != nil) {
                model.undo()
            }
            menu.command("重做" + (model.library.redoName ?? ""), "Z", enabled: model.library.redoName != nil) {
                model.undo(true)
            }
            menu.split()
            menu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            menu.command("复制", "c") { model.copy(model.selected) }
            menu.command("粘贴", "v") { model.accept(.general) }
            menu.command("全选", "a") { model.selection = Set(model.items.map(\.id)) }
            menu.command("搜索…", "f") { model.beginSearch() }
            menu.command("移到最近删除", enabled: !model.selection.isEmpty) { model.askRemoval(.items(model.selected.map(\.id))) }
        case "显示":
            menu.command("切换工作夹…", "j") { model.push(.folders) }
            menu.command("全部工作夹…", "J") { model.push(.gallery) }
            menu.command(model.surface == .board ? "返回托盘列表" : "摊开工作台", "b") { model.changeSurface() }
            menu.command("固定托盘", enabled: model.surface == .tray, mark: model.pinned) { model.pinned.toggle() }
            if model.surface == .tray, plainWindow == nil {
                menu.command("托盘回到屏边", enabled: model.preferences.trayPosition != nil) {
                    model.preferences.trayPosition = nil
                }
            }
            menu.command("续记…", "r") { model.push(.timeline) }
            menu.command("最近删除…") { model.push(.trash) }
        case "排列": populateLayout(menu)
        case "窗口":
            menu.command(model.surface == .board ? "切到托盘" : "进入空间", "b") { model.changeSurface() }
            menu.command("收起") { model.collapse() }
        case "帮助":
            menu.command("Layer 使用帮助") { [weak self] in self?.presentPage(.guide) }
        default: break
        }
    }
    func presentPage(_ page: Page, board: Bool = false) {
        if model.surface == .hidden || (board && model.surface != .board) {
            model.open(as: board ? .board : model.openingSurface, screen: Self.pointerScreen)
        } else {
            mainWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
        model.push(page)
    }
    func footerMenu(_ kind: BoardMenu) -> NSMenu? {
        guard let model, model.surface == .board, model.page == nil,
              kind == .add ? !model.boardEmpty : !model.items.isEmpty else { return nil }
        let menu = NSMenu(title: kind.rawValue)
        menu.autoenablesItems = false
        switch kind {
        case .add:
            menu.command("添加文件…", "o") { model.addFiles() }
            model.populatePlugins(menu.child("插件"))
        case .layout:
            populateLayout(menu)
            if let name = model.library.undoName {
                menu.split()
                menu.command("撤销「" + name + "」", "z", symbol: "arrow.uturn.backward") { model.undo() }
            }
        case .more:
            populateItems(menu, cards: model.selected)
        }
        return menu
    }

    private func populateLayout(_ menu: NSMenu) {
        guard let model else { return }
        let board = model.surface == .board
        let hasSelection = !model.selection.isEmpty
        let count = hasSelection ? Set(model.selection.map(model.stacks.cover)).count : model.spread.count
        if menu.items.last?.isSeparatorItem == false { menu.split() }
        menu.command("全部按网格排列", symbol: "square.grid.2x2", enabled: board && !model.items.isEmpty) {
            model.arrange(.grid)
        }
        if count > 1 {
            for op in [LayoutAction.distributeX, .distributeY] {
                menu.command(op.rawValue, enabled: board) { model.arrange(op) }
            }
        }
        if board && hasSelection {
            if model.canStack || model.selectionInStack {
                menu.split()
                if model.selectionInStack {
                    menu.command("拆开叠放", "G", symbol: "square.stack.3d.up.slash") { model.unstackSelection() }
                }
                if model.canStack {
                    menu.command("叠放所选 \(model.selection.count) 项", "g", symbol: "square.stack.3d.up") {
                        model.stackSelection()
                    }
                }
            }
            menu.split()
            for op in [LayoutAction.front, .back, .wider, .narrower] {
                menu.command(op.rawValue) { model.arrange(op) }
            }
            let move = menu.child("微调位置")
            for op in [LayoutAction.left, .right, .up, .down] {
                move.command(op.rawValue) { model.arrange(op) }
            }
        }
        menu.split()
        menu.command("显示全部", "0", enabled: board) { model.fitBoard() }
        menu.command("放大", "+", enabled: board) { model.zoom(1.15) }
        menu.command("缩小", "-", enabled: board) { model.zoom(1 / 1.15) }
    }
    private func populateItems(_ menu: NSMenu, cards: [Card]) {
        guard let model, !cards.isEmpty else { return }
        if let card = cards.first, cards.count == 1 {
            menu.command("预览", symbol: "eye") { model.look(card.id) }
            if card.kind == .link || card.kind == .file {
                menu.command(card.kind == .link ? "在浏览器中打开" : "打开原件") { model.openItem(card) }
            }
            if card.kind == .file {
                menu.command("在 Finder 中显示") { model.openItem(card, inFinder: true) }
                menu.command("重新定位…") { model.reconnect(card.id) }
            }
            menu.command(card.kind == .note ? "编辑便笺…" : "编辑标题与备注…", symbol: "pencil") {
                model.startEdit(.editCard, for: card.id)
            }
            if !model.current.isInbox {
                menu.command("设为工作夹封面") { model.chooseCover(card) }
            }
            menu.split()
        }
        if cards.count > 1 && model.surface == .board {
            menu.command("快速查看所选", symbol: "eye") { model.look() }
            menu.split()
        }
        if cards.contains(where: { $0.kind == .image }) {
            if model.recognition != nil {
                menu.command("取消图片识别") { model.cancelRecognition() }
            } else {
                menu.command("识别图中文字…", symbol: "text.viewfinder") { model.recognize(cards) }
            }
        }
        menu.command("复制", "c", symbol: "doc.on.doc") { model.copy(cards) }
        menu.command("找相关资料…", symbol: "rectangle.stack") { model.read(cards, action: .related) }
        menu.command("摘录提要…", symbol: "text.quote") { model.read(cards, action: .summary) }
        menu.command("打开多选托盘", symbol: "list.clipboard") { model.makeChecklist(cards) }
        menu.command("关联所选资料写续记…", symbol: "square.and.pencil") { model.writeAbout(cards) }
        if cards.count == 1 {
            menu.command("查看关联续记…", symbol: "link") { model.push(.references(cards[0].id)) }
        }
        menu.command("导出所选…") { model.export(cards) }
        menu.split()
        menu.command("移动到…", symbol: "folder") { model.moveForm(cards) }
        menu.command("存为工作夹…") {
            model.selection = Set(cards.map(\.id))
            model.folderForm(.save)
        }
        if model.surface == .board { populateLayout(menu.child("排列")) }
        menu.split()
        menu.command("移到最近删除", symbol: "trash") { model.askRemoval(.items(cards.map(\.id))) }
    }
    func itemMenu(_ card: Card, event: NSEvent, in view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        populateItems(menu, cards: model.selection.contains(card.id) ? model.selected : [card])
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }
    func boardMenu(event: NSEvent, in view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.command("粘贴", "v") { [weak self] in
            self?.model.accept(.general, at: self?.model.camera.unproject(view.convert(event.locationInWindow, from: nil)))
        }
        menu.command("添加文件…", "o") { [weak self] in self?.model.addFiles() }
        menu.command("新建便笺…", "n") { [weak self] in self?.model.startEdit(.addNote) }
        let local = view.convert(event.locationInWindow, from: nil)
        model.populatePlugins(menu.child("插件"), point: model.camera.unproject(local))
        menu.split()
        populateLayout(menu)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }
}
