import XCTest

@testable import LayerCore

final class StudioTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { if let root { try FileManager.default.removeItem(at: root) } }

    func testDocumentDecodingAndSmallReads() throws {
        let file = root.appendingPathComponent("笔记.md")
        let text = "一二三四五\n下一句 🕰️"
        try text.write(to: file, atomically: true, encoding: .utf8)
        for limit in 3...16 {
            let excerpt = try DocumentText(url: file, limit: limit)
            XCTAssertTrue(text.hasPrefix(excerpt.contents))
            XCTAssertFalse(excerpt.contents.contains("�"))
            XCTAssertTrue(excerpt.truncated)
        }
        let full = try DocumentText(url: file)
        XCTAssertEqual(full.contents, text)
        XCTAssertFalse(full.truncated)
        try text.write(to: file, atomically: true, encoding: .utf16)
        XCTAssertEqual(try DocumentText(url: file).contents, text)
        try Data([0, 0, 1, 2, 3]).write(to: file)
        XCTAssertThrowsError(try DocumentText(url: file))
        XCTAssertThrowsError(try DocumentText(url: file, limit: Int.max))
        for (filename, format) in [
            ("样例.PdF", DocumentKind.pdf), ("画面.MOV", .video), ("合同.docx", .quickLook),
            ("demo.tsx", .code), ("报表.XLSX", .quickLook), ("画布.webp", .photo), ("README.md", .markdown),
            ("内容.html", .code), ("计划.pptx", .quickLook), ("AUDIO.AAC", .audio), ("目录.txt", .text)
        ] {
            XCTAssertEqual(DocumentKind(filename), format, filename)
        }
    }

    func testStackPersistsAndCanBeMovedSeparatedAndUndone() throws {
        let home = LibraryHome(root: root)
        let folder = Folder.inboxID
        var library: Library! = try home.open()
        let batch = try Intake(paths: library.paths).prepare([.text("海面余晖"), .text("放映手册"), .text("日期和场次")])
        let ids = try library.insert(batch, into: folder).added
        try library.ensureLayout(folder, in: CGSize(width: 1200, height: 675))
        let placements = try Dictionary(
            uniqueKeysWithValues: ids.map { ($0, try XCTUnwrap(library.state.cards[$0]?.placement)) })
        try library.makeStack(Set(ids), in: folder, top: ids[0])
        var stack = BoardStacks(library.state.list(folder))
        XCTAssertEqual(stack.cover(ids[2]), ids[0])
        XCTAssertEqual(stack.expanding([ids[1]]), Set(ids))
        XCTAssertEqual(stack.visible(library.state.list(folder)).count, 1)
        let all = library.state.list(folder)
        let previous = try XCTUnwrap(library.state.cards[ids[0]]?.placement)
        var changed = previous.offset(300, -50)
        changed.z = 0
        let arranged = stack.placingCovers([ids[0]: changed], among: all)
        for c in all {
            XCTAssertEqual(arranged[c.id], c.placement?.offset(300, -50))
        }
        try library.undo()
        XCTAssertTrue(library.state.list(folder).allSatisfy { $0.stackID == nil })
        try library.redo()
        var changes = [UUID: Placement]()
        for card in library.state.list(folder) { changes[card.id] = card.placement?.offset(213, -31) }
        try library.place(changes, in: folder)
        library.endSession()
        library = nil
        library = try home.open()
        let backup = try Portable.backup(library.state, paths: library.paths, into: root)
        let restoredID = try Portable.restore(backup, home: home)
        let restored = try Library(paths: home.paths(for: restoredID))
        stack = BoardStacks(restored.state.list(folder))
        XCTAssertTrue(stack.isFolded(ids[0]))
        XCTAssertEqual(stack.cover(ids[1]), ids[0])
        try restored.separateStacks([ids[2]], in: folder)
        for id in ids {
            let p = try XCTUnwrap(restored.state.cards[id]?.placement)
            XCTAssertEqual(p.rect, placements[id]?.rect.offsetBy(dx: 213, dy: -31))
            XCTAssertNil(restored.state.cards[id]?.stackID)
        }
        let destination = try library.createFolder("看过的资料")
        try library.move([ids[2]], from: folder, to: destination)
        XCTAssertNil(library.state.cards[ids[2]]?.stackID)
        XCTAssertEqual(BoardStacks(library.state.list(folder)).members(ids[0]).count, 2)
        XCTAssertThrowsError(try library.makeStack(Set(ids), in: folder))
        try library.undo()
        XCTAssertEqual(BoardStacks(library.state.list(folder)).members(ids[0]).count, 3)
    }

    func testTimeShelfTracksActiveMonthsButExcludesTrashDraftsAndBrowsing() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let month = { (year: Int, m: Int) in calendar.date(from: DateComponents(year: year, month: m, day: 5))! }
        var state = LibraryState()
        let folder = Folder(name: "影展", modified: month(2026, 4))
        state.folders[folder.id] = folder
        var c = Card(folderID: folder.id, kind: .quote, title: "日期", body: "改到周末", at: month(2024, 12))
        c.modified = month(2025, 1)
        state.cards[c.id] = c
        var removed = Card(folderID: folder.id, kind: .note, title: "删除", at: month(2026, 1))
        removed.deletedAt = Date()
        state.cards[removed.id] = removed
        let e = Entry(folderID: folder.id, body: "开场时记得关灯", at: month(2025, 3))
        state.entries[e.id] = e
        let months = state.timeline(state.overview(), byYear: false, calendar: calendar)
        XCTAssertEqual(months.map { $0.start }.map { calendar.component(.month, from: $0) }, [3, 1, 12])
        XCTAssertEqual(months.first?.latest?.id, e.id)
        let years = state.timeline(state.overview(), byYear: true, calendar: calendar)
        XCTAssertEqual(years.map(\.count), [2, 1])
        XCTAssertEqual(years.first?.folders.map(\.id), [folder.id])
        state.folders[folder.id]?.archived = true
        XCTAssertTrue(state.timeline(state.overview(), byYear: true, calendar: calendar).isEmpty)
        XCTAssertEqual(state.timeline(state.overview(includingArchived: true), byYear: true, calendar: calendar).count, 2)
    }
    func testLegacyCardDecodesAndLaysOutWithoutChangingPreviousCoordinates() throws {
        let c = Card(kind: .file, title: "投影片.pdf", original: Original(name: "投影片.pdf", size: 128))
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as? [String: Any])
        dict.removeValue(forKey: "stackID")
        let item = try JSONDecoder().decode(Card.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertNil(item.stackID)
        let viewport = CGSize(width: 1280, height: 760)
        let layout = try XCTUnwrap(BoardLayout.initial([item], size: viewport)[c.id])
        XCTAssertGreaterThan(layout.height, 116)
        let camera = BoardLayout.fit([layout], in: viewport)
        XCTAssertEqual(camera.project(layout.rect).midX, viewport.width / 2, accuracy: 0.1)
    }
}

