#if DEBUG || LAYER_QA
import AppKit
import Carbon.HIToolbox
import Foundation
import QuartzCore
import LayerCore
import Darwin

// This application-only runner never posts system events or samples any other process.
// It measures preparation of display transactions, not time to a physical display scanout.
@MainActor
private enum Metrics {
    static func record(_ text: String) {
        FileHandle.standardOutput.write(Data(("LAYER_METRIC " + text + "\n").utf8))
    }
    static func dump(_ name: String, _ values: [Double]) {
        let data = values.sorted()
        guard let maxValue = data.last else { return }
        record(
            String(
                format: "%@ n=%d p50=%.2fms p95=%.2fms max=%.2fms", name, data.count,
                data[data.count / 2], data[max(0, Int(ceil(Double(data.count) * 0.95)) - 1)], maxValue))
    }
    static func rss() -> Double {
        var entry = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: entry) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &entry) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(entry.resident_size) / 1048576 : -1
    }
    static func cpu() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }
    static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1048576 : -1
    }
    static func device() {
        let system = ProcessInfo.processInfo
        record(
            "device \(system.operatingSystemVersionString) memGiB=\(system.physicalMemory/1073741824) cores=\(system.processorCount)"
        )
        for d in NSScreen.screens {
            record(
                "display \(Int(d.frame.width))x\(Int(d.frame.height))pt scale=\(d.backingScaleFactor) maxFPS=\(d.maximumFramesPerSecond)"
            )
        }
    }
    static func display(_ window: NSWindow?) {
        window?.contentView?.layoutSubtreeIfNeeded()
        window?.displayIfNeeded()
        CATransaction.flush()
    }
    static func since(_ instant: Double) -> Double { (CACurrentMediaTime() - instant) * 1000 }
    static func pause(_ milliseconds: Double) async {
        guard milliseconds > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(milliseconds * 1e6))
    }
}

extension AppDelegate {
    func inspectIdle() async throws {
        guard let model else { throw LayerError("工作区未启动") }
        Metrics.device()
        model.preferences = Preferences()
        // Do not take over the user's normal shortcut or offer an ambiguous
        // second Layer menu during the long, passive resource sample.
        model.preferences.shortcut.code = UInt32(kVK_F19)
        model.preferences.shortcut.modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        model.preferences.shortcut.key = "F19"
        makeMenus()
        status?.length = NSStatusItem.variableLength
        status?.button?.image = nil
        status?.button?.title = "静置测试"
        shortcut = GlobalShortcut()
        model.keyConflict = !(shortcut?.update(model.preferences.shortcut) ?? true)
        edges = EdgeController(model: model)
        edges?.rebuild()
        model.quickNotice = { [weak owner = self.edges] msg in owner?.notice(msg) }
        model.open(as: model.openingSurface)
        await Metrics.pause(400)
        model.collapse(restoreFocus: false)
        status?.button?.toolTip = "Layer 静置测试 · 结束后会自动退出"
        // Leave real drags in the user's workspace, not the disposable store.
        edges?.surfaces.forEach { $0.view.unregisterDraggedTypes() }
        Metrics.record("idle waiting=300s surfaces=\(edges?.surfaces.count ?? 0) shortcutConflict=\(model.keyConflict)")
        await Metrics.pause(300_000)
        let begin = CACurrentMediaTime(), initial = Metrics.cpu(), resident = Metrics.rss()
        Metrics.record(String(format: "idle started rss=%.2fMiB", resident))
        await Metrics.pause(600_000)
        let cpu = Metrics.cpu() - initial, elapsed = CACurrentMediaTime() - begin
        guard model.surface == .hidden, model.importing == 0 else { throw LayerError("空闲测试有外来干扰") }
        Metrics.record(
            String(
                format: "idle elapsed=%.2fs cpu=%.4fs usage=%.4f%% rss=%.2fMiB suspended=%d", elapsed, cpu,
                cpu * 100 / elapsed, Metrics.rss(), suspended ? 1 : 0))
    }

