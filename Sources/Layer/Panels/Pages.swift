import LayerCore
import SwiftUI

extension Page {
    var identity: String {
        switch self {
        case .folders: "工作夹"
        case .archive: "已归档"
        case .trash: "最近删除"
        case .search: "搜索"
        case .timeline: "续记"
        case .draft: "编辑"
        case .preview(let id): id.uuidString
        case .folderForm(let operation): "命名\(operation)"
        case .move: "移动到"
        case .checklist: "多选托盘"
        case .organize: "整理暂存区"
        case .linked: "关联资料"
        case .references: "关联续记"
        case .report: "投放详情"
        case .reading(let action): action.rawValue
        case .guide: "使用帮助"
        case .gallery: "全部工作夹"
        case .confirmRemoval: "移除"
        }
    }
    var width: CGFloat {
        switch self {
        case .preview, .gallery, .linked: 854
        case .search, .draft, .reading: 598
        default: 492
        }
    }
}

struct PageContent: View {
    @ObservedObject var model: Workspace
    let page: Page
    let onBoard: Bool

    var title: String {
        switch page {
        case .draft:
            switch model.editor?.purpose {
            case .addEntry: return "追加续记"
            case .editEntry: return "更正续记"
            case .addNote: return "新建便笺"
            case .editCard: return model.editor.flatMap { model.state.cards[$0.id]?.kind } == .note ? "编辑便笺" : "编辑资料"
            default: return "编辑"
            }
        case .folderForm(let operation): return operation == .new ? "新建工作夹" : operation == .save ? "存为工作夹" : "工作夹改名"
        case .preview(let id): return model.state.entries[id] != nil ? "续记" : (model.state.cards[id]?.kind.label ?? "预览")
        case .confirmRemoval: return "确认移除"
        default: return page.identity
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ToolButton("chevron.backward", "返回  Esc", point: 14) { model.back() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).layerText(17, .semibold).lineLimit(1)
                    if page == .checklist && !model.chosen.isEmpty {
                        if let message = model.notice, !message.error, message.action == nil {
                            Label(message.text, systemImage: "checkmark").layerText(12, .medium, Ink.accent).lineLimit(1)
                        } else {
                            let hint = model.takeoutSelection.map {
                                $0.isEmpty ? "未选中 · 可点按单项复制" : "已选 \($0.count) 项 · 点按复制或拖出"
                            }
                            Text(hint ?? "点按复制，按住拖出")
                                .layerText(12, .regular, Ink.secondary).lineLimit(1).minimumScaleFactor(0.88)
                        }
                    }
                }
                Spacer(minLength: 4)
                trailing
            }.padding(.horizontal, 12).padding(.top, 13).padding(.bottom, 10)
            Divider().opacity(0.65)
            if let message = model.formError {
                Label(message, systemImage: "exclamationmark.triangle").layerText(13, .medium, Ink.warning)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Ink.paper)
            } else if let notice = model.notice, page != .checklist || notice.error || notice.action != nil {
                NoticeBar(model: model, notice: notice).padding(.horizontal, 15).padding(.top, 9)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
    }
    @ViewBuilder var trailing: some View {
        switch page {
        case .folders:
            ToolButton("square.grid.2x2", "工作夹全景") { model.push(.gallery) }
            ToolButton("folder.badge.plus", "新建工作夹  ⇧⌘N") { model.folderForm(.new) }
        case .archive, .gallery:
            ToolButton("magnifyingglass", "搜索资料") { model.beginSearch() }
        case .search:
            Picker("搜索范围", selection: Binding(get: { model.search.scope }, set: model.setSearchScope)) {
                Text("全部").tag(SearchScope.all)
                Text(model.current.isInbox ? "暂存区" : "当前工作夹").tag(SearchScope.currentFolder)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("搜索全部工作夹或仅搜索「\(model.current.name)」")
        case .timeline: Pill("追加", "plus", style: .quiet, height: 30) { model.startEdit(.addEntry) }
        case .preview(let id):
            if let card = model.state.cards[id] {
                ToolButton("pencil", "编辑") { model.startEdit(.editCard, for: id) }
                MenuGlyph { CardCommands(model: model, cards: [card]) }
            }
        case .trash:
            Pill("清空", style: .destructive, height: 30) { model.askRemoval(.emptyTrash) }.disabled(
                model.state.trash.isEmpty)
        case .draft:
            if let d = model.editor, model.state.drafts[d.key] != nil {
                Label("草稿", systemImage: "checkmark").layerText(12, .regular, Ink.secondary)
                ToolButton("trash", "丢弃草稿") {
                    if model.host?.confirm("丢弃这份草稿？", detail: "已提交的内容会保留。丢弃的草稿无法恢复。", action: "丢弃草稿") == true {
                        model.discardEditor()
                    }
                }
            }
        case .checklist: Pill("完成", style: .quiet, height: 30) { model.back() }
        case .guide: ToolButton("gearshape", "打开设置") { model.host?.showSettings() }
        default: EmptyView()
        }
    }
    @ViewBuilder var content: some View {
        switch page {
        case .folders, .archive, .move: FolderPage(model: model, page: page)
        case .gallery: Gallery(model: model)
        case .folderForm(let operation): FolderNamePage(model: model, operation: operation)
        case .search: SearchPage(model: model)
        case .draft: EditorPage(model: model)
        case .timeline: Timeline(model: model)
        case .organize: InboxOrganizer(model: model)
        case .linked(let id): LinkedCards(model: model, entryID: id)
        case .references(let id): ReferencingEntries(model: model, cardID: id)
        case .preview: EmptyView()  // Hosted by QuickView in a separate panel.
        case .checklist: ChecklistPage(model: model)
        case .trash: TrashPage(model: model)
        case .confirmRemoval: RemovalPage(model: model)
        case .reading(let action): LocalReadingPage(model: model, action: action)
        case .guide: GuidePage(model: model)
        case .report: ReportPage(model: model)
        }
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).layerText(12, .medium, Ink.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(
            .leading, 4)
    }
}

