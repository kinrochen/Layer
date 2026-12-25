import XCTest

@testable import LayerCore

final class ModelTests: XCTestCase {
    func testVerbatimTextAndNames() {
        let a = Card(kind: .quote, title: "选段", body: "  场次\n\n在 19:00\n")
        XCTAssertEqual(a.plainText, "  场次\n\n在 19:00\n")
        XCTAssertEqual(a.body.layerTitle, "场次")
        XCTAssertFalse(a.sameContent(as: Card(kind: .note, title: "", body: a.body.stripped)))
        XCTAssertEqual("ＡＢ Full-WIDTH  全角".normalizedSearch, "ab full-width  全角")
    }
    func testFolderOverviewCombinesFiltersWithoutLeakingTrashedOrUnpublishedText() throws {
        var state = LibraryState()
        let now = Date()
        var album = Folder(name: "新年 FILM 影展")
        var old = Folder(name: "上周影展", modified: now.addingTimeInterval(-8 * 86400))
        var archive = Folder(name: "往年影展")
        archive.archived = true
        var removed = Folder(name: "废弃影展")
        removed.deletedAt = now
        for folder in [album, old, archive, removed] { state.folders[folder.id] = folder }
        var photo = Card(folderID: album.id, kind: .image, title: "灯塔")
        photo.rank = 1
        var quote = Card(folderID: album.id, kind: .quote, title: "摘录", body: "放映安排")
        quote.rank = 2
        var file = Card(folderID: album.id, kind: .file, title: "过期手册")
        file.deletedAt = now
        for card in [photo, quote, file] { state.cards[card.id] = card }
        var draft = Draft(id: old.id, folderID: old.id, purpose: .addEntry)
        draft.body = "没有提交"
        state.drafts[draft.key] = draft
        let note = Entry(folderID: album.id, body: "先改窄屏")
        var deleted = Entry(folderID: album.id, body: "已删除")
        deleted.deletedAt = now
        for entry in [note, deleted] { state.entries[entry.id] = entry }
        XCTAssertEqual(state.overview().map(\.id), [album.id, old.id])
        XCTAssertEqual(state.overview(includingArchived: true).count, 3)
        XCTAssertEqual(state.overview(modifiedSince: now.addingTimeInterval(-86400)).count, 1)
        XCTAssertEqual(state.overview(containing: .entry).map(\.id), [album.id])
        XCTAssertTrue(state.overview(containing: .file).isEmpty)
        let item = try XCTUnwrap(state.overview(matching: "　ｆｉｌｍ  影展", containing: .text).first)
        XCTAssertEqual(item.cover?.id, photo.id)
        XCTAssertEqual(item.latest?.id, note.id)
        XCTAssertEqual(item.count, 2)
        album.coverID = quote.id
        state.folders[album.id] = album
        XCTAssertEqual(state.overview().first?.cover?.id, quote.id)
        old.archived = true
        state.folders[old.id] = old
        XCTAssertEqual(state.overview().count, 1)
    }
}