    /// Short, repeatable measurements with the same settings pages and image load.
    private func inspectResponsiveness() async throws {
        guard let model else { throw LayerError("工作区未启动") }
        Metrics.device()
        model.preferences = Preferences()
        model.finishLesson()
        func memory(_ step: String) {
            Metrics.record(String(format: "%@ rss=%.2fMiB footprint=%.2fMiB", step, Metrics.rss(), Metrics.footprint()))
        }
        memory("start")
        var times = [Double]()
        for i in 0...10 {
            let begin = CACurrentMediaTime()
            showSettings(tab: 0)
            await Task.yield()
            Metrics.display(settings)
            let elapsed = Metrics.since(begin)
            guard settings?.isVisible == true else { throw LayerError("通用设置未显示") }
            if i == 0 { Metrics.dump("settings.cold", [elapsed]) } else { times.append(elapsed) }
            await Metrics.pause(i == 0 ? 500 : 70)
            settings?.performClose(nil)
            await Metrics.pause(45)
        }
        Metrics.dump("settings.reopen", times)
        memory("settings.closed")
        let folder = try model.library.createFolder("预览性能")
        let intake = Intake(paths: model.paths)
        for i in 0..<32 {
            try autoreleasepool {
                guard let ctx = CGContext(data: nil, width: 1500, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw LayerError("无法创建样图") }
                ctx.setFillColor(red: CGFloat(i) / 32, green: 0.5, blue: 0.6, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: 1500, height: 1000))
                guard let photo = ctx.makeImage() else { throw LayerError("样图不可用") }
                let batch = try intake.prepare([.bitmap(Media.png(photo))])
                _ = try model.library.insert(batch, into: folder)
            }
        }
        await Metrics.pause(200)
        memory("images.ready")
        model.open(folder, as: .tray)
        await Metrics.pause(1200)
        Metrics.display(tray)
        guard model.items.count == 32 else { throw LayerError("图片工作夹未载入") }
        memory("images.tray")
        model.open(folder, as: .board)
        model.fitBoard()
        await Metrics.pause(3000)
        Metrics.display(board)
        let ready = model.items.filter { model.canvas?.hasArtwork($0.id) == true }.count
        Metrics.record("images.board ready=\(ready)/32 zoom=\(model.camera.zoom)")
        guard board.isVisible, model.spread.count == 32, ready == 32 else { throw LayerError("画布未完成图片渲染") }
        memory("images.board")
        model.collapse(restoreFocus: false, immediately: true)
        await Metrics.pause(1000)
        memory("images.hidden")
    }

    func inspectPerformance(_ root: URL) async throws {
        if ProcessInfo.processInfo.environment["LAYER_QA_METRICS"] == "responsiveness" {
            return try await inspectResponsiveness()
        }
        guard let model else { throw LayerError("工作区未启动") }
        Metrics.device()
        model.preferences = Preferences()
        model.finishLesson()
        let library = model.library
        let indexFolder = try library.createFolder("文档")
        let mixed = try library.createFolder("工作夹")
        let images = try library.createFolder("图片")
        let intake = Intake(paths: library.paths)
        let text = String(repeating: "设计文档。旅途和城市。正文里的文字可以被检索。\n", count: 5)
        for block in 0..<99 {
            var p = Preparation()
            for j in 0..<50 {
                let i = block * 50 + j
                let card = Card(
                    kind: .quote, title: "海报调整 No. \(i)", body: text + (i % 13 == 0 ? "今晚场次 \(i)" : "巡回展览 \(i)"),
                    comment: i % 2 == 0 ? "新页 Film" : "备注")
                p.accepted.append(StagedCard(card: card))
            }
            try library.insert(p, into: indexFolder, allowDuplicates: true)
        }
        guard let pdf = Bundle.main.url(forResource: "Guide", withExtension: "pdf"),
            let poster = Bundle.main.url(forResource: "Tide", withExtension: "png")
        else { throw LayerError("测试资源缺失") }
        var inputs = [Incoming]()
        for i in 1...10 {
            inputs += [
                .file(poster), .text("海报调整·\(i)\n把今晚场次放到首屏。"),
                .web("https://tide.example/\(i)", title: "影展排期与场地 \(i)"), .file(pdf), .text("旅客在码头看见一座灯塔。\(i)")
            ]
        }
        let result = try library.insert(intake.prepare(inputs), into: mixed, allowDuplicates: true)
        guard result.added.count == 50, library.state.cards.count == 5000 else { throw LayerError("样本数量不正确") }
        Metrics.record("prepared cards=\(library.state.cards.count) mixed=\(result.added.count)")
        var invoke = [Double](), resume = [Double](), search = [Double](), writes = [Double](), placeholder = [Double]()
        var atmosphere = [Double](), workspace = [Double](), albums = [Double]()
        for i in -1..<50 {
            let start = CACurrentMediaTime()
            model.open(as: model.openingSurface)
            await Task.yield()
            Metrics.display(board)
            guard board.isVisible && !board.ignoresMouseEvents else { throw LayerError("空间未显示") }
            let shown = Metrics.since(start)
            if i >= 0 { atmosphere.append(shown) } else { Metrics.dump("studio.cold.inprocess", [shown]) }
            await Metrics.pause(55)
            let resumeAt = CACurrentMediaTime()
            model.open(mixed, as: .board)
            await Task.yield()
            Metrics.display(board)
            guard model.spread.count == 50 else { throw LayerError("空间缺少资料") }
            if i >= 0 {
                workspace.append(Metrics.since(resumeAt))
            } else {
                Metrics.dump("studio.resume.50.cold", [Metrics.since(resumeAt)])
            }
            await Metrics.pause(42)
            if i < 10 {
                let albumAt = CACurrentMediaTime()
                model.go(to: .years)
                for _ in 0..<300 where model.studioMotion.periods.isEmpty { await Metrics.pause(8) }
                Metrics.display(board)
                guard model.depth == .years, let year = model.studioMotion.periods.first, year.cardIDs.count == 5000 else {
                    Metrics.record(
                        "year.missing attempt=\(i) depth=\(model.depth.rawValue) generation=\(model.atlasGeneration) periods=\(model.studioMotion.periods.count) rooms=\(model.studioMotion.roomIDs.count) visible=\(board.isVisible) elapsed=\(Int(Metrics.since(albumAt)))ms"
                    )
                    throw LayerError("年度视图未完整显示")
                }
                if i >= 0 {
                    albums.append(Metrics.since(albumAt))
                } else {
                    Metrics.dump("year.cold.inprocess", [Metrics.since(albumAt)])
                }
            }
            model.collapse(restoreFocus: false, immediately: true)
            await Metrics.pause(36)
        }
        Metrics.dump("studio.display", atmosphere)
        Metrics.dump("studio.resume.50.display", workspace)
        Metrics.dump("year.5000.display", albums)
        Metrics.record("studio.reused.tiles=\(model.canvas?.artworkHits ?? 0)")
        let words = ["场次 ＦＩＬＭ", "海报调整", "城市 正文", "今晚场次", "巡回展览 3"]
        for i in -1..<50 {
            let start = CACurrentMediaTime()
            model.open(as: .tray)
            await Task.yield()
            Metrics.display(tray)
            guard tray.isVisible else { throw LayerError("托盘不可见") }
            let t = Metrics.since(start)
            if i >= 0 { invoke.append(t) } else { Metrics.dump("tray.cold.inprocess", [t]) }
            await Metrics.pause(55)
            let opening = CACurrentMediaTime()
            model.open(mixed, as: .tray)
            await Task.yield()
            Metrics.display(tray)
            guard model.items.count == 50, !tray.ignoresMouseEvents else { throw LayerError("工作夹未就绪") }
            if i >= 0 { resume.append(Metrics.since(opening)) }
            await Metrics.pause(35)
            model.beginSearch()
            await Metrics.pause(40)
            let entered = CACurrentMediaTime()
            model.search.word = words[(i + 5) % 5]
            model.query()
            while model.search.busy {
                guard Metrics.since(entered) < 10_000 else { throw LayerError("检索长时间没有返回") }
                await Metrics.pause(1)
            }
            await Task.yield()
            Metrics.display(tray)
            guard !model.search.results.isEmpty else { throw LayerError("未呈现预期结果") }
            if i >= 0 { search.append(Metrics.since(entered)) }
            model.back()
            model.collapse(restoreFocus: false, immediately: true)
            await Metrics.pause(28)
        }
        Metrics.dump("tray.display", invoke)
        Metrics.dump("resume.50.display", resume)
        Metrics.dump("search.5000.display", search)
        model.open(images, as: .tray)
        await Metrics.pause(300)
        let width = 1568, height = 1024
        guard
            let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let ptr = ctx.data?.assumingMemoryBound(to: UInt32.self)
        else { throw LayerError("样图分配失败") }
        var n: UInt32 = 13
        for i in 0..<(width * height) {
            n = n &* 1664525 &+ 1013904223
            ptr[i] = n
        }
        let fixture = root.appendingPathComponent("intake.png")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for i in -1..<50 {
            try autoreleasepool {
                ptr[0] = UInt32(i + 1)
                guard let photo = ctx.makeImage() else { throw LayerError("样图不可用") }
                let bytes = try Media.png(photo)
                if i == 0 { Metrics.record("sample bytes=\(bytes.count)") }
                try bytes.write(to: fixture)
            }
            board.clearContents()
            guard board.writeObjects([fixture as NSURL]) else { throw LayerError("投放测试准备失败") }
            let time = CACurrentMediaTime()
            guard model.accept(board) else { throw LayerError("图片未被接收") }
            Metrics.display(tray)
            if i >= 0 { placeholder.append(Metrics.since(time)) }
            while model.importing > 0 {
                guard Metrics.since(time) < 10_000 else { throw LayerError("保存超时") }
                await Metrics.pause(1)
            }
            guard model.items.count == i + 2 else { throw LayerError("图片未完成保存") }
            if i >= 0 { writes.append(Metrics.since(time)) }
            await Metrics.pause(45)
        }
        Metrics.dump("placeholder.display", placeholder)
        Metrics.dump("intake.commit", writes)
        model.clearNotice()
        model.open(mixed, as: .board)
        model.fitBoard()
        await Metrics.pause(800)
        guard let canvas = model.canvas else { throw LayerError("画布未就绪") }
        let initial = model.camera
        for round in 1...5 {
            let begin = CACurrentMediaTime(), step = 1.0 / 60
            var samples: [Double] = [], gaps: [Double] = []
            let startCount = canvas.frameCount
            var next = begin, previous = begin
            while CACurrentMediaTime() - begin < 10 {
                let poll = CACurrentMediaTime()
                if !samples.isEmpty { gaps.append((poll - previous) * 1000) }
                previous = poll
                let t = (poll - begin) * Double.pi * 0.8
                let factor = 1 + (1 - cos(t)) * 0.63
                let camera = Camera(
                    x: initial.x + sin(t) * 110 - (factor - 1) * 230,
                    y: initial.y + sin(t * 0.5) * 95 - (factor - 1) * 156,
                    zoom: initial.zoom * factor)
                model.camera = camera
                model.saveSoon()
                canvas.sync()
                Metrics.display(self.board)
                samples.append(Metrics.since(poll))
                next += step
                if next < CACurrentMediaTime() { next = CACurrentMediaTime() }
                await Metrics.pause(max(0.2, (next - CACurrentMediaTime()) * 1000))
            }
            Metrics.dump("board.draw.\(round)", samples)
            Metrics.record("board.frames.\(round) rendered=\(canvas.frameCount-startCount)")
            guard canvas.frameCount - startCount >= samples.count * 95 / 100 else { throw LayerError("画布更新比请求少，不能采纳本轮结果") }
            Metrics.dump("board.schedule.\(round)", gaps)
            Metrics.record(
                String(
                    format: "board.round=%d within16.7=%.2f%% over100=%d", round,
                    100 * Double(samples.filter { $0 <= 16.7 }.count) / Double(samples.count),
                    gaps.filter { $0 > 100 }.count))
        }
        model.open(mixed, as: .tray)
        await Metrics.pause(350)
        Metrics.record(String(format: "surface.switches=0 rss=%.2fMiB", Metrics.rss()))
        for i in 1...100 {
            model.changeSurface()
            await Metrics.pause(325)
            if i % 20 == 0 { Metrics.record(String(format: "surface.switches=%d rss=%.2fMiB", i, Metrics.rss())) }
        }
        model.collapse(restoreFocus: false, immediately: true)
        await Metrics.pause(1200)
        Metrics.record(String(format: "after.close rss=%.2fMiB", Metrics.rss()))
        // This corpus contains 51 uncompressible images. Reclaim just the generated
        // files from this isolated QA library after the measurement is complete.
        try library.removeFolder(images)
        try library.emptyTrash()
        try FileManager.default.removeItem(at: fixture)
    }
}
#endif
