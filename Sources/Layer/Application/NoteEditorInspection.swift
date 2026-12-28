#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    /// Local responder events only. The QA library and all writing samples are disposable.
    func inspectNoteEditor(_ root: URL) async throws {
        guard interactiveTest, let model else { throw LayerError("便笺检查需要独立工作区") }
        func check(_ ok: Bool, _ reason: String) throws {
            if !ok { throw LayerError("便笺编辑器 · " + reason) }
        }
        func wait(_ reason: String, _ ready: () -> Bool) async throws {
            for _ in 0..<160 {
                if ready() { return }
                try await waitForTray(25)
            }
            try check(ready(), reason)
        }
        func field(_ id: String) -> NSTextView? {
            func find(in view: NSView) -> NSTextView? {
                guard !view.isHidden, view.alphaValue > 0 else { return nil }
                if let text = view as? NSTextView, text.identifier?.rawValue == id, !text.visibleRect.isEmpty { return text }
                for child in view.subviews {
                    if let match = find(in: child) { return match }
                }
                return nil
            }
            guard let content = mainWindow?.contentView else { return nil }
            return find(in: content)
        }
        func source() -> NSTextView? { field("LayerNoteSource") }
        func preview() -> NSTextView? { field("LayerNotePreview") }
        func press(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = .command,
                   in text: NSTextView? = nil) throws {
            guard let window = quickPanel ?? mainWindow, let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code)
            else { throw LayerError("未能向便笺发送按键") }
            let handled = text?.performKeyEquivalent(with: event) ?? routeKey(event, in: window)
            try check(handled, "快捷键无响应 · \(code)")
        }
        model.preferences = Preferences()
        model.preferences.width = 320
        model.finishLesson()
        let folder = try model.library.createFolder("海边放映会")
        model.open(folder, as: .board)
        try press(45, "n")
        try await wait("新建便笺没有正文编辑区") { source()?.isEditable == true }
        try await trayShot("note-empty", window: board, root: root)
        guard let editor = source(), let draft = model.editor, draft.purpose == .addNote else {
            throw LayerError("新建便笺未打开")
        }
        let title = "海边放映会 · 拍摄手记"
        let heading = "日落前的二十分钟"
        let subject = "主镜头 🎬"
        let initial = """
        ## \(heading)

        \(subject) 从刚亮起的银幕开始，缓慢拉远，露出海面和第一排观众。

        > 片头只留潮声。等第一句对白结束，再让音乐进来。

        ## 开拍前

        - [x] 试放片头，确认字幕不被前排挡住
        - [ ] 在防波堤录一段干净的环境声
        - [ ] 补拍散场后收起银幕的手

        ## 素材归档

        按 `A03_机位_镜次` 命名，卡组见[拍摄清单](https://example.org/shots)。
        """
        let markdown = initial.replacingOccurrences(of: subject, with: "**\(subject)**")
        model.edit(\.title, title)
        try check(board.makeFirstResponder(editor), "正文无法获得焦点")
        editor.insertText(initial, replacementRange: NSRange(location: 0, length: 0))
        editor.breakUndoCoalescing()
        try await wait("正文输入未写入草稿") { model.state.drafts[draft.key]?.body == initial }
        let range = (initial as NSString).range(of: subject)
        editor.setSelectedRange(range)
        try press(11, "b", in: editor)
        try await wait("加粗未保留中文或表情") { model.editor?.body == markdown && editor.undoManager?.canUndo == true }
        try check((editor.string as NSString).substring(with: editor.selectedRange()) == subject, "格式化后选区偏移")
        try await wait("格式化后没有自动保存") { model.state.drafts[draft.key]?.body == markdown }
        try press(6, "z")
        try await wait("撤销格式时误删原文") { model.editor?.body == initial }
        try press(6, "z", [.command, .shift])
        try await wait("重做未恢复 Markdown") { model.editor?.body == markdown }
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.scrollToBeginningOfDocument(nil)
        try await trayShot("note-write", window: board, root: root)
        print("QA note creation, Unicode selection, bold, undo, redo and autosave passed")

        for dark in [false, true] {
            let rich = NoteMarkdown.render(markdown, size: 16, dark: dark)
            let text = rich.string as NSString
            let h = text.range(of: heading), link = text.range(of: "拍摄清单")
            try check(h.location != NSNotFound && link.location != NSNotFound && !rich.string.contains("**")
                && rich.string.contains(subject) && rich.string.contains("A03_机位_镜次"), "渲染遗漏文字或保留了格式符")
            let font = rich.attribute(.font, at: h.location, effectiveRange: nil) as? NSFont
            let url = rich.attribute(.link, at: link.location, effectiveRange: nil) as? URL
            try check((font?.pointSize ?? 0) > 16 && url?.absoluteString == "https://example.org/shots", "标题或链接渲染错误")
        }
        if board.frame.width >= 1120 {
            model.noteMode = .split
            try await wait("分栏未同步原文和预览") {
                source()?.string == markdown && preview()?.string.contains(subject) == true
            }
            try await trayShot("note-split", window: board, root: root)
        }
        try press(35, "p", [.command, .shift])
        try await wait("预览模式没有渲染正文") {
            model.noteMode == .preview && preview()?.isEditable == false && preview()?.string.contains(heading) == true
        }
        try await trayShot("note-preview", window: board, root: root)
        try press(35, "p", [.command, .shift])
        try await wait("切回编辑丢失原文") { model.noteMode == .write && source()?.string == markdown }
        try await wait("切回编辑后无法输入") { source()?.isEditable == true }
        let address = "https://example.org/screening"
        let comment = "收音单独备份"
        model.noteDetails = true
        model.edit(\.source, address)
        model.edit(\.comment, comment)
        try await trayShot("note-details", window: board, root: root)
        try press(1, "s")
        guard let card = model.items.first(where: { $0.kind == .note && $0.title == title }) else {
            throw LayerError(model.formError ?? model.editorError ?? "便笺未保存")
        }
        try check(card.body == markdown && card.comment == comment && card.source == address
            && model.state.drafts[draft.key] == nil, "保存改变了正文、备注或来源，或者残留草稿")
        model.clearNotice()
        model.look(card.id)
        try await wait("保存后快速查看没有显示渲染结果") {
            guard let text = model.previewControls.textSearch?.textView?.string else { return false }
            return text.contains(subject) && !text.contains("**")
        }
        try await trayShot("note-quick", window: quickPanel, root: root)
        try press(17, "t", [.command, .shift])
        try await wait("快速查看未还原便笺源码") { model.previewControls.textSearch?.textView?.string == markdown }
        model.back()
        print("QA note split, preview, metadata, save, Quick View and Markdown source passed")

        model.open(folder, as: .tray)
        model.startEdit(.editCard, for: card.id)
        try await wait("窄托盘无法编辑已有便笺") { source()?.isEditable == true && source()?.string == markdown }
        try await trayShot("note-tray", window: tray, root: root)
        let revised = markdown + "\n\n次日补拍潮汐线。"
        model.edit(\.body, revised)
        try await wait("托盘正文未同步") { source()?.string == revised }
        model.back()
        try check(model.state.cards[card.id]?.body == markdown, "返回时草稿覆盖了已提交的原文")
        model.startEdit(.editCard, for: card.id)
        try await wait("重新进入未恢复草稿") { source()?.string == revised }
        try press(36, "\r")
        try check(model.state.cards[card.id]?.body == revised && model.state.cards[card.id]?.comment == comment
            && model.state.cards[card.id]?.source == address && model.editor == nil, "窄托盘保存丢失了更改或原有附加信息")
        print("QA note tray, edit, draft recovery and resubmit passed")

        model.startEdit(.addNote)
        try await wait("新便笺未清空原文") { source()?.string.isEmpty == true }
        guard let list = source(), tray.makeFirstResponder(list) else { throw LayerError("新便笺无法获取焦点") }
        let contents = "# 补拍计划\n\n1. 空镜"
        list.insertText(contents, replacementRange: NSRange(location: 0, length: 0))
        list.insertNewline(nil)
        try check(list.string == contents + "\n2. ", "有序列表没有续写编号")
        list.insertNewline(nil)
        try check(list.string == contents + "\n", "空行回车没有退出列表")
        list.insertText("- [x] 收音", replacementRange: list.selectedRange())
        list.insertNewline(nil)
        let expected = contents + "\n- [x] 收音\n- [ ] "
        try check(list.string == expected, "任务列表没有新建未完成项")
        try press(1, "s")
        try check(model.items.contains(where: { $0.title == "补拍计划" && $0.body == expected }), "自动标题或原文不符")
        let code = NoteMarkdown.render("```swift\n**原文**\n```\n\n[本地](file:///tmp/a)", size: 16, dark: true)
        try check(code.string.hasPrefix("**原文**") && code.attribute(.link, at: code.length - 1, effectiveRange: nil) == nil,
                  "代码块被错误解析或本地链接被激活")
        print("QA note list continuation, automatic title, code fence and local link passed")
    }
}
#endif
