import AppKit
import LayerCore
import SwiftUI

@MainActor
final class StudioMotion: ObservableObject {
    @Published private(set) var lean: CGFloat = 0
    @Published var enteredFrom = UnitPoint.center
    var roomFrames: [UUID: CGRect] = [:]
    var roomIDs: [UUID] = []
    var covers: [UUID: UUID] = [:]
    var periods: [TimeShelf] = []
    var columns = 1
    var hoveredRoom: UUID?
    var hoveredPeriod: Date?
    var hoveredCard: UUID?
    var trail: [(level: Depth, scope: Date?, focused: Date?)] = []
    @Published var focusedPeriod: Date?
    @Published var review: MonthReview?
    @Published var reviewFocus: UUID?
    var reviewColumns = 1
    @Published var keyboard = false
    func anchor(_ id: UUID, viewport: CGSize) {
        guard !Motion.reduced, let rect = roomFrames[id], viewport.width > 0, viewport.height > 0 else {
            enteredFrom = .center
            return
        }
        let x = max(0.04, min(0.96, rect.midX / viewport.width)), y = max(0.04, min(0.96, rect.midY / viewport.height))
        let next = UnitPoint(x: x, y: y)
        if next != enteredFrom { enteredFrom = next }
    }
    func clearAtlas() {
        hoveredRoom = nil
        hoveredPeriod = nil
        hoveredCard = nil
        keyboard = false
        focusedPeriod = nil
        review = nil
        reviewFocus = nil
        reviewColumns = 1
        roomFrames = [:]
        roomIDs = []
        periods = []
        covers = [:]
        trail = []
    }
    private var finish: DispatchWorkItem?
    private var changing = false

    func reset() {
        finish?.cancel()
        changing = false
        clearAtlas()
        lean = 0
    }
    func settle() {
        finish?.cancel()
        changing = false
        withAnimation(Motion.ease(0.20)) { lean = 0 }
    }
    func advance(by amount: CGFloat, model: Workspace) {
        guard amount.isFinite else { return }
        finish?.cancel()
        let release = DispatchWorkItem { [weak self] in self?.settle() }
        finish = release
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.23, execute: release)
        if changing { return }
        let scale = min(0.36, max(-0.36, lean + amount))
        lean = scale
        if abs(scale) >= 0.19 {
            lean = 0
            if scale > 0 { model.closer() } else { model.farther() }
            changing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in self?.changing = false }
        }
    }
}

extension Workspace {
    var depth: Depth {
        surface == .board && pages.contains(.gallery) ? atlasLevel : .desk
    }
    func go(to level: Depth) {
        guard !outgoing, !enteringSheet, surface == .board,
            page == nil || page == .gallery
        else { return }
        if studioMotion.review != nil { closeMonth() }
        if level == .desk {
            if page == .gallery {
                studioMotion.anchor(currentID, viewport: boardSize)
                studioMotion.trail.removeAll()
                back()
            }
            return
        }
        if page != .gallery {
            studioMotion.clearAtlas()
            atlasFocus = currentID
            atlasPeriod = nil
            atlasLevel = level
            push(.gallery)
        } else {
            if level != atlasLevel || atlasPeriod != nil {
                studioMotion.trail.removeAll()
                atlasPeriod = nil
                atlasLevel = level
            }
            host?.focusPanel()
        }
    }
    func drill(_ shelf: TimeShelf, month: Date? = nil) {
        guard page == .gallery, depth == .years || depth == .months else { return }
        let current = depth
        studioMotion.trail.append((current, atlasPeriod, shelf.start))
        studioMotion.focusedPeriod = month
        studioMotion.hoveredPeriod = nil
        studioMotion.hoveredCard = nil
        atlasPeriod = shelf.start
        atlasLevel = current == .years ? .months : .folders
        host?.focusPanel()
    }
    @discardableResult func rewindAtlas() -> Bool {
        if page == .gallery && studioMotion.review != nil {
            closeMonth()
            return true
        }
        guard page == .gallery, let previous = studioMotion.trail.popLast() else { return false }
        atlasPeriod = previous.scope
        atlasLevel = previous.level
        studioMotion.focusedPeriod = previous.focused
        studioMotion.hoveredCard = nil
        studioMotion.hoveredPeriod = nil
        host?.focusPanel()
        return true
    }
    func enterStudio(_ id: UUID) {
        guard state.folder(id) != nil else { return }
        let fromAlbum = depth != .desk
        if fromAlbum { studioMotion.anchor(id, viewport: boardSize) }
        if id == currentID && surface == .board {
            clearPages()
            studioMotion.reset()
            return
        }
        open(id, as: .board)
    }
    func toTray() {
        if page == .gallery { go(to: .desk) }
        if surface == .board { changeSurface() }
    }

