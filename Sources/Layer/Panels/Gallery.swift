import LayerCore
import SwiftUI

enum GalleryRange: String, CaseIterable {
    case all = "不限日期"
    case week = "近 7 天"
    case month = "近 30 天"
    case quarter = "近 90 天"

    var start: Date? {
        let days: Int
        switch self {
        case .all: return nil
        case .week: days = 7
        case .month: days = 30
        case .quarter: days = 90
        }
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: Date()))
    }
}

struct Gallery: View {
    @ObservedObject var model: Workspace
    var fullWindow = false
    @State private var name = ""
    @State private var period = GalleryRange.all
    @State private var category = SearchFilter.all
    @State private var archived = false
    @FocusState private var focused: Bool

    private var filtered: Bool { category != .all || period != .all || archived }
    private var criteria: String {
        [
            category == .all ? nil : "含" + category.rawValue,
            period == .all ? nil : period.rawValue + "有更改",
            archived ? "含归档" : nil
        ].compactMap { $0 }.joined(separator: "  ·  ")
    }
    private func clearCriteria() {
        category = .all
        period = .all
        archived = false
    }
    private var filterMenu: some View {
        MenuGlyph(filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle", "筛选资料类型与修改日期")
        {
            Picker("包含资料", selection: $category) {
                ForEach(SearchFilter.allCases.filter { $0 != .folder }) { value in
                    Text(value == .all ? "全部类型" : value.rawValue).tag(value)
                }
            }.pickerStyle(.inline)
            Divider()
            Picker("修改日期", selection: $period) {
                ForEach(GalleryRange.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }.pickerStyle(.inline)
            Divider()
            Toggle("包括已归档", isOn: $archived)
            Button("清除筛选") { clearCriteria() }.disabled(!filtered)
        }
    }
    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Ink.secondary)
            TextField("按工作夹名称筛选", text: $name)
                .textFieldStyle(.plain).layerText(13).focused($focused)
                .accessibilityLabel("筛选工作夹名称")
            if !name.isEmpty {
                ToolButton("xmark.circle.fill", "清除名称", side: 28, point: 13) {
                    name = ""
                    focused = true
                }
            }
        }.padding(.leading, 13).padding(.trailing, 6)
            .frame(maxWidth: fullWindow ? 245 : .infinity, minHeight: 36)
            .background(Capsule().fill(fullWindow ? Ink.weak : Ink.paper))
            .overlay(Capsule().strokeBorder(focused ? Ink.accent : .clear, lineWidth: 2))
    }
    @ViewBuilder private var header: some View {
        if fullWindow {
            HStack(spacing: 9) {
                Color.clear.frame(width: 65)
                Divider().frame(height: 20)
                ToolButton("chevron.left", "返回  Esc", point: 14) { model.back() }
                LayerMark(size: 25)
                Text("全部工作夹").layerText(17, .semibold).fixedSize()
                Spacer(minLength: 6)
                search
                filterMenu
                MenuGlyph {
                    Button("搜索全部资料…") { model.beginSearch() }.keyboardShortcut("f")
                    Button("新建工作夹…") { model.folderForm(.new) }
                    Button("已归档") { model.push(.archive) }
                    Button("最近删除") { model.push(.trash) }
                }
            }.padding(.leading, 10).padding(.trailing, 16)
                .frame(height: 64).background(WindowMover()).background(Ink.tool)
                .overlay(alignment: .bottom) { Divider() }
            if let notice = model.notice, model.page == .gallery {
                NoticeBar(model: model, notice: notice).frame(maxWidth: 450).padding(.top, 14)
            }
        } else {
            HStack(spacing: 8) {
                search
                filterMenu
            }.padding(.horizontal, 16).padding(.top, 14)
        }
    }
    var body: some View {
        let results = model.state.overview(
            matching: name, containing: category, modifiedSince: period.start, includingArchived: archived)
        VStack(spacing: 0) {
            header
            if filtered {
                HStack {
                    Text(criteria).layerText(12, .medium, Ink.secondary).lineLimit(2)
                    Spacer()
                    Pill("清除", style: .quiet, height: 28) { clearCriteria() }
                }.padding(.horizontal, fullWindow ? 46 : 16).padding(.top, 10)
            }
            ScrollView {
                if results.isEmpty {
                    VStack(spacing: 8) {
                        if !filtered && name.stripped.isEmpty {
                            SimpleEmpty(symbol: "folder", title: "还没有工作夹", detail: "存下手边的资料，之后可从这里继续。")
                            Pill("新建工作夹", "folder.badge.plus") { model.folderForm(.new) }
                        } else {
                            SimpleEmpty(symbol: "folder", title: "没有符合条件的工作夹", detail: "试试简短的名称，或放宽筛选条件。")
                            Pill("显示全部", style: .quiet) {
                                clearCriteria()
                                name = ""
                            }
                        }
                    }.padding(.top, fullWindow ? 65 : 12)
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(
                                .adaptive(minimum: fullWindow ? 240 : 202, maximum: 356), spacing: fullWindow ? 26 : 18,
                                alignment: .top)
                        ], spacing: 32
                    ) {
                        ForEach(results) { item in
                            GalleryItem(
                                summary: item, paths: model.paths, active: item.id == model.currentID,
                                scale: model.preferences.textScale
                            ) {
                                if item.id == model.currentID { model.clearPages() } else { model.open(item.id) }
                            }
                        }
                    }
                    .padding(.horizontal, fullWindow ? 44 : 16)
                    .padding(.top, fullWindow ? 48 : 28).padding(.bottom, 26)
                }
            }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(fullWindow ? Ink.canvas : .clear)
    }
}

