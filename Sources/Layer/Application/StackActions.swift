import AppKit
import LayerCore

extension Workspace {
    var selectionInStack: Bool { selection.contains(where: stacks.isFolded) }
    var canStack: Bool { Set(selection.map(stacks.cover)).count > 1 }

    func stackSelection() {
        guard surface == .board, page == nil, canStack else { return }
        let members = stacks.expanding(selection)
        do {
            let top = activeCard?.id ?? selected.first?.id
            try library.makeStack(members, in: currentID, top: top)
            refresh()
            selection = members
            if let top {
                lastID = top
                reveal(top)
            }
            saveSoon()
            inform("已叠放 \(members.count) 项。空格逐张查看。", action: .undo)
        } catch { warn(error) }
    }

    func unstackSelection() {
        guard surface == .board, page == nil, selectionInStack else { return }
        do {
            let members = stacks.expanding(selection)
            try library.separateStacks(members, in: currentID)
            refresh()
            selection = members
            let viewport = CGRect(origin: .zero, size: boardSize)
            if !selected.compactMap(\.placement).allSatisfy({ viewport.contains(camera.project($0.rect)) }) {
                camera = BoardLayout.fit(spread.compactMap(\.placement), in: boardSize)
            }
            saveSoon()
            inform("已拆开，保留原来的相对位置", action: .undo)
        } catch { warn(error) }
    }
}
