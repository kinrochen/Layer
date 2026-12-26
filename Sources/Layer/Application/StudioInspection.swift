#if DEBUG || LAYER_QA
import AVKit
import AppKit
import LayerCore
import Quartz
import PDFKit

/// All media and dates used here are created inside the disposable inspection
/// library. No pasteboard history, desktop image, microphone, or user files.
extension AppDelegate {
    func inspectStudio(_ root: URL) async throws {
        guard let model else { throw LayerError("工作区未启动") }
        func check(_ ok: @autoclosure () -> Bool, _ message: String) throws {
            if !ok() { throw LayerError(message) }
        }
        func pause(_ ms: UInt64 = 180) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
        func shot(_ name: String, delay: UInt64 = 440) async throws {
            await pause(delay)
            guard let view = (quickPanel ?? mainWindow)?.contentView else { throw LayerError("没有可截取的视图") }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw LayerError("无法读取视图") }
            view.cacheDisplay(in: view.bounds, to: rep)
            if ["50-excerpt", "55-markdown", "56-source", "57-system", "59-video", "69-docx", "70-word-text"].contains(name)
            {
                var ink = 0
                for x in stride(from: rep.pixelsWide / 25, to: rep.pixelsWide * 24 / 25, by: 4) {
                    for y in stride(from: rep.pixelsHigh * 14 / 100, to: rep.pixelsHigh * 85 / 100, by: 4) {
                        guard let v = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        let light = v.redComponent + v.greenComponent + v.blueComponent
                        if name == "59-video" || name == "56-source" ? light > 1.9 : light < 1.8 { ink += 1 }
                    }
                }
                print("QA studio \(name) ink=\(ink)")
                try check(ink > (name == "59-video" ? 4000 : 60), "预览内容区域未画出正文或首帧 \(name)")
            }
            let data = try checkPNG(rep)
            try data.write(to: root.appendingPathComponent(name + ".png"))
            print("QA studio \(name) bytes=\(data.count)")
        }
        func checkPNG(_ rep: NSBitmapImageRep) throws -> Data {
            guard let data = rep.representation(using: .png, properties: [:]), data.count > 15000 else {
                throw LayerError("预览为空")
            }
            return data
        }
        func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws {
            guard let window = quickPanel ?? mainWindow,
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code),
                routeKey(event, in: window)
            else { throw LayerError("未响应按键 \(code)") }
        }
        func contains(_ type: NSView.Type, _ view: NSView?) -> Bool {
            guard let view else { return false }
            if view.isKind(of: type) { return true }
            return view.subviews.contains { contains(type, $0) }
        }
        func detail(_ view: NSView?) -> DetailImageView? {
            guard let view else { return nil }
            if let result = view as? DetailImageView { return result }
            for sub in view.subviews { if let v = detail(sub) { return v } }
            return nil
        }
        func testDetailInteractions() async throws {
            guard let window = quickPanel, let detail = detail(window.contentView),
                detail.picture != nil, detail.position.zoom == 1
            else { throw LayerError("未绘出原图") }
            let rect = detail.pictureRect
            let point = CGPoint(x: rect.midX - rect.width * 0.125, y: rect.midY - rect.height * 0.08)
            func mouse(_ type: NSEvent.EventType, _ position: CGPoint, _ clicks: Int = 1) throws -> NSEvent {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: detail.convert(position, to: nil), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: clicks, pressure: 0.5)
                else { throw LayerError("无法生成窗口内测试事件") }
                return event
            }
            detail.mouseDown(with: try mouse(.leftMouseDown, point, 2))
            detail.mouseUp(with: try mouse(.leftMouseUp, point, 2))
            await pause(90)
            let zoomed = detail.pictureRect
            print(
                "QA studio detail w=\(rect.width) viewport=\(detail.bounds.width) zoom=\(detail.position.zoom) dx=\(zoomed.minX)"
            )
            try check(
                (2.25...3).contains(detail.position.zoom) && abs((point.x - zoomed.minX) / zoomed.width - 0.375) < 0.001
                    && abs((point.y - zoomed.minY) / zoomed.height - 0.42) < 0.001, "缩放未跟随指针")
            let target = CGPoint(x: point.x + 29, y: point.y - 16)
            detail.mouseDown(with: try mouse(.leftMouseDown, point))
            detail.mouseDragged(with: try mouse(.leftMouseDragged, target))
            detail.mouseUp(with: try mouse(.leftMouseUp, target))
            try check(abs(detail.pictureRect.minX - zoomed.minX - 29) < 0.1, "放大后无法拖动")
            try key(29, "0", .command)
            await pause(100)
            try check(detail.position.zoom == 1 && detail.pictureRect == rect, "缩放复位偏离原位置")
            print("QA studio anchored double-click, drag and fit passed")
        }
        func containsText(_ text: String, in view: NSView?) -> Bool {
            guard let view else { return false }
            if let field = view as? NSTextView, field.string.contains(text) { return true }
            return view.subviews.contains { containsText(text, in: $0) }
        }
        // Quick Look extensions may be cold. Wait for the paper in the center
        // of our synthetic letter instead of mistaking a spinner for success.
        func waitForPaper() async -> Bool {
            for attempt in 1...25 {
                await pause(250)
                guard let view = quickPanel?.contentView else { return false }
                let area = NSRect(x: view.bounds.midX - 90, y: view.bounds.midY - 42, width: 180, height: 84)
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: area) else { continue }
                view.cacheDisplay(in: area, to: bitmap)
                var white = 0
                for x in 1...9 {
                    for y in 1...9 {
                        if let color = bitmap.colorAt(x: x * bitmap.pixelsWide / 10, y: y * bitmap.pixelsHigh / 10)?
                            .usingColorSpace(.deviceRGB),
                            color.redComponent > 0.8 && color.greenComponent > 0.8 && color.blueComponent > 0.8
                        {
                            white += 1
                        }
                    }
                }
                if white > 50 {
                    print("QA studio Quick Look paper appeared (sample \(attempt))")
                    return true
                }
            }
            return false
        }
        func ready() async throws {
            for _ in 0..<500 where model.importing > 0 { await pause(25) }
            try check(model.importing == 0, "导入超时")
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        model.preferences = Preferences()
        model.toggle()
        try check(model.surface == .board && board.frame == activeScreen?.frame, "没有铺满当前显示器")
        model.introduction = true
        try await shot("45-welcome")
        model.sampleFolder()
        try await ready()
        model.clearNotice()
        let folder = model.currentID
        let ids = model.items.map(\.id)
        guard let poster = model.items.first(where: { $0.image != nil }),
            let reference = model.items.first(where: { $0.documentKind == .pdf && $0.kind == .file }),
            let posterFile = poster.image, let canvas = model.canvas
        else { throw LayerError("没有测试资料") }
        try check(model.surface == .board && model.items.count == 4, "试用示例没有在空间中打开")
        try await shot("48-desk", delay: 750)
        for _ in 0..<120 where FilePreviews.shared.cached(reference)?.image == nil { await pause(25) }
        try check(FilePreviews.shared.cached(reference)?.image != nil, "PDF 首页没能形成缩略图")
        let before = model.camera
        model.selection = []
        try key(49, " ")
        try check(quickPanel?.isVisible == true && quickPanel?.parent === board && model.previewID == ids[0], "空格未弹窗")
        let first = quickPanel
        try await shot("49-picture")
        try await testDetailInteractions()
        try key(24, "=", .command)
        try key(34, "i", .command)
        try await shot("67-zoom-inspector", delay: 350)
        try key(34, "i", .command)
        try key(29, "0", .command)
        try key(124, "\u{f703}")
        try check(model.previewID == ids[1] && quickPanel === first, "左右键没有复用预览窗口")
        try await shot("50-excerpt")
        try key(3, "f", .command)
        await pause(140)
        guard let find = model.previewControls.textSearch, find.visible else { throw LayerError("未能在预览内查找") }
        find.query = "今晚场次"
        try check(find.textView?.selectedRange().length == 4 && !find.missed, "未命中原文")
        try await shot("74-find")
        find.query = "没有这个场次"
        try check(find.missed, "未标示查找为空")
        try key(53, "\u{1b}")
        try check(!find.visible && model.previewID == ids[1] && quickPanel === first, "结束文内查找误关了预览")
        print("QA studio private text find, no result and return passed")
        try key(124, "\u{f703}")
        try await shot("51-address")
        try key(124, "\u{f703}")
        try await shot("52-pdf", delay: 600)
        try await testDetailInteractions()
        if let panel = quickPanel {
            let original = panel.frame
            panel.setFrame(.init(x: original.minX, y: original.minY, width: 530, height: 360), display: true)
            try key(34, "i", .command)
            try await shot("71-narrow-pdf")
            try key(34, "i", .command)
            panel.setFrame(original, display: true)
            quickSize = nil
        }
        try check(model.previewID == reference.id, "PDF 未选中")
        try key(49, " ")
        try check(
            quickPanel == nil && model.camera == before && model.currentID == folder && model.activeCard?.id == ids[0],
            "关闭预览没有回到原空间")
        model.select(poster.id)
        model.select(reference.id, flags: .command)
        try key(5, "g", .command)
        try check(model.spread.count == 3 && model.selectionInStack, "未能叠放")
        model.clearNotice()
        try await shot("53-stack")
        try key(49, " ")
        try check(Set(model.previewSequence) == Set([reference.id, poster.id]), "预览超出了所选范围")
        try key(123, "\u{f702}")
        try check(model.previewID == poster.id && model.selection.count == 2, "翻页改变了整叠选择")
        try key(49, " ")
        try key(5, "g", [.command, .shift])
        try check(model.spread.count == 4 && !model.selectionInStack, "未能拆开")
        model.clearNotice()
        model.magnifyStudio(0.34, at: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
        model.magnifyStudio(0.74, at: .zero)
        try check(model.depth == .folders, "捏合没有从内容缩至工作夹")
        model.studioMotion.settle()
        model.magnifyStudio(0.76, at: .zero)
        try check(model.depth == .months, "捏合没有缩至月份")
        model.studioMotion.settle()
        model.magnifyStudio(0.76, at: .zero)
        try check(model.depth == .years, "捏合没有缩至年份")
        try key(18, "1", .command)
        try check(model.currentID == folder && model.depth == .desk, "未能从年份回到原工作台")
        model.fitBoard()
        model.selection = []
        await pause(500)
        model.changeSurface()
        await pause(380)
        try key(49, " ")
        try check(quickPanel?.parent === tray && tray.isVisible && !board.isVisible, "托盘空格弹窗失败")
        try key(49, " ")
        model.preferences.openTrayFirst = true
        model.collapse(restoreFocus: false, immediately: true)
        model.toggle()
        try check(model.surface == .tray, "紧凑托盘偏好没有生效")
        model.preferences.openTrayFirst = false
        model.collapse(restoreFocus: false, immediately: true)
        print("QA studio independent preview, multi-selection, stack, continuous zoom and compact entry passed")

        let md = root.appendingPathComponent("放映笔记.md")
        let source = root.appendingPathComponent("放映顺序.swift")
        let rtf = root.appendingPathComponent("邀请函.rtf")
        let pdf = root.appendingPathComponent("海报校对.pdf")
        let video = root.appendingPathComponent("样片.mov")
        let audio = root.appendingPathComponent("片头.wav")
        let intro = "# 潮汐影展\n\n## 露天放映\n\n把 **海面余晖** 放到开场，保留一段安静的环境声。\n\n- 18:40 检查银幕\n- 19:00 开场\n- 21:30 导演交流\n\n> 如果风太大，改到室内放映。"
        let passages = (1...80).map { "\n\n**放映记录** 第 \($0) 段 · 海边的风声与字幕。" }.joined()
        try (intro + passages).write(to: md, atomically: true, encoding: .utf8)
        try
            "import Foundation\n\nstruct Screening {\n    var title: String\n    var duration: TimeInterval\n}\n\nlet film = Screening(title: \"海面余晖\", duration: 5400)"
            .write(to: source, atomically: true, encoding: .utf8)
        let letter = NSAttributedString(
            string: "潮汐影展\n\n邀请你在十二月的傍晚，一起看一场电影。", attributes: [.font: NSFont.systemFont(ofSize: 26)])
        try letter.data(
            from: NSRange(location: 0, length: letter.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ).write(to: rtf)
        guard let guide = Bundle.main.url(forResource: "Guide", withExtension: "pdf"),
            let proof = PDFDocument(url: guide),
            let copy = proof.page(at: 0)?.copy() as? PDFPage
        else { throw LayerError("无法制作两页校样") }
        proof.insert(copy, at: 1)
        try check(proof.write(to: pdf), "无法写入两页校样")
        let shotURL = root.appendingPathComponent("场记板.png")
        let written = "HARBOR LIGHT"
        let sourceImage = try createSlate(shotURL, words: written)
        try await Self.fixtureMedia(video: video, audio: audio, image: sourceImage)
        let project = try model.library.createFolder("影像与文稿")
        model.open(project, as: .board)
        model.collect([.file(md), .file(video), .file(pdf), .file(rtf), .file(source), .file(audio)])
        try await ready()
        try check(model.items.count == 6, "未能接收六类引用文件")
        model.fitBoard()
        model.clearNotice()
        model.selection = []
        try await shot("54-media", delay: 1000)
        for (file, screen) in [
            (md, "55-markdown"), (source, "56-source"), (rtf, "57-system"), (audio, "58-audio"), (video, "59-video")
        ] {
            guard let card = model.items.first(where: { $0.filename == file.lastPathComponent }) else {
                throw LayerError("引用文件丢失")
            }
            model.select(card.id)
            try key(49, " ")
            try await shot(screen, delay: file == rtf ? 1100 : 550)
            if file == video || file == audio {
                if file == video {
                    try check(contains(AVPlayerView.self, quickPanel?.contentView), "播放器未挂载")
                    try check(FilePreviews.shared.cached(card)?.image != nil, "未从样片获取帧")
                }
                guard let player = Playback.active else { throw LayerError("未挂载媒体播放器") }
                player.player.isMuted = true
                try check(player.player.rate == 0 && player.duration > 0, "播放时长未载入或发生了自动播放")
                try key(40, "k")
                for _ in 0..<80 where player.player.currentTime().seconds < 0.09 { await pause(30) }
                try check(player.player.currentTime().seconds > 0, "播放器未实际播放")
                try key(40, "k")
                try check(player.player.rate == 0, "播放器未暂停")
            } else if file == rtf {
                try check(containsText("一起看一场电影", in: quickPanel?.contentView), "RTF 未直接显示正文")
                try key(17, "t", [.command, .shift])
                await pause(380)
                try check(contains(QLPreviewView.self, quickPanel?.contentView), "系统快速查看未挂载")
            } else {
                try check(contains(NSTextView.self, quickPanel?.contentView), "文本预览不可选择")
                if file == md {
                    guard let find = model.previewControls.textSearch, let text = find.textView else {
                        throw LayerError("没有可查找的 Markdown 正文")
                    }
                    func selectedAndVisible(_ range: NSRange) -> Bool {
                        guard let window = text.window, text.selectedRange() == range else { return false }
                        let rect = text.firstRect(forCharacterRange: range, actualRange: nil)
                        return text.visibleRect.intersects(text.convert(window.convertFromScreen(rect), from: nil))
                    }
                    let selection = (text.string as NSString).range(of: "第 40 段")
                    try check(selection.location != NSNotFound, "找不到待缩放的段落")
                    text.setSelectedRange(selection)
                    text.scrollRangeToVisible(selection)
                    await pause()
                    try key(24, "=", .command)
                    await pause()
                    try check(selectedAndVisible(selection), "缩放后正文选区或阅读位置丢失")
                    find.show()
                    find.query = "放映记录"
                    for _ in 0..<4 { find.search() }
                    let fifth = text.selectedRange()
                    try check(fifth.location == (text.string as NSString).range(of: "放映记录 第 5 段").location, "未找到第五处")
                    model.previewControls.action.send(.zoom(1))
                    await pause()
                    try check(selectedAndVisible(fifth), "缩放后重置了当前查找结果")
                    find.search()
                    try check(text.selectedRange().location == (text.string as NSString).range(of: "放映记录 第 6 段").location, "未继续查找")
                    find.hide()
                    await pause()
                    try check(selectedAndVisible(selection), "结束查找后丢失原文位置")
                    print("QA studio text zoom, selection and active search match passed")
                }
            }
            try key(49, " ")
        }
        try check(quickPanel == nil, "预览窗口未释放")
        print("QA studio Markdown/source, RTF text and Quick Look, AVKit movie/audio and PDF first-page checks passed")
        guard let proofCard = model.items.first(where: { $0.filename == pdf.lastPathComponent }) else {
            throw LayerError("未找到 PDF 校样")
        }
        model.look(proofCard.id)
        for _ in 0..<100 where model.previewControls.textSearch == nil { await pause(40) }
        try key(3, "f", .command)
        guard let pdfFind = model.previewControls.textSearch, pdfFind.visible else { throw LayerError("PDF 查找未打开") }
        for _ in 0..<100 where quickPanel?.contentView?.descendantPDF == nil { await pause(40) }
        guard let pdfView = quickPanel?.contentView?.descendantPDF, let loaded = pdfView.document, loaded.pageCount == 2
        else { throw LayerError("未进入 PDF 连续阅读") }
        guard let outline = pdfView.superview?.subviews.compactMap({ $0 as? PDFMatchOutline }).first else {
            throw LayerError("PDF 查找缺少定位框")
        }
        func verifyPDF(_ target: Int) async throws {
            for _ in 0..<240 where pdfFind.busy { await pause(25) }
            await pause(110)
            let highlights = pdfView.highlightedSelections ?? []
            let selected = pdfView.currentSelection?.pages.first.map { loaded.index(for: $0) } ?? -1
            let marked = highlights.first?.pages.first.map { loaded.index(for: $0) } ?? -1
            let current = pdfView.currentPage.map { loaded.index(for: $0) } ?? -1
            print(
                "QA studio PDF find target=\(target) current=\(current) selection=\(selected) highlight=\(marked) count=\(highlights.count) busy=\(pdfFind.busy) failed=\(pdfFind.failed) missed=\(pdfFind.missed)"
            )
            guard !pdfFind.busy, !pdfFind.failed, !pdfFind.missed, marked == target,
                highlights.count == 1, highlights.first?.string == "19:00", current == target, selected == target,
                let location = outline.locations.first, outline.bounds.intersects(location),
                outline.hitTest(CGPoint(x: location.midX, y: location.midY)) == nil,
                pdfView.currentSelection?.string == "19:00"
            else {
                throw LayerError("未在校样第 " + String(target + 1) + " 页选中目标文字")
            }
        }
        pdfFind.query = "晚间"
        pdfFind.query = "19:00"
        try await verifyPDF(0)
        try key(5, "g", .command)
        try await verifyPDF(1)
        try await shot("77-pdf-find", delay: 480)
        let width = outline.locations.first?.width ?? 0
        let originalScale = pdfView.scaleFactor
        pdfView.scaleFactor = originalScale * 1.3
        if let picked = pdfView.currentSelection { pdfView.go(to: picked) }
        await pause(160)
        try check((outline.locations.first?.width ?? 0) > width * 1.1, "PDF 查找框未随页面缩放")
        pdfView.scaleFactor = originalScale
        await pause(100)
        try key(5, "g", [.command, .shift])
        try await verifyPDF(0)
        pdfFind.query = ":"
        for _ in 0..<180 where pdfFind.busy { await pause(25) }
        guard let one = pdfView.currentSelection, let page = one.pages.first else { throw LayerError("未找到重复符号") }
        let beforeY = one.bounds(for: page).midY
        try key(5, "g", .command)
        for _ in 0..<180 where pdfFind.busy { await pause(25) }
        guard let two = pdfView.currentSelection, two.string == ":", let samePage = two.pages.first,
            loaded.index(for: samePage) == loaded.index(for: page), abs(two.bounds(for: samePage).midY - beforeY) > 5
        else { throw LayerError("PDF 页内多处相同文字未能区分") }
        print("QA studio PDF same-page repeated hits, nonblocking outline and zoom passed")
        pdfFind.query = "没有这行文字"
        for _ in 0..<100 where pdfFind.busy { await pause(25) }
        try check(
            pdfFind.missed && outline.locations.isEmpty && (pdfView.highlightedSelections ?? []).isEmpty
                && pdfView.currentSelection == nil,
            "PDF 查找无结果时保留了旧的选区")
        pdfFind.query = "19:00"
        try key(53, "\u{1b}")
        await pause(320)
        try check(
            !pdfFind.visible && !pdfFind.busy && pdfFind.query.isEmpty && model.previewID == proofCard.id,
            "结束 PDF 查找误关了预览或留下了查询")
        try key(49, " ")
        try check(quickPanel == nil && model.previewControls.textSearch == nil, "PDF 查找仍连接到后续文档")
        print("QA studio PDF search, previous, next, superseded query, empty result and close passed")
        model.collect([.file(shotURL)])
        try await ready()
        guard let slate = model.items.first(where: { $0.filename == shotURL.lastPathComponent }) else {
            throw LayerError("识别测试图缺失")
        }
        try check(model.library.imageWords.count == 0, "未经选择就出现识别记录")
        model.setImageText(true)
        model.recognize([slate])
        for _ in 0..<600 where model.recognition != nil { await pause(50) }
        guard let words = model.library.imageWords[slate], words.uppercased().contains("HARBOR") else {
            throw LayerError("未能识别选中图像。\(model.notice?.text ?? "")")
        }
        model.beginSearch()
        model.search.word = "harbor"
        model.query()
        try await waitForSearch()
        try check(model.search.results.map(\.id) == [slate.id], "图片检索结果错误")
        try await shot("60-recognized")
        try key(16, "y", .command)
        try check(model.previewID == slate.id && model.underlyingPage == .search, "搜索结果预览失败")
        try key(49, " ")
        try check(model.page == .search && model.search.word == "harbor", "没有保留原查询")
        model.setImageText(false)
        try await waitForSearch()
        try check(model.search.results.isEmpty, "关闭后仍检索到图片文字")
        model.back()
        try model.library.clearImageWords()
        try check(model.library.imageWords.count == 0, "识别记录未清除")
        try check(FileManager.default.fileExists(atPath: model.paths.url(posterFile).path), "清除识别记录影响到图片")
        let calendar = Calendar.current
        let year = calendar.component(.year, from: Date())
        let fixtures = [
            ("BlueHour", "蓝调时刻", "天黑以后，找一盏灯做参照。", "试试最后一班船离开时的光线。", year, 9, 17),
            ("Dawn", "周末的海边", "日出前到防波堤，不要赶时间。", "上午返程，带上录音笔。", year, 6, 22),
            ("Ridge", "山间步道", "在天黑前到达观景台。", "雾要散了，再留十分钟。", year - 1, 10, 8),
            ("Tide", "海边放映", "把演出时间也印在票背面。", "从海面的余晖开始，缓慢淡到黑场。", year - 1, 4, 15)
        ]
        for (resource, name, note, entry, y, m, d) in fixtures {
            let date = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 13))!
            guard let art = Bundle.main.url(forResource: resource, withExtension: "png") else {
                throw LayerError("未找到测试素材")
            }
            let id = try model.library.createFolder(name)
            var batch = try Intake(paths: model.paths).prepare([
                .file(art), .text(note), .web("https://tide.example/\(m)", title: "\(name) · 行程")
            ])
            for i in batch.accepted.indices {
                batch.accepted[i].card.created = date
                batch.accepted[i].card.modified = date
                if batch.accepted[i].card.kind == .image { batch.accepted[i].card.title = name + ".png" }
            }
            _ = try model.library.insert(batch, into: id, firstEntry: entry, at: date)
            if name == "蓝调时刻" {
                let prior = calendar.date(byAdding: .day, value: -6, to: date)!
                let extra = Bundle.main.url(forResource: "Dawn", withExtension: "png")!
                var early = try Intake(paths: model.paths).prepare([.file(extra), .text("先去南岸，找一个看得见灯塔的位置。")])
                for i in early.accepted.indices {
                    early.accepted[i].card.created = prior
                    early.accepted[i].card.modified = prior
                    if early.accepted[i].card.kind == .image { early.accepted[i].card.title = "海岸清晨.png" }
                }
                _ = try model.library.insert(early, into: id, firstEntry: "清晨的海很安静。下次来，想对比一下同一片海在入夜后的颜色。", at: prior)
            }
        }
        model.refresh()
        model.open(folder, as: .board)
        model.clearNotice()
        try key(19, "2", .command)
        try await shot("61-folders", delay: 730)
        try check(model.studioMotion.roomIDs.count >= 6, "全景没有全部展示")
        try key(124, "\u{f703}")
        try key(49, " ")
        try check(model.previewID != nil && model.underlyingPage == .gallery, "工作夹封面无法预览")
        try key(49, " ")
        try key(20, "3", .command)
        try await shot("62-months", delay: 700)
        try check(model.depth == .months && model.studioMotion.periods.count >= 4, "月度回顾未生成")
        let cardCount = model.state.cards.count
        guard
            let month = model.studioMotion.periods.first(where: {
                calendar.component(.month, from: $0.start) == 9 && calendar.component(.year, from: $0.start) == year
            })
        else { throw LayerError("缺少九月资料") }
        model.studioMotion.keyboard = true
        model.studioMotion.focusedPeriod = month.start
        try key(125, "\u{f701}", .command)
        try await shot("75-days", delay: 600)
        guard let review = model.studioMotion.review, let entry = review.shelf.entries.first else {
            throw LayerError("未能展开本月")
        }
        try check(review.days.count >= 2 && review.ordered.count == month.count, "按日展开时遗漏资料")
        model.studioMotion.keyboard = true
        model.studioMotion.reviewFocus = entry.id
        try key(49, " ")
        try check(model.previewID == entry.id && model.previewContent(entry.id)?.body == entry.body, "续记预览正文丢失")
        try await shot("76-journal")
        try key(124, "\u{f703}")
        try check(model.previewID != entry.id && model.previewID != nil, "未能连续翻看续记")
        try key(49, " ")
        try check(model.studioMotion.review?.id == month.start && model.studioMotion.reviewFocus == entry.id, "预览退出后丢失日历位置")
        model.studioMotion.reviewFocus = review.shelf.orderedIDs.first
        try key(49, " ")
        try check(model.previewID == review.shelf.orderedIDs.first, "月内照片无法快速查看")
        try key(49, " ")
        try key(53, "\u{1b}")
        try check(
            model.depth == .months && model.studioMotion.review == nil && model.state.cards.count == cardCount,
            "返回时新增卡片或未回到月份")
        print("QA studio per-day groups, journal-only preview sequence and atlas restoration passed")
        try key(21, "4", .command)
        try await shot("63-years", delay: 700)
        try check(model.depth == .years && model.studioMotion.periods.count == 2, "年度回顾未生成")
        try key(125, "\u{f701}")
        try key(36, "\r")
        await pause(340)
        try check(model.depth == .months && model.studioMotion.periods.count == 2, "年份过滤错误")
        try key(36, "\r")
        await pause(340)
        try check(model.depth == .folders && model.studioMotion.roomIDs.count == 1, "月内工作夹错误")
        try key(53, "\u{1b}")
        try check(model.depth == .months, "返回月份失败")
        try key(53, "\u{1b}")
        try check(model.depth == .years, "返回年份失败")
        try key(18, "1", .command)
        try check(model.depth == .desk && model.currentID == folder, "返回工作台失败")
        for i in 0..<5 {
            model.go(to: .years)
            for _ in 0..<200 where model.studioMotion.periods.isEmpty { await pause(10) }
            try check(model.studioMotion.periods.count == 2, "年份视图快速重开时丢失日期，第 \(i+1) 次")
            model.go(to: .desk)
            await pause(65)
        }
        try check(model.lastAtlas?.request.level == .years, "年度视图未能复用")
        model.refresh()
        try check(model.lastAtlas == nil, "资料变化后复用了过期日期")
        print("QA studio albums, rapid reentry, reversible year, month, room navigation and keyboard previews passed")
        model.preferences.discovery = nil
        model.read([poster], action: .related)
        try await shot("64-opt-in", delay: 340)
        model.preferences.discovery = true
        try await shot("65-related", delay: 1020)
        let related = LocalReading.find([poster], in: model.state, paths: model.paths)
        guard let firstHit = related.first, !firstHit.isEntry else { throw LayerError("未找到另一份相同图片") }
        model.showNearby(firstHit)
        try check(model.currentID == firstHit.folderID && model.selection.contains(firstHit.id), "相关资料无法定位")
        model.clearNotice()
        try key(53, "\u{1b}")
        try check(
            model.currentID == folder && model.page == .reading(.related) && model.readingIDs == [poster.id], "无法返回相关资料")
        model.back()
        model.read(model.items, action: .summary)
        try await shot("66-digest", delay: 650)
        model.back()
        model.preferences.discovery = false
        model.open(project, as: .board)
        let csv = root.appendingPathComponent("场次.csv")
        let docx = root.appendingPathComponent("影展来信.docx")
        try
            "影片,时长,开始,结束,场地,备注\n海面余晖,92 分钟,19:00,20:32,一号厅,\"映后交流, 导演到场\"\n灯塔以南,45 分钟,21:30,22:15,二号厅,准备字幕\n沿岸,58 分钟,22:30,23:28,二号厅,最后一场"
            .write(to: csv, atomically: true, encoding: .utf8)
        try letter.data(
            from: NSRange(location: 0, length: letter.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]
        ).write(to: docx)
        model.collect([.file(csv), .file(docx)])
        try await ready()
        model.clearNotice()
        guard let grid = model.items.first(where: { $0.filename == csv.lastPathComponent }),
            let document = model.items.first(where: { $0.filename == docx.lastPathComponent })
        else { throw LayerError("表格或文档导入失败") }
        model.look(grid.id)
        try await shot("68-csv")
        try check(contains(PreviewTableView.self, quickPanel?.contentView), "未显示本机表格")
        try key(49, " ")
        model.look(document.id)
        for _ in 1...120 where !containsText("一起看一场电影", in: quickPanel?.contentView) { await pause(45) }
        try check(containsText("一起看一场电影", in: quickPanel?.contentView), "Word 首屏未显示正文")
        try await shot("69-docx", delay: 250)
        try key(3, "f", .command)
        guard let wordFind = model.previewControls.textSearch, wordFind.visible else { throw LayerError("Word 查找未打开") }
        wordFind.query = "一起看一场电影"
        try check(!wordFind.missed && wordFind.textView?.selectedRange().length == 7, "Word 选中正文不正确")
        try await shot("70-word-text")
        let wordSelection = wordFind.textView?.selectedRange()
        model.previewControls.action.send(.zoom(1.4))
        await pause()
        try check(wordFind.textView?.selectedRange() == wordSelection, "Word 放大后丢失查找选区")
        try key(53, "\u{1b}")
        try key(17, "t", [.command, .shift])
        let readable = await waitForPaper()
        try check(contains(QLPreviewView.self, quickPanel?.contentView), "无法调起 Word 系统快速查看")
        try key(17, "t", [.command, .shift])
        for _ in 1...120 where !containsText("一起看一场电影", in: quickPanel?.contentView) { await pause(45) }
        try check(containsText("一起看一场电影", in: quickPanel?.contentView), "未能切回 Word 正文")
        try key(53, "\u{1b}")
        print(
            "QA studio CSV grid, Word first frame, selectable text, search and return passed, optional Quick Look paper=\(readable)"
        )
        model.open(folder, as: .board)
        model.preferences.backdrop = .desktop
        model.selection = []
        try await shot("72-desktop")
        model.preferences.backdrop = .ridge
        Motion.testSolid = true
        model.preferences.backdrop = .desktop
        try await shot("73-solid-board")
        Motion.testSolid = false
        model.preferences.backdrop = .ridge
        model.open(project, as: .board)
        model.select(slate.id)
        try key(49, " ")
        let generation = Thumbnails.shared.generation
        let fileGeneration = FilePreviews.shared.generation
        sleep()
        try check(quickPanel == nil && !board.isVisible && !tray.isVisible && suspended, "休眠未隐藏预览")
        try check(
            Thumbnails.shared.generation > generation && FilePreviews.shared.generation > fileGeneration
                && model.lastAtlas == nil && !canvas.hasArtwork(slate.id) && !canvas.hasArtwork(poster.id),
            "休眠后仍保留预览缓存")
        print("QA studio atlas invalidation and sleep artwork purge passed")
        wake()
        print("QA studio opt-in Vision OCR, search inclusion, disable, purge and session sleep passed")
    }

    private func createSlate(_ url: URL, words: String) throws -> CGImage {
        let rect = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let image = NSImage(size: rect.size)
        image.lockFocus()
        NSColor.white.setFill()
        rect.fill()
        (words as NSString).draw(
            at: CGPoint(x: 90, y: 320),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 126, weight: .bold),
                .foregroundColor: NSColor.black
            ])
        image.unlockFocus()
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw LayerError("无法绘制测试图") }
        try Media.png(cg).write(to: url)
        return cg
    }

    nonisolated private static func fixtureMedia(video: URL, audio: URL, image: CGImage) async throws {
        let writer = try AVAssetWriter(outputURL: video, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
        writer.add(input)
        guard writer.startWriting() else { throw LayerError("测试片创建失败") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw LayerError("未能建立测试帧") }
        for t in 0...3 {
            var frame: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &frame)
            guard let frame else { throw LayerError("测试帧初始化失败") }
            CVPixelBufferLockBaseAddress(frame, [])
            let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(frame), width: 640, height: 360, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(frame),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            ctx?.draw(image, in: CGRect(x: t * 3, y: 0, width: 640, height: 360))
            CVPixelBufferUnlockBaseAddress(frame, [])
            for _ in 0..<100 where !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 15_000_000) }
            guard adaptor.append(frame, withPresentationTime: CMTime(value: Int64(t), timescale: 1)) else {
                throw LayerError("写入测试帧失败")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw LayerError("本机无法生成视频测试素材。") }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)
        else { throw LayerError("无法创建音频样本") }
        buffer.frameLength = 48000
        buffer.floatChannelData?[0].initialize(repeating: 0, count: 48000)
        let file = try AVAudioFile(forWriting: audio, settings: format.settings)
        try file.write(from: buffer)
    }
}
#endif
