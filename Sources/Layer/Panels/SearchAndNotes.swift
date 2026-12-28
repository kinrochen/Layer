import LayerCore
import SwiftUI

private struct ImageSearchStatus: View {
    @ObservedObject var indexing: ImageTextIndexing
    var body: some View {
        if let progress = indexing.progress {
            SimpleEmpty(symbol: "text.viewfinder", title: progress, detail: "识别到匹配内容后会自动显示。")
        } else {
            SimpleEmpty(symbol: "magnifyingglass", title: "没有找到匹配的资料",
                        detail: indexing.issue ?? "可以减少关键词，或扩大查找范围。")
        }
    }
}

struct SearchPage: View {
    @ObservedObject var model: Workspace
    @FocusState private var focused: Bool
    private var canIncludeArchived: Bool { model.search.scope == .all || model.current.archived }

    private func parameter<Value: Equatable>(_ key: WritableKeyPath<SearchData, Value>) -> Binding<Value> {
        Binding(
            get: { model.search[keyPath: key] },
            set: { value in
                guard model.search[keyPath: key] != value else { return }
                model.search[keyPath: key] = value
                model.query()
            })
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.secondary)
                TextField(model.preferences.imageText == true ? "标题、摘录、网址、续记或图片文字" : "标题、摘录、网址或续记",
                          text: parameter(\.word))
                    .textFieldStyle(.plain).focused($focused).layerText(14)
                if model.search.busy { ProgressView().controlSize(.small) }
                if !model.search.word.isEmpty {
                    ToolButton("xmark.circle.fill", "清除搜索", side: 28, point: 14) {
                        parameter(\.word).wrappedValue = ""
                        focused = true
                    }
                }
            }.padding(.leading, 14).padding(.trailing, 5).frame(height: 40).paper(focused, radius: 14)
            HStack {
                TypeFilter(
                    label: "搜索类型", selected: parameter(\.filter),
                    options: SearchFilter.allCases.map { ($0, $0 == .all ? "全部类型" : $0.rawValue) })
                Spacer(minLength: 0)
                if canIncludeArchived {
                    Toggle("包括已归档", isOn: parameter(\.archived)).toggleStyle(.switch).controlSize(.small).layerText(12)
                } else {
                    Label(model.current.name, systemImage: model.current.isInbox ? "tray" : "folder")
                        .layerText(12, .medium, Ink.secondary).lineLimit(1).truncationMode(.middle).help(model.current.name)
                }
            }.frame(minHeight: 30)
            results
        }.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
            .onChange(of: model.search.scope) { focused = true }
            .task(id: model.previewID) {
                await Task.yield()
                guard !Task.isCancelled, model.page == .search, model.surface != .hidden else { return }
                focused = true
            }
    }
    @ViewBuilder var results: some View {
        if model.search.word.stripped.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if model.search.scope == .all {
                        SectionLabel("最近的工作夹")
                        ForEach(model.orderedFolders.prefix(6)) { f in
                            RowAction("folder", f.name, detail: f.modified.relativeLabel) { model.open(f.id) }
                                .paper(radius: 11)
                        }
                    }
                    if model.search.scope == .currentFolder || model.state.collections().isEmpty {
                        SimpleEmpty(
                            symbol: "text.magnifyingglass", title: "在本机查找",
                            detail: model.preferences.imageText == true
                                ? "多个关键词用空格分开。包括已识别的图片文字。" : "多个关键词用空格分开。只查找已保存的资料和续记，不读文件正文。")
                    }
                }.padding(.vertical, 6)
            }
        } else if model.search.results.isEmpty && !model.search.busy {
            ScrollView {
                if model.preferences.imageText == true, model.search.filter == .all || model.search.filter == .image {
                    ImageSearchStatus(indexing: model.imageIndexing)
                } else {
                    SimpleEmpty(symbol: "magnifyingglass", title: "没有找到匹配的资料", detail: "可以减少关键词，或扩大查找范围。")
                }
                VStack(spacing: 6) {
                    if model.search.scope == .currentFolder {
                        RowAction("magnifyingglass", "搜索全部工作夹") { model.setSearchScope(.all) }
                    }
                    if model.search.filter != .all {
                        RowAction("line.3.horizontal.decrease.circle", "清除类型筛选") { parameter(\.filter).wrappedValue = .all }
                    }
                    if canIncludeArchived && !model.search.archived {
                        RowAction("archivebox", "扩大到已归档") { parameter(\.archived).wrappedValue = true }
                    }
                    RowAction("trash", "查看最近删除") { model.push(.trash) }
                }.padding(5).paper()
            }
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(model.search.results.enumerated()), id: \.element.id) { i, hit in
                            result(hit, focused: i == model.search.focus)
                                .disabled(model.search.busy).id(hit.id)
                        }
                        if model.search.hasMore {
                            Pill("载入更多", style: .quiet) {
                                model.search.count += 120
                                model.query(more: true)
                            }
                        }
                    }.padding(.vertical, 5).padding(.horizontal, 2)
                        .background(ScrollMemory(model: model, search: true))
                }
                .onChange(of: model.search.focus) { _, value in
                    if model.search.results.indices.contains(value) { reader.scrollTo(model.search.results[value].id) }
                }
            }
        }
    }
    func highlight(_ text: String) -> Text {
        var value = AttributedString(text)
        for word in model.search.word.split(whereSeparator: \.isWhitespace) {
            if let match = value.range(of: String(word), options: [.caseInsensitive, .widthInsensitive]) {
                value[match].backgroundColor = Color(0xFFE29D)
                value[match].foregroundColor = Color(0x3D2C13)
            }
        }
        return Text(value)
    }
    func result(_ hit: SearchResult, focused: Bool) -> some View {
        let card = model.state.cards[hit.id]
        let folder = model.state.folders[hit.folderID]
        let item = model.previewContent(hit.id)
        return HStack(spacing: 2) {
            Button {
                model.selectResult(hit)
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    if let card {
                        FolderCover(card: card, paths: model.paths).frame(width: 38, height: 38)
                    } else {
                        Image(systemName: hit.category == .entry ? "clock.arrow.circlepath" : "folder").font(
                            .system(size: 18)
                        )
                        .foregroundStyle(Ink.accent).frame(width: 38, height: 38).background(
                            Ink.weak, in: RoundedRectangle(cornerRadius: 9))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        highlight(hit.category == .entry ? hit.excerpt : hit.title)
                            .layerText(14, .semibold).lineLimit(2)
                        if !hit.excerpt.isEmpty && hit.category != .entry {
                            highlight(hit.excerpt).layerText(13, .regular, Ink.primary).lineLimit(2)
                        }
                        Text(
                            [folder?.name ?? "暂存区", card?.kind.label ?? hit.category.rawValue, hit.modified.relativeLabel]
                                .joined(
                                    separator: " · ")
                        )
                        .layerText(12, .regular, Ink.secondary).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("定位到工作夹  ↩")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 1) { tools(hit, item: item) }.fixedSize()
                VStack(spacing: 0) { tools(hit, item: item) }.fixedSize()
            }
            .frame(width: model.surface == .tray ? 30 : 90)
        }.padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
            .paper(focused, radius: 14)
            .help(hit.title + " · " + hit.modified.exact)
    }
    @ViewBuilder func tools(_ hit: SearchResult, item: Card?) -> some View {
        if item != nil || model.state.cover(hit.id) != nil {
            ToolButton("eye", "快速查看  ⌘Y", side: 28, point: 14) { model.previewResult(hit.id) }
        }
        if let item {
            ToolButton("doc.on.doc", "复制\(hit.category.rawValue)  ⌘C", side: 28, point: 13) {
                model.copySearchResult(hit.id)
            }
            if !model.search.busy { TransferHandle(model: model, cards: [item]) }
        } else {
            ToolButton("folder", "打开工作夹", side: 28, point: 14) { model.selectResult(hit) }
        }
    }
}

