import AppKit
import LayerCore

/// The canvas paints CALayers. Expose the same actions as a tray card to
/// assistive technology without creating extra views or text copies per frame.
@MainActor
final class CanvasCardElement: NSAccessibilityElement {
    private weak var canvas: CanvasView?
    private let cardID: UUID

    init(_ id: UUID, in canvas: CanvasView) {
        self.canvas = canvas
        self.cardID = id
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityParent(canvas)
        setAccessibilityCustomActions([
            action("添加到选择或取消选择") { model, card in model.select(card.id, flags: .command) },
            action("预览") { model, card in model.look(model.selectedMember(of: card.id) ?? card.id) },
            selectionAction("复制") { model, cards in model.copy(cards) },
            selectionAction("移动到工作夹") { model, cards in model.moveForm(cards) },
            selectionAction("移除") { model, cards in model.askRemoval(.items(cards.map(\.id))) }
        ])
    }

    // Recheck visibility and ownership when the client uses an old reference.
    // A presentation change must also hide the previous label and its actions.
    private var item: (Workspace, Card)? {
        guard let canvas, let model = canvas.accessibleWorkspace,
            let card = model.state.cards[cardID], card.folderID == model.currentID,
            card.deletedAt == nil, model.mainTransitionID != cardID, model.stacks.isVisible(cardID),
            canvas.screenRect(for: cardID) != nil
        else { return nil }
        return (model, card)
    }
    private func selectionAction(_ name: String, perform: @escaping (Workspace, [Card]) -> Void) -> NSAccessibilityCustomAction {
        action(name) { model, card in
            perform(model, model.selectedMember(of: card.id) == nil ? [card] : model.selected)
        }
    }

    private func action(_ name: String, perform: @escaping (Workspace, Card) -> Void) -> NSAccessibilityCustomAction {
        NSAccessibilityCustomAction(name: name) { [weak self] in
            guard let (model, card) = self?.item else { return false }
            perform(model, card)
            return true
        }
    }

    override func isAccessibilityElement() -> Bool { item != nil }
    override func accessibilityFrame() -> NSRect {
        guard item != nil, let canvas, let rect = canvas.screenRect(for: cardID), let window = canvas.window else {
            return .zero
        }
        let bounds = window.convertToScreen(canvas.convert(canvas.visibleRect, to: nil))
        return rect.intersection(bounds)
    }
    override func accessibilityLabel() -> String? {
        guard let (model, card) = item else { return nil }
        let member = model.selectedMember(of: cardID)
        let target = member.flatMap { model.state.cards[$0] } ?? card
        let state = model.offline.contains(target.id) ? "原件暂不可用" : (target.kind == .file ? "仅引用" : "已保存")
        let pile = model.stacks.isFolded(cardID) ? "，所在叠共 \(model.stacks.members(cardID).count) 项" : ""
        let scope = member == nil ? (pile.isEmpty ? "" : "，操作仅针对顶卡") : "，已选 \(model.selection.count) 项"
        return "\(target.kind.label)，\(target.title)，\(model.current.name)，\(state)\(pile)\(scope)"
    }
    override func isAccessibilitySelected() -> Bool { item?.0.selectedMember(of: cardID) != nil }
    override func accessibilityPerformPress() -> Bool {
        guard let (model, _) = item else { return false }
        model.select(cardID)
        model.reveal(cardID)
        return true
    }
}
