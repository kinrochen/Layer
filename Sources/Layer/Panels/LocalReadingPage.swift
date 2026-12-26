import AppKit
import LayerCore
import PDFKit
import SwiftUI

enum ReadingAction: String, Hashable { case related = "找相关资料", summary = "摘录提要" }

extension Workspace {
    func read(_ cards: [Card], action: ReadingAction) {
        guard !cards.isEmpty else { return }
        readingIDs = cards.map(\.id)
        push(.reading(action))
    }
    func showNearby(_ item: Nearby) {
        guard state.folder(item.folderID) != nil else { return }
        let previous = Location(id: currentID, view: position)
        let action = page, sourceIDs = readingIDs
        open(item.folderID, as: surface)
        guard currentID == item.folderID else { return }
        if item.isEntry {
            foundEntry = item.id
            push(.timeline)
        } else {
            select(item.id)
            reveal(item.id)
        }
        if let action { readingAnchor = (previous, action, sourceIDs) }
        inform("已打开「\(current.name)」", action: .backToReading)
    }
    func returnToReading() {
        guard let (place, page, sourceIDs) = readingAnchor else { return }
        guard state.folder(place.id) != nil else {
            readingAnchor = nil
            inform("原工作夹已移除")
            return
        }
        open(place.id, restoring: place.view)
        guard currentID == place.id else { return }
        if case .reading = page {
            readingIDs = sourceIDs
            push(page)
        }
        readingAnchor = nil
    }
    func bringNearby(_ item: Nearby) {
        guard item.folderID != currentID, !item.isEntry else { return }
        do {
            try library.move([item.id], from: item.folderID, to: currentID)
            clearPages()
            refresh()
            if surface == .board { ensureBoard() }
            select(item.id)
            reveal(item.id)
            inform("已移入「\(current.name)」", action: .undo)
        } catch { warn(error) }
    }
}

private enum ReadingSource {
    static func excerpt(_ card: Card) -> String? {
        guard card.kind == .file, let lease = References.resolve(card.original) else { return nil }
        defer { withExtendedLifetime(lease) {} }
        if card.documentKind.readable { return try? DocumentText(url: lease.url, limit: 48000).contents }
        if card.documentKind == .pdf, let document = PDFDocument(url: lease.url), !document.isLocked {
            var text = ""
            for page in 0..<min(12, document.pageCount) where text.count < 16000 && !Task.isCancelled {
                text += String((document.page(at: page)?.string ?? "").prefix(6000)) + "\n"
            }
            return text.stripped
        }
        return nil
    }
}