struct RowAction: View {
    let symbol: String, label: String
    var danger = false
    var detail: String?
    let action: () -> Void
    init(_ icon: String, _ name: String, danger: Bool = false, detail: String? = nil, action: @escaping () -> Void) {
        symbol = icon
        label = name
        self.danger = danger
        self.detail = detail
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 21)
                Text(label).font(.system(size: 14))
                Spacer(minLength: 4)
                if let detail { Text(detail).layerText(12, .regular, Ink.secondary) }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.secondary)
            }.padding(.horizontal, 12).frame(minHeight: 40)
        }.buttonStyle(ButtonInk(style: danger ? .destructive : .icon))
    }
}

struct FolderCover: View {
    let card: Card?
    let paths: LibraryPaths
    var big = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: big ? 14 : 7).fill(Ink.paper)
            if let file = card?.image {
                Photo(file: file, paths: paths).clipShape(RoundedRectangle(cornerRadius: big ? 10 : 6)).padding(big ? 5 : 0)
            } else if let card {
                if big && card.kind.isText {
                    ZStack(alignment: .topLeading) {
                        Ink.wheat
                        Text(card.body).layerText(16, .medium, Ink.wheatText).lineLimit(4).lineSpacing(4).padding(15)
                    }.clipShape(RoundedRectangle(cornerRadius: 10)).padding(5)
                } else {
                    FileBadge(kind: card.kind, size: big ? 56 : 33)
                }
            } else {
                Image(systemName: "folder").font(.system(size: big ? 34 : 20, weight: .medium)).foregroundStyle(Ink.accent)
            }
        }
    }
}

