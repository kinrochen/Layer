import AppKit
import LayerCore
import SwiftUI

enum NoteMode: Hashable { case write, split, preview }

/// Only notes use the writing surface. Other cards and timeline entries keep their own fields.
struct NoteEditor: View {
    @ObservedObject var model: Workspace
    @StateObject private var source = NoteTextController()
    @Environment(\.colorScheme) private var scheme
    @FocusState private var commentFocused: Bool
    @FocusState private var titleFocused: Bool

    private var draft: Draft? { model.editor }
    private var text: String { draft?.body ?? "" }
    private var hasDraft: Bool { draft.map { model.state.drafts[$0.key] != nil } ?? false }
    private var hasDetails: Bool { draft.map { !$0.source.isEmpty || !$0.comment.isEmpty } ?? false }
    private var paper: Color { Color(0xFFFEFC, 0x20232A) }
    private var quiet: Color { Color(0x626B79, 0xADB6C4) }

    private func field(_ property: WritableKeyPath<Draft, String>) -> Binding<String> {
        Binding(get: { model.editor?[keyPath: property] ?? "" }, set: { model.edit(property, $0) })
    }
    private func setMode(_ mode: NoteMode) {
        guard model.noteMode != mode else { return }
        model.host?.finishPanelEditing()
        model.noteMode = mode
    }
    private func discard() {
        guard model.host?.confirm("丢弃这份草稿？", detail: "已保存的便笺会保留。丢弃的草稿无法恢复。", action: "丢弃草稿") == true
        else { return }
        model.discardEditor()
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 625
            let split = model.noteMode == .split && proxy.size.width >= 780
            let preview = model.noteMode == .preview
            let small = proxy.size.height < 450
            let size = (compact ? 15.0 : 16.0) * min(1.6, model.preferences.textScale)
            VStack(spacing: 0) {
                header(width: proxy.size.width, compact: compact)
                Divider()
                if let error = model.editorError ?? model.formError {
                    Label(error, systemImage: "exclamationmark.triangle").layerText(13, .medium, Ink.warning)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 7)
                } else if let notice = model.notice {
                    NoticeBar(model: model, notice: notice).padding(.horizontal, 12).padding(.vertical, 4)
                }
                if !preview && !(model.noteDetails && small) {
                    NoteFormattingBar(controller: source, width: proxy.size.width)
                    Divider()
                }
                if preview || split, text.utf8.count > NoteMarkdown.byteLimit {
                    Text("便笺较长，预览显示完整原文。").layerText(12, .medium, quiet).padding(.vertical, 5)
                }
                ZStack {
                    HStack(spacing: 0) {
                        writer(compact: compact, split: split, size: size)
                        if split {
                            Divider()
                            reader(compact: false, split: true, size: size)
                        }
                    }
                    .opacity(preview ? 0 : 1).disabled(preview).allowsHitTesting(!preview).accessibilityHidden(preview)
                    if preview { reader(compact: compact, split: false, size: size) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(paper)
                if model.noteDetails {
                    Divider()
                    details(compact: compact, small: small)
                }
                Divider()
                footer(compact: compact)
            }
            .background(Color(0xF7F8FA, 0x282D36))
        }
        .task(id: model.noteMode) {
            await Task.yield()
            guard !Task.isCancelled, model.page == .draft, model.surface != .hidden, model.noteMode != .preview else { return }
            source.focus()
        }
        .onChange(of: model.formError) { _, error in
            if error != nil, let url = draft?.source.stripped, !url.isEmpty, Addresses.web(url) == nil {
                model.noteDetails = true
            }
        }
    }

