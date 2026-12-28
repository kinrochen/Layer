import AppKit
import SwiftUI

enum NoteFormat: CaseIterable {
    case heading1, heading2, heading3, bold, italic, strike, inlineCode, codeBlock, link
    case bullet, numbered, task, quote, divider

    fileprivate func prefix(_ index: Int) -> String {
        switch self {
        case .heading1: "# "
        case .heading2: "## "
        case .heading3: "### "
        case .bullet: "- "
        case .numbered: "\(index). "
        case .task: "- [ ] "
        case .quote: "> "
        default: ""
        }
    }
}

@MainActor
final class NoteTextController: ObservableObject {
    fileprivate(set) weak var view: NSTextView?
    fileprivate var selection = NSRange(location: 0, length: 0)

    func focus() {
        guard let view, let window = view.window else { return }
        window.makeFirstResponder(view)
        view.scrollRangeToVisible(view.selectedRange())
    }

    func apply(_ command: NoteFormat) {
        guard let editor = view as? NoteTextView, !editor.hasMarkedText() else { return }
        let selected = editor.selectedRange()
        focus()
        editor.format(command, selection: selected)
    }
}

struct NoteSourceEditor: NSViewRepresentable {
    @Binding var text: String
    let controller: NoteTextController
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        let controller: NoteTextController
        var updating = false

        init(_ source: NoteSourceEditor) {
            text = source.$text
            controller = source.controller
        }

        func textDidChange(_ notification: Notification) {
            guard !updating, let editor = notification.object as? NoteTextView, editor === controller.view,
                  !editor.hasMarkedText() else { return }
            if text.wrappedValue != editor.string { text.wrappedValue = editor.string }
            editor.highlight()
        }

        func textDidEndEditing(_ notification: Notification) { textDidChange(notification) }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let view = controller.view, notification.object as? NSTextView === view,
                  !view.hasMarkedText() else { return }
            controller.selection = view.selectedRange()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NoteScrollView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        let view = NoteTextView(frame: .zero)
        view.identifier = NSUserInterfaceItemIdentifier("LayerNoteSource")
        view.setAccessibilityLabel("便笺正文，Markdown")
        view.drawsBackground = false
        view.focusRingType = .none
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.minSize = NSSize(width: 0, height: 28)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.textContainerInset = NSSize(width: 1, height: 4)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.size = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = view
        controller.view = view
        view.delegate = context.coordinator
        return scroll
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 480, height: 320))
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NoteTextView else { return }
        let coordinator = context.coordinator
        coordinator.text = $text
        if editor.isEditable != enabled {
            editor.isEditable = enabled
            editor.isSelectable = enabled
        }
        guard !editor.hasMarkedText() else { return }
        coordinator.updating = true
        defer { coordinator.updating = false }
        let appearance: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        let restyle = scroll.appearance?.name != appearance || editor.font?.pointSize != size
        if restyle {
            scroll.appearance = NSAppearance(named: appearance)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = size * 0.36
            paragraph.paragraphSpacing = size * 0.12
            editor.defaultParagraphStyle = paragraph
            editor.font = .systemFont(ofSize: size)
            editor.textColor = .labelColor
            editor.insertionPointColor = NSColor(layer: scheme == .dark ? 0xA5CAFF : 0x1D5592)
            editor.typingAttributes[.paragraphStyle] = paragraph
        }
        if editor.string != text {
            // Model-driven changes (e.g. resuming a draft) must not join the user's undo history.
            editor.string = text
            editor.undoManager?.removeAllActions()
            let length = text.utf16.count
            let location = min(controller.selection.location, length)
            editor.setSelectedRange(NSRange(location: location, length: min(controller.selection.length, length - location)))
            editor.highlight()
        } else if restyle {
            editor.highlight()
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.delegate = nil
        if coordinator.controller.view === editor { coordinator.controller.view = nil }
    }
}

/// Empty space below the last paragraph also belongs to the writing surface.
private final class NoteScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let text = documentView as? NSTextView, contentSize.height > 0 else { return }
        let height = contentSize.height
        if text.minSize.height != height { text.minSize = NSSize(width: 0, height: height) }
        if text.frame.height < height { text.setFrameSize(NSSize(width: contentSize.width, height: height)) }
    }
}

