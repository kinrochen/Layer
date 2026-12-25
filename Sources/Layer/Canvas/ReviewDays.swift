import LayerCore
import SwiftUI

/// A day-by-day index of all visible items in a given month, including the
/// committed entries that do not fit into the overview's three-line journal.
struct ReviewDays: View {
    @ObservedObject var model: Workspace
    @ObservedObject var motion: StudioMotion
    let review: MonthReview

    private let locale = Locale(identifier: "zh_CN")
    private var title: String { review.id.formatted(.dateTime.locale(locale).year().month()) }

    var body: some View {
        GeometryReader { proxy in
            let tight = proxy.size.width < 815
            let width = min(1360, proxy.size.width - (tight ? 54 : 112))
            let aside: CGFloat = tight ? 67 : 114
            let spacing: CGFloat = tight ? 18 : 32
            let grid = width - aside - spacing
            let count = max(1, Int((grid + spacing) / (tight ? 170 : 211)))
            let dimension = max(90, min(252, (grid + spacing) / CGFloat(count) - spacing))
            let columns = Array(repeating: GridItem(.fixed(dimension), spacing: spacing, alignment: .top), count: count)
            VStack(spacing: 12) {
                HStack(spacing: tight ? 12 : 24) {
                    Text(title).font(.system(size: tight ? 22 : 27, weight: .semibold))
                    if !tight {
                        Text("\(review.shelf.cardIDs.count) 项资料    \(review.shelf.entryIDs.count) 条续记")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer()
                    Button {
                        model.closeMonth()
                        model.drill(review.shelf)
                    } label: {
                        Label("\(review.shelf.folders.count) 个工作夹", systemImage: "folder")
                            .font(.system(size: 13, weight: .medium)).frame(height: 34).padding(.horizontal, 14)
                    }.buttonStyle(.plain).frosted(18, tint: 0.36, interactive: true)
                }.frame(width: width).padding(.top, 10)
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 32) {
                            ForEach(review.days) { day in
                                Section {
                                    ForEach(day.items, id: \.self) { id in
                                        ReviewTile(
                                            model: model, review: review, itemID: id, size: dimension,
                                            focused: motion.reviewFocus == id
                                        )
                                        .id(id)
                                    }
                                } header: {
                                    Color.clear.frame(height: day.id == review.days.first?.id ? 1 : 12)
                                        .overlay(alignment: .bottomLeading) {
                                            dateLabel(day, compact: tight)
                                                .frame(width: aside, alignment: .leading)
                                                .offset(x: -aside - spacing, y: tight ? 87 : 108)
                                        }
                                        .overlay(alignment: .top) {
                                            if day.id != review.days.first?.id {
                                                Rectangle().fill(.white.opacity(0.20)).frame(height: 0.7)
                                            }
                                        }
                                }
                            }
                        }
                        .frame(width: grid, alignment: .leading)
                        .padding(.leading, aside + spacing)
                        .padding(.vertical, 12).padding(.bottom, 40)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }.scrollBounceBehavior(.basedOnSize)
                        .onChange(of: count, initial: true) { _, next in motion.reviewColumns = next }
                        .onChange(of: motion.reviewFocus) { _, target in
                            if motion.keyboard, let target {
                                withAnimation(Motion.ease()) { reader.scrollTo(target, anchor: .center) }
                            }
                        }
                }
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
    private func dateLabel(_ date: MonthReview.Day, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(String(format: "%02d", Calendar.current.component(.day, from: date.id)))
                .font(.system(size: compact ? 31 : 43, weight: .medium, design: .rounded))
            Text(date.id.formatted(.dateTime.locale(locale).weekday(.wide)))
                .font(.system(size: compact ? 13 : 15, weight: .medium)).foregroundStyle(.white.opacity(0.85))
        }.accessibilityElement(children: .combine)
    }
}

private struct ReviewTile: View {
    @ObservedObject var model: Workspace
    let review: MonthReview
    let itemID: UUID
    let size: CGFloat
    let focused: Bool
    @State private var hover = false

    var body: some View {
        let card = model.state.cards[itemID]
        let entry = model.state.entries[itemID]
        let caption = card?.title ?? "续记"
        let time = (review.shelf.dates[itemID] ?? review.shelf.start)
            .formatted(.dateTime.locale(Locale(identifier: "zh_CN")).hour().minute())
        let folder = model.state.folder(card?.folderID ?? entry?.folderID ?? Folder.inboxID)?.name ?? "暂存区"
        VStack(spacing: 5) {
            Button {
                model.activateReview(itemID, preview: true)
            } label: {
                VStack(alignment: .leading, spacing: 13) {
                    AlbumPrint(item: card, entry: entry, paths: model.paths, width: size)
                        .offset(y: hover && !Motion.reduced ? -5 : 0)
                        .animation(Motion.ease(0.18), value: hover)
                    Text(caption).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                }.frame(width: size, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("空格快速查看「\(caption)」")
                .accessibilityLabel("\(caption)，\(folder)，\(time)，快速查看")
            Button {
                model.activateReview(itemID, preview: false)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder").font(.system(size: 12))
                    Text(folder).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(time).monospacedDigit()
                }.font(.system(size: 12, weight: .medium))
                    .frame(width: size, height: 28).contentShape(Rectangle())
                    .foregroundStyle(.white.opacity(0.85))
            }.buttonStyle(.plain).help("回到「\(folder)」并定位  ↩")
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18).inset(by: -9).strokeBorder(focused ? .white : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        )
        .onHover { inside in
            hover = inside
            if inside {
                model.studioMotion.hoveredCard = itemID
                if model.studioMotion.reviewFocus != itemID { model.studioMotion.reviewFocus = itemID }
                if model.studioMotion.keyboard { model.studioMotion.keyboard = false }
            } else if model.studioMotion.hoveredCard == itemID {
                model.studioMotion.hoveredCard = nil
            }
        }
    }
}
