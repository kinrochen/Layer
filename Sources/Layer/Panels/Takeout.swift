import AppKit
import LayerCore
import SwiftUI

/// The inline handle in search results exports only its own result.
struct TransferHandle: View {
    @ObservedObject var model: Workspace
    let cards: [Card]
    @State private var hover = false

    var body: some View {
        if let first = cards.first {
            Image(systemName: "arrow.up.forward.square").font(.system(size: 14, weight: .medium))
                .foregroundStyle(hover ? Ink.accent : Ink.primary)
                .frame(width: 28, height: 28)
                .background { if hover { Circle().fill(Ink.hover) } }
                .overlay { PickUpArea(model: model, card: first, previewOnly: true, transfer: cards) }
                .onHover { hover = $0 }
                .help("拖出「\(first.title)」")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("拖出 \(cards.count) 项资料")
                .accessibilityAction(named: "复制") { model.copy(cards) }
        }
    }
}

struct ChecklistPage: View {
    @ObservedObject var model: Workspace

    static func rowHeight(_ scale: Double) -> CGFloat { 58 + (scale - 1) * 30 }

    static func height(_ group: TransferSelection, scale: Double) -> CGFloat {
        guard !group.cards.isEmpty else { return 236 }
        let sections = [group.text, group.attachments].filter { !$0.isEmpty }.count
        let rows = CGFloat(group.cards.count) * (rowHeight(scale) + 8)
        return 106 + rows + CGFloat(sections) * 30
    }

    var body: some View {
        let group = TransferSelection(model.inChecklist)
        if group.cards.isEmpty {
            SimpleEmpty(symbol: "tray", title: "托盘已空", detail: "原来的资料仍在工作夹中。")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    section("文字和链接", cards: group.text)
                    section("附件", cards: group.attachments)
                }
                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private func section(_ label: String, cards: [Card]) -> some View {
        if let first = cards.first {
            let count = model.takeoutSubset(cards).count
            let enabled = cards.count > 1 && count > 0
            let summary = model.takeoutSelection == nil ? "\(cards.count) 项" : "已选 \(count) / \(cards.count) 项"
            HStack(spacing: 5) {
                Text(label)
                Text("· \(summary)").monospacedDigit()
                Spacer()
                if enabled {
                    Image(systemName: "square.on.square").font(.system(size: 11, weight: .medium))
                    Text(count == cards.count ? "整组" : "所选")
                }
            }
            .layerText(12, .medium, Ink.secondary)
            .frame(height: 22).padding(.horizontal, 5)
            .overlay {
                if enabled {
                    PickUpArea(model: model, card: first, previewOnly: true, transfer: cards)
                        .help("点按复制本组 \(count) 项，按住拖出")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label)，\(summary)")
            .accessibilityActions {
                if enabled { Button("复制本组 \(count) 项") { model.copyTakeout(cards) } }
            }

            ForEach(cards) { card in
                TakeoutRow(model: model, card: card)
            }
        }
    }
}

private struct TakeoutRow: View {
    @ObservedObject var model: Workspace
    let card: Card
    private var marked: Bool { model.takeoutSelection?.contains(card.id) == true }
    private var missing: Bool { card.kind == .file && model.offline.contains(card.id) }
    private var label: String { card.kind.isAttachment ? card.filename : card.title }

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 10) {
                thumbnail
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if marked { MarkedSelection().offset(x: 3, y: 3) }
                    }
                detail.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay { PickUpArea(model: model, card: card, previewOnly: true, transfer: [card]) }
            .help("点按复制，按住拖出。⌘ 点选多项，⇧ 连选，空格预览。")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(marked ? "\(label)，复制所选 \(model.takeoutSelection?.count ?? 0) 项" : "复制 \(label)")
            .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.copyTakeout([card]) }
            .accessibilityAction(named: marked ? "取消选择" : "选择") {
                model.chooseTakeout(card.id, flags: .command)
            }
            ToolButton("eye", "快速查看「\(label)」  空格", side: 28, point: 14) {
                model.previewWorkflow(card.id)
            }
            ToolButton("minus.circle", "从托盘移除「\(label)」，保留原资料", side: 28, point: 14) {
                model.excludeTakeout(card.id)
            }
        }
        .padding(.leading, 10).padding(.trailing, 7)
        .frame(height: ChecklistPage.rowHeight(model.preferences.textScale))
        .workflowRow(model, id: card.id, selected: marked)
    }

    @ViewBuilder private var thumbnail: some View {
        switch card.kind {
        case .file:
            FileThumbnail(card: card, missing: missing, compact: true)
        case .image:
            FolderCover(card: card, paths: model.paths)
        case .link, .quote, .note:
            let symbol = card.kind == .link ? "link" : (card.kind == .note ? "note.text" : "text.quote")
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .foregroundStyle(card.kind == .link ? Ink.accent : Ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.weak)
        }
    }

    @ViewBuilder private var detail: some View {
        let size = 13 * model.preferences.textScale
        if card.kind.isAttachment {
            VStack(alignment: .leading, spacing: 3) {
                Text(card.filename).layerText(size, .medium).lineLimit(missing ? 1 : 2).truncationMode(.middle)
                if missing { Text("原件暂不可用").layerText(11, .regular, Ink.warning).lineLimit(1) }
            }
        } else if card.kind == .link {
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).layerText(size, .medium).lineLimit(1)
                Text(card.body).layerText(11 * model.preferences.textScale, .regular, Ink.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        } else {
            Text(card.body).layerText(size, .regular).lineSpacing(2).lineLimit(2)
        }
    }
}