private final class NoteTextView: NSTextView {
    private let edits = UndoManager()
    override var undoManager: UndoManager? { edits }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, !hasMarkedText(), event.type == .keyDown,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(),
           let command = ["b": NoteFormat.bold, "i": .italic, "k": .link, "e": .inlineCode][key] {
            if !event.isARepeat { format(command, selection: selectedRange()) }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // Bracket each toolbar command so undo does not consume the preceding typing.
    private func change(_ range: NSRange, to value: String, selecting offset: Int, count: Int = 0) {
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: value) else { return }
        replaceCharacters(in: range, with: value)
        didChangeText()
        breakUndoCoalescing()
        let selected = NSRange(location: range.location + offset, length: count)
        guard NSMaxRange(selected) <= string.utf16.count else { return }
        setSelectedRange(selected)
        scrollRangeToVisible(selected)
    }

    func format(_ command: NoteFormat, selection: NSRange) {
        let source = string as NSString
        guard NSMaxRange(selection) <= source.length else { return }
        let selected = source.substring(with: selection)
        func wrap(_ marker: String, _ hint: String, end: String? = nil) {
            let closing = end ?? marker
            let left = marker.utf16.count, right = closing.utf16.count
            let start = selection.location, stop = NSMaxRange(selection)
            if start >= left, stop + right <= source.length,
               source.substring(with: NSRange(location: start - left, length: left)) == marker,
               source.substring(with: NSRange(location: stop, length: right)) == closing,
               !(marker == "*" && start >= 2 && source.character(at: start - 2) == 42 &&
                 (start < 3 || source.character(at: start - 3) != 42)) {
                change(NSRange(location: start - left, length: selection.length + left + right),
                       to: selected, selecting: 0, count: selection.length)
            } else if selection.length >= left + right, selected.hasPrefix(marker), selected.hasSuffix(closing) {
                let body = String(selected.dropFirst(marker.count).dropLast(closing.count))
                change(selection, to: body, selecting: 0, count: body.utf16.count)
            } else {
                let body = selected.isEmpty ? hint : selected
                change(selection, to: marker + body + closing, selecting: left, count: body.utf16.count)
            }
        }

        switch command {
        case .bold: wrap("**", "粗体文字")
        case .italic: wrap("*", "斜体文字")
        case .strike: wrap("~~", "删除文字")
        case .inlineCode: wrap("`", "代码")
        case .link:
            let label = selected.isEmpty ? "链接文字" : selected
            let prefix = "[" + label + "]("
            change(selection, to: prefix + "https://)", selecting: prefix.utf16.count, count: 8)
        case .codeBlock:
            let lead = selection.location > 0 && source.character(at: selection.location - 1) != 10 ? "\n" : ""
            let tail = NSMaxRange(selection) < source.length && source.character(at: NSMaxRange(selection)) != 10 ? "\n" : ""
            if lead.isEmpty && tail.isEmpty {
                wrap("```\n", "代码", end: "\n```")
            } else {
                let body = selected.isEmpty ? "代码" : selected
                change(selection, to: lead + "```\n" + body + "\n```" + tail, selecting: lead.utf16.count + 4,
                       count: body.utf16.count)
            }
        case .divider:
            let offset = NSMaxRange(selection)
            let prefix = offset == 0 ? "" : source.character(at: offset - 1) == 10 ? "\n" : "\n\n"
            let divider = prefix + "---\n\n"
            change(NSRange(location: offset, length: 0), to: divider, selecting: divider.utf16.count)
        default:
            formatLines(command, selection: selection, source: source)
        }
    }