struct LocalReadingPage: View {
    @ObservedObject var model: Workspace
    let action: ReadingAction
    @State private var includeArchive = false
    @State private var matches = [Nearby]()
    @State private var lines = [Passage]()
    @State private var busy = true
    @State private var readDocuments = false
    private struct Query: Equatable {
        let enabled: Bool
        let ids: [UUID]
        let excluded: Set<UUID>?
        let ignored: Set<UUID>?
        let includeArchive: Bool
        let documents: Bool
        let revision: Int
    }
    private var enabled: Bool { model.preferences.discovery == true }
    private var query: Query {
        Query(
            enabled: enabled, ids: model.readingIDs, excluded: model.preferences.excludedFolders,
            ignored: model.preferences.ignoredMatches, includeArchive: includeArchive, documents: readDocuments,
            revision: model.revision)
    }
    private var cards: [Card] {
        model.readingIDs.compactMap { model.state.cards[$0] }.filter { $0.deletedAt == nil }
    }
    private var plain: String { lines.map(\.plainText).joined(separator: "\n\n") }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !enabled {
                intro
            } else {
                if action == .related {
                    Toggle("包括归档的工作夹", isOn: $includeArchive).toggleStyle(.checkbox).layerText(13)
                    Text("按共同文字、来源和相近构图查找。只在本机比较，最多显示三项。")
                        .layerText(12, .regular, Ink.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("摘录保留出处，不含备注。图片识字会单独标明，未提取正文的附件只列文件名。")
                        .layerText(13, .regular, Ink.secondary).fixedSize(horizontal: false, vertical: true)
                    if cards.contains(where: { $0.kind == .file && ($0.documentKind.readable || $0.documentKind == .pdf) })
                    {
                        Toggle("摘录所选文档的开头（PDF 最多 12 页）", isOn: $readDocuments).toggleStyle(.checkbox)
                            .layerText(13).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if busy {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if action == .related {
                    related
                } else {
                    summary
                }
            }
        }.padding(18).task(id: query) { await calculate() }
    }
    private var intro: some View {
        VStack(alignment: .center, spacing: 17) {
            Image(systemName: action == .related ? "rectangle.stack" : "text.quote")
                .font(.system(size: 35, weight: .light)).foregroundStyle(Ink.accent)
            Text(action.rawValue).layerText(21, .semibold)
            Text("开启本机整理工具后，点「找相关资料」可以在资料库中查找相近内容。点「摘录提要」只处理你的选择。")
                .lineSpacing(5).layerText(14).multilineTextAlignment(.leading)
            Text("不接入在线模型，不自动整理。随时可以在设置里关闭。")
                .lineSpacing(4).layerText(13, .regular, Ink.secondary)
            Pill("开启并继续", style: .accent) { model.preferences.discovery = true }
            Button("取消") { model.back() }.buttonStyle(.plain)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(16)
    }
    @ViewBuilder private var related: some View {
        if matches.isEmpty {
            VStack(spacing: 12) {
                SimpleEmpty(symbol: "folder", title: "暂时没有找到相关资料", detail: "可以换一项资料，或把已归档的工作夹也包含进来。")
                if !(model.preferences.excludedFolders ?? []).isEmpty || !(model.preferences.ignoredMatches ?? []).isEmpty {
                    Pill("管理排除的范围") { model.host?.showSettings(tab: 0) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(matches) { match in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 9) {
                                if let card = model.state.cards[match.id] {
                                    FolderCover(card: card, paths: model.paths).frame(width: 52, height: 46)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(match.isEntry ? "续记" : match.title).lineLimit(1).layerText(15, .semibold)
                                    Text((model.state.folder(match.folderID)?.name ?? "") + "  ·  " + match.date.exact)
                                        .layerText(12, .regular, Ink.secondary).lineLimit(2)
                                }
                                Spacer()
                                MenuGlyph {
                                    Button("忽略这条建议") {
                                        model.preferences.ignoredMatches = (model.preferences.ignoredMatches ?? []).union([
                                            match.id
                                        ])
                                    }
                                    Button("排除这个工作夹") {
                                        model.preferences.excludedFolders = (model.preferences.excludedFolders ?? []).union(
                                            [match.folderID])
                                    }
                                    if !match.isEntry && match.folderID != model.currentID {
                                        Divider()
                                        Button("移入「\(model.current.name)」") { model.bringNearby(match) }
                                    }
                                }
                            }
                            if !match.detail.isEmpty && (match.isEntry || match.detail != match.title) {
                                Text(match.detail).lineLimit(2).lineSpacing(3).layerText(14)
                            }
                            HStack {
                                Text(match.reason).layerText(12, .medium, Ink.accent).lineLimit(2)
                                Spacer()
                                if !match.isEntry {
                                    ToolButton("eye", "快速查看") {
                                        model.look(match.id, in: matches.filter { !$0.isEntry }.map(\.id))
                                    }
                                }
                                Pill("定位", style: .flat, height: 29) { model.showNearby(match) }
                            }
                        }.padding(13).paper()
                    }
                }.padding(3)
            }
        }
    }
    private var summary: some View {
        VStack(spacing: 12) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 15) {
                    ForEach(lines) { line in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                if let card = model.state.cards[line.id] {
                                    if card.kind == .file {
                                        FileThumbnail(card: card, compact: true).frame(width: 32, height: 36)
                                    } else if card.image != nil {
                                        FolderCover(card: card, paths: model.paths).frame(width: 45, height: 36)
                                    } else {
                                        Image(systemName: card.kind.symbol).foregroundStyle(Ink.secondary)
                                    }
                                    let type = card.kind == .file ? card.extensionLabel : card.kind.label
                                    let source =
                                        line.lines.first == line.source
                                        ? type + "   ·   " + card.created.exact : line.source
                                    Text(line.sourcePrefix + source).lineLimit(1).layerText(13, .semibold, Ink.secondary)
                                } else {
                                    Text(line.sourcePrefix + line.source).lineLimit(1).layerText(13, .semibold, Ink.secondary)
                                }
                                Spacer()
                                ToolButton("eye", "查看原文") { model.look(line.id, in: lines.map(\.id)) }
                            }
                            ForEach(Array(line.lines.enumerated()), id: \.offset) { _, text in
                                Text(text).lineSpacing(5).textSelection(.enabled).fixedSize(
                                    horizontal: false, vertical: true
                                )
                                .layerText(15)
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).paper()
                    }
                }.padding(3)
            }
            HStack {
                if lines.contains(where: \.reference) { Text("含附件或链接").layerText(12, .regular, Ink.secondary) }
                Spacer()
                Pill("复制提要", "doc.on.doc", style: .accent) {
                    do {
                        try Exchange.copyString(plain, to: .general)
                        model.inform("已复制提要")
                    } catch { model.warn(error) }
                }
            }.disabled(lines.isEmpty)
        }
    }
    private func calculate() async {
        guard enabled else { return }
        let state = model.state
        let chosen = cards, parameters = query, path = model.paths
        let recognized = model.preferences.imageText == true ? model.library.imageWords.text : [:]
        busy = true
        let task = Task.detached(priority: .userInitiated) { [action] () -> ([Nearby], [Passage]) in
            if action == .related {
                return (
                    LocalReading.find(
                        chosen, in: state, paths: path, recognized: recognized, excluding: parameters.excluded ?? [],
                        ignoring: parameters.ignored ?? [], includeArchive: parameters.includeArchive), []
                )
            }
            var included = recognized
            if parameters.documents {
                for c in chosen where !Task.isCancelled && c.kind == .file { included[c.id] = ReadingSource.excerpt(c) }
            }
            return ([], LocalReading.digest(chosen, text: included))
        }
        let output = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, parameters == query else { return }
        matches = output.0
        lines = output.1
        busy = false
    }
}

struct ReadingSettings: View {
    @ObservedObject var model: Workspace
    var body: some View {
        SettingSwitch(
            "本机整理工具", isOn: Binding(get: { model.preferences.discovery == true }, set: { model.preferences.discovery = $0 })
        )
        Text("可查找相关内容、比较相似图片或摘录原文。仅在你主动使用时运行。")
            .lineSpacing(3).layerText(12, .regular, Ink.secondary).fixedSize(horizontal: false, vertical: true)
        if !(model.preferences.excludedFolders ?? []).isEmpty || !(model.preferences.ignoredMatches ?? []).isEmpty {
            ForEach(
                model.state.folders.values.filter {
                    model.preferences.excludedFolders?.contains($0.id) == true && $0.deletedAt == nil
                }.sorted(by: { $0.name < $1.name })
            ) { room in
                HStack {
                    Text(room.name).lineLimit(1).layerText(13)
                    Spacer()
                    Button("取消排除") { model.preferences.excludedFolders?.remove(room.id) }
                }
            }
            Button("恢复全部已忽略的建议和工作夹") {
                model.preferences.ignoredMatches = nil
                model.preferences.excludedFolders = nil
            }
        }
    }
}
