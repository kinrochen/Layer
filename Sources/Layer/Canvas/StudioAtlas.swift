import AppKit
import LayerCore
import SwiftUI

struct StudioAtlas: View {
    @ObservedObject var model: Workspace
    @State private var name = ""
    @State private var archived = false
    @State private var period = GalleryRange.all
    @State private var category = SearchFilter.all
    @State private var result: [FolderOverview] = []
    @State private var shelves: [TimeShelf] = []
    @State private var months: [Date: [TimeShelf]] = [:]
    @ObservedObject var motion: StudioMotion
    let generation: UInt
    init(model: Workspace) {
        self.model = model
        self.motion = model.studioMotion
        self.generation = model.atlasGeneration
    }
    @State private var firstLoad = true
    @State private var working = false
    @FocusState private var typing: Bool
    private var level: Depth { model.depth }
    private var filtered: Bool {
        !name.isEmpty || category != .all || archived || period != .all || model.atlasPeriod != nil
    }
    struct Snapshot {
        let request: Request
        let rooms: [FolderOverview]
        let sections: [TimeShelf]
        let byYear: [Date: [TimeShelf]]
    }
    struct Request: Equatable {
        var root: URL
        var calendar: Calendar
        var cutoff: Date?
        var level: Depth
        var revision: Int
        var pins: [UUID]
        var name: String
        var archived: Bool
        var period: GalleryRange
        var category: SearchFilter
        var focus: Date?
    }
    private var request: Request {
        Request(
            root: model.paths.root, calendar: .current, cutoff: period.start,
            level: level, revision: model.revision, pins: model.history.pinned, name: name, archived: archived,
            period: period,
            category: category, focus: model.atlasPeriod)
    }
    private func reload() async {
        guard generation == model.atlasGeneration, level != .desk else { return }
        let options = request
        if let cached = model.lastAtlas, cached.request == options, !Task.isCancelled {
            show(cached)
            return
        }
        let state = model.state
        let filter = options.cutoff
        working = true
        let (rooms, sections, byYear) = await Task.detached(priority: .userInitiated) {
            var rooms = state.overview(
                matching: options.name, containing: options.category, modifiedSince: filter,
                includingArchived: options.archived, includingInbox: true)
            let calendar = options.calendar
            var sections = [TimeShelf]()
            if options.level != .folders || options.focus != nil {
                sections = state.timeline(rooms, byYear: options.level == .years, calendar: calendar)
            }
            if let focus = options.focus {
                if options.level == .months {
                    sections = sections.filter { calendar.isDate($0.start, equalTo: focus, toGranularity: .year) }
                } else if options.level == .folders {
                    rooms =
                        sections.first(where: { calendar.isDate($0.start, equalTo: focus, toGranularity: .month) })?.folders
                        ?? []
                }
            }
            if options.level == .folders && !options.pins.isEmpty {
                let order = Dictionary(uniqueKeysWithValues: options.pins.enumerated().map { ($1, $0) })
                rooms.sort { (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max) }
            }
            if let i = rooms.firstIndex(where: { $0.folder.isInbox }) {
                let room = rooms.remove(at: i)
                if room.count > 0 || room.latest != nil || rooms.isEmpty || !options.name.isEmpty {
                    rooms.insert(room, at: 0)
                }
            }
            var months: [Date: [TimeShelf]] = [:]
            if options.level == .years {
                let all = state.timeline(rooms, byYear: false, calendar: calendar)
                months = Dictionary(grouping: all) { calendar.dateInterval(of: .year, for: $0.start)?.start ?? $0.start }
            }
            return (rooms, sections, months)
        }.value
        guard !Task.isCancelled, generation == model.atlasGeneration, options == request else { return }
        let snapshot = Snapshot(request: options, rooms: rooms, sections: sections, byYear: byYear)
        if options.name.isEmpty { model.lastAtlas = snapshot }
        show(snapshot)
    }
    private func show(_ snapshot: Snapshot) {
        let rooms = snapshot.rooms, sections = snapshot.sections
        result = rooms
        shelves = sections
        months = snapshot.byYear
        working = false
        firstLoad = false
        motion.hoveredRoom = nil
        motion.hoveredPeriod = nil
        motion.hoveredCard = nil
        motion.roomIDs = rooms.map(\.id)
        motion.covers = Dictionary(uniqueKeysWithValues: rooms.compactMap { room in room.cover.map { (room.id, $0.id) } })
        motion.periods = sections
        if let current = motion.review {
            if let fresh = sections.first(where: { $0.start == current.id }), fresh.count > 0 {
                let changed = MonthReview(fresh)
                motion.review = changed
                if !changed.ordered.contains(where: { $0 == motion.reviewFocus }) {
                    motion.reviewFocus = changed.ordered.first
                }
            } else {
                model.closeMonth()
            }
        }
        if level == .folders {
            model.atlasFocus = rooms.contains(where: { $0.id == model.currentID }) ? model.currentID : rooms.first?.id
        } else if !sections.contains(where: { $0.start == motion.focusedPeriod }) {
            motion.focusedPeriod =
                sections.first(where: { $0.folders.contains(where: { $0.id == model.currentID }) })?.start
                ?? sections.first?.start
        }
    }
    private func reset() {
        name = ""
        category = .all
        period = .all
        archived = false
        model.studioMotion.trail.removeAll()
        model.atlasPeriod = nil
    }
    private var focusTitle: String? {
        guard let date = model.atlasPeriod else { return nil }
        return date.formatted(
            level == .months
                ? .dateTime.locale(Locale(identifier: "zh_CN")).year()
                : .dateTime.locale(Locale(identifier: "zh_CN")).year().month())
    }
    private var heading: some View {
        HStack(spacing: 12) {
            if let focusTitle {
                Button {
                    model.studioMotion.trail.removeAll()
                    model.atlasPeriod = nil
                } label: {
                    Label(focusTitle, systemImage: "xmark.circle.fill")
                }.buttonStyle(.plain).font(.system(size: 13, weight: .medium))
            } else if model.boardSize.width > 815 {
                Text(
                    level == .folders
                        ? "\(result.count) 个工作夹" : level == .months ? "\(shelves.count) 个月" : "\(shelves.count) 年"
                )
                .font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.93)).overWallpaper()
            }
            Spacer(minLength: 2)
            if working && !firstLoad { ProgressView().controlSize(.small) }
            if filtered {
                Button("清除筛选") { reset() }.buttonStyle(.plain).font(.system(size: 13, weight: .medium))
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
                ZStack(alignment: .leading) {
                    if name.isEmpty { Text("查找工作夹").foregroundStyle(.white.opacity(0.77)).allowsHitTesting(false) }
                    TextField("", text: $name).textFieldStyle(.plain).focused($typing).foregroundStyle(.white)
                        .accessibilityLabel("按工作夹名称筛选")
                }.font(.system(size: 13)).frame(width: 146)
                if !name.isEmpty { StudioControl("xmark.circle.fill", "清除", side: 22, size: 12) { name = "" } }
                Divider().frame(height: 16)
                MenuGlyph(
                    filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle", "按日期与类型筛选"
                ) {
                    Picker("包含资料", selection: $category) {
                        ForEach(SearchFilter.allCases.filter { $0 != .folder }) { item in
                            Text(item == .all ? "全部类型" : item.rawValue).tag(item)
                        }
                    }.pickerStyle(.inline)
                    Divider()
                    Picker("工作夹修改日期", selection: $period) {
                        ForEach(GalleryRange.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                    }.pickerStyle(.inline)
                    Toggle("包括已归档", isOn: $archived)
                    Divider()
                    Button("清除筛选") { reset() }.disabled(!filtered)
                }
            }.padding(.leading, 13).padding(.trailing, 5).padding(.vertical, 3).frosted(19, tint: 0.40)
        }.padding(.horizontal, model.boardSize.width > 800 ? 56 : 26).padding(.top, 6)
    }
    var body: some View {
        Group {
            if let review = motion.review, level == .months {
                ReviewDays(model: model, motion: motion, review: review)
                    .transition(Motion.reduced ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
            } else {
                overview
            }
        }
        .animation(Motion.ease(0.24), value: motion.review?.id)
        .task(id: request) { await reload() }
    }
    private var overview: some View {
        VStack(spacing: 4) {
            heading
            GeometryReader { proxy in
                ZStack {
                    if firstLoad {
                        ProgressView().controlSize(.small)
                    } else if level == .folders && !result.isEmpty {
                        rooms(proxy.size)
                            .transition(Motion.reduced ? .opacity : .scale(scale: 0.68).combined(with: .opacity))
                    } else if level != .folders && !shelves.isEmpty {
                        history(proxy.size).id(level)
                            .transition(Motion.reduced ? .opacity : .scale(scale: 1.16).combined(with: .opacity))
                    } else {
                        VStack(spacing: 14) {
                            Image(systemName: "folder").font(.system(size: 40, weight: .light)).overWallpaper()
                            Text(filtered ? "没有匹配的工作夹" : "这里会留下每个月的资料和续记").font(.title3).overWallpaper()
                            if filtered {
                                StudioAction("清除筛选", "xmark") { reset() }
                            } else {
                                StudioAction("回到工作台", "arrow.turn.up.left") { model.go(to: .desk) }
                            }
                        }
                    }
                }.frame(width: proxy.size.width, height: proxy.size.height)
                    .animation(Motion.ease(0.34), value: level)
            }
        }
    }
    private func rooms(_ size: CGSize) -> some View {
        let tight = size.height < 325
        let interval: CGFloat = tight ? 174 : size.width < 900 ? 233 : 315
        let capacity = max(1, Int((size.width - 48) / interval))
        let rows = max(1, Int(ceil(Double(result.count) / Double(capacity))))
        let count = max(1, Int(ceil(Double(result.count) / Double(rows))))
        let gap = tight ? 21 : min(84, max(36, size.width * 0.048))
        let maximum = tight ? min(197, max(125, (size.height - 72) / 0.72)) : 295
        let width = min(maximum, (size.width - 60 + gap) / CGFloat(count) - gap)
        let columns = Array(repeating: GridItem(.fixed(width), spacing: gap, alignment: .top), count: count)
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: columns, alignment: .center, spacing: 46) {
                    ForEach(result) { room in
                        AtlasRoom(
                            model: model, room: room, width: width, tight: tight,
                            focused: motion.keyboard && model.atlasFocus == room.id
                        ).id(room.id)
                    }
                }
                .padding(.vertical, tight ? 18 : 42)
                .frame(minHeight: size.height)
            }.scrollBounceBehavior(.basedOnSize)
                .onChange(of: count, initial: true) { _, n in motion.columns = n }
                .onChange(of: model.atlasFocus) { _, id in
                    if motion.keyboard, let id { withAnimation(Motion.ease()) { reader.scrollTo(id, anchor: .center) } }
                }
                .onAppear {
                    if let id = model.atlasFocus, result.count > count {
                        DispatchQueue.main.async { reader.scrollTo(id, anchor: .center) }
                    }
                }
        }
    }
    private func history(_ size: CGSize) -> some View {
        let width = min(1280, max(350, size.width - (size.width > 900 ? 144 : 48)))
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: level == .years ? 48 : 36) {
                    ForEach(shelves) { shelf in
                        let focus = motion.keyboard && shelf.start == motion.focusedPeriod
                        Group {
                            if level == .years {
                                YearAlbum(model: model, year: shelf, months: months[shelf.start] ?? [], width: width)
                            } else {
                                MonthSpread(model: model, shelf: shelf, width: width)
                            }
                        }.frame(width: width)
                            .padding(12)
                            .background(.white.opacity(focus ? 0.067 : 0), in: RoundedRectangle(cornerRadius: 24))
                            .overlay(
                                RoundedRectangle(cornerRadius: 24).strokeBorder(
                                    focus ? .white.opacity(0.5) : .clear, lineWidth: 1.1
                                )
                                .allowsHitTesting(false)
                            )
                            .id(shelf.start)
                            .onHover { inside in
                                if inside {
                                    motion.hoveredPeriod = shelf.start
                                    motion.keyboard = false
                                } else if motion.hoveredPeriod == shelf.start {
                                    motion.hoveredPeriod = nil
                                }
                            }
                    }
                }.padding(.vertical, 32).frame(minHeight: size.height)
            }.scrollBounceBehavior(.basedOnSize)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0), .init(color: .white, location: 0.042),
                            .init(color: .white, location: 0.92), .init(color: .clear, location: 1)
                        ],
                        startPoint: .top, endPoint: .bottom)
                }
                .onChange(of: motion.focusedPeriod, initial: true) { _, period in
                    guard let period else { return }
                    DispatchQueue.main.async {
                        if motion.keyboard {
                            withAnimation(Motion.ease()) { reader.scrollTo(period, anchor: .center) }
                        } else if model.atlasPeriod != nil {
                            reader.scrollTo(period, anchor: .center)
                        }
                    }
                }
        }
    }
}

