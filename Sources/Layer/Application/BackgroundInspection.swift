#if DEBUG || LAYER_QA
import AppKit
import CoreImage
import LayerCore
import SwiftUI
import UniformTypeIdentifiers

extension AppDelegate {
    /// Only inspects our view hierarchy and our test library. No screen capture.
    func inspectBackgrounds(_ root: URL, stage: String) async throws {
        guard let model else { throw LayerError("空间不可用") }
        let store = WallpaperStore(home: model.home)
        func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
            if !condition() { throw LayerError("空间背景检查失败 · " + reason) }
        }
        func settle() async throws {
            for _ in 0..<500 where model.wallpaperBusy { try await waitForTray(20) }
            try check(!model.wallpaperBusy, "读取超时")
            try await waitForTray(150)
        }
        func frost(_ view: NSView?) -> NSView? {
            if let effect = view, effect.identifier?.rawValue == "LayerDesktopFrost" {
                return effect
            }
            for child in view?.subviews ?? [] {
                if let effect = frost(child) { return effect }
            }
            return nil
        }
        func checkBlur(_ content: NSView?, strength: Double) throws {
            guard let effect = frost(content), let surface = effect.superview as? WorkspaceGlass.Surface else {
                throw LayerError("没有实时玻璃层")
            }
            let layer = surface.diffusion
            try check(
                effect.alphaValue == 1 && layer.frame == surface.bounds && layer.superlayer === surface.layer
                    && layer.zPosition > (effect.layer?.zPosition ?? 0),
                "模糊层没有覆盖玻璃")
            if strength == 0 {
                try check(layer.backgroundFilters?.isEmpty != false, "最弱档仍有额外模糊")
            } else {
                guard let blur = layer.backgroundFilters?.first as? CIFilter,
                    let radius = blur.value(forKey: kCIInputRadiusKey) as? NSNumber
                else { throw LayerError("没有启用高斯模糊") }
                try check(blur.name == "CIGaussianBlur" && abs(radius.doubleValue - 96 * strength) < 0.01, "模糊半径错误")
            }
        }
        let imported = root.appendingPathComponent("自选图片.png")
        let renamed = root.appendingPathComponent("移动后的图片.png")
        try await settle()
        if stage == "backgrounds-visual" {
            try await inspectGlassWindow()
            return
        }
        if stage == "backgrounds-removed" {
            try check(
                !store.exists && model.wallpaperPreview == nil && model.preferences.backdrop == .ridge,
                "移除后重新出现")
            try check(FileManager.default.fileExists(atPath: renamed.path), "意外修改原文件")
            model.preferences.backdrop = .custom
            model.restoreWallpaper()
            try check(model.preferences.backdrop == .ridge, "背景副本意外丢失后未降级")
            print("QA backgrounds removed across another process, original untouched and missing image fallback passed")
            return
        }
        if stage == "backgrounds-reopen" {
            try check(model.preferences.backdrop == .custom && model.wallpaperPreview != nil && store.exists, "重启丢失")
            try check(!FileManager.default.fileExists(atPath: imported.path) && model.wallpaperImage == nil, "空闲时加载大图")
            try check(model.preferences.glassBlur == 0.68, "没有记住玻璃模糊强度")
            model.open(as: .board)
            try await settle()
            try check((model.wallpaperImage?.size.width ?? 0) > 320 && frost(board.contentView) == nil, "自定义大图未恢复")
            try await trayShot("28-custom-reopen", window: board, root: root)
            model.chooseBackdrop(.desktop)
            try await settle()
            try check(model.wallpaperImage == nil, "切回桌面未释放自定义背景")
            try checkBlur(board.contentView, strength: 0.68)
            model.chooseBackdrop(.custom)
            try await settle()
            try check(model.wallpaperImage != nil && frost(board.contentView) == nil, "重新选择已保存背景失败")
            model.removeWallpaper()
            try check(
                !store.exists && model.wallpaperPreview == nil && model.preferences.backdrop == .ridge,
                "没有移除自定义副本")
            try check(FileManager.default.fileExists(atPath: renamed.path), "移除时删除了原图")
            print("QA backgrounds restored after source moved, blur strength retained, reselect and removal passed")
            return
        }
        var p = Preferences()
        p.introSeen = true
        p.side = .top
        p.position = 0.73
        p.openTrayFirst = true
        p.textScale = 1.25
        p.backdrop = .ridge
        var serialized = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any] ?? [:]
        serialized["backdrop"] = "石墨"
        model.defaults.set(try JSONSerialization.data(withJSONObject: serialized), forKey: Preferences.defaultsKey)
        try check(Preferences.load(model.defaults) == p, "旧版背景导致其余设置重置")
        serialized["backdrop"] = StudioBackdrop.desktop.rawValue
        serialized["desktopBrightness"] = 0.05
        model.defaults.set(try JSONSerialization.data(withJSONObject: serialized), forKey: Preferences.defaultsKey)
        p.backdrop = .desktop
        let migrated = Preferences.load(model.defaults)
        try check(migrated == p && migrated.glassBlur == 0.7, "旧版明暗设置影响玻璃模糊或其他偏好")
        p.glassBlur = -0.1
        try check(p.glassBlur == 0, "模糊强度低于下限")
        p.glassBlur = 1.1
        try check(p.glassBlur == 1, "模糊强度超过上限")
        model.preferences = migrated
        try check(StudioBackdrop.allCases == [.ridge, .desktop, .custom], "背景列表错误")
        model.chooseBackdrop(.desktop)
        NSApp.appearance = NSAppearance(named: .aqua)
        model.open(as: .board)
        try await settle()
        guard let content = board.contentView, let effect = frost(content) else { throw LayerError("没有实时玻璃层") }
        try check(
            !board.isOpaque && board.backgroundColor.alphaComponent == 0 && board.alphaValue == 1,
            "主窗口遮挡桌面")
        try check(
            !effect.isHiddenOrHasHiddenAncestor && effect.frame.width >= content.bounds.width - 1
                && effect.frame.height >= content.bounds.height - 1 && effect.alphaValue == 1, "系统毛玻璃覆盖范围不正确")
        if #available(macOS 26.0, *) {
            try check((effect as? NSGlassEffectView)?.style == .clear, "未启用原生清透玻璃")
        } else {
            let legacy = effect as? NSVisualEffectView
            try check(legacy?.blendingMode == .behindWindow && legacy?.state == .active, "未启用后方窗口模糊")
        }
        // NSGlassEffectView flattens to a solid placeholder in cacheDisplay.
        // Measure our overlay independently from the live system material.
        let alpha = try inspectOverlayAlpha(model, size: content.bounds.size)
        try check(alpha < 0.025, "工作台中心存在额外遮挡 \(alpha)")
        try checkBlur(content, strength: 0.7)
        for level in [0.0, 0.5, 1.0, 0.68] {
            model.preferences.glassBlur = level
            try await waitForTray(130)
            try checkBlur(content, strength: level)
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        showSettings(tab: 0)
        try await trayShot("23-desktop-settings", window: settings, root: root)
        Motion.testSolid = true
        model.revision &+= 1
        try await trayShot("24-solid-settings", window: settings, root: root)
        try check(frost(content) == nil, "减少透明度时仍然透出桌面")
        Motion.testSolid = false
        model.revision &+= 1
        try await settle()
        try checkBlur(content, strength: 0.68)
        print(
            "QA backgrounds live glass \(Int(content.bounds.width))x\(Int(content.bounds.height)) \(type(of: effect)), center overlay alpha=\(alpha), adjustable blur, legacy migration and solid fallback passed"
        )
        let panel = NSOpenPanel()
        let cancel = Timer(timeInterval: 0.55, repeats: false) { _ in
            MainActor.assumeIsolated { panel.cancel(nil) }
        }
        RunLoop.main.add(cancel, forMode: .modalPanel)
        model.chooseWallpaperFile(panel)
        cancel.invalidate()
        try check(
            !model.enteringSheet && panel.allowedContentTypes == [.image] && !panel.allowsMultipleSelection
                && !panel.canChooseDirectories && model.preferences.backdrop == .desktop && !store.exists, "取消选图更改了背景")
        print("QA backgrounds native single image picker cancellation passed")
        guard let portrait = Bundle.main.url(forResource: "portrait", withExtension: "webp"),
            let landscape = Bundle.main.url(forResource: "Tide", withExtension: "png"),
            let notImage = Bundle.main.url(forResource: "Guide", withExtension: "pdf")
        else { throw LayerError("缺少背景测试文件") }
        model.importWallpaper(portrait)
        try await settle()
        guard let first = model.wallpaperPreview else { throw LayerError(model.wallpaperProblem ?? "没有图片缩略图") }
        try check(
            first.size.height > first.size.width && model.preferences.backdrop == .custom && store.exists,
            "竖图处理错误")
        model.importWallpaper(notImage)
        try await settle()
        try check(
            model.wallpaperProblem != nil && model.wallpaperPreview === first && model.preferences.backdrop == .custom,
            "无效内容替换了有效图片")
        try FileManager.default.copyItem(at: landscape, to: imported)
        model.importWallpaper(imported)
        try await settle()
        try check(
            model.wallpaperProblem == nil && model.wallpaperPreview !== first && model.wallpaperImage != nil,
            "更换图片未刷新预览或工作台")
        try FileManager.default.moveItem(at: imported, to: renamed)
        try check(frost(content) == nil && model.state.cards.isEmpty, "自定义背景泄露了桌面或变成了资料")
        try await trayShot("25-custom-settings", window: settings, root: root)
        NSApp.appearance = NSAppearance(named: .aqua)
        try await trayShot("26-custom-light", window: settings, root: root)
        settings?.close()
        let highResolution = model.wallpaperImage
        model.refresh()
        model.clearVisualCaches()
        try check(
            highResolution != nil && model.wallpaperImage === highResolution,
            "更新资料时丢失高清背景")
        try await trayShot("27-custom-workspace", window: board, root: root)
        model.collapse(restoreFocus: false, immediately: true)
        model.clearVisualCaches()
        try check(model.wallpaperImage == nil && model.wallpaperPreview != nil, "清理缓存丢失缩略图")
        print("QA backgrounds replaced portrait WebP with landscape PNG, invalid PDF rejected, artwork and cache passed")
    }
    /// Place a known, opaque test window immediately behind the actual
    /// workspace for an optional visual check of the live compositor.
    private func inspectGlassWindow() async throws {
        guard let model, let screen = NSScreen.main,
            let url = Bundle.main.url(forResource: "Tide", withExtension: "png"),
            let artwork = NSImage(contentsOf: url)
        else { throw LayerError("没有检查用图") }
        var p = Preferences()
        p.backdrop = .desktop
        p.introSeen = true
        p.taught = true
        model.preferences = p
        let w = min(1180, screen.visibleFrame.width - 20)
        let h = min(712, screen.visibleFrame.height - 20)
        let bounds = NSRect(
            x: (screen.visibleFrame.midX - w / 2).rounded(),
            y: (screen.visibleFrame.midY - h / 2).rounded(), width: w, height: h)
        let background = NSWindow(
            contentRect: bounds.insetBy(dx: -10, dy: -10), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let desktop = NSImageView(image: artwork)
        desktop.imageScaling = .scaleAxesIndependently
        background.contentView = desktop
        background.title = "测试背景"
        background.backgroundColor = .black
        background.isOpaque = true
        background.isReleasedWhenClosed = false
        background.isRestorable = false
        let paper = NSView(frame: CGRect(x: 45, y: 145, width: w * 0.26, height: h * 0.59))
        paper.wantsLayer = true
        paper.layer?.cornerRadius = 14
        paper.layer?.backgroundColor = NSColor(white: 0.96, alpha: 1).cgColor
        for i in 0...9 {
            let line = NSView(
                frame: CGRect(
                    x: 24, y: paper.frame.height - 44 - CGFloat(i) * 25,
                    width: (paper.frame.width - 48) * (i.isMultiple(of: 3) ? 0.59 : 1),
                    height: i == 0 ? 13 : 6))
            line.wantsLayer = true
            line.layer?.cornerRadius = 3
            line.layer?.backgroundColor = (i == 0 ? NSColor.systemBlue : NSColor.lightGray).cgColor
            paper.addSubview(line)
        }
        desktop.addSubview(paper)
        background.orderFront(nil)
        model.open(as: .board)
        board.title = "Layer 玻璃检查"
        board.setFrame(bounds, display: true)
        background.order(.below, relativeTo: board.windowNumber)
        defer { background.orderOut(nil) }
        for i in 0...3 {
            if i == 1 { model.preferences.glassBlur = 0 }
            if i == 2 { model.preferences.glassBlur = 1 }
            if i == 3 {
                paper.setFrameOrigin(CGPoint(x: w - paper.frame.width - 30, y: 90))
            }
            print("QA glass fixture level \(model.preferences.glassBlur)")
            try await waitForTray(12000)
        }
    }
    private func inspectOverlayAlpha(_ model: Workspace, size: CGSize) throws -> CGFloat {
        let renderer = ImageRenderer(
            content: StudioAtmosphere(model: model).chromeShade(size.height).frame(width: size.width, height: size.height))
        renderer.isOpaque = false
        renderer.scale = 1
        guard let image = renderer.cgImage else { throw LayerError("无法检查工作台透明度") }
        let rep = NSBitmapImageRep(cgImage: image)
        let edge = rep.colorAt(x: rep.pixelsWide / 2, y: 3)?.alphaComponent ?? 0
        guard edge > 0.5 else { throw LayerError("工具栏区域缺少文字衬底") }
        var alpha: CGFloat = 0
        for index in 1...9 {
            alpha += rep.colorAt(x: rep.pixelsWide * index / 10, y: rep.pixelsHigh / 2)?.alphaComponent ?? 1
        }
        return alpha / 9
    }
}
#endif
