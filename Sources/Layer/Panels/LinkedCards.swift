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
    private struct Inspection: Equatable {
        let links: LinkedTakeout
        let paths: LibraryPaths
        let retry: Int
    }
    private struct Request: Equatable {
        let links: LinkedTakeout
        let selection: Set<UUID>
        let checks: [UUID: Bool]
    }
    @State private var verified: LinkedTakeout?
    @State private var checks: [UUID: Bool] = [:]
    @State private var selection = Set<UUID>()
    @State private var retry = 0
    @State private var request: Request?
    private var confirming: Bool { request != nil }

    var body: some View {
        if let links = LinkedTakeout(entryID, in: model.state), let entry = model.state.entries[entryID] {
            let sequence = links.rows.compactMap { $0.card?.id }
            let available = verified == links ? links.available(checks) : []
            let pending =
                verified != links || links.rows.contains { $0.card?.kind.isAttachment == true && checks[$0.id] == nil }
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(entry.body).layerText(15, .medium).lineSpacing(4).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Text(entry.created.exact).layerText(12, .regular, Ink.secondary)
                            Spacer(minLength: 2)
                            if let first = sequence.first {
                                Pill("逐项查看", "eye", style: .quiet, height: 28) { model.look(first, in: sequence) }
                            }
                        }
                        LazyVGrid(
                            columns: Array(
                                repeating: .init(.flexible(minimum: 80), spacing: 12),
                                count: min(max(1, links.rows.count), 2)),
                            alignment: .leading, spacing: 12
                        ) {
                            ForEach(links.rows) { row in
                                if let card = row.card {
                                    tile(card, row: row, sequence: sequence, enabled: available.contains(row.id))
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
                Divider()
                controls(links, pending: pending)
            }
            .onChange(of: pending ? nil : sequence.filter(selection.contains)) { _, ids in
                guard model.underlyingPage == .linked(entryID), let ids, ids != model.chosen else { return }
                model.chosen = ids
            }
            .task(id: Inspection(links: links, paths: model.paths, retry: retry)) {
                await inspect(links)
            }
            .task(id: request) {
                guard let sent = request else { return }
                let lost = await model.takeLinkedCards(sent.links, selection: sent.selection, checks: sent.checks)
                guard !Task.isCancelled else { return }
                if sent.links == verified {
                    for id in lost { checks[id] = false }
                    selection.subtract(lost)
                }
                request = nil
            }
        } else {
            SimpleEmpty(symbol: "trash", title: "续记已移除", detail: "还原后可再次查看关联资料。")
        }
    }

    private func inspect(_ links: LinkedTakeout) async {
        let previousSelection = selection
        var candidates = Set(model.chosen)
        if let previous = verified {
            let old = Dictionary(uniqueKeysWithValues: previous.rows.map { ($0.id, $0) })
            candidates = selection.intersection(links.rows.filter { old[$0.id] == $0 }.map(\.id))
            if candidates != selection { model.inform("所选资料已变化，请重新核对勾选。", error: true) }
        }
        verified = links
        checks = [:]
        selection = candidates.intersection(links.available(checks))
        let paths = model.paths
        for row in links.rows {
            guard let card = row.card, card.kind.isAttachment else { continue }
            let online = await LinkedTakeout.check(card, paths: paths)
            guard !Task.isCancelled, model.paths == paths, verified == links else { return }
            checks[row.id] = online
            if online && candidates.contains(row.id) {
                selection.insert(row.id)
            } else if !online && previousSelection.contains(row.id) {
                model.inform("「\(card.title)」已离线，请重新核对勾选。", error: true)
            }
        }
    }

    private func controls(_ links: LinkedTakeout, pending: Bool) -> some View {
        let offline = checks.values.filter { !$0 }.count
        let removed = links.rows.filter { $0.card == nil }.count
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text("已选 \(selection.count) / \(links.rows.count)").layerText(14, .semibold).monospacedDigit()
                if pending {
                    Text("正在检查附件…").layerText(12, .regular, Ink.secondary)
                } else if offline + removed > 0 {
                    Text(
                        [offline > 0 ? "\(offline) 项离线" : nil, removed > 0 ? "\(removed) 项已移除" : nil]
                            .compactMap { $0 }.joined(separator: " · ")
                    ).layerText(11, .regular, Ink.secondary)
                }
            }
            Spacer(minLength: 0)
            if offline > 0 {
                ToolButton("arrow.clockwise", "重新检查附件，恢复后请手动勾选", side: 28, point: 13) {
                    retry += 1
                }.disabled(pending || confirming)
            }
            Pill(confirming ? "正在核对…" : "放入托盘 \(selection.count) 项", style: .accent, height: 32) {
                request = Request(links: links, selection: selection, checks: checks)
            }.disabled(selection.isEmpty || pending || confirming)
                .help("只放入勾选的资料，不包含续记正文和备注")
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func tile(_ card: Card, row: LinkedTakeout.Row, sequence: [UUID], enabled: Bool) -> some View {
        let marked = selection.contains(card.id)
        let offline = checks[card.id] == false
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                model.look(card.id, in: sequence)
            } label: {
                Group {
                    if let image = card.image {
                        Photo(file: image, paths: model.paths, fit: true)
                    } else if card.kind == .file {
                        FileThumbnail(card: card, missing: offline)
                    } else {
                        Text(card.body).layerText(14, .regular, Ink.wheatText).lineSpacing(4).padding(11)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Ink.wheat)
                    }
                }.frame(height: model.surface == .board ? 260 : 124).clipShape(RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).help("快速查看「\(card.title)」").accessibilityLabel("快速查看「\(card.title)」")
            Toggle(
                isOn: Binding(
                    get: { marked },
                    set: { checked in
                        if checked { selection.insert(card.id) } else { selection.remove(card.id) }
                    })
            ) {
                Text(card.title).layerText(13, .semibold).lineLimit(1).truncationMode(.middle)
            }.toggleStyle(.checkbox).disabled(!enabled || confirming).accessibilityLabel("取用「\(card.title)」")
            if row.moved || row.archived, let folder = model.state.folder(card.folderID) {
                Text((row.archived ? "已归档" : "已移至") + "「\(folder.name)」")
                    .layerText(11, .medium, Ink.secondary).lineLimit(1).help(folder.name)
            }
            if offline {
                Text(card.kind == .file ? "原件离线" : "图片副本不可用").layerText(11, .medium, Ink.warning)
            } else if card.kind.isAttachment && !enabled {
                Text("检查中…").layerText(11, .regular, Ink.secondary)
            } else if !row.moved && !row.archived {
                Text(card.kind.label).layerText(11, .regular, Ink.secondary)
            }
        }.padding(8).workflowRow(model, id: card.id, selected: marked)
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
