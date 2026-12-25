import AppKit
import LayerCore
import SwiftUI

/// Small prints and excerpts come from the cards in this period, not from the
/// folder's present-day cover. No file outside the saved set is enumerated.
struct AlbumPrint: View {
    let item: Card?
    let entry: Entry?
    let paths: LibraryPaths
    let width: CGFloat
    private var size: CGFloat { max(0.5, min(1.42, width / 196)) }
    var body: some View {
        let paper = RoundedRectangle(cornerRadius: 12 * size, style: .continuous)
        let color = Color(0xFFFBF4)
        ZStack {
            if let file = item?.image {
                color
                Photo(file: file, paths: paths)
                    .clipShape(RoundedRectangle(cornerRadius: 7 * size, style: .continuous))
                    .padding(6 * size).padding(.bottom, 6 * size)
            } else if let item, item.kind == .file {
                Color(0xE9EBEF)
                FileThumbnail(card: item).padding(5 * size)
            } else if let item, item.kind == .link {
                color
                VStack(alignment: .leading, spacing: 8 * size) {
                    Image(systemName: "safari.fill").font(.system(size: 24 * size)).foregroundStyle(Color(0x2376E3))
                    Text(item.title).font(.system(size: 15 * size, weight: .semibold)).lineLimit(2)
                    Text(item.host ?? item.body).font(.system(size: 12 * size, weight: .medium))
                        .opacity(0.72).lineLimit(1)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(15 * size)
                    .foregroundStyle(Color(0x1E2F43))
            } else {
                LinearGradient(
                    colors: [Color(0xFFE7AE), Color(0xFFF4D5)], startPoint: .topLeading, endPoint: .bottomTrailing)
                let words = item?.body ?? entry?.body ?? ""
                VStack(alignment: .leading, spacing: 9 * size) {
                    Image(systemName: entry == nil ? "quote.opening" : "clock.arrow.circlepath").font(
                        .system(size: 14 * size))
                    Text(String(words.prefix(136))).font(.custom("Songti SC", size: 17 * size).weight(.medium))
                        .multilineTextAlignment(.leading).lineSpacing(4 * size).lineLimit(4)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(15 * size).foregroundStyle(Color(0x4B3417))
            }
        }.frame(width: width, height: width * 0.728)
            .clipShape(paper).overlay(paper.strokeBorder(.white.opacity(0.67), lineWidth: max(0.6, size)))
            .shadow(color: .black.opacity(0.20), radius: 12 * size, y: 6 * size)
    }
}

struct YearAlbum: View {
    @ObservedObject var model: Workspace
    let year: TimeShelf
    let months: [TimeShelf]
    let width: CGFloat
    @State private var hover: Date?
    private var calendar: Calendar { Calendar.current }
    private var number: Int { calendar.component(.year, from: year.start) }
    private var count: Int { calendar.range(of: .month, in: .year, for: year.start)?.count ?? 12 }
    private var compact: Bool { width < 890 }
    private var active: TimeShelf { months.first(where: { $0.start == hover }) ?? year }
    private var available: [Int: TimeShelf] {
        Dictionary(months.map { (calendar.component(.month, from: $0.start), $0) }, uniquingKeysWith: { a, _ in a })
    }
    var body: some View {
        let art = min(288, width * (compact ? 0.28 : 0.249))
        HStack(spacing: compact ? 30 : 64) {
            if width > 650 {
                Button {
                    model.drill(year)
                } label: {
                    folio(art).frame(width: art * 1.22, height: art * 0.96)
                }.buttonStyle(.plain).help("打开这一年")
            }
            VStack(alignment: .leading, spacing: 16) {
                Button {
                    model.drill(year)
                } label: {
                    HStack(alignment: .lastTextBaseline, spacing: 12) {
                        Text(String(number)).font(.system(size: compact ? 48 : 66, weight: .medium, design: .rounded))
                            .tracking(-1.8)
                        Image(systemName: "chevron.right").font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7)).offset(y: -4)
                        Spacer(minLength: 12)
                        Text("\(year.folders.count) 个工作夹    \(year.cardIDs.count) 项资料    \(year.entryIDs.count) 条续记")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1).minimumScaleFactor(0.82)
                    }.overWallpaper().contentShape(Rectangle())
                }.buttonStyle(.plain)
                let grid = available
                HStack(spacing: 4) {
                    ForEach(1...max(count, 1), id: \.self) { index in
                        if let shelf = grid[index] {
                            Button {
                                model.drill(year, month: shelf.start)
                            } label: {
                                let over = hover == shelf.start
                                VStack(spacing: 9) {
                                    ZStack {
                                        Circle().fill(.white.opacity(over ? 0.28 : 0.12))
                                        if let photo = shelf.cover?.image {
                                            Photo(file: photo, paths: model.paths).clipShape(Circle())
                                        } else if let cover = shelf.cover {
                                            Image(systemName: cover.kind.symbol).font(
                                                .system(size: compact ? 13 : 17, weight: .medium))
                                        } else {
                                            Image(systemName: "clock.arrow.circlepath").font(
                                                .system(size: 15, weight: .medium))
                                        }
                                    }.aspectRatio(1, contentMode: .fit)
                                        .overlay(
                                            Circle().strokeBorder(
                                                .white.opacity(over ? 1 : 0.36), lineWidth: over ? 2 : 0.8)
                                        )
                                        .scaleEffect(over && !Motion.reduced ? 1.14 : 1)
                                    Text("\(index)").monospacedDigit().font(.system(size: 13, weight: .semibold))
                                }.frame(maxWidth: 55).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .help(
                                    "\(index) 月 · \(shelf.count) 项\n"
                                        + shelf.folders.prefix(4).map(\.folder.name).joined(separator: "、")
                                )
                                .accessibilityLabel("\(index) 月，\(shelf.count) 项，显示这个月")
                                .onHover { on in
                                    if on { hover = shelf.start } else if hover == shelf.start { hover = nil }
                                }
                        } else {
                            VStack(spacing: 9) {
                                Circle().fill(.clear).aspectRatio(1, contentMode: .fit)
                                    .overlay(Circle().fill(.white.opacity(0.27)).frame(width: 5, height: 5))
                                Text("\(index)").monospacedDigit().font(.system(size: 13)).foregroundStyle(
                                    .white.opacity(0.58))
                            }.frame(maxWidth: 55).accessibilityHidden(true)
                        }
                    }
                }.padding(.horizontal, 16).padding(.vertical, 15).frosted(28, tint: 0.38)
                HStack(spacing: 10) {
                    if let hover {
                        Text("\(calendar.component(.month,from:hover)) 月").fontWeight(.semibold)
                    }
                    Text(active.folders.prefix(6).map(\.folder.name).joined(separator: "   ·   "))
                        .lineLimit(1).foregroundStyle(.white.opacity(0.92)).overWallpaper()
                }.font(.system(size: 15, weight: .medium)).frame(height: 24)
            }.frame(maxWidth: 780, alignment: .leading)
        }.frame(width: width).padding(.vertical, 18)
            .animation(Motion.ease(0.18), value: hover)
    }
    private func folio(_ art: CGFloat) -> some View {
        let primary = active.cover?.id
        let others = active.orderedIDs.filter { $0 != primary }
        let photos = others.filter { model.state.cards[$0]?.image != nil }
        let cards = Array((photos + others.filter { model.state.cards[$0]?.image == nil }).prefix(2))
        return ZStack {
            if cards.count > 1 {
                AlbumPrint(item: model.state.cards[cards[1]], entry: nil, paths: model.paths, width: art * 0.92)
                    .rotationEffect(.degrees(-11)).offset(x: -art * 0.11, y: -art * 0.08)
            }
            if let id = cards.first {
                AlbumPrint(item: model.state.cards[id], entry: nil, paths: model.paths, width: art * 0.95)
                    .rotationEffect(.degrees(10)).offset(x: art * 0.13, y: -art * 0.07)
            }
            if active.cover != nil || active.latest != nil {
                AlbumPrint(item: active.cover, entry: active.latest, paths: model.paths, width: art)
                    .rotationEffect(.degrees(-3)).offset(y: art * 0.05)
            } else {
                FolderObject(cover: nil, stack: [], paths: model.paths).frame(width: art, height: art * 0.8)
            }
        }.shadow(color: .black.opacity(0.22), radius: 18, y: 14)
    }
}