struct FolderPage: View {
    @ObservedObject var model: Workspace
    let page: Page
    @State private var filter = ""
    var choices: [Folder] {
        var list = page == .archive ? model.state.collections(archived: true) : model.orderedFolders
        if page != .archive, let inbox = model.state.folders[Folder.inboxID] { list.insert(inbox, at: 0) }
        if page == .move { list.removeAll { $0.id == model.currentID } }
        if !filter.stripped.isEmpty { list = list.filter { $0.name.normalizedSearch.contains(filter.normalizedSearch) } }
        return list
    }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if page == .move {
                    Text("将所选 \(model.chosen.count) 项移至").layerText(13, .medium, Ink.secondary).frame(
                        maxWidth: .infinity, alignment: .leading)
                    RowAction("folder.badge.plus", "存为新工作夹…") {
                        model.formName = model.state.suggestedName()
                        model.push(.folderForm(.save))
                    }.paper()
                }
                if model.state.folders.count > 7 {
                    TextField("筛选工作夹名称", text: $filter).textFieldStyle(.plain).padding(11).paper(radius: 10)
                }
                ForEach(choices) { folder in row(folder) }
                if choices.isEmpty && page != .move {
                    SimpleEmpty(
                        symbol: page == .archive ? "archivebox" : "folder", title: "暂无工作夹",
                        detail: filter.isEmpty ? "保存一组资料后，可以在这里继续。" : "换个名称试试。")
                }
                if page == .folders {
                    SectionLabel(model.current.name).padding(.top, 6)
                    VStack(spacing: 0) {
                        RowAction("clock.arrow.circlepath", "续记", detail: "⌘R") { model.push(.timeline) }
                        if !model.items.isEmpty {
                            RowAction("folder.badge.plus", "存为工作夹…", detail: "⌘S") { model.folderForm(.save) }
                        }
                        if !model.current.isInbox {
                            RowAction("pencil", "工作夹改名…") { model.folderForm(.rename) }
                            RowAction("archivebox", model.current.archived ? "取消归档" : "归档工作夹") {
                                model.archive(model.currentID, !model.current.archived)
                            }
                            RowAction("trash", "移除工作夹…", danger: true) { model.askRemoval(.folder(model.currentID)) }
                        }
                    }.padding(3).paper()
                    SectionLabel("资料库").padding(.top, 6)
                    VStack(spacing: 0) {
                        RowAction("archivebox", "已归档", detail: String(model.state.collections(archived: true).count)) {
                            model.push(.archive)
                        }
                        RowAction("trash", "最近删除", detail: String(model.state.trash.count)) { model.push(.trash) }
                        if model.report != nil { RowAction("exclamationmark.circle", "上次投放详情") { model.push(.report) } }
                        RowAction("questionmark.circle", "使用帮助") { model.push(.guide) }
                        RowAction("gearshape", "设置…", detail: "⌘,") { model.host?.showSettings() }
                    }.padding(3).paper()
                }
            }.padding(16)
        }
    }
    func choose(_ folder: Folder) {
        if page == .move {
            model.move(to: folder)
        } else if folder.id == model.currentID {
            model.clearPages()
        } else {
            model.open(folder.id)
        }
    }
    func row(_ folder: Folder) -> some View {
        let active = model.currentID == folder.id, count = model.state.list(folder.id).count
        let text = model.state.notes(folder.id).first?.body
        return HStack(spacing: 3) {
            Button {
                choose(folder)
            } label: {
                HStack(spacing: 11) {
                    if folder.isInbox {
                        LayerMark(size: 34).frame(width: 46, height: 36)
                    } else {
                        FolderCover(card: model.state.cover(folder.id), paths: model.paths).frame(width: 46, height: 36)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(folder.name).layerText(14, .semibold).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            Text("\(count) 项").fixedSize()
                            Text("·")
                            Text(text ?? (folder.isInbox ? "默认投放位置" : folder.modified.relativeLabel)).lineLimit(1)
                        }.layerText(12, .regular, Ink.secondary)
                    }
                    Spacer(minLength: 1)
                    if active {
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(
                            Ink.accent)
                    }
                }.padding(.horizontal, 11).padding(.vertical, 12)
            }.buttonStyle(ButtonInk())
            if !folder.isInbox && !folder.archived {
                let pinned = model.history.pinned.contains(folder.id)
                ToolButton(pinned ? "pin.fill" : "pin", pinned ? "取消置顶" : "置顶工作夹", side: 28, point: 13, active: pinned) {
                    model.history.togglePin(folder)
                }.padding(.trailing, 7)
            }
            if page == .archive {
                ToolButton("arrow.uturn.backward", "取消归档") { model.archive(folder.id, false) }.padding(.trailing, 6)
            }
        }.paper(active).help(folder.name)
    }

}

struct FolderNamePage: View {
    @ObservedObject var model: Workspace
    let operation: FolderOperation
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SectionLabel("工作夹名称")
                    TextField("输入名称", text: $model.formName).textFieldStyle(.plain)
                        .layerText(16, .medium).padding(13).paper(focused, radius: 11).focused($focused)
                        .onChange(of: model.formName) { _, _ in model.formError = nil }
                    if operation == .save {
                        let selected = model.chosen.compactMap { model.state.cards[$0] }
                        let all = model.chosen.count == model.items.count && model.selection.isEmpty
                        Text(all ? "保存全部 \(selected.count) 项" : "保存所选 \(selected.count) 项").layerText(15, .semibold)
                            .padding(.top, 6)
                        SummaryStrip(cards: selected, paths: model.paths)
                        Text("资料会从「\(model.current.name)」移入新工作夹，原件与布局保持不变。")
                            .lineSpacing(4).layerText(13, .regular, Ink.secondary).fixedSize(
                                horizontal: false, vertical: true)
                    }
                }.padding(18)
            }
            HStack {
                Pill("取消", fill: true) { model.back() }
                Pill(operation == .new ? "新建" : "保存", style: .accent, fill: true) { model.submitFolder(operation) }
                    .disabled(model.formName.stripped.isEmpty)
            }.padding(16)
        }.task {
            await Task.yield()
            guard !Task.isCancelled, model.page == .folderForm(operation), model.surface != .hidden else { return }
            focused = true
        }
    }
}

struct SummaryStrip: View {
    let cards: [Card]
    let paths: LibraryPaths
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ForEach(cards.prefix(5)) { card in
                    FolderCover(card: card, paths: paths).frame(width: 40, height: 38)
                }
                if cards.count > 5 { Text("+\(cards.count-5)").layerText(12, .medium, Ink.secondary) }
                Spacer(minLength: 0)
            }
            Text(
                Kind.allCases.compactMap { kind -> String? in
                    let n = cards.filter { $0.kind == kind }.count
                    return n == 0 ? nil : "\(kind.label) \(n)"
                }.joined(separator: "   ·   ")
            ).layerText(12, .regular, Ink.secondary)
        }.padding(14).paper()
    }
}