extension StudioTests {
    func testLocalMatchesBoundedExplainableAndFiltered() throws {
        var state = LibraryState()
        let project = Folder(name: "未完成")
        let other = Folder(name: "去年拍摄")
        var archived = Folder(name: "归档")
        archived.archived = true
        for f in [project, other, archived] { state.folders[f.id] = f }
        let date = Date(timeIntervalSince1970: 1720778800)
        let original = Card(folderID: project.id, kind: .link, title: "潮汐影展", body: "https://tide.example/1")
        let same = Card(folderID: other.id, kind: .link, title: "旧地址", body: original.body, at: date)
        let similar = Card(folderID: project.id, kind: .link, title: "节目单", body: "https://tide.example/time")
        let older = Card(
            folderID: archived.id, kind: .link, title: "旧地址", body: original.body, at: date.addingTimeInterval(-36000))
        var removed = Card(folderID: other.id, kind: .link, title: "删掉", body: original.body)
        removed.deletedAt = date
        let text = Card(folderID: other.id, kind: .quote, title: "潮汐", body: "潮汐影展放映时间")
        let entry = Entry(folderID: other.id, body: "今年的潮汐影展没有室内场")
        state.entries[entry.id] = entry
        for item in [original, same, similar, older, removed, text] { state.cards[item.id] = item }
        let hits = LocalReading.find([original], in: state)
        XCTAssertEqual(hits.count, 3)
        XCTAssertEqual(hits.first?.id, same.id)
        XCTAssertEqual(hits.first?.date, date)
        XCTAssertEqual(hits.first?.reason, "相同的网址")
        XCTAssertEqual(hits[1].id, similar.id)
        XCTAssertTrue(hits[1].reason.contains("tide.example"))
        XCTAssertFalse(hits.contains { $0.id == removed.id || $0.id == older.id || $0.id == original.id })
        XCTAssertTrue(LocalReading.find([original], in: state, includeArchive: true).contains { $0.id == older.id })
        let filtered = LocalReading.find([original], in: state, ignoring: [similar.id, same.id])
        XCTAssertEqual(Set(filtered.map(\.id)), [text.id, entry.id])
        XCTAssertEqual(filtered.first(where: \.isEntry)?.id, entry.id)
        XCTAssertEqual(LocalReading.find([original], in: state, excluding: [other.id]).map(\.id), [similar.id])
        XCTAssertEqual(LocalReading.find([original], in: state, excluding: [project.id]), [])
        XCTAssertEqual(
            LocalReading.find([original, same], in: state, ignoring: [text.id, entry.id]).map(\.id), [similar.id])
    }
    func testDigestQuotesSourceInOriginalOrderWithoutPrivatePaths() throws {
        let note = Card(kind: .note, title: "潮汐影展", body: "潮汐影展改在周末。请在七点之前到场。第二场是纪录片。\n准备环境声。潮汐影展的结尾要留白。")
        let file = Card(kind: .file, title: "会场安排", original: Original(name: "场次.pdf", size: 30))
        var hidden = Card(kind: .note, title: "已移除内容", body: "不要提取")
        hidden.deletedAt = Date()
        let intro = "第一场在小厅。\n露天场九点开始。"
        let result = LocalReading.digest([note, file, hidden], text: [file.id: intro])
        XCTAssertEqual(result.map(\.id), [note.id, file.id])
        XCTAssertEqual(result[0].source, note.title)
        XCTAssertTrue(result[0].plainText.contains(note.title))
        for (index, document) in [note.body, intro].enumerated() {
            XCTAssertLessThanOrEqual(result[index].lines.count, 2)
            var start = document.startIndex
            for line in result[index].lines {
                start = try XCTUnwrap(document.range(of: line, range: start..<document.endIndex)).upperBound
            }
        }
        let reference = try XCTUnwrap(LocalReading.digest([file]).first)
        XCTAssertTrue(reference.reference)
        XCTAssertEqual(reference.lines, ["场次.pdf"])
        XCTAssertFalse(reference.plainText.contains("/"))
        XCTAssertEqual(LocalReading.digest([note, note]).flatMap(\.lines).count, 4)
        XCTAssertEqual(LocalReading.digest([hidden]), [])
    }

