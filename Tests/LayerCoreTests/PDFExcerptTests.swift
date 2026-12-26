import CoreText
import PDFKit
import XCTest

@testable import LayerCore

final class PDFExcerptTests: XCTestCase {
    private var root: URL!
    private var home: LibraryHome!
    private var store: Library!
    private var url: URL!
    private var owner: Card!
    private var source: PDFSource!
    private var document: PDFDocument!
    private var matches: [PDFSelection] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        home = LibraryHome(root: root)
        store = try home.open()
        url = root.appendingPathComponent("校样.pdf")
        var box = CGRect(x: 0, y: 0, width: 360, height: 420)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let text = NSAttributedString(string: "Layer", attributes: [.init(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(text)
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            for y in [320, 100] {
                context.textPosition = CGPoint(x: 32, y: y)
                CTLineDraw(line, context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        let input = try Intake(paths: store.paths).prepare([.file(url)])
        let id = try XCTUnwrap(store.insert(input, into: Folder.inboxID).added.first)
        owner = try XCTUnwrap(store.state.activeCard(id))
        source = PDFSource(try XCTUnwrap(References.resolve(owner.original)))
        document = try XCTUnwrap(PDFDocument(url: url))
        matches = document.findString("Layer", withOptions: [])
        guard matches.count == 4 else { throw LayerError("测试 PDF 缺少重复文字") }
    }

    override func tearDownWithError() throws {
        matches = []
        document = nil
        source = nil
        store = nil
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func quote(at index: Int) throws -> Card {
        try source.quote(PDFPassage(matches[index], in: document), from: owner)
    }

    private func checkSelection(_ quote: Card, from card: Card, expected: PDFSelection) throws {
        let (file, reopened) = try PDFSource.reopen(quote, from: card)
        defer { withExtendedLifetime((file, reopened)) {} }
        let excerpt = try XCTUnwrap(quote.pdfExcerpt)
        let selection = try excerpt.selection(in: reopened, text: quote.body)
        let page = try XCTUnwrap(selection.pages.first)
        let originalPage = try XCTUnwrap(expected.pages.first)
        XCTAssertEqual(reopened.index(for: page), document.index(for: originalPage))
        XCTAssertEqual(selection.string, quote.body)
        XCTAssertEqual(selection.bounds(for: page), expected.bounds(for: originalPage))
        XCTAssertEqual(selection.range(at: 0, on: page), expected.range(at: 0, on: originalPage))
    }

    func testRepeatedSelectionSurvivesUndoMoveAndRestart() throws {
        let first = try quote(at: 2), second = try quote(at: 3)
        XCTAssertEqual(first.body, second.body)
        XCTAssertFalse(first.sameContent(as: second))
        XCTAssertEqual(second.kind, .quote)
        XCTAssertEqual(second.plainText, "Layer")
        XCTAssertEqual(Portable.checklist([second]), "Layer")
        XCTAssertNil(second.original)
        XCTAssertNil(second.source)
        XCTAssertEqual(second.duplicated().pdfExcerpt, second.pdfExcerpt)
        try store.savePDFQuote(first, from: owner)
        try store.savePDFQuote(second, from: owner, viewport: CGRect(x: 0, y: 0, width: 960, height: 620))
        XCTAssertNotNil(store.state.activeCard(second.id)?.placement)
        XCTAssertThrowsError(try store.savePDFQuote(quote(at: 3), from: owner))
        try store.undo()
        XCTAssertNil(store.state.activeCard(second.id))
        try store.redo()
        let folder = try store.createFolder("原件", moving: [owner.id])
        store = nil
        store = try home.open()
        let original = try XCTUnwrap(store.state.activeCard(owner.id))
        XCTAssertEqual(original.folderID, folder)
        for (index, saved) in [(2, first), (3, second)] {
            let item = try XCTUnwrap(store.state.activeCard(saved.id))
            XCTAssertEqual(item.pdfExcerpt?.sourceID, owner.id)
            XCTAssertEqual(item.pdfExcerpt?.pageNumber, 2)
            try checkSelection(item, from: original, expected: matches[index])
        }
        try store.removeFolder(folder)
        XCTAssertNil(store.state.activeCard(owner.id))
        XCTAssertEqual(store.state.activeCard(second.id)?.body, "Layer")
    }

    func testRejectsWrongDocumentChangedBytesLostReferenceAndDeletion() throws {
        let quote = try quote(at: 3)
        try store.savePDFQuote(quote, from: owner)
        XCTAssertThrowsError(try PDFSource.reopen(quote, from: owner.duplicated()))
        let copy = root.appendingPathComponent("替换.pdf")
        var contents = try Data(contentsOf: url)
        contents.append(Data("\n%1\n".utf8))
        try contents.write(to: copy)
        try store.relink(owner.id, to: References.make(copy))
        let other = try XCTUnwrap(store.state.activeCard(owner.id))
        XCTAssertThrowsError(try PDFSource.reopen(quote, from: other))
        XCTAssertThrowsError(try store.savePDFQuote(self.quote(at: 1), from: owner))
        try store.undo()
        try store.removeCards([owner.id])
        XCTAssertThrowsError(try PDFSource.reopen(quote, from: XCTUnwrap(store.state.cards[owner.id])))
        try store.undo()
        try contents.write(to: url, options: .atomic)
        XCTAssertThrowsError(try PDFSource.reopen(quote, from: owner))
        XCTAssertThrowsError(try self.quote(at: 0))
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try PDFSource.reopen(quote, from: owner))
        try store.removeCards([owner.id])
        try store.emptyTrash()
        XCTAssertNil(store.state.cards[owner.id])
        XCTAssertEqual(store.state.activeCard(quote.id)?.body, "Layer")
        let backup = try Portable.backup(store.state, paths: store.paths, into: root)
        XCTAssertEqual(try Portable.verify(backup).cards, 1)
    }

    func testInvalidPageRangePositionOrTextNeverFallsBackToAnotherOccurrence() throws {
        XCTAssertThrowsError(try PDFPassage(nil, in: document))
        let multiple = PDFSelection(document: document)
        multiple.add([matches[0], matches[2]])
        XCTAssertThrowsError(try PDFPassage(multiple, in: document))
        var item = try quote(at: 3)
        item.body = "layer"
        XCTAssertThrowsError(try PDFSource.reopen(item, from: owner))
        let excerpt = try XCTUnwrap(item.pdfExcerpt)
        let encoded = try JSONEncoder().encode(excerpt)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let position = try XCTUnwrap(record["position"] as? [String: Any])
        let other = try XCTUnwrap(quote(at: 2).pdfExcerpt)
        let ranges = try JSONSerialization.jsonObject(with: JSONEncoder().encode(other.position.ranges))
        let overflow = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode([NSRange(location: 1, length: Int.max)]))
        for (key, value) in [("pageNumber", 0 as Any), ("pageNumber", 3), ("ranges", ranges), ("ranges", overflow)] {
            var altered = position
            altered[key] = value
            record["position"] = altered
            let data = try JSONSerialization.data(withJSONObject: record)
            let invalid = try JSONDecoder().decode(PDFExcerpt.self, from: data)
            XCTAssertThrowsError(try invalid.selection(in: document, text: "Layer"))
        }
    }

    func testBackupHasNoBookmarkAndRelinkRestoresExactAnchorAlongsideLegacyQuote() throws {
        let plain = try Intake(paths: store.paths).prepare([.text("Layer")])
        let plainID = try XCTUnwrap(store.insert(plain, into: Folder.inboxID).added.first)
        let item = try quote(at: 1)
        try store.savePDFQuote(item, from: owner)
        let backup = try Portable.backup(store.state, paths: store.paths, into: root)
        let data = try Data(contentsOf: backup.appendingPathComponent("manifest.json"))
        let manifest = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(manifest.contains(root.path))
        XCTAssertFalse(manifest.contains("\"bookmark\""))
        XCTAssertFalse(manifest.contains("\"identity\""))
        let id = try Portable.restore(backup, home: home)
        let restored = try Library(paths: home.paths(for: id))
        XCTAssertNil(try XCTUnwrap(restored.state.activeCard(plainID)).pdfExcerpt)
        let quote = try XCTUnwrap(restored.state.activeCard(item.id))
        XCTAssertEqual(quote.pdfExcerpt, item.pdfExcerpt)
        let offline = try XCTUnwrap(restored.state.activeCard(owner.id))
        XCTAssertThrowsError(try PDFSource.reopen(quote, from: offline))
        let moved = root.appendingPathComponent("重新定位.pdf")
        try FileManager.default.copyItem(at: url, to: moved)
        try restored.relink(owner.id, to: References.make(moved))
        let linked = try XCTUnwrap(restored.state.activeCard(owner.id))
        try checkSelection(quote, from: linked, expected: matches[1])
    }
}
