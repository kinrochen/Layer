#if DEBUG || LAYER_QA
import AppKit
import LayerCore

/// Supplies pasteboard representations to AppKit's dragging destination callbacks without injecting system events.
@MainActor
private final class DropFixture: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingSequenceNumber: Int
    var draggingLocation = CGPoint(x: 40, y: 42)
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = .copy
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any?
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight = .none
    init(_ number: Int, _ strings: [String]) {
        draggingSequenceNumber = number
        super.init()
        let objects = strings.map { value -> NSPasteboardItem in
            let item = NSPasteboardItem()
            item.setString(value, forType: .string)
            return item
        }
        draggingPasteboard.writeObjects(objects)
    }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
        classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}

extension AppDelegate {
    private func checkMouse(_ condition: @autoclosure () -> Bool, _ description: String) throws {
        guard condition() else { throw LayerError("鼠标唤起检查失败 · " + description) }
    }
    func inspectMouseReopen() throws {
        guard let model else { throw LayerError("资料库不可用") }
        let p = model.preferences
        try checkMouse(p.side == .top && abs(p.position - 0.74) < 0.001, "第二进程没有记住屏边位置")
        try checkMouse(p.edgeOpening == .dwell && p.dwellSeconds == 0.65, "唤起方式或时间未保存")
        try checkMouse(p.prefersTray && p.showHandle && !p.paused, "上次的打开方式或边缘开关丢失")
        print("QA mouse second process restored side=top position=74% delay=650ms mode=tray")
    }
    func inspectMouse(_ root: URL) async throws {
        guard let model else { throw LayerError("资料库不可用") }
        var legacy = Preferences()
        legacy.introSeen = true
        legacy.side = .left
        legacy.position = 0.4
        legacy.hoverEnabled = false
        legacy.openOnHover = nil
        legacy.lastModeIsTray = true
        legacy.save(model.defaults)
        let migrated = Preferences.load(model.defaults)
        try checkMouse(migrated.edgeOpening == .off && migrated.prefersTray && migrated.side == .left, "旧开关丢失")
        try checkMouse(Preferences.load(model.defaults) == migrated, "旧设置被反复转换")
        var p = Preferences()
        p.introSeen = true
        p.lastModeIsTray = true
        model.preferences = p
        try checkMouse(p.edgeOpening == .dwell && p.dwellSeconds == 0.4, "默认唤起选项错误")
        let controller = EdgeController(model: model, observesPointer: false)
        edges = controller
        controller.rebuild()
        defer {
            controller.stop()
            edges = nil
        }
        func current() throws -> EdgeSurface {
            guard let surface = controller.surfaces.first, surface.panel.isVisible else {
                throw LayerError("没有可用的\(model.preferences.side)侧把手")
            }
            return surface
        }
        func middle(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
        func close() { model.collapse(restoreFocus: false, immediately: true) }
        let count = model.state.cards.count
        for side in EdgeSide.allCases {
            model.preferences.side = side
            if controller.surfaces.isEmpty {
                print("QA mouse side=\(side) blocked by desktop layout")
                continue
            }
            let surface = try current()
            let inside = middle(surface.slot.trigger)
            let outside = middle(surface.slot.frame)
            let before = ProcessInfo.processInfo.systemUptime
            surface.pointer(inside) { inside }
            try await waitForTray(205)
            try checkMouse(model.surface == .hidden && surface.view.expanded, "没有先显示把手")
            try checkMouse(
                surface.view.glass?.isHidden == false && surface.view.bounds.size == surface.slot.tab.size,
                "毛玻璃把手尺寸或层级错误")
            try checkMouse(surface.panel.contentView?.hitTest(middle(surface.view.bounds)) === surface.view, "把手无法点击")
            for _ in 0..<160 where model.surface == .hidden { try await waitForTray(10) }
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - before) * 1000)
            try checkMouse(elapsed >= 390 && model.surface == .tray && tray.isVisible, "停留后未打开托盘 \(elapsed)")
            try checkMouse(!surface.panel.isVisible && activeScreen?.frame == surface.slot.frame, "未打开对应显示器")
            if let activeScreen {
                try checkMouse(tray.frame == trayFrame(on: activeScreen), "托盘没有跟随屏边")
            }
            close()
            surface.pointer(inside) { inside }
            try await waitForTray(465)
            try checkMouse(model.surface == .hidden && !surface.view.expanded, "收起后原地反复打开")
            surface.pointer(outside) { outside }
            print("QA mouse side=\(side) opening=\(elapsed)ms anchor=\(surface.slot.center) cooldown passed")
        }
        model.preferences.side = Preferences.defaultSide
        model.preferences.dwellSeconds = 0.25
        let surface = try current()
        let inside = middle(surface.slot.trigger)
        let outside = middle(surface.slot.frame)
        for _ in 0..<30 {
            surface.pointer(inside) { inside }
            surface.pointer(outside) { outside }
        }
        try await waitForTray(345)
        try checkMouse(isRestingGrip(surface) && model.surface == .hidden, "经过时误开")
        surface.pointer(inside) { inside }
        try await waitForTray(155)
        surface.pointer(outside) { outside }
        try await waitForTray(285)
        try checkMouse(!surface.view.expanded && model.surface == .hidden, "展开后移开未取消")
        surface.pointer(inside) { outside }
        try await waitForTray(322)
        try checkMouse(!surface.view.expanded && model.surface == .hidden, "没有复核真实指针")
        for shift in [-25, -10, 5, 20, 35] {
            let moving = CGPoint(x: inside.x, y: inside.y + CGFloat(shift))
            surface.pointer(moving) { moving }
            try await waitForTray(94)
        }
        surface.pointer(outside) { outside }
        try await waitForTray(317)
        try checkMouse(model.surface == .hidden && !surface.view.expanded, "沿着边缘移动时误开")
        surface.pointer(inside) { inside }
        try await waitForTray(158)
        surface.arm(true)
        let incoming = DropFixture(7501, ["仅试拖，不收取"])
        defer { incoming.draggingPasteboard.releaseGlobally() }
        try checkMouse(surface.view.draggingEntered(incoming) == .copy, "悬停期间不能拖入")
        try await waitForTray(308)
        try checkMouse(surface.view.target != nil && model.surface == .hidden, "拖入时打开了主窗口")
        surface.view.draggingExited(incoming)
        surface.arm(false)
        try checkMouse(isRestingGrip(surface) && count == model.state.cards.count, "取消拖入没有复位")
        print("QA mouse 30 passes, late exit, stale location, sweep, drag takeover and cancellation passed")
        let delivery = DropFixture(7502, ["正常拖入一次"])
        defer { delivery.draggingPasteboard.releaseGlobally() }
        surface.arm(true)
        try checkMouse(
            surface.view.draggingEntered(delivery) == .copy && surface.view.performDragOperation(delivery),
            "正常拖入未能收取")
        for _ in 0..<120 where model.importing > 0 { try await waitForTray(15) }
        surface.pointer(inside) { inside }
        try await waitForTray(340)
        try checkMouse(model.surface == .hidden && model.state.cards.count == count + 1, "拖入后微动又打开或重复收取")
        model.undo()
        model.clearNotice()
        surface.pointer(outside) { outside }
        print("QA mouse one delivery, no reopen on jitter after release and undo passed")
        surface.pointer(inside) { inside }
        model.preferences.paused = true
        try await waitForTray(304)
        try checkMouse(model.surface == .hidden && controller.surfaces.isEmpty, "暂停时自动唤起")
        model.preferences.paused = false
        model.preferences.showHandle = false
        let hidden = try current()
        hidden.pointer(inside) { inside }
        try await waitForTray(304)
        try checkMouse(!hidden.view.expanded && hidden.panel.ignoresMouseEvents && model.surface == .hidden, "隐藏时自动唤起")
        model.preferences.showHandle = true
        model.preferences.edgeOpening = .off
        let off = try current()
        off.pointer(inside) { inside }
        try await waitForTray(401)
        try checkMouse(!off.view.expanded && model.surface == .hidden, "只拖入时自动唤起")
        model.preferences.edgeOpening = .dwell
        model.preferences.openTrayFirst = false
        let fast = try current()
        fast.pointer(inside) { inside }
        for _ in 0..<140 where model.surface == .hidden { try await waitForTray(10) }
        try checkMouse(model.surface == .board && board.isVisible, "快速唤起未使用空间偏好")
        close()
        model.preferences.openTrayFirst = true
        model.preferences.dwellSeconds = 0.65
        let slow = try current()
        slow.pointer(inside) { inside }
        try await waitForTray(488)
        try checkMouse(model.surface == .hidden && slow.view.expanded, "慢速等待时间被忽略")
        for _ in 0..<120 where model.surface == .hidden { try await waitForTray(10) }
        try checkMouse(model.surface == .tray, "慢速等待后未打开托盘")
        close()
        slow.pointer(outside) { outside }
        slow.pointer(inside) { inside }
        try await waitForTray(158)
        slow.configure()
        try await waitForTray(600)
        try checkMouse(showingSettings && settingsNavigation.tab == 1 && model.surface == .hidden, "把手设置入口")
        settings?.close()
        print("QA mouse pause, invisible rail, drag-only, 250ms board, 650ms tray and handle settings passed")
        try await inspectMouseMenu(root)
        try await inspectHandleDrag(controller)
    }
    private func isRestingGrip(_ surface: EdgeSurface) -> Bool {
        surface.panel.isVisible && !surface.panel.ignoresMouseEvents && surface.panel.frame == surface.slot.handle
            && !surface.view.expanded && !surface.view.moving
    }
    private func inspectHandleDrag(_ controller: EdgeController) async throws {
        guard let model else { throw LayerError("无法检查把手") }
        model.preferences.dwellSeconds = 0.25
        func surface() throws -> EdgeSurface {
            guard let grip = controller.surfaces.first(where: { $0.panel.isVisible }) else {
                throw LayerError("没有可拖动的把手")
            }
            return grip
        }
        func mid(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
        // Deliver only to the isolated test window. The system pointer does not move.
        func send(_ type: NSEvent.EventType, _ point: CGPoint, to grip: EdgeSurface) throws {
            let panel = grip.panel
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: panel.convertPoint(fromScreen: point), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { throw LayerError("无法生成拖动事件") }
            controller.localPointer(event)
            panel.sendEvent(event)
        }
        let initial = try surface()
        let original = model.preferences.placement
        let start = mid(initial.slot.handle)
        try checkMouse(isRestingGrip(initial), "收起时尺寸错误")
        try checkMouse(initial.panel.contentView?.hitTest(mid(initial.view.bounds)) === initial.view, "收起时无法按下")
        initial.pointer(start) { start }
        try send(.leftMouseDown, start, to: initial)
        try await waitForTray(330)
        try checkMouse(controller.holdingHandle && model.surface == .hidden && !initial.view.expanded, "按住误开")
        guard let screen = NSScreen.screens.first(where: { $0.frame == initial.slot.frame }) else {
            throw LayerError("显示器不可用")
        }
        func slot(_ side: EdgeSide, _ value: Double) -> EdgeSlot? {
            EdgeSlot.resolve(
                screen: screen.frame, visible: screen.visibleFrame, neighbors: NSScreen.screens.map(\.frame),
                side: side, position: value)
        }
        var target: EdgeSlot?
        for side in [EdgeSide.top, .left, .right, .bottom] {
            guard let goal = slot(side, 0.32) else { continue }
            target = goal
            try send(.leftMouseDragged, mid(goal.handle), to: initial)
            try checkMouse(
                initial.view.moving && initial.view.expanded && initial.view.side == side
                    && initial.panel.frame == goal.tab, "实时贴边位置不符 \(side) \(initial.panel.frame) / \(goal.tab)")
            try checkMouse(model.preferences.placement == original, "拖动中途写入了设置")
        }
        let incoming = DropFixture(7655, ["不应接收"])
        defer { incoming.draggingPasteboard.releaseGlobally() }
        try checkMouse(initial.view.draggingEntered(incoming).isEmpty, "移动把手时意外接收资料")
        guard let target else { throw LayerError("没有能停靠的屏边") }
        let drop = mid(target.handle)
        try send(.leftMouseUp, drop, to: initial)
        let moved = try surface()
        try checkMouse(!controller.holdingHandle && isRestingGrip(moved) && moved.slot == target, "松开后没有停靠")
        moved.pointer(drop) { drop }
        try await waitForTray(340)
        try checkMouse(model.surface == .hidden && isRestingGrip(moved), "松开时微动误开")
        let away = mid(screen.visibleFrame)
        moved.pointer(away) { away }
        moved.pointer(drop) { drop }
        try await waitForTray(151)
        try checkMouse(moved.view.expanded, "无法从展开状态开始拖动")
        try send(.leftMouseDown, mid(moved.slot.tab), to: moved)
        try send(.leftMouseDragged, away, to: moved)
        try await waitForTray(310)
        try checkMouse(moved.view.moving && model.surface == .hidden && !moved.panel.frame.contains(away), "把手停在屏幕中间")
        try send(.leftMouseUp, away, to: moved)
        let center = try surface()
        try checkMouse(isRestingGrip(center) && !center.panel.frame.contains(away), "桌面内释放未吸附")
        let saved = model.preferences.placement
        let press = mid(center.slot.handle)
        try send(.leftMouseDown, press, to: center)
        try send(.leftMouseDragged, start, to: center)
        try checkMouse(
            controller.cancelHandlePress() && isRestingGrip(center) && model.preferences.placement == saved, "取消后未还原")
        try send(.leftMouseUp, start, to: center)
        try send(.leftMouseDown, press, to: center)
        try send(.leftMouseDragged, away, to: center)
        try send(.leftMouseDragged, press, to: center)
        try send(.leftMouseUp, press, to: center)
        try checkMouse(model.surface == .hidden && !controller.holdingHandle, "拖回原处被当成点击")
        let again = try surface()
        try send(.leftMouseDown, mid(again.slot.handle), to: again)
        try send(.leftMouseDragged, start, to: again)
        try send(.leftMouseUp, start, to: again)
        let final = try surface()
        try checkMouse(isRestingGrip(final) && final.slot == initial.slot, "直接拖动未回到目标位置")
        try send(.leftMouseDown, start, to: final)
        try send(.leftMouseUp, CGPoint(x: start.x + 1, y: start.y), to: final)
        try checkMouse(model.surface == .tray, "轻点没有打开偏好模式")
        model.collapse(restoreFocus: false, immediately: true)
        model.preferences.dwellSeconds = 0.65
        print(
            "QA mouse direct handle press, four edges, center snap, expanded grip, cancellation, return, cooldown and click passed"
        )
    }
    private func inspectMouseMenu(_ root: URL) async throws {
        guard let model else { throw LayerError("资料库不可用") }
        makeMenus()
        // The status bar runs in a remote host. Wait for its button to receive
        // a window and get laid out before enqueuing local mouse-down/up pairs.
        for _ in 0..<100 where status?.button?.window?.isVisible != true { try await waitForTray(20) }
        try await waitForTray(450)
        guard let status, let button = status.button, let menu = statusMenu else { throw LayerError("没有状态栏按钮") }
        defer { NSStatusBar.system.removeStatusItem(status) }
        func event(
            _ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = [], point: CGPoint = .zero,
            window: NSWindow? = nil
        ) throws -> NSEvent {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { throw LayerError("无法生成测试指针事件") }
            return event
        }
        let right = try event(.rightMouseUp)
        let control = try event(.leftMouseUp, .control)
        let left = try event(.leftMouseUp)
        try checkMouse(
            Self.requestsStatusMenu(right) && Self.requestsStatusMenu(control) && !Self.requestsStatusMenu(left),
            "菜单栏左右键路由")
        model.preferences.paused = true
        guard let barWindow = button.window else { throw LayerError("找不到菜单栏窗口") }
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        func press(_ down: NSEvent.EventType, _ up: NSEvent.EventType) throws {
            // Queue events only in this process, targeting our own test item.
            NSApp.postEvent(try event(down, point: center, window: barWindow), atStart: false)
            NSApp.postEvent(try event(up, point: center, window: barWindow), atStart: false)
        }
        try press(.leftMouseDown, .leftMouseUp)
        try await waitForTray(430)
        try checkMouse(model.surface == .tray, "菜单栏单击未打开")
        try press(.leftMouseDown, .leftMouseUp)
        try await waitForTray(260)
        try checkMouse(model.surface == .hidden, "菜单栏单击未收起")
        model.preferences.paused = false
        print("QA mouse native status primary down/up while paused passed")
        var opened = false
        let token = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: menu, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                opened = true
                RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                    MainActor.assumeIsolated { self.statusMenu?.cancelTrackingWithoutAnimation() }
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        try press(.rightMouseDown, .rightMouseUp)
        try await waitForTray(400)
        try checkMouse(opened && model.surface == .hidden && !trackingStatusMenu, "右键未弹出菜单")
        print("QA mouse native status secondary down/up, menu tracking and dismissal passed")
        menuNeedsUpdate(menu)
        let index = menu.indexOfItem(withTitle: "把手位置与唤起…")
        try checkMouse(index >= 0 && menu.item(withTitle: "退出 Layer") != nil, "菜单缺少入口或退出")
        menu.performActionForItem(at: index)
        try await waitForTray(300)
        func map(_ view: NSView) -> EdgeMapInput? {
            if let input = view as? EdgeMapInput { return input }
            for child in view.subviews {
                if let input = map(child) { return input }
            }
            return nil
        }
        guard let panel = settings, let content = panel.contentView, let input = map(content) else {
            throw LayerError("屏边示意图不可用")
        }
        try checkMouse(showingSettings && settingsNavigation.tab == 1, "未能直达边缘设置")
        let original = panel.frame
        let choices: [(EdgeSide, Double)] = [(.left, 0.12), (.right, 0.81), (.bottom, 0.32), (.top, 0.74)]
        for (index, choice) in choices.enumerated() {
            let placement = EdgePlacement(side: choice.0, position: choice.1)
            let local = placement.point(in: input.bounds.insetBy(dx: 5, dy: 5), inset: 19)
            let point = input.convert(local, to: nil)
            try checkMouse(
                content.hitTest(content.superview?.convert(point, from: nil) ?? point) === input,
                "示意图无法收到鼠标事件")
            if index == 0 {
                input.mouseDown(with: try event(.leftMouseDown, point: point, window: panel))
            } else {
                input.mouseDragged(with: try event(.leftMouseDragged, point: point, window: panel))
            }
            try await waitForTray(88)
            try checkMouse(model.preferences.placement == placement && panel.frame == original, "拖动位置 \(placement)")
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await trayShot("21-position-top", window: panel, root: root)
        NSApp.appearance = NSAppearance(named: .aqua)
        try await trayShot("22-position-light", window: panel, root: root)
        panel.close()
        guard let top = edges?.surfaces.first else { throw LayerError("顶边未重新计算") }
        try checkMouse(top.slot.side == .top && isRestingGrip(top), "关闭设置没有刷新边缘")
        print("QA mouse status item toggle, secondary menu, four map targets, stationary window and refresh passed")
    }
    func inspectDrops(_ root: URL) async throws {
        guard let model, let receiver = tray?.contentView as? ReceivingHost<MainView> else {
            throw LayerError("托盘未注册投放接收器")
        }
        let folder = model.currentID
        func check(_ condition: @autoclosure () -> Bool, _ description: String) throws {
            guard condition() else { throw LayerError(description) }
        }
        func settle() async {
            for _ in 0..<150 where model.importing > 0 { try? await Task.sleep(nanoseconds: 30_000_000) }
        }
        func frame(_ name: String, _ v: NSView) throws {
            v.layoutSubtreeIfNeeded()
            v.displayIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { throw LayerError("无法进行渲染检查") }
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent(name + ".png"))
        }
        let itemCount = model.items.count
        let address = DropFixture(9100, ["https://tide.example/"])
        defer { address.draggingPasteboard.releaseGlobally() }
        address.draggingPasteboard.clearContents()
        address.draggingPasteboard.setString("https://tide.example/", forType: .URL)
        address.draggingSourceOperationMask = .move
        try check(receiver.draggingEntered(address).isEmpty, "不应接受只允许移动的来源")
        address.draggingSourceOperationMask = .link
        try check(receiver.draggingEntered(address) == .link && receiver.prepareForDragOperation(address), "浏览器只允许链接时未能接收")
        address.draggingSourceOperationMask = .move
        try check(!receiver.performDragOperation(address) && model.dropText == nil, "松手时未再次核实来源允许的操作")
        let inputs = [
            DropFixture(9101, ["晚场"]), DropFixture(9102, ["晚场"]), DropFixture(9103, ["晚场"]),
            DropFixture(9104, ["一", "二", "三", "晚场", "\n"]), DropFixture(9105, (0...50).map { String($0) })
        ]
        defer { inputs.forEach { $0.draggingPasteboard.releaseGlobally() } }
        model.pinned = true
        let preview = inputs[0]
        try check(receiver.draggingEntered(preview) == .copy, "托盘拒收有效文字")
        try? await Task.sleep(nanoseconds: 140_000_000)
        try frame("20-drop", receiver)
        receiver.draggingExited(preview)
        try check(model.items.count == itemCount && model.dropText == nil, "移开时误收")
        let cancel = inputs[1]
        _ = receiver.draggingEntered(cancel)
        receiver.draggingEnded(cancel)
        try check(model.items.count == itemCount && model.dropText == nil, "取消时误收")
        let active = inputs[2]
        _ = receiver.draggingEntered(active)
        try check(receiver.performDragOperation(active), "有效松手拒收")
        try check(!receiver.performDragOperation(active), "一次松手被重复处理")
        await settle()
        try check(model.items.count == itemCount + 1 && model.items.first?.folderID == folder, "固定工作夹的投放目标不正确")
        let batch = inputs[3]
        _ = receiver.draggingEntered(batch)
        try check(receiver.performDragOperation(batch), "混合批次被拒绝")
        await settle()
        try check(
            model.report?.batch.added.count == 3 && model.report?.batch.duplicateIDs.count == 1
                && model.report?.batch.failures.count == 1, "混合投放计数不正确")
        model.push(.report)
        try? await Task.sleep(nanoseconds: 150_000_000)
        try frame("21-report", receiver)
        model.dismissReport()
        model.undo()
        try check(model.items.count == itemCount + 1, "撤销波及上一批")
        try check(receiver.draggingEntered(inputs[4]).isEmpty, "超限批次仍可投放")
        receiver.draggingEnded(inputs[4])
        model.undo()
        try check(model.items.count == itemCount, "撤销后数量不正确")
        model.clearNotice()
        model.collapse(restoreFocus: false, immediately: true)
        // Exercise actual NSPanel frames and timers without a physical mouse cancelling the fixture.
        let oldOpening = model.preferences.edgeOpening
        model.preferences.edgeOpening = .click
        let controller = EdgeController(model: model, observesPointer: false)
        edges = controller
        controller.rebuild()
        defer {
            controller.stop()
            model.quickNotice = nil
            edges = nil
            model.preferences.edgeOpening = oldOpening
        }
        model.quickNotice = { [weak controller] message in controller?.notice(message) }
        if let surface = controller.surfaces.first, surface.panel.isVisible {
            try check(isRestingGrip(surface), "静止把手超出可见范围或无法拖动")
            let inside = CGPoint(x: surface.slot.hover.midX, y: surface.slot.hover.midY)
            let outside = CGPoint(x: surface.slot.frame.midX, y: surface.slot.frame.midY)
            let before = model.state.cards.count
            for _ in 0..<20 {
                surface.pointer(inside) { inside }
                surface.pointer(outside) { outside }
            }
            try? await Task.sleep(nanoseconds: 360_000_000)
            try check(isRestingGrip(surface) && model.surface == .hidden, "快速经过没有收起")
            func hover() async throws {
                let start = ProcessInfo.processInfo.systemUptime
                surface.pointer(inside) { inside }
                for _ in 0..<80 where !surface.view.expanded { try? await Task.sleep(nanoseconds: 10_000_000) }
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                print("QA hover latency=\(elapsed)ms frame=\(surface.panel.frame.size)")
                try check(
                    surface.view.expanded && surface.panel.frame.size == surface.slot.tab.size && model.surface == .hidden
                        && elapsed >= 310, "悬停没有正确露出把手（\(elapsed) ms，\(surface.panel.frame.size)）")
            }
            try await hover()
            surface.pointer(outside) { outside }
            for _ in 0..<55 where surface.view.expanded { try? await Task.sleep(nanoseconds: 10_000_000) }
            try check(isRestingGrip(surface), "指针离开后把手没有收起")
            let savedMode = model.preferences.openTrayFirst
            let lastMode = model.preferences.lastModeIsTray
            let options: [(Bool?, Surface)] = [(nil, .tray), (false, .board), (true, .tray)]
            model.preferences.lastModeIsTray = true
            for (preference, expected) in options {
                model.preferences.openTrayFirst = preference
                surface.pointer(outside) { outside }
                try await hover()
                surface.clicked()
                try check(
                    model.surface == expected && model.currentID == folder && model.state.cards.count == before,
                    "边缘把手未按照偏好回到上次选中的工作夹")
                model.collapse(restoreFocus: false, immediately: true)
                try await Task.sleep(nanoseconds: 150_000_000)
            }
            model.preferences.openTrayFirst = savedMode
            model.preferences.lastModeIsTray = lastMode
            print("QA edge 20 passes, hover, retract, follow last, explicit board/tray and click-through state passed")
            let edge = DropFixture(9200, ["边缘钉住的测试文本"])
            defer { edge.draggingPasteboard.releaseGlobally() }
            let oldCount = model.state.list(Folder.inboxID).count
            surface.arm(true)
            try check(surface.view.draggingEntered(edge) == .copy, "窄区未接收")
            try? await Task.sleep(nanoseconds: 245_000_000)
            try check(surface.panel.frame.width >= 190 && surface.view.target != nil, "投放目标未显示")
            try frame("22-edge", surface.view)
            surface.view.draggingExited(edge)
            try check(model.state.list(Folder.inboxID).count == oldCount, "边缘移开时误收")
            surface.arm(true)
            _ = surface.view.draggingEntered(edge)
            try check(surface.view.performDragOperation(edge), "快速松手未收取")
            await settle()
            try check(model.state.list(Folder.inboxID).count == oldCount + 1, "收起后目标未回到暂存区")
            try check(model.state.list(folder).count == itemCount, "投放污染了原工作夹")
            try check(model.surface == .hidden && !model.pinned, "投放后抢占主视图")
            model.undo()
            model.clearNotice()
            showSettings(tab: 1)
            try check(!surface.panel.isVisible, "设置窗口打开后屏边仍在拦截输入")
            settings?.performClose(nil)
            try check(isRestingGrip(surface), "关闭设置后边缘没有恢复")
            print("QA edge destination passed")
        } else {
            print("QA no exposed edge in this display session")
        }
        model.clearNotice()
        model.open(folder, as: .board)
        try? await Task.sleep(nanoseconds: 240_000_000)
        guard let boardHost = board.contentView as? ReceivingHost<MainView>, let canvas = model.canvas else {
            throw LayerError("未找到工作台")
        }
        let at = CGPoint(x: 125, y: 198)
        let input = DropFixture(9300, ["画布投放"])
        defer { input.draggingPasteboard.releaseGlobally() }
        input.draggingLocation = canvas.convert(at, to: nil)
        let expected = model.camera.unproject(at)
        _ = boardHost.draggingEntered(input)
        try check(boardHost.performDragOperation(input), "工作台投放失败")
        await settle()
        guard let placement = model.items.first?.placement else { throw LayerError("新卡缺少坐标") }
        try check(placement.rect.contains(expected), "落点不在指针下")
        model.undo()
        model.clearNotice()
        model.open(folder, as: .tray)
        print("QA drop callbacks passed")
    }
}
#endif