struct MonthSpread: View {
    @ObservedObject var model: Workspace
    let shelf: TimeShelf
    let width: CGFloat
    @State private var hovering: UUID?
    private var calendar: Calendar { Calendar.current }
    private var wide: Bool { width > 940 }
    private var sidebar: CGFloat { wide ? 172 : 132 }
    private var gutter: CGFloat { wide ? 43 : 24 }
    private var hasJournal: Bool { !shelf.entries.isEmpty }
    private var notesWidth: CGFloat { wide && hasJournal ? min(335, width * 0.295) : 0 }
    private var bodyWidth: CGFloat { width - sidebar - gutter }
    private var table: CGFloat { bodyWidth - (notesWidth > 0 ? notesWidth + gutter : 0) }
    private var prints: [Card] {
        let amount = max(1, min(5, Int(table / 165)))
        var used = Set<UUID>(), group = Set<UUID>(), selection = [Card]()
        if let first = shelf.cover {
            selection.append(first)
            used.insert(first.id)
            group.insert(first.folderID)
        }
        for id in shelf.orderedIDs where selection.count < amount {
            if let candidate = model.state.cards[id], group.insert(candidate.folderID).inserted {
                selection.append(candidate)
                used.insert(id)
            }
        }
        for id in shelf.orderedIDs where selection.count < amount {
            if let candidate = model.state.cards[id], used.insert(id).inserted { selection.append(candidate) }
        }
        return selection
    }
    var body: some View {
        HStack(alignment: .top, spacing: gutter) {
            Button {
                model.drill(shelf)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(calendar.component(.year, from: shelf.start)) + " 年")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(.white.opacity(0.82))
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text(String(calendar.component(.month, from: shelf.start)))
                            .font(.system(size: wide ? 52 : 44, weight: .medium, design: .rounded)).tracking(-1.2)
                        Text("月").font(.system(size: 21, weight: .medium))
                    }
                    Text("\(shelf.cardIDs.count) 项资料").padding(.top, 4)
                    if hasJournal { Text("\(shelf.entryIDs.count) 条续记") }
                    HStack(spacing: 5) {
                        Text("\(shelf.folders.count) 个工作夹")
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    }.padding(.horizontal, 14).frame(height: 34).frosted(17, tint: 0.34, interactive: true).padding(.top, 9)
                }.font(.system(size: 14, weight: .medium))
                    .frame(width: sidebar, alignment: .leading).overWallpaper().contentShape(Rectangle())
            }.buttonStyle(.plain).help("查看这个月的工作夹")
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: gutter) {
                    if !prints.isEmpty {
                        photos.frame(width: table, alignment: .leading)
                    }
                    if notesWidth > 0 {
                        journal.frame(width: prints.isEmpty ? bodyWidth : notesWidth, alignment: .leading)
                    }
                }
                if hasJournal && notesWidth == 0 { journal }
                if !hasJournal && prints.isEmpty {
                    Text("这个月新建的工作夹还没有资料。").font(.system(size: 14)).opacity(0.92).overWallpaper()
                }
                HStack(spacing: 18) {
                    if shelf.count > 0 {
                        Button {
                            model.reviewMonth(shelf)
                        } label: {
                            Label("按日查看", systemImage: "calendar.day.timeline.left").font(
                                .system(size: 13, weight: .semibold)
                            )
                            .frame(height: 28)
                        }.buttonStyle(.plain).fixedSize().help("查看这个月的全部资料与续记  ⌘↓")
                    }
                    ForEach(Array(shelf.folders.prefix(max(1, Int((bodyWidth - 95) / 185))))) { room in
                        Button {
                            model.enterStudio(room.id)
                        } label: {
                            Label(room.folder.name, systemImage: room.folder.isInbox ? "tray" : "folder")
                                .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        }.buttonStyle(.plain).help("回到「\(room.folder.name)」")
                    }
                }.opacity(0.86)
            }.frame(width: bodyWidth, alignment: .leading)
        }.padding(.vertical, 18)
    }
    private var photos: some View {
        let sample = prints
        let w = max(70, min(252, (table - CGFloat(max(sample.count - 1, 0)) * 18) / CGFloat(max(1, sample.count))))
        return HStack(alignment: .top, spacing: 18) {
            ForEach(sample) { card in
                Button {
                    model.look(card.id, in: shelf.orderedIDs)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        AlbumPrint(item: card, entry: nil, paths: model.paths, width: w)
                            .offset(y: hovering == card.id && !Motion.reduced ? -6 : 0)
                        Text(card.title).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            .overWallpaper()
                    }.frame(width: w, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { on in
                    if on {
                        hovering = card.id
                        model.studioMotion.hoveredCard = card.id
                    } else if hovering == card.id {
                        hovering = nil
                        model.studioMotion.hoveredCard = nil
                    }
                }.help("快速查看「\(card.title)」")
            }
        }.animation(Motion.ease(0.2), value: hovering)
    }
    private var journal: some View {
        VStack(alignment: .leading, spacing: 15) {
            ForEach(Array(shelf.entries.prefix(3))) { entry in
                Button {
                    model.enterStudio(entry.folderID)
                    model.foundEntry = entry.id
                    model.push(.timeline)
                } label: {
                    HStack(alignment: .top, spacing: 11) {
                        let date = shelf.dates[entry.id] ?? entry.created
                        Text(String(format: "%02d", calendar.component(.day, from: date))).font(
                            .system(size: 13, weight: .semibold, design: .rounded)
                        )
                        .frame(width: 31, height: 31).background(.white.opacity(0.13), in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.state.folder(entry.folderID)?.name ?? "续记")
                                .font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(.white.opacity(0.77))
                            Text(entry.body).font(.system(size: 15)).lineSpacing(3).lineLimit(2).multilineTextAlignment(
                                .leading)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).overWallpaper().contentShape(Rectangle())
                }.buttonStyle(.plain).help(entry.body)
            }
        }
    }
}
