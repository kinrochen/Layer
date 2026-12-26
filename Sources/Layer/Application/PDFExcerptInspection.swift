#if DEBUG || LAYER_QA
import AppKit
import LayerCore
import PDFKit

extension AppDelegate {
    /// Repeat the sample page to ensure a text search alone can't pass the location test.
    func inspectPDFExcerpt(_ root: URL) async throws {
        guard interactiveTest, let model, model.previewID == nil else { throw LayerError("PDF 摘录测试需要独立工作区") }
        let url = root.appendingPathComponent("校样.pdf")
        guard let guide = Bundle.main.url(forResource: "Guide", withExtension: "pdf"),
            let document = PDFDocument(url: guide), let copy = document.page(at: 0)?.copy() as? PDFPage
        else { throw LayerError("无法读取 PDF 样例") }
        document.insert(copy, at: 1)
        guard document.write(to: url) else { throw LayerError("无法制作 PDF 校样") }
        let folder = Folder.inboxID
        let batch = try Intake(paths: model.paths).prepare([.file(url)])
        let inserted = try model.library.insert(batch, into: folder)
        model.open(folder, as: .tray)
        guard let id = inserted.added.first, let proof = model.state.activeCard(id) else {
            throw LayerError("无法导入 PDF 校样")
        }
        func waitUntil(_ ready: () -> Bool) async throws {
            for _ in 0..<160 {
                if ready() { return }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            throw LayerError(model.notice?.text ?? "PDF 摘录预览超时")
        }
        model.look(proof.id, in: [proof.id])
        try await waitUntil { model.previewControls.textSearch != nil }
        model.previewControls.action.send(.savePDFExcerpt)
        try await waitUntil { quickPanel?.contentView?.descendantPDF != nil }
        guard let view = quickPanel?.contentView?.descendantPDF, let file = view.document, let page = file.page(at: 1)
        else { throw LayerError("未打开 PDF 第 2 页") }
        let repeats = file.findString(":", withOptions: []).filter { $0.pages.first === page }
        guard repeats.count >= 2 else { throw LayerError("第 2 页缺少相同文字") }
        let selection = repeats[1], bounds = selection.bounds(for: page)
        view.go(to: selection)
        view.setCurrentSelection(selection, animate: false)
        let before = Set(model.items.map(\.id))
        model.previewControls.action.send(.savePDFExcerpt)
        try await waitUntil { model.items.contains { !before.contains($0.id) } }
        guard let quote = model.items.first(where: { !before.contains($0.id) }), quote.body == ":",
            quote.kind == .quote, quote.pdfExcerpt?.sourceID == proof.id, quote.pdfExcerpt?.pageNumber == 2,
            view.currentSelection?.string == quote.body, let operation = model.library.undoID
        else { throw LayerError("保存 PDF 摘录时丢失了选区或来源") }

        model.back()
        model.showOrganizer()
        model.inboxFilter = .quote
        model.previewWorkflow(quote.id)
        try await waitUntil { model.previewControls.textSearch?.textView != nil }
        await model.followPDFExcerpt(quote)
        try await waitUntil { quickPanel?.contentView?.descendantPDF?.currentSelection != nil }
        guard let jump = model.previewControls.pdfJump, model.previewID == proof.id,
            model.previewMarks(for: proof.id) == nil,
            let pdf = quickPanel?.contentView?.descendantPDF, let target = pdf.document?.page(at: 1),
            pdf.currentPage === target, pdf.currentSelection?.string == quote.body,
            pdf.currentSelection?.bounds(for: target) == bounds, pdf.highlightedSelections?.count == 1,
            pdf.highlightedSelections?.first?.bounds(for: target) == bounds,
            let outline = pdf.superview?.subviews.compactMap({ $0 as? PDFMatchOutline }).first,
            outline.locations.contains(where: { outline.bounds.intersects($0) })
        else { throw LayerError("PDF 摘录没有高亮第 2 页的第二处相同文字") }
        model.returnToExcerpt(jump)
        guard model.previewID == quote.id, model.previewSequence == [quote.id], model.library.undoID == operation,
            model.previewMarks(for: quote.id) != nil
        else { throw LayerError("未回到原摘录和预览顺序") }
        model.back()
        model.back()
        try model.library.undo()
        model.refresh()
        print("QA studio PDF excerpt save, same-page repeat, visible highlight and return passed")
    }
}
#endif
