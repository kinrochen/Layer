import AppKit
import LayerCore
import SwiftUI

extension Workspace {
    /// Only resize pages with a small, known number of rows. Search and
    /// typing retain a fixed frame so the controls never jump under a pointer.
    func pageHeight(_ page: Page, onBoard: Bool) -> CGFloat {
        let limit: CGFloat = onBoard ? 680 : 640
        let margin: CGFloat = (onBoard ? 0 : 18) + (notice == nil ? 0 : 50)
        switch page {
        case .checklist:
            let height = ChecklistPage.height(TransferSelection(inChecklist), scale: preferences.textScale)
            return min(limit, height + (notice?.error == true ? 58 : 0))
        case .organize:
            guard items.count < 8 else { return limit }
            let sections = InboxSections(items, filter: nil)
            let rows = CGFloat(items.count) * 62 + CGFloat(sections.groups.count) * 36
            return min(limit, max(335, 216 + rows + margin))
        case .linked(let entryID):
            guard let entry = state.entries[entryID], (entry.cardIDs?.count ?? 0) <= 2 else { return limit }
            let body = CGFloat(min(5, entry.body.count / (onBoard ? 45 : 16))) * 24
            return min(limit, (onBoard ? 535 : 395) + body + margin)
        case .references(let id):
            let count = min(3, state.referencing(id).count)
            return min(limit, max(342, 159 + CGFloat(count) * 158 + margin))
        case .search: return onBoard ? 610 : limit
        default: return limit
        }
    }

    var canPreviewWorkflow: Bool {
        switch page {
        case .checklist, .organize, .linked, .references: true
        default: false
        }
    }

    /// The count includes marks outside the current filter. The sequence is
    /// fixed when the preview opens, even if its last marked card is unchecked.
    func previewMarks(for id: UUID) -> Set<UUID>? {
        guard previewID == id, let card = state.activeCard(id) else { return nil }
        // Following a quote may temporarily show a PDF outside the original filter.
        if let jump = previewControls.pdfJump, !jump.sequence.contains(id) { return nil }
        switch underlyingPage {
        case .organize where current.isInbox && card.folderID == currentID:
            return organizingIDs
        case .checklist where chosen.contains(id):
            return takeoutSelection ?? []
        default: return nil
        }
    }

    func togglePreviewMark(_ id: UUID) {
        guard var marks = previewMarks(for: id) else { return }
        marks.formSymmetricDifference([id])
        if underlyingPage == .checklist {
            takeoutAnchor = id
            // An explicit empty set keeps ⌘C from falling back to the whole tray.
            takeoutSelection = marks
        } else {
            organizingIDs = marks
        }
        let action = marks.contains(id) ? "已勾选" : "已取消勾选"
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: "\(action)，共选 \(marks.count) 项", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// The mini list, organizer and journal can contain cards from a different
    /// selection or folder. Always pass an explicit sequence to Quick View.
    func previewWorkflow(_ requested: UUID? = nil) {
        let target = requested ?? workflowHover
        let order: [UUID]
        var preferred: UUID?
        switch page {
        case .checklist:
            let group = TransferSelection(inChecklist)
            order = group.previewOrder
            preferred = order.first { takeoutSelection?.contains($0) == true } ?? group.attachments.first?.id
        case .organize:
            order = InboxSections(items, filter: inboxFilter)
                .previewOrder(selection: organizingIDs, pointingAt: target)
        case .linked(let entryID):
            guard let entry = state.entries[entryID], entry.deletedAt == nil else { return }
            order = (entry.cardIDs ?? []).filter { state.activeCard($0) != nil }
        case .references(let cardID):
            let matches = state.referencing(cardID)
            guard let item = matches.first(where: { $0.id == target }) ?? (requested == nil ? matches.first : nil)
            else { return }
            lookEntry(item, sequence: matches.map(\.id))
            return
        default: return
        }
        if let requested, !order.contains(requested) { return }
        guard let id = target.flatMap({ order.contains($0) ? $0 : nil }) ?? preferred ?? order.first else { return }
        look(id, in: order)
    }
}

private struct WorkflowRow: ViewModifier {
    let model: Workspace
    let id: UUID
    let selected: Bool
    let radius: CGFloat
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background { GlassRow(selected: selected, hover: hover, radius: radius) }
            .onHover { inside in
                hover = inside
                if inside && model.canPreviewWorkflow {
                    model.workflowHover = id
                } else if model.workflowHover == id {
                    model.workflowHover = nil
                }
            }
            .onDisappear { if model.workflowHover == id { model.workflowHover = nil } }
    }
}

extension View {
    func workflowRow(_ model: Workspace, id: UUID, selected: Bool = false, radius: CGFloat = 14) -> some View {
        modifier(WorkflowRow(model: model, id: id, selected: selected, radius: radius))
    }
}