    private func header(width: CGFloat, compact: Bool) -> some View {
        let modes: [(NoteMode, String, String?)] = width >= 780
            ? [(.write, "编辑", "pencil"), (.split, "分栏", "rectangle.split.2x1"), (.preview, "预览", "eye")]
            : [(.write, "编辑", nil), (.preview, "预览", nil)]
        return HStack(spacing: compact ? 4 : 8) {
            HStack(spacing: 8) {
                ToolButton("chevron.backward", "返回并保留草稿  Esc", side: 28, point: 14) { model.back() }
                if !compact {
                    Text(draft?.purpose == .editCard ? "编辑便笺" : "新建便笺").layerText(15, .semibold).fixedSize()
                    if width >= 780 {
                        Text("/").layerText(13, .medium, quiet.opacity(0.65))
                        Text(model.current.name).lineLimit(1).truncationMode(.middle).layerText(13, .regular, quiet)
                    }
                }
            }
            .frame(minWidth: compact ? nil : 0, maxWidth: compact ? nil : .infinity, alignment: .leading)
            SettingsSegments(label: "便笺视图", value: Binding(
                get: { width < 780 && model.noteMode == .split ? .write : model.noteMode }, set: setMode),
                options: modes)
                .fixedSize().help("切换编辑和预览  ⇧⌘P")
            HStack(spacing: compact ? 4 : 8) {
                if hasDraft {
                    ToolButton("trash", "丢弃草稿", side: 28, point: 14) { discard() }
                }
                Pill(compact ? "保存" : "保存  ⌘↵", style: .accent, height: 31) { model.submitEditor() }
                    .disabled(text.stripped.isEmpty).help("保存便笺  ⌘S 或 ⌘↵")
            }
            .frame(minWidth: compact ? nil : 0, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, compact ? 10 : 16).frame(height: compact ? 48 : 57)
    }

    private func writer(compact: Bool, split: Bool, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 18) {
            TextField("无标题", text: field(\.title), prompt: Text("无标题").foregroundColor(quiet.opacity(0.72)))
                .font(.system(size: compact ? 22 : 28, weight: .bold))
                .textFieldStyle(.plain).focused($titleFocused).foregroundStyle(Ink.primary)
                .accessibilityLabel("便笺标题").onSubmit { titleFocused = false; source.focus() }
            ZStack(alignment: .topLeading) {
                NoteSourceEditor(text: field(\.body), controller: source, size: size)
                if text.isEmpty {
                    Text("开始写作，支持 Markdown…").layerText(size, .regular, quiet.opacity(0.83))
                        .padding(.top, 4).padding(.leading, 2).allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, compact ? 18 : split ? 27 : 45)
        .padding(.top, compact ? 18 : 30).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reader(compact: Bool, split: Bool, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 18) {
            if let title = draft?.title.stripped, !title.isEmpty {
                Text(title).layerText(compact ? 22 : 28, .bold).lineLimit(2).textSelection(.enabled)
            }
            if text.isEmpty {
                Text("写下正文后，这里会显示排版效果。").layerText(size, .regular, quiet)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                NotePreview(text: text, size: size, dark: scheme == .dark)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, compact ? 18 : split ? 27 : 45)
        .padding(.top, compact ? 18 : 30).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(split ? Color(0xF9FAFC, 0x242831) : paper)
    }

    private func details(compact: Bool, small: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                Text("备注").layerText(13, .medium, quiet).padding(.top, 4)
                TextEditor(text: field(\.comment))
                    .scrollContentBackground(.hidden).font(.system(size: 14)).foregroundStyle(Ink.primary)
                    .focused($commentFocused).padding(4).frame(height: small ? 36 : 60)
                    .background(paper, in: RoundedRectangle(cornerRadius: 7)).accessibilityLabel("备注")
            }
            HStack(spacing: 10) {
                Text("来源").layerText(13, .medium, quiet)
                TextField("https://", text: field(\.source)).textFieldStyle(.plain).layerText(14)
                    .padding(.horizontal, 9).frame(height: 30)
                    .background(paper, in: RoundedRectangle(cornerRadius: 7)).accessibilityLabel("来源网址")
            }
        }.padding(.horizontal, compact ? 14 : 22).padding(.vertical, small ? 6 : 12)
    }

    private func footer(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                model.host?.finishPanelEditing()
                model.noteDetails.toggle()
                if model.noteDetails { commentFocused = true } else if model.noteMode != .preview { source.focus() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.noteDetails ? "chevron.down" : "chevron.up").font(.system(size: 10, weight: .semibold))
                    Text("备注与来源")
                    if hasDetails { Circle().fill(Ink.accent).frame(width: 6, height: 6) }
                }.frame(height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).help(model.noteDetails ? "收起备注与来源" : "展开备注与来源")
            Spacer(minLength: 3)
            if model.editorError == nil {
                if model.capturedDraft != draft {
                    Text("保存中")
                } else if hasDraft {
                    Label("草稿已存", systemImage: "checkmark.circle")
                }
            }
            if !compact {
                Divider().frame(height: 12)
                Text("Markdown")
            }
            Text("\(text.count) 字").monospacedDigit()
        }
        .font(.system(size: 12)).foregroundStyle(quiet).lineLimit(1)
        .padding(.horizontal, compact ? 14 : 22).frame(height: compact ? 35 : 39)
    }
}