private struct GalleryItem: View {
    let summary: FolderOverview
    let paths: LibraryPaths
    let active: Bool
    let scale: Double
    let action: () -> Void
    @State private var hovering = false
    private var folder: Folder { summary.folder }
    private var cover: some View {
        ZStack {
            if summary.count > 2 {
                RoundedRectangle(cornerRadius: 11)
                    .fill(Ink.paper)
                    .overlay {
                        VStack(spacing: 10) {
                            ForEach(0..<7, id: \.self) { _ in Capsule().fill(Ink.edge.opacity(0.65)).frame(height: 8) }
                        }.padding(8)
                    }
                    .rotationEffect(.degrees(Motion.reduced ? 0 : 6)).offset(x: 9, y: -4)
                    .shadow(color: .black.opacity(0.14), radius: 5, y: 3)
            }
            if summary.count > 1 {
                RoundedRectangle(cornerRadius: 11).fill(Ink.wheat)
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Ink.paper, lineWidth: 5))
                    .rotationEffect(.degrees(Motion.reduced ? 0 : -7)).offset(x: -8, y: -7)
                    .shadow(color: .black.opacity(0.11), radius: 6, y: 4)
            }
            FolderCover(card: summary.cover, paths: paths, big: true)
                .paper(radius: 13)
                .shadow(color: .black.opacity(hovering ? 0.14 : 0.09), radius: hovering ? 11 : 7, y: hovering ? 7 : 4)
                .overlay {
                    if active {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Ink.accent, lineWidth: 2).padding(-4)
                    }
                }
        }.aspectRatio(1.6, contentMode: .fit)
    }
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                cover.padding(.bottom, 14)
                HStack(spacing: 6) {
                    Text(folder.name).layerText(17 * scale, .semibold).lineLimit(scale > 1 ? 2 : 1).truncationMode(.middle)
                    if folder.archived {
                        Image(systemName: "archivebox").foregroundStyle(Ink.secondary).accessibilityLabel("已归档")
                    }
                }
                if let latest = summary.latest {
                    Text(String(latest.body.prefix(180))).layerText(14 * scale).lineLimit(scale > 1 ? 3 : 2)
                        .multilineTextAlignment(.leading)
                }
                Text("\(folder.modified.relativeLabel)   ·   \(summary.count) 项").layerText(
                    12 * scale, .regular, Ink.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(folder.name)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