struct Timeline: View {
    @ObservedObject var model: Workspace
    private var draft: Draft? { model.state.drafts[Draft.Purpose.addEntry.rawValue + model.currentID.uuidString] }
    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                FolderCover(card: model.state.cover(model.currentID), paths: model.paths).frame(width: 40, height: 28)
                Text(model.current.name).layerText(14, .semibold).lineLimit(1).truncationMode(.middle)
                Spacer()
                if model.returnToSearch != nil {
                    Pill("返回搜索", style: .quiet, height: 30) { model.resumeSearch() }
                } else if model.readingAnchor != nil {
                    Pill("返回相关资料", style: .quiet, height: 30) { model.returnToReading() }
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
            if draft != nil {
                RowAction("pencil.line", "继续未提交的草稿") { model.startEdit(.addEntry) }
                    .paper(radius: 10).padding(.horizontal, 16)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if model.currentNotes.isEmpty {
                            SimpleEmpty(
                                symbol: "square.and.pencil", title: "下次从哪里继续？", detail: "记下一个决定或下一步。每次追加都会保留日期和之前的想法。")
                            Pill("写下第一句", style: .accent) { model.startEdit(.addEntry) }
                        }
                        ForEach(model.currentNotes) { entry in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(spacing: 0) {
                                    Circle().fill(entry.id == model.foundEntry ? Ink.accent : Ink.secondary.opacity(0.66))
                                        .frame(width: 8, height: 8)
                                    if entry.id != model.currentNotes.last?.id {
                                        Rectangle().fill(Ink.line).frame(width: 1)
                                    }
                                }.padding(.top, 19).frame(width: 10)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(entry.created.exact).layerText(12, .medium, Ink.secondary).lineLimit(2)
                                        if entry.modified > entry.created {
                                            Image(systemName: "pencil").font(.system(size: 11)).help(
                                                "更正于 " + entry.modified.exact)
                                        }
                                        Spacer(minLength: 0)
                                        ToolButton("eye", "快速查看续记  空格", side: 28, point: 14) {
                                            model.lookEntry(entry, sequence: model.currentNotes.map(\.id))
                                        }
                                        MenuGlyph("ellipsis", "续记操作") {
                                            Button("更正…") { model.startEdit(.editEntry, for: entry.id) }
                                            Button("移到最近删除", role: .destructive) { model.askRemoval(.entry(entry.id)) }
                                        }
                                    }
                                    Text(entry.body).textSelection(.enabled).layerText(14 * model.preferences.textScale)
                                        .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                                    if let ids = entry.cardIDs, !ids.isEmpty {
                                        Button {
                                            model.viewLinks(entry.id)
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "link")
                                                Text("查看关联的 \(ids.count) 项资料")
                                                Image(systemName: "chevron.forward").font(.caption)
                                            }.layerText(13, .medium, Ink.accent).frame(minHeight: 30)
                                        }.buttonStyle(.plain)
                                    }
                                }.padding(.leading, 13).padding(.trailing, 9).padding(.top, 7).padding(.bottom, 14)
                                    .paper(entry.id == model.foundEntry).padding(.bottom, 13)
                            }.id(entry.id)
                        }
                    }.padding(16)
                }.onAppear {
                    if let target = model.foundEntry {
                        DispatchQueue.main.async { proxy.scrollTo(target, anchor: .center) }
                    }
                }
            }
        }
    }
}

