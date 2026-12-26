import AppKit
import LayerCore
import SwiftUI

@MainActor protocol PageSearchTarget: AnyObject {
    func locate(_ phrase: String, backward: Bool, fromStart: Bool) async throws -> Bool
    func clearFind()
}

/// A pixel offset alone points to a different passage after the text reflows.
@MainActor struct TextReadingPosition {
    private let selections: [NSValue]
    private let origin: NSPoint
    private let character: Int
    private let offset: CGFloat

    init(_ view: NSTextView) {
        selections = view.selectedRanges
        let visible = view.visibleRect
        origin = visible.origin
        let selected = view.selectedRange()
        if selected.length > 0, let y = Self.lineY(selected.location, in: view),
            visible.minY <= y && y < visible.maxY
        {
            // Keep the selected passage (including a find result) in view.
            character = selected.location
            offset = y - visible.minY
        } else {
            let start = view.textContainerOrigin
            character = view.characterIndexForInsertion(at: NSPoint(x: start.x, y: max(start.y, visible.minY) + 1))
            offset = Self.lineY(character, in: view).map { $0 - visible.minY } ?? 0
        }
    }

    private static func lineY(_ index: Int, in view: NSTextView) -> CGFloat? {
        guard let window = view.window, index < (view.textStorage?.length ?? 0) else { return nil }
        let rect = view.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
        guard rect.height > 0 else { return nil }
        return view.convert(window.convertFromScreen(rect), from: nil).minY
    }

    func restore(in view: NSTextView) {
        let length = view.textStorage?.length ?? 0
        guard selections.allSatisfy({ NSMaxRange($0.rangeValue) <= length }) else { return }
        view.selectedRanges = selections
        guard let scroll = view.enclosingScrollView else { return }
        var point = origin
        if character < length {
            // TextKit clips rects outside the laid-out viewport. Bring the anchor
            // into that viewport before measuring the reflowed line.
            view.scrollRangeToVisible(NSRange(location: character, length: 1))
            guard let y = Self.lineY(character, in: view) else { return }
            point.y = y - offset
        }
        scroll.contentView.scroll(to: point)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

/// Scoped to one preview. The query and matches never go through the global
/// find pasteboard or the library's full-text index.
@MainActor final class PageTextSearch: ObservableObject {
    weak var textView: NSTextView?
    weak var document: PageSearchTarget?
    @Published private(set) var visible = false
    @Published private(set) var request = 0
    @Published private(set) var missed = false
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published var query = "" {
        didSet {
            if oldValue != query { search(fromStart: true) }
        }
    }
    private var pending: Task<Void, Never>?
    private var match: DocumentFind.Match?
    private var prior: TextReadingPosition?

    func show() {
        guard textView != nil || document != nil else { return }
        if !visible {
            prior = textView.map { TextReadingPosition($0) }
            visible = true
            if !query.isEmpty { search(fromStart: true) }
        }
        request &+= 1
    }

    func hide() {
        guard visible else { return }
        visible = false
        pending?.cancel()
        pending = nil
        document?.clearFind()
        if let textView {
            prior?.restore(in: textView)
            textView.window?.makeFirstResponder(textView)
        }
        query = ""
        match = nil
        prior = nil
        missed = false
        busy = false
        failed = false
    }

    func search(backward: Bool = false, fromStart: Bool = false) {
        guard visible else { return }
        pending?.cancel()
        pending = nil
        if fromStart { match = nil }
        failed = false
        missed = false
        busy = false
        guard !query.isEmpty else {
            match = nil
            document?.clearFind()
            textView?.setSelectedRange(NSRange(location: 0, length: 0))
            return
        }
        if let document {
            let phrase = query
            if fromStart { document.clearFind() }
            busy = true
            pending = Task { [weak self, weak document] in
                do {
                    if fromStart { try await Task.sleep(nanoseconds: 150_000_000) }
                    guard let document else { return }
                    let found = try await document.locate(phrase, backward: backward, fromStart: fromStart)
                    guard !Task.isCancelled, let self, self.visible, self.query == phrase else { return }
                    self.missed = !found
                    self.busy = false
                } catch {
                    guard !Task.isCancelled, let self, self.visible, self.query == phrase else { return }
                    self.failed = true
                    self.busy = false
                }
            }
            return
        }
        guard let textView else { return }
        match = DocumentFind.find(query, pages: 1, startingAt: 0, after: match, backward: backward) { _ in
            textView.string
        }
        missed = match == nil
        if let range = match?.range {
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
        } else {
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }
}

struct PageFindBar: View {
    @ObservedObject var search: PageTextSearch
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.secondary)
                TextField("在本文中查找", text: $search.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($focused)
                    .onSubmit { search.search() }
                if search.busy {
                    ProgressView().controlSize(.small).accessibilityLabel("正在查找")
                } else if search.failed {
                    Text("无法查找").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                } else if search.missed {
                    Text("未找到").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                }
            }.padding(.horizontal, 10).frame(height: 30)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Color(0x88BBFF) : .clear, lineWidth: 1.5))
            ToolButton("chevron.up", "上一处  ⇧⌘G", side: 28, point: 12) { search.search(backward: true) }
                .disabled(search.query.isEmpty || search.missed || search.busy)
            ToolButton("chevron.down", "下一处  ⌘G", side: 28, point: 12) { search.search() }
                .disabled(search.query.isEmpty || search.missed || search.busy)
            ToolButton("xmark", "结束查找  Esc", side: 28, point: 12) { search.hide() }
        }.padding(.horizontal, 10).frame(height: 44)
            .onAppear { focused = true }
            .onChange(of: search.request) { _, _ in focused = true }
    }
}