private extension NoteFormat {
    var label: String {
        switch self {
        case .heading1: "一级标题"
        case .heading2: "二级标题"
        case .heading3: "三级标题"
        case .bold: "加粗  ⌘B"
        case .italic: "斜体  ⌘I"
        case .strike: "删除线"
        case .inlineCode: "行内代码  ⌘E"
        case .codeBlock: "代码块"
        case .link: "链接  ⌘K"
        case .bullet: "无序列表"
        case .numbered: "有序列表"
        case .task: "任务列表"
        case .quote: "引用"
        case .divider: "分隔线"
        }
    }

    var icon: String {
        switch self {
        case .heading1: "H1"
        case .heading2: "H2"
        case .heading3: "H3"
        case .bold: "bold"
        case .italic: "italic"
        case .strike: "strikethrough"
        case .inlineCode: "chevron.left.forwardslash.chevron.right"
        case .codeBlock: "curlybraces.square"
        case .link: "link"
        case .bullet: "list.bullet"
        case .numbered: "list.number"
        case .task: "checklist"
        case .quote: "text.quote"
        case .divider: "minus"
        }
    }
}

private struct NoteFormattingBar: View {
    let controller: NoteTextController
    let width: CGFloat
    private var compact: Bool { width < 625 }

    var body: some View {
        HStack(spacing: compact ? 1 : 4) {
            if compact {
                group([.heading2, .bold, .italic, .bullet, .task, .link, .inlineCode])
                Spacer(minLength: 2)
                Menu {
                    ForEach(NoteFormat.allCases, id: \.self) { format in
                        Button(format.label) { controller.apply(format) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, 6)
                .accessibilityLabel("所有格式")
            } else {
                group([.heading1, .heading2, .heading3])
                separator
                group([.bold, .italic, .strike])
                separator
                group([.bullet, .numbered, .task, .quote])
                separator
                group([.link, .inlineCode, .codeBlock, .divider])
                Spacer(minLength: 4)
                ToolButton("arrow.uturn.backward", "撤销  ⌘Z", side: 28, point: 14) {
                    controller.focus()
                    controller.view?.undoManager?.undo()
                }
                ToolButton("arrow.uturn.forward", "重做  ⇧⌘Z", side: 28, point: 14) {
                    controller.focus()
                    controller.view?.undoManager?.redo()
                }
            }
        }
        .padding(.horizontal, compact ? 12 : 20).frame(height: compact ? 38 : 44)
        .background(Ink.paper.opacity(0.52))
    }

    private var separator: some View {
        Divider().frame(height: 16).padding(.horizontal, width < 700 ? 1 : 6)
    }

    private func group(_ commands: [NoteFormat]) -> some View {
        ForEach(commands, id: \.self) { command in
            Button {
                controller.apply(command)
            } label: {
                Group {
                    if command.icon.hasPrefix("H") {
                        Text(command.icon).font(.system(size: 13, weight: .semibold))
                    } else {
                        Image(systemName: command.icon).font(.system(size: 14, weight: .medium))
                    }
                }
                .frame(width: width < 700 ? 28 : 32, height: 28)
                .contentShape(Rectangle())
            }.buttonStyle(ButtonInk(radius: 6)).help(command.label).accessibilityLabel(command.label)
        }
    }
}

/// A separate read-only view lets the editor keep its selection and undo stack while previewing.
private struct NotePreview: NSViewRepresentable {
    let text: String
    let size: CGFloat
    let dark: Bool

    final class Coordinator {
        var rendered: NotePreview?
        var update: Task<Void, Never>?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.identifier = NSUserInterfaceItemIdentifier("LayerNotePreview")
        view.setAccessibilityLabel("Markdown 预览")
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.textContainerInset = NSSize(width: 1, height: 4)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        return scroll
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .init(width: 400, height: 300))
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let old = context.coordinator.rendered
        guard old?.text != text || old?.size != size || old?.dark != dark else { return }
        context.coordinator.update?.cancel()
        context.coordinator.rendered = self
        context.coordinator.update = Task { @MainActor [weak view] in
            if old != nil { try? await Task.sleep(nanoseconds: 95_000_000) }
            guard !Task.isCancelled, let view else { return }
            let offset = view.visibleRect.origin
            view.textStorage?.setAttributedString(NoteMarkdown.render(text, size: size, dark: dark))
            view.scroll(offset)
        }
    }
    static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
        coordinator.update?.cancel()
    }
}
