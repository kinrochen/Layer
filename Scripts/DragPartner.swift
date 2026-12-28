// Local, standalone drag source and drop target used only for cross-process QA.
// Does not read the general pasteboard, automate input, open links or change source files.
import AppKit
import UniformTypeIdentifiers

final class PartnerView: NSView, NSDraggingSource {
    var status = "就绪" {
        didSet {
            needsDisplay = true
            log(status)
        }
    }
    var down: NSEvent?
    var inputIndex = -1
    var count = 0
    var directory: URL!
    let accepted: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .string, .URL]
    let labels = ["海报文件", "摘录", "影展网址", "PDF 引用", "网页位图", "混合五项"]
    let target = NSRect(x: 25, y: 262, width: 174, height: 58)
    let refusal = NSRect(x: 215, y: 262, width: 174, height: 58)
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func cell(_ i: Int) -> CGRect {
        CGRect(x: 25 + (i % 2) * 190, y: 60 + (i / 2) * 66, width: 174, height: 52)
    }
    func log(_ message: String) {
        print(message)
        fflush(stdout)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .paragraphStyle: style
        ]
        ("Layer · 拖放验证" as NSString).draw(in: NSRect(x: 20, y: 24, width: 370, height: 26), withAttributes: attrs)
        for (i, name) in labels.enumerated() {
            let r = cell(i)
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10).fill()
            (name as NSString).draw(in: r.insetBy(dx: 0, dy: 15), withAttributes: attrs)
        }
        NSColor.systemGreen.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: target, xRadius: 12, yRadius: 12).fill()
        ("接收副本" as NSString).draw(in: target.insetBy(dx: 0, dy: 18), withAttributes: attrs)
        NSColor.systemOrange.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: refusal, xRadius: 12, yRadius: 12).fill()
        ("拒绝接收" as NSString).draw(in: refusal.insetBy(dx: 0, dy: 18), withAttributes: attrs)
        (status as NSString).draw(in: NSRect(x: 25, y: 337, width: 364, height: 38), withAttributes: attrs)
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        down = event
        inputIndex = labels.indices.first(where: { cell($0).contains(point) }) ?? -1
    }
    func sample(_ i: Int) -> NSPasteboardItem {
        let obj = NSPasteboardItem()
        switch i {
        case 0: obj.setString(directory.appendingPathComponent("海面余晖.png").absoluteString, forType: .fileURL)
        case 1: obj.setString("把「今晚场次」放到首屏。\n保留日期与场地。", forType: .string)
        case 2:
            obj.setString("https://tide.example/schedule", forType: .URL)
            obj.setString("影展排期与场地", forType: .init("public.url-name"))
            obj.setString("https://tide.example/schedule", forType: .string)
        case 3: obj.setString(directory.appendingPathComponent("放映手册.pdf").absoluteString, forType: .fileURL)
        case 4:
            if let bytes = try? Data(contentsOf: directory.appendingPathComponent("海面余晖.png")) {
                obj.setData(bytes, forType: .png)
            }
            obj.setString("https://tide.example", forType: .URL)
        default: obj.setString("\n ", forType: .string)
        }
        return obj
    }
    override func mouseDragged(with event: NSEvent) {
        guard let first = down, inputIndex != -1 else { return }
        let items = (inputIndex == 5 ? [0, 1, 2, 3, 5] : [inputIndex]).map { i -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: sample(i))
            let image = NSImage(systemSymbolName: i == 0 ? "photo" : "doc", accessibilityDescription: nil)!
            let start = convert(first.locationInWindow, from: nil)
            item.setDraggingFrame(CGRect(x: start.x - 13, y: start.y - 13, width: 26, height: 26), contents: image)
            return item
        }
        status = "发送 \(items.count) 项"
        down = nil
        let session = beginDraggingSession(with: items, event: first, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation
    {
        context == .outsideApplication ? .copy : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        status = "拖出结束 \(operation.rawValue == 0 ? "取消" : "复制")  (\(Int(point.x)), \(Int(point.y)))"
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        return target.contains(convert(sender.draggingLocation, from: nil)) ? .copy : []
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { draggingUpdated(sender) == .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard prepareForDragOperation(sender), let items = sender.draggingPasteboard.pasteboardItems else { return false }
        let files =
            sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            as? [URL] ?? []
        let kinds = items.map { item -> String in
            if item.types.contains(.fileURL), let path = item.string(forType: .fileURL), let u = URL(string: path) {
                guard let file = files.first(where: { $0.path == u.path }) else { return "无法读取" }
                let scoped = file.startAccessingSecurityScopedResource()
                defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                return FileManager.default.isReadableFile(atPath: file.path) ? "可读文件" : "无法读取"
            }
            if item.types.contains(.URL) { return "网址" }
            if item.types.contains(.png) { return "图片" }
            return "文字"
        }
        count += 1
        status = "第 \(count) 次接收 " + kinds.joined(separator: "、")
        return true
    }
}

final class Partner: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidBecomeActive(_ notification: Notification) {
        // The paired test has no physical keyboard shortcut or click to request activation.
        if let token = ProcessInfo.processInfo.environment["LAYER_QA_TOKEN"],
            Bundle.main.bundleIdentifier == "cn.chenstudio.Layer.partner.\(token)"
                || Bundle.main.bundleIdentifier == "cn.chenstudio.Layer.secondpartner.\(token)"
        {
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: "cn.chenstudio.Layer.focusqa.\(token)")
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.main else {
            NSApp.terminate(nil)
            return
        }
        let rect = screen.visibleFrame
        guard let dir = Bundle.main.resourceURL else {
            NSApp.terminate(nil)
            return
        }
        let x = rect.maxX - 860
        window = NSWindow(
            contentRect: NSRect(x: max(rect.minX + 10, x), y: rect.midY - 215, width: 414, height: 435),
            styleMask: [.closable, .titled, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Layer 拖放验证"
        window.isReleasedWhenClosed = false
        let view = PartnerView()
        view.directory = dir
        view.registerForDraggedTypes(view.accepted)
        window.contentView = view
        let text = NSTextField(frame: NSRect(x: 26, y: 381, width: 362, height: 28))
        text.placeholderString = "测试输入焦点"
        text.font = .systemFont(ofSize: 15)
        view.addSubview(text)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        NSApp.activate()
        view.log("screen \(screen.frame) visible \(rect) window \(window.frame) number \(window.windowNumber)")
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = Partner()
app.delegate = delegate
app.run()