    func farther() {
        if rewindAtlas() { return }
        if let level = Depth(rawValue: depth.rawValue + 1) { go(to: level) } else { studioMotion.settle() }
    }
    private var selectedShelf: TimeShelf? {
        let motion = studioMotion
        let target = motion.keyboard ? motion.focusedPeriod : (motion.hoveredPeriod ?? motion.focusedPeriod)
        return motion.periods.first(where: { $0.start == target }) ?? motion.periods.first
    }
    private var selectedRoom: UUID? {
        studioMotion.keyboard ? atlasFocus : (studioMotion.hoveredRoom ?? atlasFocus)
    }
    func closer() {
        if studioMotion.review != nil {
            activateReview(preview: false)
            return
        }
        switch depth {
        case .desk: zoom(1.15)
        case .folders:
            if let id = selectedRoom { enterStudio(id) }
        case .months, .years:
            if let shelf = selectedShelf { drill(shelf) } else { go(to: depth == .years ? .months : .folders) }
        }
    }
    func previewAtlas() {
        guard page == .gallery else { return }
        if studioMotion.review != nil {
            activateReview(preview: true)
            return
        }
        if depth == .folders {
            guard let id = selectedRoom, let cover = studioMotion.covers[id] else { return }
            look(cover, in: state.list(id).map(\.id))
        } else if let period = selectedShelf {
            let ids = period.orderedIDs
            if let card = studioMotion.hoveredCard, period.cardIDs.contains(card), !studioMotion.keyboard {
                look(card, in: ids)
            } else if let cover = period.cover {
                look(cover.id, in: ids)
            }
        }
    }
    func navigateAtlas(_ code: UInt16) {
        let motion = studioMotion
        if let review = motion.review {
            let start = motion.keyboard ? motion.reviewFocus : (motion.hoveredCard ?? motion.reviewFocus)
            motion.keyboard = true
            motion.reviewFocus = review.move(
                from: start, horizontal: code == 123 ? -1 : code == 124 ? 1 : 0,
                vertical: code == 126 ? -1 : code == 125 ? 1 : 0, columns: motion.reviewColumns)
            return
        }
        let columns = depth == .folders ? max(1, motion.columns) : 1
        let offset = code == 123 ? -1 : code == 124 ? 1 : code == 126 ? -columns : columns
        if depth == .folders {
            guard !motion.roomIDs.isEmpty else { return }
            let index = selectedRoom.flatMap { motion.roomIDs.firstIndex(of: $0) } ?? 0
            motion.keyboard = true
            atlasFocus = motion.roomIDs[max(0, min(index + offset, motion.roomIDs.count - 1))]
        } else {
            guard !motion.periods.isEmpty else { return }
            let index = selectedShelf.flatMap { target in motion.periods.firstIndex(where: { $0.id == target.id }) } ?? 0
            motion.keyboard = true
            motion.focusedPeriod = motion.periods[max(0, min(index + offset, motion.periods.count - 1))].start
        }
    }
    func magnifyStudio(_ factor: CGFloat, at pivot: CGPoint, gesture: Bool = true) {
        guard surface == .board, page == nil || page == .gallery,
            factor.isFinite, factor > 0, factor != 1
        else { return }
        if depth == .desk {
            let minimum = min(0.5, camera.zoom)
            if !boardEmpty && (factor > 1 || camera.zoom > minimum + 0.0001) {
                var adjusted = camera.scaled(factor, around: pivot)
                if camera.zoom < 0.5, factor > 1 {
                    let z = min(0.5, camera.zoom * factor), loc = camera.unproject(pivot)
                    adjusted = Camera(x: pivot.x - loc.x * z, y: pivot.y - loc.y * z, zoom: z)
                }
                camera = adjusted
                saveSoon()
                if factor < 1 && camera.zoom == 0.5 { fitZoomAnchor() }
                return
            }
            if boardEmpty && factor > 1 { return }
        }
        if gesture { studioMotion.advance(by: log(factor), model: self) } else if factor < 1 { farther() } else { closer() }
    }
    private func fitZoomAnchor() {
        let frames = boardPositions
        let overview = BoardLayout.fit(frames, in: boardSize)
        if overview.zoom < 0.5 { camera = overview }
    }
}

extension Workspace {
    func reviewMonth(_ shelf: TimeShelf? = nil) {
        guard depth == .months, page == .gallery, let selected = shelf ?? selectedShelf, selected.count > 0 else { return }
        let motion = studioMotion
        motion.hoveredCard = nil
        motion.hoveredPeriod = nil
        motion.focusedPeriod = selected.start
        let review = MonthReview(selected)
        motion.reviewFocus = review.ordered.first
        motion.review = review
        host?.focusPanel()
    }
    func closeMonth() {
        let motion = studioMotion
        guard let review = motion.review else { return }
        motion.review = nil
        motion.reviewFocus = nil
        motion.hoveredCard = nil
        motion.hoveredPeriod = nil
        motion.keyboard = true
        motion.focusedPeriod = review.shelf.start
        host?.focusPanel()
    }
    func activateReview(_ id: UUID? = nil, preview: Bool) {
        let motion = studioMotion
        guard let review = motion.review, page == .gallery,
            let target = id ?? (motion.keyboard ? motion.reviewFocus : (motion.hoveredCard ?? motion.reviewFocus))
        else { return }
        motion.reviewFocus = target
        if let card = state.cards[target], card.deletedAt == nil, review.shelf.cardIDs.contains(target) {
            if preview {
                look(target, in: review.shelf.orderedIDs)
                return
            }
            enterStudio(card.folderID)
            select(target)
            reveal(target)
        } else if let entry = state.entries[target], entry.deletedAt == nil, review.shelf.entryIDs.contains(target) {
            if preview {
                lookEntry(entry, sequence: review.shelf.entries.map(\.id))
            } else {
                enterStudio(entry.folderID)
                foundEntry = entry.id
                push(.timeline)
            }
        }
    }
}
