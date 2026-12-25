#if DEBUG || LAYER_QA
import SwiftUI
import AppKit
import LayerCore

extension AppDelegate {
    func inspectWorkspace(at root: URL) async throws {
        guard let model else { throw LayerError("没有工作区") }
        func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
            if !condition() { throw LayerError(reason) }
        }
        func wait(_ ms: UInt64 = 240) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
        func settle() async {
            for _ in 0..<180 where model.importing > 0 { await wait(40) }
        }
        func shot(_ name: String, _ window: NSWindow? = nil) async throws {
            await wait(280)
            guard let view = (window ?? quickPanel ?? mainWindow)?.contentView else { throw LayerError("未打开 \(name)") }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw LayerError("无法截取 \(name)")
            }
            view.cacheDisplay(in: view.bounds, to: image)
            guard let data = image.representation(using: .png, properties: [:]) else { throw LayerError("图像无效 \(name)") }
            try data.write(to: root.appendingPathComponent(name + ".png"))
        }
        let original = model.currentID
        let ids = model.items.map(\.id)
        guard let photo = model.items.first(where: { $0.kind == .image }),
            let pdf = model.items.first(where: { $0.kind == .file }),
            let source = References.resolve(pdf.original)
        else { throw LayerError("引用未能解析") }
        try check(FileManager.default.isReadableFile(atPath: source.url.path), "无法读取手册")
        model.push(.preview(pdf.id))
        try await shot("23-pdf")
        model.back()
        model.select(photo.id)
        model.select(ids[1], flags: .shift)
        try check(model.selection.count == 2, "未连续选择两项")
        model.folderForm(.save)
        try await shot("24-save")
        model.back()
        try check(model.items.map(\.id) == ids, "取消存夹改动了资料")
        model.folderForm(.save)
        model.formName = "灯塔放映计划"
        model.submitFolder(.save)
        try check(model.items.count == 2 && model.currentID != original, "保存所选数量错误")
        let saved = model.current
        model.open(original, as: .tray)
        model.moveForm(model.items)
        try await shot("25-move")
        model.move(to: saved)
        try check(model.items.isEmpty && model.state.list(saved.id).count == 4, "分两次存入后归属错误")
        model.undo()
        model.undo()
        model.clearNotice()
        try check(model.items.map(\.id) == ids && model.state.folder(saved.id) == nil, "撤销跨夹移动后顺序错误")
        model.startEdit(.addEntry)
        model.edit(\.body, "这是一条不会出现在搜索和清单中的独立草稿")
        model.back()
        try check(model.library.index.find("独立草稿", current: original).isEmpty, "草稿进入检索")
        model.open(original, as: .board)
        await wait()
        model.select(photo.id)
        model.arrange(.wider)
        model.clearNotice()
        model.zoom(1.13)
        try await shot("26-zoom")
        let zoomed = model.camera
        model.beginSearch()
        model.search.word = "日期下面"
        model.query()
        try await waitForSearch()
        guard let hit = model.search.results.first else { throw LayerError("已提交续记未被检索") }
        model.selectResult(hit)
        try check(model.page == .timeline && model.foundEntry == hit.id, "答复没有定位到续记")
        model.back()
        model.resumeSearch()
        model.back()
        try check(model.camera == zoomed && model.currentID == original, "返回原始视口失败")
        model.undo()
        model.clearNotice()
        model.camera = Camera()
        model.open(original, as: .tray)
        model.archive(original, true)
        try check(
            model.state.collections().allSatisfy({ $0.id != original })
                && model.library.index.find("场次", current: original).isEmpty, "归档仍出现在默认范围")
        try check(!model.library.index.find("场次", current: original, includeArchived: true).isEmpty, "扩大范围后找不回归档")
        model.push(.archive)
        try await shot("27-archived")
        model.archive(original, false)
        model.open(original, as: .tray)
        model.askRemoval(.folder(original))
        try await shot("28-confirm")
        model.removeConfirmed()
        model.push(.trash)
        try await shot("29-trash")
        guard let removed = model.state.trash.first(where: { $0.id == original }) else { throw LayerError("工作夹没有进入最近删除") }
        model.restore(removed)
        model.open(original, as: .tray)
        try check(model.items.map(\.id) == ids && model.currentNotes.count == 2, "还原未保留资料和续记")
        model.startEdit(.addEntry)
        try check(model.editor?.body.contains("独立草稿") == true, "恢复后没有草稿")
        model.discardEditor()
        model.clearPages()
        model.clearNotice()
        try check(model.editor == nil, "丢弃草稿后仍处于编辑状态")
        print("QA folders, drafts, history and search return passed")

        showSettings(tab: 0)
        try await shot("30-general", settings)
        showSettings(tab: 2)
        try await shot("31-storage", settings)
        settings?.performClose(nil)
        model.open(original, as: .tray)
        let menu = NSMenu(title: "显示")
        menuNeedsUpdate(menu)
        try check(menu.items.count > 1, "显示菜单缺少命令")
        model.pinned = true
        sleep()
        try check(
            model.surface == .hidden && !model.pinned && !tray.isVisible && !board.isVisible, "休眠未隐藏窗口")
        wake()
        try check(model.surface == .hidden, "唤醒后误显示")
        model.open(original, as: .tray)
        try check(model.items.map(\.id) == ids, "休眠影响了工作夹")
        print("QA menus and session reset passed")

        // The second queued drop keeps the original folder and board position
        // even when the user puts Layer away before it starts.
        model.open(original, as: .board)
        let beforeQueue = model.state.list(Folder.inboxID).count
        let point = CGPoint(x: 190, y: 160)
        model.collect([.text("第一批留在工作夹")])
        model.collect([.text("第二批保留松手位置")], at: point)
        model.collapse(restoreFocus: false, immediately: true)
        model.collect([.text("第三批进入暂存区")])
        try check(model.queuedBatches.count == 2, "连续投放未进入队列")
        await settle()
        let folderAfter = model.state.list(original)
        let inboxAfter = model.state.list(Folder.inboxID)
        try check(
            folderAfter.count == ids.count + 2 && folderAfter.first?.body == "第二批保留松手位置"
                && folderAfter.first?.placement?.rect.contains(point) == true, "排队期间投放位置改变")
        try check(
            inboxAfter.count == beforeQueue + 1 && inboxAfter.first?.body == "第三批进入暂存区"
                && model.surface == .hidden, "收起期间排队的资料归属错误")
        model.open(original, as: .tray)
        for _ in 0..<3 { model.undo() }
        model.clearNotice()
        try check(model.items.map(\.id) == ids && model.state.list(Folder.inboxID).count == beforeQueue, "撤销连续投放失败")
        print("QA queued drops preserve destination, placement and collapsed state passed")

        // Extreme aspect ratios, a long UTF-8 title and a lost link are separate fixtures.
        let longName = "潮汐影展 第十三次海报校版及排期内部材料 " + String(repeating: "岛屿与沿岸", count: 12) + " · 定稿"
        let folder = try model.library.createFolder(longName)
        func swatch(_ width: Int, _ height: Int) throws -> Data {
            guard
                let ctx = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw LayerError("无法准备测试图") }
            for (index, color) in [0x132650, 0x5977B8, 0xF6BB92, 0xFFE7BA].enumerated() {
                let w = CGFloat(width) / 4
                ctx.setFillColor(NSColor(layer: color).cgColor)
                ctx.fill(CGRect(x: w * CGFloat(index), y: 0, width: w, height: CGFloat(height)))
            }
            guard let image = ctx.makeImage() else { throw LayerError("样图准备失败") }
            return try Media.png(image)
        }
        let file = root.appendingPathComponent("路演日程.pdf")
        try FileManager.default.copyItem(at: source.url, to: file)
        model.open(folder, as: .tray)
        model.collect([
            .file(file), .bitmap(try swatch(2800, 240), name: "放映场地 · 走廊全景.png"),
            .bitmap(try swatch(220, 2100), name: "首日排期.png"), .text(longName + "\n第二行\n第三行")
        ])
        await settle()
        model.clearNotice()
        guard let missing = model.items.first, let wide = model.items.first(where: { $0.image?.pixelWidth == 2800 }) else {
            throw LayerError("极端尺寸测试未生成图片")
        }
        try FileManager.default.removeItem(at: file)
        model.checkOriginals()
        await wait()
        try check(model.offline.contains(missing.id), "原件移除后未报告失联")
        model.preferences.width = 320
        try await shot("32-long-title")
        model.push(.preview(missing.id))
        try await shot("33-offline")
        model.back()
        model.push(.preview(wide.id))
        try await shot("34-panorama")
        model.back()
        model.preferences.width = 440
        NSApp.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        model.push(.preview(model.items[2].id))
        try await shot("35-portrait")
        model.back()
        model.preferences.width = 360
        NSApp.appearance = NSAppearance(named: .aqua)
        model.open(folder, as: .board)
        try await shot("36-extremes")
        model.fitBoard()
        try await shot("37-overview")
        model.open(original, as: .board)
        let oldSize = board.frame
        board.setFrame(CGRect(origin: oldSize.origin, size: CGSize(width: 612, height: 468)), display: true)
        try await shot("38-compact-board")
        board.setFrame(oldSize, display: true)
        try await shot("39-restored-board")
        try check(model.items.map(\.id) == ids, "调整窗口大小改变了顺序")
        model.open(original, as: .tray)
        model.select(photo.id)
        try await inspectTransitions(photo.id)
        Motion.testSolid = true
        Motion.testReduced = true
        model.revision += 1
        try await shot("40-reduced")
        model.changeSurface()
        await wait(90)
        try check(
            !transitionManager.testingVisible && model.mainTransitionID == nil && model.surface == .board, "减少动态效果仍保留了运动主卡")
        model.changeSurface()
        await wait(100)
        Motion.testReduced = false
        Motion.testSolid = false
        print("QA layout extremes, missing files and reduced motion passed")
    }
    private func inspectTransitions(_ id: UUID) async throws {
        guard let model, !Motion.reduced else {
            print("QA normal motion disabled on this system")
            return
        }
        try await Task.sleep(nanoseconds: 350_000_000)
        var earlySamples = 0, flights = 0, earlyError: CGFloat = 0, maxError: CGFloat = 0
        func deviation(_ frame: CGRect, _ target: CGRect) -> CGFloat {
            max(
                abs(frame.minX - target.minX), abs(frame.minY - target.minY),
                abs(frame.maxX - target.maxX), abs(frame.maxY - target.maxY))
        }
        for _ in 0..<10 {
            for ms in [251, 199] {
                model.changeSurface()
                try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                if transitionManager.testingVisible, let observed = transitionManager.testingFrame,
                    let expected = transitionManager.destination(self, id: id)
                {
                    earlySamples += 1
                    guard transitionManager.testingCount == 1 else { throw LayerError("同时显示多张运动主卡") }
                    earlyError = max(earlyError, deviation(observed, expected))
                }
                try await Task.sleep(nanoseconds: 90_000_000)
                guard model.mainTransitionID == nil, !transitionManager.testingVisible else { throw LayerError("动效未结束") }
                guard let frame = transitionManager.testingHandoff,
                    let target = transitionManager.destination(self, id: id)
                else {
                    throw LayerError("缺少交接帧或目标框")
                }
                flights += 1
                maxError = max(maxError, deviation(frame, target))
            }
        }
        for ms in [70, 140, 210] {
            model.changeSurface()
            try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
            guard transitionManager.testingVisible, transitionManager.testingCount == 1 else {
                throw LayerError("无法在指定进度反向")
            }
            model.changeSurface()
            try await Task.sleep(nanoseconds: 40_000_000)
            guard transitionManager.testingCount == 1 else { throw LayerError("反向指令重复排队") }
            try await Task.sleep(nanoseconds: 260_000_000)
            guard model.surface == .tray, !transitionManager.testingVisible else { throw LayerError("反向后未稳定返回托盘") }
        }
        print("QA transition late samples=\(earlySamples) maximum late deviation=\(earlyError)pt")
        print("QA transition flights=\(flights) maximum endpoint deviation=\(maxError)pt")
        guard flights == 20 && maxError <= 2 && earlySamples > 0 && earlyError <= 2 else {
            throw LayerError("动效没有到达目标卡片")
        }
    }
}
#endif
