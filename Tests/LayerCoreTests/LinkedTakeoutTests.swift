import Foundation
import XCTest

@testable import LayerCore

final class LinkedTakeoutTests: XCTestCase {
    private let source = Folder(name: "影展")
    private let other = Folder(name: "场地")

    private func fixture(_ cards: [Card]) -> (LibraryState, UUID) {
        var state = LibraryState()
        for folder in [source, other] { state.folders[folder.id] = folder }
        for card in cards { state.cards[card.id] = card }
        var entry = Entry(folderID: source.id, body: "仅在续记里保留的讨论")
        entry.cardIDs = cards.map(\.id)
        state.entries[entry.id] = entry
        return (state, entry.id)
    }

    func testOnlyAvailableOriginalsArePreselected() throws {
        let text = Card(folderID: source.id, kind: .note, title: "新文案")
        let image = Card(folderID: source.id, kind: .image, title: "海报")
        let file = Card(folderID: source.id, kind: .file, title: "手册")
        let moved = Card(folderID: other.id, kind: .quote, title: "旧文案")
        var deleted = Card(folderID: source.id, kind: .quote, title: "已移除")
        deleted.deletedAt = Date()
        var (state, id) = fixture([text, moved, image, file, deleted])
        let links = try XCTUnwrap(LinkedTakeout(id, in: state))
        XCTAssertEqual(links.rows.count, 5)
        XCTAssertTrue(links.rows[1].moved)
        XCTAssertNil(links.rows.last?.card)
        XCTAssertEqual(links.defaults([:]), [text.id])
        XCTAssertEqual(links.available([:]), [text.id, moved.id])
        let checks = [image.id: true, file.id: false]
        XCTAssertEqual(links.defaults(checks), [text.id, image.id])
        XCTAssertNil(links.confirmed([deleted.id], checks: checks, in: state))
        XCTAssertNil(links.confirmed([text.id, file.id], checks: checks, in: state))
        XCTAssertNil(links.confirmed([text.id, image.id], checks: [:], in: state))
        XCTAssertEqual(links.confirmed([moved.id], checks: checks, in: state), [moved])

        state.folders[other.id]?.archived = true
        state.folders[source.id]?.archived = true
        let archived = try XCTUnwrap(LinkedTakeout(id, in: state))
        XCTAssertTrue(archived.defaults(checks).isEmpty)
        XCTAssertTrue(archived.rows[0].archived)
        XCTAssertTrue(archived.rows[1].archived)
        XCTAssertEqual(archived.confirmed([text.id, moved.id], checks: checks, in: state), [text, moved])
    }

    func testExplicitSubsetKeepsLinkOrderAndDoesNotExpandStacksOrExportComments() throws {
        var first = Card(folderID: other.id, kind: .quote, title: "摘录", body: "先看", comment: "私注")
        var sibling = Card(folderID: other.id, kind: .quote, title: "同叠", body: "不取这张")
        first.stackID = UUID()
        sibling.stackID = first.stackID
        let file = Card(folderID: source.id, kind: .file, title: "手册.pdf")
        let last = Card(folderID: source.id, kind: .note, title: "便笺", body: "再看")
        var (state, id) = fixture([first, file, sibling, last])
        state.entries[id]?.cardIDs?.append(first.id)
        let links = try XCTUnwrap(LinkedTakeout(id, in: state))
        let checks = [file.id: true]
        let cards = try XCTUnwrap(links.confirmed([last.id, file.id, first.id], checks: checks, in: state))
        XCTAssertEqual(cards.map(\.id), [first.id, file.id, last.id])
        XCTAssertEqual(TransferSelection(cards).fullList, "先看\n\n文件 · 手册.pdf\n\n再看")
        XCTAssertNil(links.confirmed([], checks: checks, in: state))
        XCTAssertNil(links.confirmed([first.id, UUID()], checks: checks, in: state))
    }

    func testChangesBeforeConfirmationRejectWholeRequest() throws {
        let first = Card(folderID: source.id, kind: .quote, title: "第一张")
        let second = Card(folderID: other.id, kind: .quote, title: "第二张")
        let (state, id) = fixture([first, second])
        let links = try XCTUnwrap(LinkedTakeout(id, in: state))
        let changes: [(inout LibraryState) -> Void] = [
            { $0.cards[first.id]?.folderID = self.other.id },
            { $0.cards[second.id]?.deletedAt = Date() },
            { $0.cards[second.id]?.body = "已修改" },
            { $0.folders[self.other.id]?.deletedAt = Date() },
            { $0.folders[self.other.id]?.archived = true },
            { $0.entries[id]?.cardIDs = [first.id] },
            { $0.entries[id]?.cardIDs = [second.id, first.id] },
            { $0.entries[id]?.deletedAt = Date() },
            { $0.folders[self.source.id]?.deletedAt = Date() }
        ]
        for change in changes {
            var changed = state
            change(&changed)
            XCTAssertNil(links.confirmed([first.id, second.id], checks: [:], in: changed))
        }
    }

    func testRecheckUsesReferencedOriginalAndVerifiedImageNotPreview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LibraryPaths(root: root)
        try paths.prepare()
        let url = root.appendingPathComponent("手册.txt")
        let data = Data("原件".utf8)
        try data.write(to: url)
        let file = Card(folderID: other.id, kind: .file, title: "手册", original: try References.make(url))
        let image = ImageFile(
            hash: Media.checksum(data), format: "png", pixelWidth: 1, pixelHeight: 1, byteCount: data.count)
        let card = Card(folderID: source.id, kind: .image, title: "海报", image: image)
        try data.write(to: paths.url(image))
        try data.write(to: paths.thumbnail(image))
        let before = await LinkedTakeout.check(file, paths: paths)
        let intact = await LinkedTakeout.check(card, paths: paths)
        XCTAssertTrue(before && intact)
        try FileManager.default.removeItem(at: url)
        try Data("损坏".utf8).write(to: paths.url(image))
        let after = await LinkedTakeout.check(file, paths: paths)
        let damaged = await LinkedTakeout.check(card, paths: paths)
        XCTAssertFalse(after)
        XCTAssertFalse(damaged)
    }
}