    func testDigestNeverQuotesPrivateCommentsAndLabelsRecognizedText() throws {
        let comment = "个人判断：不同意。"
        let file = Card(
            kind: .file, title: "评审", comment: comment, original: Original(name: "评审.pdf", size: 30))
        let image = Card(kind: .image, title: "扫描件.png", comment: comment)
        let link = Card(kind: .link, title: "网页", body: "https://example.org/", comment: comment)
        let cards = [file, image, link]
        let references = LocalReading.digest(cards, text: [file.id: " \n ", link.id: "不能作为原文"])
        XCTAssertTrue(references.allSatisfy(\.reference))
        XCTAssertEqual(references.flatMap(\.lines), [file.filename, image.filename, link.body])
        let excerpt = "正式结论同意。"
        let ocr = "图片里的文字。"
        let result = LocalReading.digest(cards, text: [file.id: excerpt, image.id: ocr])
        XCTAssertEqual(result.flatMap(\.lines), [excerpt, ocr, link.body])
        XCTAssertFalse(result.map(\.plainText).joined().contains(comment))
        let scan = try XCTUnwrap(result.first { $0.id == image.id })
        XCTAssertTrue(scan.plainText.contains("图片识字"))
        XCTAssertTrue(scan.plainText.contains(image.title))
    }

    func testDigestPreservesDistinctSourcesForIdenticalLinesAndFilenames() throws {
        let first = Card(kind: .file, title: "报告.pdf", original: Original(name: "报告.pdf", size: 10))
        let second = Card(kind: .file, title: first.title, original: Original(name: first.filename, size: 20))
        let sentence = "相同的原句。"
        let cards = [first, first, second]
        let result = LocalReading.digest(cards, text: [first.id: sentence + sentence, second.id: sentence])
        XCTAssertEqual(result.map(\.id), [first.id, second.id])
        XCTAssertEqual(result.map(\.lines), [[sentence], [sentence]])
        let references = LocalReading.digest(cards)
        XCTAssertEqual(references.map(\.id), [first.id, second.id])
        for passages in [result, references] {
            XCTAssertEqual(Set(passages.map(\.plainText)).count, 2)
            XCTAssertTrue(passages.allSatisfy { $0.plainText.contains(first.filename) })
        }
    }
}

extension StudioTests {
    func testTablePreservesLiteralValuesNewlinesEscapedQuotesAndEmptyColumns() throws {
        let csv = "时间,地点,说明,\r\n19:00,\"北,门\",\"第一行\r\n第二行 \"\"回声\"\"\",=1+2\r\n21:00,,结束,\r\n"
        let result = try XCTUnwrap(TableContent(csv))
        XCTAssertEqual(result.headers, ["时间", "地点", "说明", "第 4 列"])
        XCTAssertEqual(result.rows, [["19:00", "北,门", "第一行\r\n第二行 \"回声\"", "=1+2"], ["21:00", "", "结束", ""]])
        XCTAssertFalse(result.truncated)
        let clipped = try XCTUnwrap(TableContent(csv, maxRows: 1, maxColumns: 2))
        XCTAssertTrue(clipped.truncated)
        XCTAssertEqual(clipped.rows, [["19:00", "北,门"]])
        XCTAssertEqual(TableContent("片名;片长\n海;23")?.separator, ";")
        XCTAssertEqual(TableContent("片名\t片长\n海\t23", tsv: true)?.rows, [["海", "23"]])
        XCTAssertNil(TableContent("没有分隔符\n单列"))
        XCTAssertNil(TableContent("name,type\n\"行,123"))
        XCTAssertNil(TableContent("x,y", maxRows: 0))
    }
}
