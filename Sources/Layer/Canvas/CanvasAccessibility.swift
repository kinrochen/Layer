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
            action("预览") { model, card in model.look(card.id) },
            action("复制") { model, card in model.copy([card]) },
            action("移动到工作夹") { model, card in model.moveForm([card]) },
            action("移除") { model, card in model.askRemoval(.items([card.id])) }
        ])
    }

    // Recheck visibility and ownership when the client uses an old reference.
    // A presentation change must also hide the previous label and its actions.
    private var item: (Workspace, Card)? {
        guard let canvas, let model = canvas.accessibleWorkspace,
            let card = model.state.cards[cardID], card.folderID == model.currentID,
            card.deletedAt == nil, model.mainTransitionID != cardID,
            canvas.screenRect(for: cardID) != nil
        else { return nil }
        return (model, card)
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
        let state = model.offline.contains(cardID) ? "原件暂不可用" : (card.kind == .file ? "仅引用" : "已保存")
        return "\(card.kind.label)，\(card.title)，\(model.current.name)，\(state)"
    }
    override func isAccessibilitySelected() -> Bool { item?.0.selection.contains(cardID) == true }
    override func accessibilityPerformPress() -> Bool {
        guard let (model, _) = item else { return false }
        model.select(cardID)
        model.reveal(cardID)
        return true
    }
}