struct EditorPage: View {
    @ObservedObject var model: Workspace
    enum Editing: Hashable { case title, body, source, comment }
    @FocusState private var focus: Editing?
    var draft: Draft? { model.editor }
    var isEntry: Bool { draft?.purpose == .addEntry || draft?.purpose == .editEntry }
    var card: Card? { draft.flatMap { model.state.cards[$0.id] } }
    func field(_ key: WritableKeyPath<Draft, String>) -> Binding<String> {
        Binding(
            get: { model.editor?[keyPath: key] ?? "" },
            set: {
                model.edit(key, $0)
                model.formError = nil
            })
    }
    func line(_ label: String, _ hint: String, _ key: WritableKeyPath<Draft, String>, focus id: Editing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(label)
            TextField(hint, text: field(key)).textFieldStyle(.plain).layerText(14).padding(11)
                .paper(focus == id, radius: 10).focused($focus, equals: id)
        }
    }
    func area(_ label: String, _ hint: String, _ key: WritableKeyPath<Draft, String>, focus id: Editing, height: CGFloat)
        -> some View
    {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(label)
            ZStack(alignment: .topLeading) {
                if field(key).wrappedValue.isEmpty {
                    Text(hint).layerText(14, .regular, Ink.secondary).padding(.horizontal, 14).padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
                TextEditor(text: field(key)).scrollContentBackground(.hidden)
                    .font(.system(size: 14 * min(model.preferences.textScale, 1.6))).foregroundStyle(Ink.primary)
                    .lineSpacing(4).padding(9).focused($focus, equals: id)
                    .accessibilityLabel(label)
            }.frame(height: height).paper(focus == id, radius: 11)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if isEntry {
                        Text(model.current.name).layerText(14, .semibold)
                        area("续记", "下次从哪里继续？", \.body, focus: .body, height: 184)
                        LinkEditor(model: model)
                        Text("提交后会出现在工作夹和搜索结果中。未提交的草稿只在这里保留。")
                            .lineSpacing(4).layerText(12, .regular, Ink.secondary)
                    } else {
                        line("标题", "留空时使用默认标题", \.title, focus: .title)
                        if card?.kind == .quote {
                            SectionLabel("摘录原文")
                            Text(card?.body ?? "").lineLimit(5).lineSpacing(3).layerText(14, .regular, Ink.wheatText)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(13).paper(
                                    fill: Ink.wheat, radius: 10)
                        } else if card?.kind == .link {
                            line("网址", "https://", \.body, focus: .body)
                        }
                        area("备注", "为什么留下它？", \.comment, focus: .comment, height: 88)
                        line("来源网址（可选）", "https://", \.source, focus: .source)
                    }
                }.padding(16)
            }
            if let error = model.editorError {
                Text(error).layerText(13, .medium, Ink.warning).padding(.horizontal, 16)
            }
            HStack(spacing: 8) {
                Pill("返回", style: .quiet) { model.back() }
                Spacer()
                Text("⌘↩").layerText(13, .medium, Ink.secondary)
                Pill(isEntry ? "提交" : "保存", style: .accent) { model.submitEditor() }
                    .disabled(isEntry && (draft?.body.stripped.isEmpty ?? true))
            }.padding(15)
        }.task {
            await Task.yield()
            guard !Task.isCancelled, model.page == .draft, model.surface != .hidden else { return }
            focus = isEntry ? .body : .title
        }
    }
}
