#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    /// Use an optional QA-only screenshot or draw a mixed-language fixture.
    /// No source text is present in card titles, filenames or comments.
    func inspectImageSearch(_ root: URL) async throws {
        guard let model, interactiveTest else { throw LayerError("需要独立的识别测试资料库") }
        func check(_ condition: Bool, _ message: String) throws {
            if !condition { throw LayerError("图片文字检索 · " + message) }
        }
        func picture(_ name: String, _ words: String) throws -> URL {
            let rect = CGRect(x: 0, y: 0, width: 850, height: 480)
            let image = NSImage(size: rect.size)
            image.lockFocus()
            NSColor.darkGray.setFill()
            rect.fill()
            (words as NSString).draw(at: CGPoint(x: 55, y: 260), withAttributes: [
                .font: NSFont.systemFont(ofSize: 33, weight: .medium), .foregroundColor: NSColor.white
            ])
            image.unlockFocus()
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw LayerError("识别测试图生成失败")
            }
            let url = root.appendingPathComponent(name + ".png")
            try Media.png(cg).write(to: url)
            return url
        }
        func settle() async throws {
            for _ in 0..<900 where model.imageIndexing.running { try await waitForTray(50) }
            try check(!model.imageIndexing.running, "识别超时")
            try check(model.imageIndexing.issue == nil, model.imageIndexing.issue ?? "识别错误")
            try await waitForSearch()
        }
        model.open(as: .board)
        model.setImageText(false)
        let sample = Bundle.main.url(forResource: "ClipboardSample", withExtension: "png")
        let original = try sample ?? picture("existing", "@豆包：网页设计参考网站  BentoGrids")
        model.collect([.file(original)])
        await model.importTask?.value
        guard let first = model.items.first(where: { $0.image != nil }) else { throw LayerError("原图未导入") }
        model.beginSearch()
        model.search.word = "豆包"
        model.query()
        try await waitForSearch()
        try check(model.search.results.isEmpty && model.library.imageWords.count == 0, "未授权时识别了图片")
        model.setImageText(true)
        try await settle()
        try check(model.search.results.map(\.id) == [first.id], "开启后已有图片未自动命中「豆包」")
        try await trayShot("image-search", window: mainWindow, root: root)
        print("QA image search existing image, Chinese query and live results passed, screenshot fixture", sample != nil)

        model.previewResult()
        try check(model.page == .preview(first.id), "搜索结果未打开图片预览")
        model.setImageText(false)
        try await waitForSearch()
        model.back()
        try check(model.page == .search && model.search.results.isEmpty, "预览返回后仍显示已关闭的图片文字")
        model.setImageText(true)
        try await settle()
        model.search.word = "LIGHTHOUSE"
        model.query()
        let added = try picture("incoming", "LIGHTHOUSE   海边放映会")
        model.collectInboxPaste([.file(added)])
        await model.importTask?.value
        try await settle()
        try check(model.search.results.count == 1 && model.search.results.first?.id != first.id,
                  "新加入暂存区的图片未自动进入当前搜索")
        model.setImageText(false)
        try await waitForSearch()
        try check(model.search.results.isEmpty && model.library.imageWords.count == 2, "关闭检索后仍有结果或误删索引")

        let blank = try picture("blank", "")
        model.collectInboxPaste([.file(blank)])
        await model.importTask?.value
        model.setImageText(true)
        model.setImageText(false)
        try check(!model.imageIndexing.running && model.library.imageWords.count == 2, "关闭后没有取消新任务")
        model.setImageText(true)
        sleep()
        try check(!model.imageIndexing.running, "锁屏后继续识别")
        wake()
        try await settle()
        // Release the isolated database's exclusive writer before reopening it.
        model.setImageText(false)
        model.library = try LibraryHome(root: root.appendingPathComponent("Switch")).open()
        let reloaded = try model.home.open()
        guard let plain = reloaded.state.cards.values.first(where: { $0.filename == blank.lastPathComponent }) else {
            throw LayerError("空白图未导入")
        }
        try check(reloaded.imageWords.processed(plain) && reloaded.imageWords[plain] == nil
                  && reloaded.imageWords[first] != nil, "重开资料库后空白图重复识别或遗漏原图")
        print("QA image search inbox imports, disable, cancellation, sleep, wake and persisted empty scan passed")
    }
}
#endif
