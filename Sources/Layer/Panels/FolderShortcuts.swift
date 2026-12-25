import LayerCore
import SwiftUI

struct ResumeProject: View {
    @ObservedObject var model: Workspace
    let folder: Folder
    var board = false
    var body: some View {
        let note = model.state.notes(folder.id).first?.body
        let count = model.state.list(folder.id).count
        let detail = "\(count) 项 · " + (note ?? folder.modified.relativeLabel + "更新")
        Button {
            model.resumeWork()
        } label: {
            HStack(spacing: 9) {
                if board {
                    Image(systemName: "arrow.uturn.forward.circle.fill").font(.system(size: 14))
                    Text("继续上次 · " + folder.name).font(.system(size: 13, weight: .medium))
                        .lineLimit(1).truncationMode(.tail)
                } else {
                    FolderCover(card: model.state.cover(folder.id), paths: model.paths)
                        .frame(width: 41, height: 37)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("继续上次 · " + folder.name).layerText(13, .semibold).lineLimit(1)
                        Text(detail).layerText(12, .regular, Ink.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Ink.accent)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("继续上次的工作，\(folder.name)，\(detail)")
            .help("继续「\(folder.name)」\n" + detail)
    }
}

struct MoveShortcut: View {
    @ObservedObject var model: Workspace
    let cards: [Card]
    var body: some View {
        Menu {
            let folders = model.orderedFolders.filter { $0.id != model.currentID }
            if !model.current.isInbox, let inbox = model.state.folder(Folder.inboxID) {
                Button("暂存区") { model.move(cards, directlyTo: inbox) }
            }
            ForEach(folders.prefix(6)) { folder in
                Button {
                    model.move(cards, directlyTo: folder)
                } label: {
                    Label(folder.name, systemImage: model.history.pinned.contains(folder.id) ? "pin.fill" : "folder")
                }
            }
            Divider()
            Button("全部工作夹…") { model.moveForm(cards) }
            Button("新建工作夹…") { model.saveAsFolder(cards) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                Text("移到").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 10))
            }.font(.system(size: 13, weight: .medium)).frame(height: 32)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(cards.isEmpty)
            .accessibilityLabel("移到已有工作夹").help("将所选 \(cards.count) 项移到工作夹")
    }
}

struct InboxOrganizer: View {
    @ObservedObject var model: Workspace
    var body: some View {
        let sections = InboxSections(model.items, filter: model.inboxFilter)
        let visible = sections.visible
        let groups = sections.groups
        let selected = model.items.filter { model.organizingIDs.contains($0.id) }
        VStack(spacing: 10) {
            HStack {
                TypeFilter(
                    label: "资料类型", selected: $model.inboxFilter,
                    options: [(nil, "全部类型")] + Kind.allCases.map { (Optional($0), $0.label) })
                Spacer(minLength: 0)
                Text("已选 \(selected.count) 项").layerText(12, .medium, Ink.secondary)
                Pill("清除", style: .quiet, height: 28) { model.organizingIDs.removeAll() }.disabled(selected.isEmpty)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if visible.isEmpty {
                        SimpleEmpty(symbol: "tray", title: "暂无这类资料", detail: "换一种类型试试。")
                    }
                    ForEach(InboxPeriod.allCases, id: \.self) { period in
                        if let section = groups[period] {
                            HStack {
                                Text("\(period.rawValue) · \(section.count)").layerText(13, .semibold, Ink.secondary)
                                Spacer()
                                let all = section.allSatisfy { model.organizingIDs.contains($0.id) }
                                Pill(all ? "取消本组" : "选中本组", style: .quiet, height: 28) {
                                    if all {
                                        model.organizingIDs.subtract(section.map(\.id))
                                    } else {
                                        model.organizingIDs.formUnion(section.map(\.id))
                                    }
                                }
                            }.padding(.top, 5)
                            ForEach(section) { card in row(card) }
                        }
                    }
                }.padding(.vertical, 4)
            }
            if model.inboxFilter != nil && selected.count > visible.filter({ model.organizingIDs.contains($0.id) }).count {
                Text("已选项包含其他类型，移动时会一并处理。").layerText(12, .regular, Ink.secondary)
            }
            HStack {
                MoveShortcut(model: model, cards: selected)
                Spacer()
                Pill("新建工作夹", "folder.badge.plus", style: .accent) { model.saveAsFolder(selected) }
                    .disabled(selected.isEmpty)
            }
        }.padding(16)
    }
    private func row(_ card: Card) -> some View {
        let selected = model.organizingIDs.contains(card.id)
        return HStack(spacing: 4) {
            Button {
                if selected { model.organizingIDs.remove(card.id) } else { model.organizingIDs.insert(card.id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Ink.accent : Ink.secondary)
                    FolderCover(card: card, paths: model.paths).frame(width: 38, height: 35)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.title).layerText(13, .medium).lineLimit(1).truncationMode(.middle)
                        Text("\(card.kind.label) · \(card.created.exact)").layerText(11, .regular, Ink.secondary).lineLimit(
                            1)
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, 9).padding(.leading, 10).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(selected ? "已选" : "未选")
            ToolButton("eye", "快速查看「\(card.title)」  空格", side: 29, point: 14) {
                model.previewWorkflow(card.id)
            }
        }.padding(.trailing, 7).workflowRow(model, id: card.id, selected: selected, radius: 13)
    }
}

/// Keep the system menu and its checkmarks, with the same translucent
/// control in search results and in the inbox.
struct TypeFilter<Value: Hashable>: View {
    let label: String
    @Binding var selected: Value
    let options: [(Value, String)]

    var body: some View {
        let name = options.first { $0.0 == selected }?.1 ?? label
        Menu {
            Picker(label, selection: $selected) {
                ForEach(options.indices, id: \.self) { index in
                    Text(options[index].1).tag(options[index].0)
                }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            Label(name, systemImage: "line.3.horizontal.decrease")
                .font(.system(size: 13, weight: .medium))
        }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
            .padding(.horizontal, 10).frame(height: 29)
            .paper(radius: 12)
            .accessibilityLabel(label).accessibilityValue(name)
    }
}