struct AtlasRoom: View {
    @ObservedObject var model: Workspace
    let room: FolderOverview
    let width: CGFloat
    let tight: Bool
    let focused: Bool
    @State private var hover = false
    private var summary: String {
        if let note = room.latest { return note.body }
        if room.count == 0 { return "还没有资料" }
        return room.folder.modified.relativeLabel + "更新"
    }
    var body: some View {
        Button {
            model.enterStudio(room.id)
        } label: {
            VStack(spacing: 0) {
                FolderObject(
                    cover: room.cover, stack: room.stack, paths: model.paths,
                    tint: room.folder.isInbox ? Color(0x97ADCA) : room.folder.archived ? Color(0xA99C84) : Color(0x65B2EF),
                    open: hover || focused, count: room.count, active: model.currentID == room.id
                )
                .frame(width: width * 0.86, height: width * 0.72)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("StudioInterior")) }) { frame in
                    let motion = model.studioMotion
                    motion.roomFrames[room.id] = frame
                    if room.id == model.currentID && model.depth == .folders {
                        motion.anchor(room.id, viewport: model.boardSize)
                    }
                }
                .padding(.bottom, tight ? 12 : 22)
                HStack(spacing: 6) {
                    if room.folder.archived {
                        Image(systemName: "archivebox")
                    } else if model.history.pinned.contains(room.id) {
                        Image(systemName: "pin.fill")
                    }
                    Text(room.folder.name).font(.system(size: tight ? 15 : 19, weight: .semibold)).lineLimit(1)
                        .truncationMode(.middle)
                }.overWallpaper()
                if !tight {
                    Text(summary).font(.system(size: 14, weight: .regular)).lineLimit(2).multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .foregroundStyle(.white.opacity(0.9)).overWallpaper().padding(.top, 7)
                    if room.latest != nil {
                        Text(room.folder.modified.relativeLabel).font(.system(size: 12)).foregroundStyle(
                            .white.opacity(0.83)
                        ).overWallpaper().padding(.top, 7)
                    }
                }
            }.frame(width: width).contentShape(Rectangle()).shadow(color: .black.opacity(0.22), radius: 6, y: 2)
        }.buttonStyle(.plain)
            .overlay(
                RoundedRectangle(cornerRadius: 24).inset(by: -13).strokeBorder(focused ? .white : .clear, lineWidth: 2)
                    .allowsHitTesting(false)
            )
            .onHover { inside in
                hover = inside
                if inside {
                    model.studioMotion.hoveredRoom = room.id
                    model.studioMotion.keyboard = false
                } else if model.studioMotion.hoveredRoom == room.id {
                    model.studioMotion.hoveredRoom = nil
                }
            }
            .help("\(room.folder.name) · \(room.count) 项\n\(summary)")
            .accessibilityLabel("\(room.folder.name)，\(room.count) 项，\(summary)")
            .contextMenu {
                Button("打开工作夹") { model.enterStudio(room.id) }
                if let cover = room.cover {
                    Button("快速查看封面") { model.look(cover.id, in: model.state.list(room.id).map(\.id)) }
                }
                if !room.folder.isInbox {
                    if !room.folder.archived {
                        Button(model.history.pinned.contains(room.id) ? "取消置顶" : "置顶工作夹") {
                            model.history.togglePin(room.folder)
                        }
                    }
                    Button(room.folder.archived ? "取消归档" : "归档") { model.archive(room.id, !room.folder.archived) }
                    Button("移到最近删除", role: .destructive) { model.askRemoval(.folder(room.id)) }
                }
            }
    }
}
