import AppKit
import LayerCore
import SwiftUI

/// Local, selectable text. No HTML engine, embedded URLs or remote resources.
struct QuickText: View {
    let text: String
    let kind: DocumentKind
    let scale: Double
    var truncated = false
    var note: Card?
    var noteLabel: String?
    var writing: DocumentWriting?
    var article: LocalArticle?
    private var stationery: Bool { note != nil }
    @State private var raw = false
    @EnvironmentObject private var controls: PreviewControls
    @State private var zoom: Double = 1
    @StateObject private var finder = PageTextSearch()
    var body: some View {
        let largeMarkdown = kind == .markdown && text.utf8.count > NoteMarkdown.byteLimit
        let reading = raw ? nil : article
        let code = (kind == .code && reading == nil) || raw || largeMarkdown
        VStack(spacing: 0) {
            if finder.visible {
                PageFindBar(search: finder)
            } else if truncated || kind == .markdown || article != nil {
                HStack {
                    if let reading {
                        Text(reading.clipped ? "仅显示部分正文" : "本地阅读").foregroundStyle(.secondary)
                    } else if truncated {
                        Text("只显示文件开头的 1 MB，可打开原件查看全文。").foregroundStyle(.secondary)
                    } else if largeMarkdown {
                        Text("文档较长，已切换到原文。").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if article != nil || kind == .markdown && !largeMarkdown {
                        Picker("格式", selection: $raw) {
                            Text("阅读").tag(false)
                            Text(article == nil ? "原文" : "源代码").tag(true)
                        }.pickerStyle(.segmented).frame(width: 148).labelsHidden().help("切换阅读与原文  ⇧⌘T")
                    }
                }.padding(.horizontal, 20).frame(height: 38)
            }
            GeometryReader { proxy in
                ScrollableText(
                    text: reading?.text ?? (text.isEmpty ? "空白文件" : text),
                    size: (code ? 15 : stationery && kind != .markdown ? 21 : 17) * min(3.5, scale * zoom),
                    code: code, stationery: stationery, markdown: kind == .markdown && !code,
                    inset: code ? 26 : max(28, (proxy.size.width - 740) / 2),
                    note: note, noteLabel: noteLabel, writing: writing, article: reading,
                    articleWidth: reading == nil ? 0 : min(740, max(120, proxy.size.width - 56)), finder: finder
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .id(raw)
                .background(code ? Color(0x171A20) : stationery ? Color(0xF6EBCC) : Color(0xF7F6F2))
            }
        }
        .onAppear { controls.textSearch = finder }
        .onDisappear { if controls.textSearch === finder { controls.textSearch = nil } }
        .onReceive(controls.action) { key in
            if case .documentText = key, article != nil || kind == .markdown && !largeMarkdown {
                raw.toggle()
            }
            if case .zoom(let amount) = key { zoom = amount == 1 ? 1 : max(0.70, min(3.5 / scale, zoom * amount)) }
        }
    }
}

private struct ScrollableText: NSViewRepresentable {
    let text: String
    let size: Double
    let code: Bool
    let stationery: Bool
    let markdown: Bool
    let inset: Double
    let note: Card?
    let noteLabel: String?
    let writing: DocumentWriting?
    let article: LocalArticle?
    let articleWidth: CGFloat
    let finder: PageTextSearch
    final class Coordinator {
        var size: CGFloat = 0
        var articleWidth: CGFloat = 0
        var text = ""
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .init(width: 540, height: 300))
    }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.appearance = NSAppearance(named: code ? .darkAqua : .aqua)
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        finder.textView = view
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isRichText = true
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.setAccessibilityLabel(code ? "源文件" : "预览正文")
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let margins = NSSize(width: inset, height: code ? 24 : stationery ? 52 : 40)
        if view.textContainerInset != margins { view.textContainerInset = margins }
        if context.coordinator.size != size || context.coordinator.text != text
            || context.coordinator.articleWidth != articleWidth
        {
            let rendered = styled()
            let position = context.coordinator.size > 0 && view.string == rendered.string
                ? TextReadingPosition(view) : nil
            context.coordinator.articleWidth = articleWidth
            context.coordinator.size = size
            context.coordinator.text = text
            view.textStorage?.setAttributedString(rendered)
            if let position {
                position.restore(in: view)
            } else if finder.visible {
                DispatchQueue.main.async { [weak finder, weak view] in
                    guard let finder, let view, finder.textView === view else { return }
                    finder.search(fromStart: true)
                }
            } else {
                view.setSelectedRange(NSRange(location: 0, length: 0))
                view.scrollToBeginningOfDocument(nil)
            }
        }
    }
    private func styled() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = size * (code ? 0.28 : 0.5)
        paragraph.paragraphSpacing = code ? 0 : size * 0.32
        let font: NSFont =
            code
            ? .monospacedSystemFont(ofSize: size, weight: .regular)
            : stationery ? NSFont(name: "Songti SC", size: size) ?? .systemFont(ofSize: size) : .systemFont(ofSize: size)
        let ink = NSColor(layer: code ? 0xE3E7EF : stationery ? 0x49361E : 0x292C30)
        if let article { return article.render(size: size, width: articleWidth, ink: ink) }
        if let writing { return writing.render(scale: size, ink: ink) }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph]
        if let note, !code {
            let headline = NSMutableParagraphStyle()
            headline.paragraphSpacing = size * 1.2
            let title = (noteLabel ?? note.kind.label) + "    ·    " + note.created.exact
            let result = NSMutableAttributedString(
                string: title + "\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: max(13, size * 0.68), weight: .medium),
                    .foregroundColor: NSColor(layer: 0x80633B), .paragraphStyle: headline
                ])
            if markdown {
                result.append(NoteMarkdown.render(text, size: size, dark: false))
            } else if text.count < 280 {
                let face = NSFont(name: "Songti SC", size: size * 1.48) ?? .systemFont(ofSize: size * 1.35)
                var bigger = attrs
                bigger[.font] = face
                paragraph.lineSpacing = size * 0.68
                result.append(NSAttributedString(string: text, attributes: bigger))
            } else {
                result.append(NSAttributedString(string: text, attributes: attrs))
            }
            if let source = note.source, !source.isEmpty {
                result.append(
                    NSAttributedString(
                        string: "\n\n" + source,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(layer: 0x80633B)
                        ]))
            }
            return result
        }
        guard markdown else { return NSAttributedString(string: text, attributes: attrs) }
        let output = NSMutableAttributedString()
        var block = false
        for row in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var s = String(row), style = attrs
            if s.hasPrefix("\u{60}\u{60}\u{60}") {
                block.toggle()
                continue
            }
            if block {
                style[.font] = NSFont.monospacedSystemFont(ofSize: size * 0.9, weight: .regular)
                style[.backgroundColor] = NSColor(layer: 0xE8E8E4)
            } else if s.hasPrefix("#") {
                let n = s.prefix { $0 == "#" }.count
                if s.dropFirst(n).first == " " {
                    s = String(s.dropFirst(n + 1))
                    style[.font] = NSFont.systemFont(
                        ofSize: size * (n == 1 ? 1.72 : n == 2 ? 1.36 : 1.12), weight: .semibold)
                }
            } else if s.hasPrefix("- ") || s.hasPrefix("* ") {
                s = "   •   " + s.dropFirst(2)
            } else if s.hasPrefix("> ") {
                s = "▏ " + s.dropFirst(2)
                style[.foregroundColor] = NSColor(layer: 0x626A64)
            }
            if block || !s.contains("**") {
                output.append(NSAttributedString(string: s + "\n", attributes: style))
            } else {
                var tail = s[...]
                while let open = tail.range(of: "**"), let close = tail[open.upperBound...].range(of: "**") {
                    output.append(NSAttributedString(string: String(tail[..<open.lowerBound]), attributes: style))
                    var bold = style
                    let point = (style[.font] as? NSFont)?.pointSize ?? CGFloat(size)
                    bold[.font] = NSFont.systemFont(ofSize: point, weight: .semibold)
                    output.append(
                        NSAttributedString(string: String(tail[open.upperBound..<close.lowerBound]), attributes: bold))
                    tail = tail[close.upperBound...]
                }
                output.append(NSAttributedString(string: String(tail) + "\n", attributes: style))
            }
        }
        return output
    }
}
