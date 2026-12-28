import XCTest

@testable import LayerCore

final class SearchScopeTests: XCTestCase {
    func testCurrentFolderFiltersBeforePageLimit() {
        let here = Folder(name: "本次放映"), other = Folder(name: "资料库")
        var state = LibraryState()
        state.folders = [here.id: here, other.id: other]
        let local = Card(folderID: here.id, kind: .note, title: "安排", body: "明天再确认场次")
        state.cards[local.id] = local
        for number in 1...121 {
            let exact = Card(folderID: other.id, kind: .note, title: "场次", body: "第 \(number) 场")
            state.cards[exact.id] = exact
        }
        let index = SearchIndex(state)
        // The first page and its extra row for hasMore are all stronger, outside hits.
        let global = index.find("场次", current: here.id, limit: 121)
        XCTAssertEqual(global.count, 121)
        XCTAssertTrue(global.allSatisfy { $0.folderID == other.id && $0.relevance == 0 })
        XCTAssertEqual(index.find("场次", current: here.id, limit: 122).last?.id, local.id)

        let scoped = index.find("场次", current: here.id, scope: .currentFolder, limit: 121)
        XCTAssertEqual(scoped.map(\.id), [local.id])
        XCTAssertEqual(scoped.first?.relevance, 2)
    }

    func testInboxScopeFiltersEntriesAndRecognizedImageText() {
        let inbox = Folder(id: Folder.inboxID, name: "暂存区"), other = Folder(name: "海报")
        var state = LibraryState()
        state.folders = [inbox.id: inbox, other.id: other]
        let image = Card(folderID: inbox.id, kind: .image, title: "样片")
        let outside = Card(folderID: other.id, kind: .image, title: "封面")
        state.cards = [image.id: image, outside.id: outside]
        let entry = Entry(folderID: inbox.id, body: "核对海报")
        let foreign = Entry(folderID: other.id, body: "海报已确认")
        state.entries = [entry.id: entry, foreign.id: foreign]
        let index = SearchIndex(state)
        let words = [image.id: "影展海报", outside.id: "电影海报"]

        XCTAssertEqual(
            index.find("海报", current: inbox.id, scope: .currentFolder, filter: .image, imageWords: words).map(\.id),
            [image.id])
        XCTAssertEqual(index.find("海报", current: inbox.id, scope: .currentFolder).map(\.id), [entry.id])
        XCTAssertEqual(index.find("海报", current: other.id, scope: .currentFolder, filter: .entry).map(\.id), [foreign.id])
        XCTAssertTrue(index.find("海报", current: inbox.id, scope: .currentFolder, filter: .folder).isEmpty)
    }

    func testRecognizedHanCharactersAcrossGapsAndMixedMetadata() {
        let folder = Folder(name: "设计参考")
        let image = Card(folderID: folder.id, kind: .image, title: "截图", comment: "待整理")
        let note = Card(folderID: folder.id, kind: .note, title: "笔记", body: "豆 包")
        var state = LibraryState()
        state.folders = [folder.id: folder]
        state.cards = [image.id: image, note.id: note]
        let index = SearchIndex(state)
        let prefix = String(repeating: "活动资料🎬", count: 40)
        for gap in ["", " ", "\n", "\r\n", "　"] {
            let text = prefix + "@豆\(gap)包：网页设计 Ｆｉｇｍａ"
            let hits = index.find("截图 待整理 豆包 FIGMA", current: folder.id, imageWords: [image.id: text])
            XCTAssertEqual(hits.map(\.id), [image.id])
            XCTAssertEqual(hits.first?.relevance, 2)
            XCTAssertTrue(hits.first?.excerpt.contains("图片文字 · …") == true)
            XCTAssertTrue(hits.first?.excerpt.contains("@豆包：网页设计") == true)
        }
        XCTAssertTrue(index.find("豆包", current: folder.id).isEmpty)
        XCTAssertTrue(index.find("豆包", current: folder.id, imageWords: [note.id: "豆包", image.id: "豆、包"]).isEmpty)
        XCTAssertTrue(index.find("DarkMode", current: folder.id, imageWords: [image.id: "Dark Mode"]).isEmpty)
        XCTAssertTrue(index.find("图片文字", current: folder.id, imageWords: [image.id: "截图"]).isEmpty)
    }

    func testArchiveToggleDoesNotWidenCurrentFolderScopeOrIncludeDeletedItems() {
        var here = Folder(name: "影展归档")
        here.archived = true
        let other = Folder(name: "影展")
        var state = LibraryState()
        state.folders = [here.id: here, other.id: other]
        let note = Card(folderID: here.id, kind: .note, title: "影展记录")
        var deleted = Card(folderID: here.id, kind: .quote, title: "影展")
        deleted.deletedAt = Date()
        state.cards = [note.id: note, deleted.id: deleted]
        let index = SearchIndex(state)

        XCTAssertTrue(index.find("影展", current: here.id, scope: .currentFolder).isEmpty)
        let results = index.find("影展", current: here.id, scope: .currentFolder, includeArchived: true)
        XCTAssertEqual(Set(results.map(\.id)), [here.id, note.id])
        XCTAssertEqual(
            index.find("影展", current: here.id, scope: .currentFolder, filter: .text, includeArchived: true).map(\.id),
            [note.id])
        state.folders[here.id]?.deletedAt = Date()
        XCTAssertTrue(SearchIndex(state).find("影展", current: here.id, scope: .currentFolder, includeArchived: true).isEmpty)
    }
}