    private static let prefix = try! NSRegularExpression(pattern: #"^([ \t]*)(#{1,6}|>|[-+*][ \t]+\[[ xX]\]|[-+*]|[0-9]{1,9}[.)])[ \t]+"#)

    @MainActor private struct Line {
        let indent: String
        let marker: String
        let body: String
        var start: Int { indent.utf16.count + marker.utf16.count }

        init(_ text: String) {
            let source = text as NSString
            let match = NoteTextView.prefix.firstMatch(in: text, range: NSRange(location: 0, length: source.length))
            indent = String(text.prefix { $0 == " " || $0 == "\t" })
            let length = match?.range.length ?? indent.utf16.count
            marker = source.substring(with: NSRange(location: indent.utf16.count, length: length - indent.utf16.count))
            body = source.substring(from: length)
        }

        func matches(_ command: NoteFormat) -> Bool {
            if command == .numbered { return marker.first?.isNumber == true }
            if command == .task { return marker.contains("[") }
            if command == .bullet { return marker.count >= 2 && "-+*".contains(marker.first ?? " ") && !marker.contains("[") }
            return marker.trimmingCharacters(in: .whitespaces) == command.prefix(1).trimmingCharacters(in: .whitespaces)
        }
    }

    private func formatLines(_ command: NoteFormat, selection: NSRange, source: NSString) {
        var begin = 0, end = 0
        source.getLineStart(&begin, end: nil, contentsEnd: &end, for: selection)
        let range = NSRange(location: begin, length: end - begin)
        let lines = source.substring(with: range).components(separatedBy: "\n").map { Line($0) }
        let remove = lines.allSatisfy { $0.matches(command) || (lines.count > 1 && $0.body.isEmpty && $0.marker.isEmpty) }
        var index = 1
        let edited = lines.map { line -> String in
            if lines.count > 1 && line.body.isEmpty && line.marker.isEmpty { return line.indent }
            defer { index += 1 }
            let marker = remove ? "" : command.prefix(index)
            return line.indent + marker + line.body
        }.joined(separator: "\n")
        if selection.length == 0, let original = lines.first {
            let start = original.indent.utf16.count + (remove ? 0 : command.prefix(1).utf16.count)
            let offset = start + max(0, selection.location - begin - original.start)
            change(range, to: edited, selecting: min(edited.utf16.count, offset))
        } else {
            change(range, to: edited, selecting: 0, count: edited.utf16.count)
        }
    }

    override func insertNewline(_ sender: Any?) {
        let range = selectedRange()
        guard !hasMarkedText(), range.length == 0 else { super.insertNewline(sender); return }
        let source = string as NSString
        var begin = 0, end = 0
        source.getLineStart(&begin, end: nil, contentsEnd: &end, for: range)
        let lineRange = NSRange(location: begin, length: end - begin)
        let line = Line(source.substring(with: lineRange))
        guard !line.marker.isEmpty, !line.marker.hasPrefix("#"), range.location >= begin + line.start else {
            super.insertNewline(sender)
            return
        }
        if line.body.trimmingCharacters(in: .whitespaces).isEmpty {
            change(lineRange, to: "", selecting: 0)
            return
        }
        var marker = line.marker
        if let number = Int(marker.prefix(while: { $0.isNumber })) {
            marker = "\(number + 1)" + (marker.contains(")") ? ") " : ". ")
        } else if marker.contains("[") {
            marker = "- [ ] "
        }
        let value = "\n" + line.indent + marker
        change(range, to: value, selecting: value.utf16.count)
    }

    private static let accents = try! NSRegularExpression(
        pattern: #"(?m)^[ \t]*(?:#{1,6}[ \t]+[^\r\n]+|[-+*][ \t]+(?:\[[ xX]\])?|[0-9]+[.)][ \t]+|>[ \t]+|---$)|`[^`\r\n]+`|\*\*[^*\r\n]+\*\*"#)

    func highlight() {
        guard let manager = layoutManager else { return }
        let source = string
        let range = NSRange(location: 0, length: source.utf16.count)
        manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        guard range.length <= 65_536 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = NSColor(layer: dark ? 0xA5CAFF : 0x1D5592)
        let code = NSColor(layer: dark ? 0x8CD6C0 : 0x1C705A)
        let value = source as NSString
        for match in Self.accents.matches(in: source, range: range) {
            let tint = value.character(at: match.range.location) == 96 ? code : accent
            manager.addTemporaryAttribute(.foregroundColor, value: tint, forCharacterRange: match.range)
        }
    }
}
