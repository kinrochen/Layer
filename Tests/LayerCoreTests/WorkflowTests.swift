import Foundation
import XCTest

@testable import LayerCore

final class WorkflowTests: XCTestCase {
    func testExplicitFolderSurvivesRelaunchAndUnrelatedActivity() throws {
        let inbox = Folder(id: Folder.inboxID, name: "暂存区")
        let project = Folder(name: "上次选中")
        let other = Folder(name: "另一个工作夹")
        var history = FolderHistory()
        XCTAssertEqual(history.lastOpenedID, inbox.id)
        history.didOpen(project)
        history.use(other)
        history.togglePin(other)
        let saved = try JSONEncoder().encode(history)
        history = try JSONDecoder().decode(FolderHistory.self, from: saved)
        XCTAssertEqual(history.lastOpenedID, project.id)
        XCTAssertEqual(history.recent.first, other.id)
        XCTAssertEqual(history.pinned.first, other.id)

        history.didOpen(inbox)
        history.use(project)
        let updated = try JSONEncoder().encode(history)
        history = try JSONDecoder().decode(FolderHistory.self, from: updated)
        XCTAssertEqual(history.lastOpenedID, inbox.id)
        XCTAssertEqual(history.recent.first, project.id)
    }

    func testLegacyHistoryRestoresPreviousProjectOnlyUntilANewChoice() throws {
        let inbox = Folder(id: Folder.inboxID, name: "暂存区")
        let project = Folder(name: "上次选中")
        let other = Folder(name: "置顶")
        let legacy = try JSONEncoder().encode(["recent": [project.id, other.id], "pinned": [other.id]])
        var history = try JSONDecoder().decode(FolderHistory.self, from: legacy)
        XCTAssertEqual(history.lastOpenedID, project.id)
        XCTAssertEqual(history.pinned, [other.id])
        history.didOpen(inbox)
        let migrated = try JSONEncoder().encode(history)
        XCTAssertEqual(try JSONDecoder().decode(FolderHistory.self, from: migrated).lastOpenedID, inbox.id)
        let empty = Data(#"{"recent":[],"pinned":[]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(FolderHistory.self, from: empty).lastOpenedID, inbox.id)
    }

    func testLastOpenedIDTracksRenameAndFallsBackForUnavailableFolders() {
        let inbox = Folder(id: Folder.inboxID, name: "暂存区")
        let project = Folder(name: "项目")
        let other = Folder(name: "另一个项目")
        var state = LibraryState()
        for item in [inbox, project, other] { state.folders[item.id] = item }
        var history = FolderHistory()
        history.didOpen(other)
        history.didOpen(project)
        state.folders[project.id]?.name = "已改名"
        history.prune(state)
        XCTAssertEqual(history.lastOpenedID, project.id)
        state.folders[project.id]?.archived = true
        history.prune(state)
        XCTAssertEqual(history.lastOpenedID, inbox.id)
        XCTAssertEqual(history.recent, [other.id])
        history.didOpen(other)
        history.didOpen(state.folders[project.id]!)
        XCTAssertEqual(history.lastOpenedID, other.id)
        state.folders[other.id]?.deletedAt = Date()
        history.prune(state)
        XCTAssertEqual(history.lastOpenedID, inbox.id)
        history.didOpen(project)
        state.folders.removeValue(forKey: project.id)
        history.prune(state)
        XCTAssertEqual(history.lastOpenedID, inbox.id)
    }

    func testRecencyAndPinAreIndependentOfModificationOrder() throws {
        let a = Folder(name: "昨天使用", modified: .distantPast)
        let b = Folder(name: "最新修改", modified: .distantFuture)
        let inbox = Folder(id: Folder.inboxID, name: "暂存区")
        var state = LibraryState()
        for folder in [a, b, inbox] { state.folders[folder.id] = folder }
        var history = FolderHistory()
        history.use(a)
        history.use(b)
        history.use(a)
        history.use(inbox)
        XCTAssertEqual(history.recent, [a.id, b.id])
        history.togglePin(b)
        XCTAssertEqual(history.ordered(state).map(\.id), [b.id, a.id])
        XCTAssertEqual(history.recent.first, a.id)
        let data = try JSONEncoder().encode(history)
        history = try JSONDecoder().decode(FolderHistory.self, from: data)
        state.folders[b.id]?.archived = true
        history.prune(state)
        XCTAssertEqual(history.ordered(state).map(\.id), [a.id])
        XCTAssertTrue(history.pinned.isEmpty)
        state.folders[a.id]?.deletedAt = Date()
        history.prune(state)
        XCTAssertTrue(history.recent.isEmpty)
    }

    func testMixedSelectionSeparatesAttachmentsAndStaysPrivate() {
        let room = Folder.inboxID
        let quote = Card(folderID: room, kind: .quote, title: "摘录", body: "第一行\n第二行", comment: "内部备注")
        let image = Card(folderID: room, kind: .image, title: "截图.png")
        let web = Card(folderID: room, kind: .link, title: "参考", body: "https://layer.example")
        let pdf = Card(folderID: room, kind: .file, title: "报告.pdf")
        let group = TransferSelection([quote, image, web, pdf])
        XCTAssertEqual(group.textContent, "第一行\n第二行\n\n参考\nhttps://layer.example")
        XCTAssertEqual(group.attachments, [image, pdf])
        XCTAssertEqual(group.previewOrder, [quote.id, web.id, image.id, pdf.id])
        XCTAssertEqual(TransferSelection([quote, image, web]).previewOrder, [quote.id, web.id, image.id])
        XCTAssertEqual(group.fullList, "第一行\n第二行\n\n图片 · 截图.png\n\n参考\nhttps://layer.example\n\n文件 · 报告.pdf")
        XCTAssertTrue(TransferSelection([image, pdf]).textContent.isEmpty)
        XCTAssertFalse(TransferSelection([quote]).fullList.contains("内部备注"))
    }

    func testInboxPeriodsUseLocalDaysAndStableCardOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 3, day: 9, hour: 1)))
        let cards = try [0, -1, -2, -6, -7].map { d in
            Card(
                folderID: Folder.inboxID, kind: .note, title: "\(d)",
                at: try XCTUnwrap(calendar.date(byAdding: .day, value: d, to: now)))
        }
        let groups = InboxPeriod.group(cards, now: now, calendar: calendar)
        XCTAssertEqual(InboxPeriod.allCases.flatMap { groups[$0] ?? [] }, cards)
        XCTAssertEqual(groups[.recent]?.map(\.title), ["-2", "-6"])
        XCTAssertEqual(groups[.earlier], [cards[4]])
    }

    func testOrganizerQuickLookFollowsVisibleSectionsWithoutChangingMoveSelection() throws {
        let now = Date(timeIntervalSinceReferenceDate: 755_000_000)
        let old = Card(folderID: Folder.inboxID, kind: .quote, title: "旧资料", at: now.addingTimeInterval(-12 * 86400))
        let web = Card(folderID: Folder.inboxID, kind: .link, title: "网址", at: now)
        let quote = Card(folderID: Folder.inboxID, kind: .quote, title: "摘录", at: now)
        let all = [old, web, quote]
        let selected: Set<UUID> = [old.id, web.id]
        let sections = InboxSections(all, filter: nil, now: now)
        XCTAssertEqual(sections.previewOrder(selection: [], pointingAt: nil), [web.id, quote.id, old.id])
        XCTAssertEqual(sections.previewOrder(selection: selected, pointingAt: nil), [web.id, old.id])
        XCTAssertEqual(sections.previewOrder(selection: selected, pointingAt: quote.id), [web.id, quote.id, old.id])
        let filtered = InboxSections(all, filter: .quote, now: now)
        XCTAssertEqual(filtered.previewOrder(selection: selected, pointingAt: web.id), [old.id])
        XCTAssertEqual(filtered.previewOrder(selection: [web.id], pointingAt: nil), [quote.id, old.id])
        XCTAssertTrue(InboxSections(all, filter: .file).previewOrder(selection: selected, pointingAt: nil).isEmpty)
    }

    func testLegacyEntryAndDraftHaveNoLinks() throws {
        let entry = Entry(folderID: Folder.inboxID, body: "旧续记")
        let draft = Draft(id: Folder.inboxID, folderID: Folder.inboxID, purpose: .addEntry)
        let data = try PropertyListEncoder().encode(entry)
        let fields = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        XCTAssertNil(fields?["cardIDs"])
        XCTAssertNil(try PropertyListDecoder().decode(Entry.self, from: data).cardIDs)
        XCTAssertNil(try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft)).cardIDs)
    }

    func testLinksAcrossDraftRelaunchMoveTrashUndoEditAndBackup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = LibraryHome(root: root)
        var library: Library! = try home.open()
        let inbox = Folder.inboxID
        let f = try library.createFolder("搬家", moving: [], from: inbox)
        let prepared = try Intake(paths: library.paths).prepare([.text("A"), .text("B")])
        let ids = try library.insert(prepared, into: inbox).added
        XCTAssertEqual(ids.count, 2)
        var draft = Draft(id: inbox, folderID: inbox, purpose: .addEntry)
        draft.body = "先核对 A，再看 B"
        draft.cardIDs = ids + ids
        try library.saveDraft(draft)
        library.endSession()
        library = nil
        library = try home.open()
        XCTAssertEqual(library.state.drafts[draft.key]?.cardIDs, ids + ids)
        let entry = try library.submit(try XCTUnwrap(library.state.drafts[draft.key]))
        XCTAssertEqual(library.state.entries[entry]?.cardIDs, ids)
        try library.move([ids[0]], from: inbox, to: f)
        XCTAssertEqual(library.state.activeCard(ids[0])?.folderID, f)
        XCTAssertEqual(library.state.referencing(ids[0]).first?.id, entry)
        try library.removeCards([ids[0]])
        XCTAssertNil(library.state.activeCard(ids[0]))
        XCTAssertEqual(library.state.entries[entry]?.cardIDs, ids)
        try library.undo()
        XCTAssertNotNil(library.state.activeCard(ids[0]))
        var edit = Draft(id: entry, folderID: inbox, purpose: .editEntry)
        edit.basedOn = library.state.entries[entry]?.modified
        edit.body = "只保留一句"
        edit.cardIDs = []
        try library.submit(edit)
        XCTAssertTrue(library.state.referencing(ids[0]).isEmpty)
        try library.undo()
        let backup = try Portable.backup(library.state, paths: library.paths, into: root)
        let restoredID = try Portable.restore(backup, home: home)
        let restored = try Library(paths: home.paths(for: restoredID))
        XCTAssertEqual(restored.state.entries[entry]?.cardIDs, ids)
        XCTAssertEqual(restored.state.referencing(ids[0]).first?.body, draft.body)
        XCTAssertEqual(restored.state.activeCard(ids[0])?.folderID, f)
        var missing = Draft(id: inbox, folderID: inbox, purpose: .addEntry)
        missing.body = "不应静默保存已消失的关联"
        missing.cardIDs = [UUID()]
        XCTAssertThrowsError(try restored.submit(missing))
    }
}
