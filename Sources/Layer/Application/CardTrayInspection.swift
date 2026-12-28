#if DEBUG || LAYER_QA
import AppKit
import LayerCore

/// Use our own two windows and in-app input handlers only. Both invocations
/// run with a separate container, fixture documents and explicit test defaults.
extension AppDelegate {
    private func trayCheck(_ valid: @autoclosure () -> Bool, _ message: String) throws {
        if !valid() { throw LayerError("托盘与卡片检查失败 · " + message) }
    }
    func waitForTray(_ delay: UInt64 = 310) async throws {
        try await Task.sleep(nanoseconds: delay * 1_000_000)
    }
    func trayShot(_ name: String, window: NSWindow?, root: URL) async throws {
        try await waitForTray(370)
        guard let view = window?.contentView else { throw LayerError("窗口未打开 \(name)") }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw LayerError("视图无法绘制") }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]), data.count > 12500 else {
            throw LayerError("空白渲染 \(name)")
        }
        try data.write(to: root.appendingPathComponent(name + ".png"))
        print("QA cards \(name) pixels=\(rep.pixelsWide)x\(rep.pixelsHigh)")
    }
    private func trayEvent(
        _ type: NSEvent.EventType, point: CGPoint, window: NSWindow, clicks: Int = 1
    ) throws -> NSEvent {
        guard
            let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)
        else { throw LayerError("未能生成检查事件") }
        return event
    }
    func useGrip(_ window: NSWindow, to origin: CGPoint? = nil) throws {
        guard let view = window.contentView else { throw LayerError("找不到托盘") }
        let point = CGPoint(x: window.frame.width / 2, y: window.frame.height - 9)
        let hit = view.hitTest(view.superview?.convert(point, from: nil) ?? point)
        guard let grip = hit as? TrayMoveZone.Area, grip.canReset else {
            func trace(_ parent: NSView) {
                if let area = parent as? TrayMoveZone.Area {
                    print("QA zone reset=\(area.canReset) rect=\(area.convert(area.bounds, to: nil))")
                }
                parent.subviews.forEach(trace)
            }
            trace(view)
            throw LayerError("把手未能收到按下事件 · \(String(describing: hit))")
        }
        try grip.mouseDown(with: trayEvent(.leftMouseDown, point: point, window: window, clicks: origin == nil ? 2 : 1))
        if let origin {
            let movement = CGPoint(x: point.x + origin.x - window.frame.minX, y: point.y + origin.y - window.frame.minY)
            try grip.mouseDragged(with: trayEvent(.leftMouseDragged, point: movement, window: window))
        }
        try grip.mouseUp(with: trayEvent(.leftMouseUp, point: point, window: window))
    }
    func inspectTrayReopen(_ root: URL) async throws {
        guard let model, let expected = model.preferences.trayPosition, let screen = Self.pointerScreen else {
            throw LayerError("第二次启动没有保存的坐标")
        }
        try trayCheck(model.preferences.openTrayFirst == true && model.openingSurface == .tray, "第二进程的托盘设置")
        presentInitialSurface(automatic: true)
        try trayCheck(model.surface == .hidden, "登录启动打扰桌面")
        presentInitialSurface(automatic: false)
        try await waitForTray()
        try trayCheck(model.surface == .tray && tray.isVisible && !board.isVisible, "第二进程没有打开托盘")
        try trayCheck(tray.frame == expected.frame(visible: screen.visibleFrame, size: tray.frame.size), "第二进程的托盘位置")
        try await trayShot("13-restored-tray", window: tray, root: root)
        try useGrip(tray)
        try trayCheck(model.preferences.trayPosition == nil, "双击回边")
        try trayCheck(tray.frame == trayFrame(on: screen), "回边位置不符")
        print("QA cards independent relaunch, login, tray position and double-click reset passed")
        model.preferences.openTrayFirst = nil
        model.changeSurface()
        try await waitForTray(500)
        try trayCheck(model.surface == .board && model.preferences.lastModeIsTray == false, "手动展开空间没有保存选择")
        model.changeSurface()
        try await waitForTray(500)
        try trayCheck(model.surface == .tray && model.preferences.lastModeIsTray == true, "手动切换回托盘没有保存选择")
    }

    func inspectLastMode() async throws {
        guard let model else { throw LayerError("工作区不可用") }
        try trayCheck(model.preferences.openTrayFirst == nil && model.preferences.lastModeIsTray == true, "没有记住手动切换")
        try trayCheck(model.preferences.trayPosition == nil, "双击复位没有跨进程保存")
        presentInitialSurface(automatic: false)
        try await waitForTray()
        try trayCheck(model.surface == .tray && tray.isVisible && !board.isVisible, "手动切换后重启没有打开托盘")
        model.collapse(restoreFocus: false, immediately: true)
        _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        try await waitForTray()
        try trayCheck(model.surface == .tray && tray.isVisible && !board.isVisible, "重新打开未沿用上次的托盘")
        print("QA cards follow last mode across process, Dock reopen and persisted position reset passed")
    }

    func inspectCardsAndTray(_ root: URL) async throws {
        guard let model, let screen = AppDelegate.pointerScreen,
            let picture = Bundle.main.url(forResource: "image", withExtension: "webp"),
            let html = Bundle.main.url(forResource: "PRD-Layer", withExtension: "html")
        else { throw LayerError("缺少配套卡片测试包") }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        model.preferences = Preferences()
        model.preferences.introSeen = true
        model.preferences.showDots = true
        model.toggle()
        try trayCheck(model.surface == .board, "首次呼出应为工作台")
        model.changeSurface()
        try await waitForTray()
        try trayCheck(model.openingSurface == .tray && model.preferences.openTrayFirst == nil, "没有跟随手动切换")
        model.collapse(restoreFocus: false, immediately: true)
        model.toggle()
        try await waitForTray()
        try trayCheck(model.surface == .tray, "快捷键重新呼出托盘")
        try await trayShot("01-tray-empty-dark", window: tray, root: root)
        guard let view = tray.contentView else { throw LayerError("缺少面板内容") }
        func hit(_ point: CGPoint) -> NSView? {
            view.hitTest(view.superview?.convert(point, from: nil) ?? point)
        }
        func backdrop(_ parent: NSView) -> NSVisualEffectView? {
            if let effect = parent as? NSVisualEffectView, effect.identifier?.rawValue == "LayerBackdrop" {
                return effect
            }
            for child in parent.subviews {
                if let found = backdrop(child) { return found }
            }
            return nil
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
            !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        else {
            throw LayerError("检查系统材质时已开启减少透明度或增强对比度")
        }
        guard let effect = backdrop(view), effect.blendingMode == .behindWindow && effect.state == .active,
            effect.frame.width >= view.frame.width - 1 && effect.frame.height >= view.frame.height - 1,
            !effect.isHiddenOrHasHiddenAncestor, !tray.isOpaque, tray.backgroundColor.alphaComponent == 0
        else {
            throw LayerError("托盘没有覆盖整个窗口的系统模糊背景")
        }
        let blankPoint = CGPoint(x: tray.frame.width / 2, y: tray.frame.height * 0.6)
        guard let area = hit(blankPoint) as? TrayMoveZone.Area else { throw LayerError("空白区无法拖动") }
        let startFrame = tray.frame
        try area.mouseDown(with: trayEvent(.leftMouseDown, point: blankPoint, window: tray))
        let delta = CGPoint(x: startFrame.midX > screen.visibleFrame.midX ? -34 : 34, y: 0)
        let movement = CGPoint(x: blankPoint.x + delta.x, y: blankPoint.y)
        try area.mouseDragged(with: trayEvent(.leftMouseDragged, point: movement, window: tray))
        try area.mouseUp(with: trayEvent(.leftMouseUp, point: blankPoint, window: tray))
        try trayCheck(abs(tray.frame.minX - startFrame.minX - delta.x) < 1, "拖动空白区后位置不对")
        for p in [CGPoint(x: 128, y: 113), CGPoint(x: 236, y: 113), CGPoint(x: 332, y: tray.frame.height - 36)] {
            let control = hit(p)
            try trayCheck(control != nil && !(control is TrayMoveZone.Area), "按钮误触拖动区域 \(p)")
        }
        print("QA cards active system backdrop, draggable blank area and distinct button targets passed")
        let visible = screen.visibleFrame
        let target = CGPoint(
            x: (visible.midX - tray.frame.width * 0.6).rounded(),
            y: (visible.maxY - tray.frame.height - 98).rounded())
        try useGrip(tray, to: target)
        try trayCheck(tray.frame.origin == target, "松手偏移 \(tray.frame.origin) vs \(target)")
        let before = tray.frame
        model.pinned = true
        model.preferences.width = 440
        try trayCheck(abs(tray.frame.midX - before.midX) <= 1, "改变宽度时中心跳动")
        model.preferences.width = 360
        model.preferences.openTrayFirst = true
        model.collapse(restoreFocus: false, immediately: true)
        model.toggle()
        try trayCheck(model.surface == .tray && !model.pinned && tray.frame == before, "下次打开没有保持托盘")
        NSApp.appearance = NSAppearance(named: .aqua)
        try await trayShot("02-tray-empty-light", window: tray, root: root)
        try trayCheck(Preferences.load(model.defaults).prefersTray, "未写入偏好设置")
        print("QA cards tray input zones, free drag, resizing, pin and mode memory passed")
        let prep = try Intake(paths: model.paths).prepare([.file(picture), .file(html)])
        let ids = try model.library.insert(prep, into: Folder.inboxID).added
        try trayCheck(ids.count == 2, "两份资料未能放入")
        let legacy = [
            ids[0]: Placement(x: 400, y: 150, width: 560, height: 84, z: 0),
            ids[1]: Placement(x: 260, y: 373, width: 302, height: 84, z: 1)
        ]
        try model.library.place(legacy, in: Folder.inboxID)
        guard var older = model.state.cards[ids[0]]?.original else { throw LayerError("无法建立旧文件引用") }
        older.pixels = nil
        let modified = model.state.cards[ids[0]]?.modified
        try model.library.relink(ids[0], to: older, refresh: true)
        let history = model.library.undoID
        model.refresh()
        for _ in 0..<80 where model.state.cards[ids[0]]?.original?.pixels == nil { try await waitForTray(40) }
        try trayCheck(
            model.state.cards[ids[0]]?.modified == modified && history == model.library.undoID,
            "获取旧照片尺寸不应修改时间或撤销记录")
        guard let pic = model.items.first(where: { $0.id == ids[0] }),
            let web = model.items.first(where: { $0.id == ids[1] }),
            let a = pic.placement?.rect, let b = web.placement?.rect
        else { throw LayerError("旧卡片缺少坐标") }
        try trayCheck(pic.kind == .file && pic.original?.pixels == .init(width: 720, height: 1280), "WebP 原尺寸丢失")
        try trayCheck(web.kind == .file && web.isHTMLDocument, "网页格式不符")
        try trayCheck(a.height > 390 && b.height > 210 && !a.intersects(b), "旧卡片尺寸错误 \(a), \(b)")
        try trayCheck(model.state.cards[pic.id]?.placement == legacy[pic.id], "浏览修改了原始位置")
        let webPreview = await FilePreviews.shared.load(web)
        let compact = await FilePreviews.shared.load(pic, compact: true)
        let photo = await FilePreviews.shared.load(pic)
        try trayCheck(webPreview?.heading == "Layer" && webPreview?.subtitle == "屏幕边缘的私人空间", "网页标题解析异常")
        try trayCheck(webPreview?.text?.hasPrefix("把散落在不同应用") == true, "正文没有跳过目录")
        try trayCheck(webPreview?.image != nil && photo?.image != nil, "封面或照片加载失败")
        try trayCheck((compact?.image?.height ?? .max) <= 256 && (photo?.image?.height ?? 0) > 768,
                      "小图尺寸超限或替代了工作台预览")
        let temporary = LibraryPaths(root: root.appendingPathComponent("ThumbnailQA"))
        try temporary.prepare()
        let (imageFile, data) = try Media.inspect(Data(contentsOf: picture), bitmap: true)
        try data.write(to: temporary.url(imageFile))
        let icon = await Thumbnails.shared.load(imageFile, in: temporary, size: .icon)
        try trayCheck((icon?.size.height ?? .infinity) <= 192 && !FileManager.default.fileExists(
            atPath: temporary.thumbnail(imageFile).path), "小图占用了大图缓存")
        let regular = await Thumbnails.shared.load(imageFile, in: temporary)
        try trayCheck((regular?.size.height ?? 0) > 768 && (Media.pixelSize(temporary.thumbnail(imageFile))?.height ?? 0) > 768,
                      "大图预览被低分辨率缓存覆盖")
        print("QA cards compact reference, local image tiers and full disk thumbnail passed")
        try trayCheck(abs(tray.frame.maxY - before.maxY) <= 1, "添加内容后没有保留顶部位置")
        try await trayShot("03-tray-files", window: tray, root: root)
        let cardTarget = hit(CGPoint(x: 90, y: tray.frame.height - 128))
        try trayCheck(cardTarget is PickUpArea.HitView, "卡片拖出被窗口拖动拦截 \(String(describing: cardTarget))")
        let margin = hit(CGPoint(x: 7, y: tray.frame.height - 128))
        try trayCheck(margin is TrayMoveZone.Area, "卡片列表旁的空白区没有响应拖动")
        print("QA cards file pickup and window drag near the list have separate hit regions")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        model.preferences.width = 320
        try await trayShot("04-tray-files-dark", window: tray, root: root)
        model.preferences.width = 360
        model.changeSurface()
        try await waitForTray(540)
        try trayCheck(model.openingSurface == .tray && model.surface == .board, "临时展开覆盖了默认托盘设置")
        model.fitBoard()
        model.canvas?.sync()
        try await trayShot("05-legacy-webp-html", window: board, root: root)
        guard let canvas = model.canvas else { throw LayerError("画布未能装入") }
        for _ in 0..<60 where !canvas.hasArtwork(web.id) || !canvas.hasArtwork(pic.id) { try await waitForTray(40) }
        try trayCheck(canvas.hasArtwork(web.id) && canvas.hasArtwork(pic.id), "画布无文件预览")
        let previousCamera = model.camera
        let center = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        guard let photoFrame = model.items.first(where: { $0.id == pic.id })?.placement?.rect else {
            throw LayerError("找不到照片位置")
        }
        model.camera = Camera(x: center.x - photoFrame.midX * 0.5, y: center.y - photoFrame.midY * 0.5, zoom: 0.5)
        canvas.invalidateAppearance()
        try await waitForTray(100)
        canvas.displayIfNeeded()
        let overview = canvas.departureTile(pic.id)?.width ?? 0
        model.camera = Camera(x: center.x - photoFrame.midX, y: center.y - photoFrame.midY)
        try await waitForTray(100)
        canvas.displayIfNeeded()
        let detail = canvas.departureTile(pic.id)?.width ?? 0
        try trayCheck(abs(CGFloat(overview) - photoFrame.width) < 2
                      && abs(CGFloat(detail) - photoFrame.width * board.backingScaleFactor) < 2,
                      "缩放后未恢复图片清晰度，概览 \(overview)，原始大小 \(detail)")
        model.camera = previousCamera
        print("QA cards overview and detail pixels=\(overview)/\(detail) passed")
        print("QA cards legacy WebP \(a) and HTML \(b), title, excerpt and cover passed")
        model.arrange(.grid)
        try await waitForTray()
        model.preferences.showDots = false
        model.select(web.id)
        canvas.sync()
        guard let frame = model.items.first(where: { $0.id == web.id })?.placement else {
            throw LayerError("网页坐标未就绪")
        }
        let rect = model.camera.project(frame.rect)
        let mouse = canvas.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        try canvas.mouseMoved(with: trayEvent(.mouseMoved, point: mouse, window: board))
        try await trayShot("06-hover-actions", window: board, root: root)
        guard let actions = canvas.subviews.first(where: { $0 is BoardActionView && !$0.isHidden }) else {
            throw LayerError("没有显示悬停操作")
        }
        let eye = canvas.convert(NSPoint(x: actions.frame.minX + 17, y: actions.frame.midY), to: nil)
        try canvas.mouseDown(with: trayEvent(.leftMouseDown, point: eye, window: board))
        try trayCheck(model.previewID == web.id, "悬停预览没有打开原网页")
        for _ in 0..<150 where model.previewControls.textSearch?.textView?.string.contains("屏幕边缘的私人空间") != true {
            try await waitForTray(40)
        }
        guard let search = model.previewControls.textSearch, let body = search.textView else {
            throw LayerError("没有打开网页阅读视图")
        }
        try trayCheck(
            body.string.contains("屏幕边缘的私人空间") && body.string.contains("先让一张截图在两个应用间走通")
                && !body.string.contains("<!DOCTYPE") && !body.string.contains("base64,"), "网页没有提取为正文")
        try await trayShot("14-html-reader", window: quickPanel, root: root)
        search.show()
        search.query = "不同应用"
        try await waitForTray(300)
        try trayCheck(body.selectedRange().length == 4 && !search.missed, "无法查找网页正文")
        search.hide()
        model.previewControls.action.send(.documentText)
        try await waitForTray(250)
        try trayCheck(search.textView?.string.prefix(80).lowercased().contains("<!doctype") == true, "无法切换回源代码")
        model.previewControls.action.send(.documentText)
        try await waitForTray(260)
        try trayCheck(search.textView?.string.contains("先让一张截图在两个应用间走通") == true, "未能返回阅读视图")
        print("QA cards searchable offline HTML article and source switching passed")
        model.back()
        model.select(pic.id)
        guard
            let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: board.windowNumber, context: nil,
                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)
        else { throw LayerError("缺少空格事件") }
        try trayCheck(routeKey(key, in: board) && model.previewID == pic.id, "未能按空格预览 WebP")
        try await trayShot("07-space-webp", window: quickPanel, root: root)
        model.back()
        try canvas.mouseExited(with: trayEvent(.mouseMoved, point: mouse, window: board))
        model.selection.removeAll()
        NSApp.appearance = NSAppearance(named: .aqua)
        try await trayShot("08-new-cards", window: board, root: root)
        print("QA cards floating controls and Space on referenced picture passed")
        model.collapse(restoreFocus: false, immediately: true)
        model.toggle()
        try trayCheck(model.surface == .tray, "固定为托盘后切换失效")
        Motion.testSolid = true
        model.preferences.width = 440
        model.preferences.textScale = 1.5
        try await trayShot("09-tray-solid", window: tray, root: root)
        try trayCheck(backdrop(view) == nil, "减少透明度时仍保留模糊层")
        Motion.testSolid = false
        model.preferences.width = 360
        model.preferences.textScale = 1
        showSettings(tab: 0)
        try await trayShot("10-mode-settings", window: settings, root: root)
        guard let panel = settings, let content = panel.contentView else { throw LayerError("无法打开设置") }
        guard let frost = backdrop(content), frost.blendingMode == .behindWindow, frost.state == .active,
            !frost.isHiddenOrHasHiddenAncestor, !panel.isOpaque, panel.backgroundColor.alphaComponent == 0,
            frost.frame.width >= content.frame.width - 1 && frost.frame.height >= content.frame.height - 1,
            panel.titlebarAppearsTransparent, panel.styleMask.contains(.fullSizeContentView)
        else { throw LayerError("设置的玻璃没有覆盖整个窗口") }
        let regularSize = content.frame.size
        panel.setContentSize(CGSize(width: 540, height: 505))
        try await waitForTray(170)
        settingsNavigation.inspectFooter = true
        try await trayShot("15-settings-footer", window: panel, root: root)
        for _ in 0..<3 {
            settingsNavigation.inspectFooter = false
            try await waitForTray(150)
            settingsNavigation.inspectFooter = true
            try await waitForTray(150)
        }
        settingsNavigation.inspectFooter = false
        panel.setContentSize(regularSize)
        try await waitForTray(180)
        settings?.close()
        showSettings(tab: 1)
        try trayCheck(settings?.contentView === content, "设置窗口重建了正在使用的视图")
        try await trayShot("11-tray-settings", window: settings, root: root)
        showSettings(tab: 2)
        try await trayShot("16-storage-light", window: settings, root: root)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await trayShot("17-storage-dark", window: settings, root: root)
        showSettings(tab: 1)
        try await trayShot("18-edge-dark", window: settings, root: root)
        showSettings(tab: 0)
        try await trayShot("19-general-dark", window: settings, root: root)
        Motion.testSolid = true
        model.revision &+= 1
        try await trayShot("20-general-solid", window: settings, root: root)
        try trayCheck(backdrop(content) == nil, "设置在减少透明度时仍保留模糊层")
        Motion.testSolid = false
        model.revision &+= 1
        try await waitForTray()
        try trayCheck(backdrop(content)?.state == .active, "未恢复设置玻璃")
        print("QA cards full-window settings blur verified, all tabs in light, dark and opaque fallback passed")
        try trayCheck(settings?.contentView === content && settingsNavigation.tab == 0, "标签页切换后丢失设置视图")
        settings?.close()
        print("QA cards repeated native scrolling, settings reuse and tab switch passed")
        model.preferences.openTrayFirst = false
        model.collapse(restoreFocus: false, immediately: true)
        model.toggle()
        try trayCheck(model.surface == .board, "固定空间设置失效")
        model.preferences.openTrayFirst = true
        model.collapse(restoreFocus: false, immediately: true)
        model.toggle()
        try await trayShot("12-tray-return", window: tray, root: root)
        try trayCheck(model.preferences.trayPosition != nil, "切换模式丢失托盘坐标")
        print("QA cards fixed modes, menu settings and reduced transparency passed")
    }
}
#endif
