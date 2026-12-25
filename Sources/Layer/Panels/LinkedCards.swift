import LayerCore
import SwiftUI

struct LinkEditor: View {
    @ObservedObject var model: Workspace
    @State private var picking = false
    @State private var query = ""
    var body: some View {
        let ids = model.editor?.cardIDs ?? []
        let attached = Set(ids)
        let more = model.selected.filter { !attached.contains($0.id) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("关联资料 · \(ids.count)").layerText(13, .semibold)
                Spacer(minLength: 2)
                if !more.isEmpty {
                    Pill("关联所选 \(more.count) 项", style: .quiet, height: 28) {
                        model.setLinks(ids + more.map(\.id))
                    }
                }
                ToolButton(
                    picking ? "checkmark" : "plus", picking ? "完成选择" : "选择工作夹中的资料",
                    side: 28, point: 14, active: picking
                ) {
                    picking.toggle()
                }
            }
            if picking {
                TextField("在当前工作夹筛选资料", text: $query).textFieldStyle(.plain).padding(8).paper(radius: 8)
                let matches = model.items.filter {
                    query.stripped.isEmpty || $0.title.normalizedSearch.contains(query.normalizedSearch)
                }
                if matches.isEmpty {
                    Text("没有可选资料").layerText(12, .regular, Ink.secondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(matches) { card in
                                let included = attached.contains(card.id)
                                Button {
                                    model.setLinks(included ? ids.filter { $0 != card.id } : ids + [card.id])
                                } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(included ? Ink.accent : Ink.secondary)
                                        FolderCover(card: card, paths: model.paths).frame(width: 34, height: 30)
                                        Text(card.title).layerText(13).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                    }.padding(4)
                                }.buttonStyle(ButtonInk()).accessibilityValue(included ? "已关联" : "未关联")
                            }
                        }
                    }.frame(height: 144)
                }
            }
            if !ids.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 7) {
                        ForEach(ids, id: \.self) { id in
                            let card = model.state.activeCard(id)
                            HStack(spacing: 6) {
                                FolderCover(card: card, paths: model.paths).frame(width: 35, height: 32)
                                Text(card?.title ?? "资料已移除").layerText(12, .medium).lineLimit(1)
                                    .truncationMode(.middle).frame(maxWidth: 112)
                                ToolButton("xmark", "解除关联 " + (card?.title ?? "已移除的资料"), side: 24, point: 11) {
                                    model.setLinks(ids.filter { $0 != id })
                                }
                            }.padding(5).paper(radius: 10).help(card?.title ?? "资料已移除")
                        }
                    }.padding(.bottom, 4)
                }.frame(height: 51)
            }
        }
    }
}

struct LinkedCards: View {
    @ObservedObject var model: Workspace
    let entryID: UUID
    var body: some View {
        if let entry = model.state.entries[entryID], entry.deletedAt == nil {
            let ids = entry.cardIDs ?? []
            let available = ids.filter { model.state.activeCard($0) != nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(entry.body).layerText(15, .medium).lineSpacing(4).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("\(entry.created.exact)  ·  \(ids.count) 项").layerText(12, .regular, Ink.secondary)
                        Spacer(minLength: 2)
                        if let first = available.first {
                            Pill("逐项查看", "eye", style: .quiet, height: 28) { model.look(first, in: available) }
                        }
                    }
                    LazyVGrid(
                        columns: Array(
                            repeating: .init(.flexible(minimum: 80), spacing: 12),
                            count: min(max(1, ids.count), 2)),
                        alignment: .leading, spacing: 12
                    ) {
                        ForEach(ids, id: \.self) { id in
                            if let card = model.state.activeCard(id) {
                                tile(card, originalFolder: entry.folderID, sequence: available)
                            } else {
                                VStack(spacing: 7) {
                                    Image(systemName: "trash")
                                    Text("资料已移除").font(.system(size: 13))
                                    Text("还原后可再次查看").font(.system(size: 11))
                                }.foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, minHeight: 145).paper()
                            }
                        }
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private func tile(_ card: Card, originalFolder: UUID, sequence: [UUID]) -> some View {
        Button {
            model.look(card.id, in: sequence)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Group {
                    if let image = card.image {
                        Photo(file: image, paths: model.paths, fit: true)
                    } else if card.kind == .file {
                        FileThumbnail(card: card, missing: model.offline.contains(card.id))
                    } else {
                        Text(card.body).layerText(14, .regular, Ink.wheatText).lineSpacing(4).padding(11)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Ink.wheat)
                    }
                }.frame(height: model.surface == .board ? 296 : 130).clipShape(RoundedRectangle(cornerRadius: 8))
                Text(card.title).layerText(13, .semibold).lineLimit(1).truncationMode(.middle)
                if card.folderID != originalFolder, let folder = model.state.folder(card.folderID) {
                    Text("已移至「\(folder.name)」").layerText(11, .medium, Ink.secondary).lineLimit(1)
                } else {
                    Text(card.kind.label).layerText(11, .regular, Ink.secondary)
                }
            }.padding(8).workflowRow(model, id: card.id)
        }.buttonStyle(.plain).help("快速查看「\(card.title)」")
    }
}

struct ReferencingEntries: View {
    @ObservedObject var model: Workspace
    let cardID: UUID
    var body: some View {
        let notes = model.state.referencing(cardID)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let card = model.state.activeCard(cardID) {
                    HStack {
                        FolderCover(card: card, paths: model.paths).frame(width: 40, height: 36)
                        Text(card.title).layerText(14, .semibold).lineLimit(2)
                        Spacer()
                        Pill("写续记", "plus", style: .quiet, height: 30) { model.writeAbout([card]) }
                    }
                }
                if notes.isEmpty {
                    SimpleEmpty(symbol: "link", title: "还没有关联的续记", detail: "写下一句选择这份资料的理由。")
                }
                ForEach(notes) { entry in
                    Button {
                        model.viewLinks(entry.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text((model.state.folder(entry.folderID)?.name ?? "") + " · " + entry.created.exact)
                                .layerText(12, .medium, Ink.secondary).lineLimit(2)
                            Text(entry.body).layerText(14).lineSpacing(4).lineLimit(5)
                            Label("查看关联资料", systemImage: "link").layerText(12, .medium, Ink.accent)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .workflowRow(model, id: entry.id)
                    }.buttonStyle(.plain)
                }
            }.padding(16)
        }
    }
}
