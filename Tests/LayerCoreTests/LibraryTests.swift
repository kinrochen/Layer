import CoreGraphics
import XCTest

@testable import LayerCore

final class LibraryTests: XCTestCase {
    private var temp: URL!
    private var home: LibraryHome!
    private var store: Library!
    private var intake: Intake { Intake(paths: store.paths) }

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        home = LibraryHome(root: temp)
        store = try home.open()
    }
    override func tearDownWithError() throws {
        store = nil
        if let temp { try? FileManager.default.removeItem(at: temp) }
    }
    private let inbox = Folder.inboxID
    private func picture(width: Int = 400, height: Int = 225) throws -> URL {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.56, blue: 0.89, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = temp.appendingPathComponent("海面余晖.png")
        try Media.png(XCTUnwrap(context.makeImage())).write(to: url)
        return url
    }
    @discardableResult
    private func add(_ inputs: [Incoming], to folder: UUID = Folder.inboxID) throws -> BatchResult {
        try store.insert(intake.prepare(inputs), into: folder)
    }
    private func restart() throws {
        store = nil
        store = try home.open()
    }

    func testReferenceRefreshBatchesMetadataAndSkipsNewerRelinks() throws {
        let first = temp.appendingPathComponent("海边.pdf")
        let second = temp.appendingPathComponent("灯塔.pdf")
        let replacement = temp.appendingPathComponent("新手册.pdf")
        for url in [first, second, replacement] { try Data(url.lastPathComponent.utf8).write(to: url) }
        let ids = try add([.file(first), .file(second)]).added
        let prior = store.state.list(inbox)
        let changed = try References.make(replacement)
        try store.relink(ids[0], to: changed)
        let before = store.undoID
        let modified = store.state.cards[ids[1]]?.modified
        let original = try XCTUnwrap(store.state.cards[ids[1]]?.original)
        var resolved = original
        resolved.size = 8827
        try store.refreshReferences([ids[0]: original, ids[1]: resolved], matching: prior)
        XCTAssertEqual(store.state.cards[ids[0]]?.original, changed)
        XCTAssertEqual(store.state.cards[ids[1]]?.original, resolved)
        XCTAssertEqual(store.undoID, before)
        XCTAssertEqual(store.state.cards[ids[1]]?.modified, modified)
        try store.undo()
        XCTAssertEqual(store.state.cards[ids[1]]?.original, resolved)
        XCTAssertEqual(store.state.cards[ids[0]]?.original?.name, first.lastPathComponent)
        try restart()
        XCTAssertEqual(store.state.cards[ids[1]]?.original, resolved)
    }

    func testFileDraftFollowsRelinkUndoAndRedoWithoutLosingLaterEdits() throws {
        let url = temp.appendingPathComponent("初稿.pdf")
        try Data("示例".utf8).write(to: url)
        let id = try add([.file(url)]).added[0]
        let card = try XCTUnwrap(store.state.cards[id])
        var draft = Draft(id: id, folderID: inbox, purpose: .editCard)
        draft.title = card.title
        draft.comment = "第一处"
        draft.basedOn = card.modified
        try store.saveDraft(draft)
        let replacement = Original(name: "修订版.pdf", size: 18)
        try store.relink(id, to: replacement)
        var edited = try XCTUnwrap(store.state.drafts[draft.key])
        XCTAssertEqual(edited.title, replacement.name)
        edited.comment += "，第二处"
        edited.modified = draft.modified.addingTimeInterval(1)
        try store.saveDraft(edited)
        try store.undo()
        XCTAssertEqual(store.state.drafts[draft.key]?.basedOn, card.modified)
        XCTAssertEqual(store.state.drafts[draft.key]?.title, card.title)
        XCTAssertEqual(store.state.drafts[draft.key]?.comment, edited.comment)
        try store.redo()
        try restart()
        try store.submit(try XCTUnwrap(store.state.drafts[draft.key]))
        XCTAssertEqual(store.state.cards[id]?.title, replacement.name)
        XCTAssertEqual(store.state.cards[id]?.original, replacement)
        XCTAssertEqual(store.state.cards[id]?.comment, edited.comment)
        XCTAssertNil(store.state.drafts[draft.key])
    }

    func testFileDraftKeepsCustomTitleAcrossRefreshAndRejectsOtherConflicts() throws {
        let url = temp.appendingPathComponent("封面.pdf")
        try Data("示例".utf8).write(to: url)
        let id = try add([.file(url)]).added[0]
        let card = try XCTUnwrap(store.state.cards[id])
        var draft = Draft(id: id, folderID: inbox, purpose: .editCard)
        draft.title = "我自己的标题"
        draft.comment = "新的批注"
        draft.basedOn = card.modified
        try store.saveDraft(draft)
        let folder = try store.createFolder("迁移项目", moving: [id])
        var renamed = try XCTUnwrap(card.original)
        renamed.name = "原件改名.pdf"
        try store.refreshReferences([id: renamed], matching: store.state.list(folder))
        try store.undo()
        XCTAssertEqual(store.state.cards[id]?.title, renamed.name)
        XCTAssertEqual(store.state.drafts[draft.key]?.folderID, inbox)
        try store.redo()
        try store.submit(try XCTUnwrap(store.state.drafts[draft.key]))
        XCTAssertEqual(store.state.cards[id]?.title, draft.title)
        XCTAssertEqual(store.state.cards[id]?.comment, draft.comment)
        XCTAssertEqual(store.state.cards[id]?.original, renamed)

        var stale = Draft(id: id, folderID: folder, purpose: .editCard)
        stale.basedOn = card.modified
        stale.comment = "不应覆盖新批注"
        try store.saveDraft(stale)
        try store.relink(id, to: Original(name: renamed.name, size: 128))
        XCTAssertThrowsError(try store.submit(try XCTUnwrap(store.state.drafts[stale.key])))
        XCTAssertEqual(store.state.cards[id]?.comment, draft.comment)
    }

    func testA03RelaunchWithFourTypes() throws {
        let image = try picture()
        let pdf = temp.appendingPathComponent("手册.pdf")
        try Data("example".utf8).write(to: pdf)
        let text = "  把今晚场次放到首屏\n日期下一行。\n"
        let url = "https://tide.example/schedule?day=24#1"
        let result = try add([.file(image), .web(url, title: "排期"), .text(text), .file(pdf)])
        XCTAssertEqual(result.added.count, 4)
        try FileManager.default.removeItem(at: image)
        try restart()
        let cards = store.state.list(inbox)
        XCTAssertEqual(cards.map(\.kind), [.image, .link, .quote, .file])
        XCTAssertEqual(cards.map(\.id), result.added)
        XCTAssertEqual(cards[1].body, url)
        XCTAssertEqual(cards[2].body, text)
        XCTAssertEqual(cards[3].original?.name, "手册.pdf")
        XCTAssertNotNil(References.resolve(cards[3].original))
        XCTAssertNotNil(Media.thumbnail(store.paths.url(try XCTUnwrap(cards[0].image))))
        XCTAssertNil(store.undoName)
        let checklist = Portable.checklist(cards)
        XCTAssertFalse(checklist.contains(temp.path))
        XCTAssertTrue(checklist.contains("排期\n" + url))
        XCTAssertEqual(Portable.checklist([cards[2]]), text)
    }
    func testA04MixedUndoAndLimits() throws {
        try add([.text("已有")])
        let mix = try add([.text("a"), .text("b"), .text("c"), .text("已有"), .unsupported("无法读取")])
        XCTAssertEqual(mix.summary, "已收 3 项，重复 1 项，失败 1 项")
        XCTAssertEqual(store.state.list(inbox).map(\.body), ["a", "b", "c", "已有"])
        try store.undo()
        XCTAssertEqual(store.state.list(inbox).map(\.body), ["已有"])
        try store.redo()
        XCTAssertEqual(store.state.list(inbox).count, 4)
        var other = Preparation()
        other.accepted = mix.duplicates
        try store.insert(other, into: inbox, allowDuplicates: true)
        XCTAssertEqual(store.state.list(inbox).count, 5)
        XCTAssertThrowsError(try add((0...50).map { .text("\($0)") }))
        XCTAssertEqual(store.state.list(inbox).count, 5)
        let large = try add([
            .text(String(repeating: "中", count: 400_000)), .text("\n\n"), .text("file:///tmp/A"), .text("/tmp/A")
        ])
        XCTAssertEqual(large.failures.count, 2)
        XCTAssertEqual(store.state.list(inbox).prefix(2).map(\.kind), [.quote, .quote])
        XCTAssertNil(Addresses.web("javascript:alert(1)"))
        XCTAssertNil(Addresses.web("https://tide.example/ test"))
        XCTAssertNil(Addresses.web("https://"))
        XCTAssertNotNil(Addresses.web("https://中文.example/场次"))
    }
    func testCancelStopsOnlyUnpreparedItems() throws {
        var count = 0
        let p = try intake.prepare(
            [.text("一"), .text("二"), .text("三")], isCancelled: { count == 2 }, progress: { count = $0 })
        XCTAssertEqual(p.cancelled, 1)
        try store.insert(p, into: inbox)
        XCTAssertEqual(store.state.list(inbox).map(\.body), ["一", "二"])
        try store.undo()
        XCTAssertTrue(store.state.list(inbox).isEmpty)
    }
    func testA07A08LayoutOwnershipAndUndo() throws {
        let ids = try add([.file(picture()), .text("摘要"), .text("https://example.com"), .text("意见")]).added
        try store.ensureLayout(inbox, in: CGSize(width: 1020, height: 600))
        let layouts = store.state.list(inbox).compactMap(\.placement)
        XCTAssertEqual(layouts.count, 4)
        XCTAssertLessThan(layouts[0].x, layouts[1].x)
        try store.place([ids[0]: layouts[0].offset(28, -9)], in: inbox)
        try store.undo()
        XCTAssertEqual(store.state.list(inbox).compactMap(\.placement), layouts)
        let folder = try store.createFolder("测试", moving: Array(ids.prefix(2)))
        XCTAssertEqual(store.state.list(inbox).count, 2)
        XCTAssertEqual(store.state.list(folder).count, 2)
        try store.move(Array(ids.suffix(2)), from: inbox, to: folder)
        XCTAssertTrue(store.state.list(inbox).isEmpty)
        XCTAssertEqual(store.state.list(folder).count, 4)
        XCTAssertEqual(store.state.cards.count, 4)
        try store.undo()
        try store.undo()
        XCTAssertNil(store.state.folder(folder))
        XCTAssertEqual(store.state.list(inbox).map(\.id), ids)
        try store.redo()
        try store.redo()
        let original = try XCTUnwrap(store.state.folder(folder))
        var view = original.position
        view.camera = Camera(x: 18, y: 26, zoom: 1.35)
        view.selection = [ids[0]]
        try store.savePosition(view, in: folder)
        try restart()
        XCTAssertEqual(store.state.folder(folder)?.position, view)
        XCTAssertEqual(store.state.folder(folder)?.modified, original.modified)
    }
    func testInvalidCanvasChangesRemainAtomicAndDoNotBreakBackups() throws {
        let ids = try add([.text("第一张"), .text("第二张")]).added
        try store.ensureLayout(inbox, in: CGSize(width: 970, height: 595))
        let stable = store.state
        let operation = store.undoID
        let frame = try XCTUnwrap(stable.cards[ids[0]]?.placement)
        for invalid in [
            Placement(x: 0, y: 0, width: 160, height: 40, z: .max),
            Placement(x: .nan, y: 0, width: 320, height: 200, z: 0),
            Placement(x: 0, y: 1e12, width: 320, height: 200, z: 0),
            Placement(x: 0, y: 0, width: 721, height: 200, z: 0)
        ] {
            XCTAssertThrowsError(try store.place([ids[0]: frame.offset(40, 0), ids[1]: invalid], in: inbox))
        }
        var position = ReadingPosition()
        for zoom in [Double.nan, .infinity, 0, -1, 3] {
            position.camera.zoom = zoom
            XCTAssertThrowsError(try store.savePosition(position, in: inbox))
        }
        XCTAssertEqual(store.undoID, operation)
        XCTAssertEqual(store.state, stable)
        try restart()
        XCTAssertEqual(store.state, stable)
        let directory = try Portable.backup(stable, paths: store.paths, into: temp)
        XCTAssertEqual(try Portable.review(directory).counts.cards, 2)
    }
    func testA10A11NotesDraftAndArchivedIndex() throws {
        let folder = try store.createFolder("潮汐影展")
        let id = try add([.text("今晚场次\n安排 New York"), .text("场次")], to: folder).added.last!
        var draft = Draft(id: folder, folderID: folder, purpose: .addEntry)
        draft.body = "场次放在上面"
        let committed = try store.submit(draft)
        draft.body = "更私密的想法"
        try store.saveDraft(draft)
        try restart()
        XCTAssertEqual(store.state.drafts[draft.key]?.body, draft.body)
        XCTAssertEqual(store.index.find("场次", current: inbox).first?.id, id)
        XCTAssertEqual(store.index.find("场次", current: inbox, filter: .entry).first?.id, committed)
        XCTAssertEqual(store.index.find("场次 ＮｅＷ", current: inbox).count, 1)
        XCTAssertTrue(store.index.find("私密", current: inbox).isEmpty)
        try store.archive(folder, archived: true)
        XCTAssertTrue(store.index.find("场次", current: inbox).isEmpty)
        XCTAssertEqual(store.index.find("场次", current: inbox, includeArchived: true).count, 3)
        try store.archive(folder, archived: false)
        try store.removeEntry(committed)
        XCTAssertTrue(store.index.find("上面", current: inbox).isEmpty)
        try store.restore(try XCTUnwrap(store.state.trash.first))
        XCTAssertEqual(store.state.notes(folder).count, 1)
        try store.removeFolder(folder)
        XCTAssertTrue(store.index.find("场次", current: inbox, includeArchived: true).isEmpty)
        try store.restore(try XCTUnwrap(store.state.trash.first))
        XCTAssertEqual(store.index.find("场次", current: inbox).count, 3)
    }
    func testDraftConflictsAndImmutableExcerpts() throws {
        let id = try add([.text("原文\n保留")]).added[0]
        var draft = Draft(id: id, folderID: inbox, purpose: .editCard)
        draft.basedOn = store.state.cards[id]?.modified
        draft.body = "不能覆盖"
        draft.title = "其他标题"
        draft.comment = "个人备注"
        try store.submit(draft)
        XCTAssertEqual(store.state.cards[id]?.body, "原文\n保留")
        XCTAssertEqual(store.index.find("个人备注", current: inbox).count, 1)
        draft.comment = "旧的草稿"
        XCTAssertThrowsError(try store.submit(draft))
        var note = Draft(id: inbox, folderID: inbox, purpose: .addNote)
        note.body = "草稿 A"
        try store.saveDraft(note)
        let noteID = try store.submit(note)
        note.body = "草稿 B"
        note.modified = Date()
        try store.saveDraft(note)
        try store.undo()
        XCTAssertEqual(store.state.drafts[note.key]?.body, "草稿 B")
        XCTAssertNil(store.state.cards[noteID])
    }
    func testB08SharedBlobAndReferencesAreSafe() throws {
        let source = try picture()
        let before = try Data(contentsOf: source)
        let folder = try store.createFolder("副本")
        let id = try add([.file(source)]).added.first!
        try add([.file(source)], to: folder)
        let asset = store.paths.url(try XCTUnwrap(store.state.cards[id]?.image))
        try store.removeFolder(folder)
        try store.emptyTrash()
        XCTAssertTrue(FileManager.default.fileExists(atPath: asset.path))
        XCTAssertEqual(try Data(contentsOf: source), before)
        try store.removeCards([id])
        try store.emptyTrash()
        XCTAssertFalse(FileManager.default.fileExists(atPath: asset.path))
        XCTAssertNil(store.undoName)
        XCTAssertEqual(try Data(contentsOf: source), before)
    }
    func testTransferCopySurvivesOneOwnerAndIsRemovedAfterTheLastPurge() throws {
        let source = try picture()
        let bytes = try Data(contentsOf: source)
        let first = try XCTUnwrap(add([.file(source)]).added.first)
        let folder = try store.createFolder("副本")
        let second = try XCTUnwrap(add([.file(source)], to: folder).added.first)
        let image = try XCTUnwrap(store.state.cards[first]?.image)
        let paths = store.paths
        let copy = try paths.transferCopy(image, named: "../../原件.pdf", data: paths.checkedImage(image))
        XCTAssertEqual(copy.pathExtension, "png")
        XCTAssertTrue(copy.path.hasPrefix(paths.outgoing.path + "/"))
        try store.removeCards([first])
        try store.emptyTrash()
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        var damaged = bytes
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: paths.url(image), options: .atomic)
        XCTAssertThrowsError(try paths.checkedImage(image))
        try store.removeCards([second])
        try store.emptyTrash()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testB09RoundTripAndTamper() throws {
        let folder = try store.createFolder("归档项目")
        let ref = temp.appendingPathComponent("手册.pdf")
        try Data("保留".utf8).write(to: ref)
        try add([.file(picture()), .text("在日期下方"), .file(ref)], to: folder)
        var draft = Draft(id: folder, folderID: folder, purpose: .addEntry)
        draft.body = "第一次提交"
        try store.submit(draft)
        draft.body = "未提交"
        try store.saveDraft(draft)
        try store.ensureLayout(folder, in: CGSize(width: 980, height: 612))
        try store.archive(folder, archived: true)
        let removed = try add([.text("已经移除")])
        try store.removeCards(removed.added)
        let backup = try Portable.backup(store.state, paths: store.paths, into: temp)
        let json = try String(contentsOf: backup.appendingPathComponent("manifest.json"), encoding: .utf8)
        XCTAssertFalse(json.contains("bookmark"))
        XCTAssertFalse(json.contains("未提交"))
        XCTAssertFalse(json.contains("已经移除"))
        XCTAssertFalse(json.contains(temp.path))
        let previous = home.currentID
        let counts = try Portable.verify(backup)
        XCTAssertEqual(counts.images, 1)
        XCTAssertEqual(counts.cards, 3)
        let next = try Portable.restore(backup, home: home, expected: counts)
        XCTAssertNotEqual(previous, next)
        XCTAssertEqual(home.currentID, previous)
        let restored = try Library(paths: home.paths(for: next))
        XCTAssertEqual(
            restored.state.list(folder).compactMap(\.placement), store.state.list(folder).compactMap(\.placement))
        XCTAssertEqual(restored.state.notes(folder).first?.body, "第一次提交")
        XCTAssertTrue(restored.state.drafts.isEmpty)
        XCTAssertTrue(restored.state.trash.isEmpty)
        XCTAssertNil(restored.state.list(folder).last?.original?.bookmark)
        let export = try Portable.export(restored.state.list(folder), title: "项目", paths: restored.paths, into: temp)
        XCTAssertTrue(try String(contentsOf: export.appendingPathComponent("缺失引用.md"), encoding: .utf8).contains("手册.pdf"))
        let image = try XCTUnwrap(store.state.list(folder).first?.image)
        try FileManager.default.removeItem(at: backup.appendingPathComponent("Images/" + image.resourceName))
        XCTAssertThrowsError(try Portable.restore(backup, home: home))
        XCTAssertEqual(previous, home.currentID)
        XCTAssertEqual(store.state.list(folder).count, 3)
    }
    func testCancellingFileOperationsLeavesNoPartialExportOrSecondLibrary() async throws {
        _ = try add([.text("本地文字"), .file(picture())])
        let libraryHome = try XCTUnwrap(home), directory = try XCTUnwrap(temp)
        let originalID = libraryHome.currentID
        let state = store.state, paths = store.paths
        let good = try Portable.backup(state, paths: paths, into: directory)
        let review = try Portable.review(good)
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        func cancelled<T: Sendable>(_ operation: @Sendable @escaping () throws -> T) async throws {
            let job = Task.detached {
                withUnsafeCurrentTask { $0?.cancel() }
                return try operation()
            }
            do {
                _ = try await job.value
                XCTFail("Cancelled operation returned success")
            } catch is CancellationError {}
        }
        try await cancelled { try Portable.backup(state, paths: paths, into: directory) }
        try await cancelled { try Portable.export(state.list(Folder.inboxID), title: "测试", paths: paths, into: directory) }
        try await cancelled { try Portable.review(good) }
        try await cancelled { try Portable.restore(good, home: libraryHome, reviewed: review) }
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)), before)
        XCTAssertEqual(libraryHome.currentID, originalID)
        XCTAssertEqual(libraryHome.available.count, 1)
        XCTAssertEqual(store.state, state)
        XCTAssertEqual(try Portable.review(good).counts.cards, 2)
    }

    func testB10WriteFailureAndOrphanRecovery() throws {
        try add([.text("保存成功")])
        try store.database.execute("PRAGMA query_only=ON")
        XCTAssertThrowsError(try add([.text("不应出现")]))
        XCTAssertEqual(store.state.list(inbox).count, 1)
        XCTAssertTrue(store.index.find("不应", current: inbox).isEmpty)
        try store.database.execute("PRAGMA query_only=OFF")
        let staged = try intake.prepareOne(.file(picture()))
        XCTAssertNotNil(staged.temporary)
        try restart()
        XCTAssertEqual(store.recovered, 1)
        XCTAssertEqual(store.state.list(inbox).map(\.body), ["保存成功"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.temporary!.path))
    }
    func testDeletionExpiryAndOriginalFolderMissing() throws {
        let folder = try store.createFolder("临时")
        let id = try add([.text("还原")], to: folder).added[0]
        try store.removeCards([id])
        try store.removeFolder(folder, at: Date(timeIntervalSinceNow: -32 * 86400))
        try restart()
        XCTAssertNil(store.state.folders[folder])
        let child = try XCTUnwrap(store.state.trash.first)
        XCTAssertThrowsError(try store.restore(child))
        try store.restore(child, allowInbox: true)
        XCTAssertEqual(store.state.list(inbox).first?.id, id)
    }
    func testSessionLimit() throws {
        for i in 1...53 { try add([.text("No \(i)")]) }
        for _ in 1...55 { try store.undo() }
        XCTAssertEqual(store.state.list(inbox).count, 3)
        XCTAssertNil(store.undoName)
    }
}

extension LibraryTests {
    func testReportUndoBindsToUniqueOperation() throws {
        let first = try add([.text("第一批")])
        let second = try add([.text("第二批")])
        XCTAssertNotNil(first.operationID)
        XCTAssertNotEqual(first.operationID, second.operationID)
        XCTAssertEqual(store.undoID, second.operationID)
        let ignored = try add([.text("第一批")])
        XCTAssertNil(ignored.operationID)
        XCTAssertEqual(store.undoID, second.operationID)
        try store.undo()
        XCTAssertEqual(store.undoID, first.operationID)
        try store.redo()
        XCTAssertEqual(store.undoID, second.operationID)
    }

    func testNewerDraftTravelsThroughUndoAndRecovery() throws {
        let folder = try store.createFolder("项目")
        let id = try add([.text("实际摘录")]).added[0]
        var initial = Draft(id: id, folderID: inbox, purpose: .editCard)
        initial.comment = "最初"
        initial.basedOn = store.state.cards[id]?.modified
        try store.saveDraft(initial)
        try store.move([id], from: inbox, to: folder)
        var changed = try XCTUnwrap(store.state.drafts[initial.key])
        changed.comment = "在工作夹里继续写"
        changed.modified = initial.modified.addingTimeInterval(1)
        try store.saveDraft(changed)
        XCTAssertThrowsError(try store.saveDraft(initial))
        XCTAssertThrowsError(try store.discardDraft(initial))
        try store.undo()
        XCTAssertEqual(store.state.drafts[initial.key]?.folderID, inbox)
        XCTAssertEqual(store.state.drafts[initial.key]?.comment, changed.comment)
        try store.redo()
        XCTAssertEqual(store.state.drafts[initial.key]?.folderID, folder)
        try store.removeCards([id])
        try store.removeFolder(folder)
        let removed = try XCTUnwrap(store.state.trash.first { $0.id == id })
        try store.restore(removed, allowInbox: true)
        let restored = try XCTUnwrap(store.state.drafts[initial.key])
        XCTAssertEqual(restored.folderID, inbox)
        XCTAssertEqual(restored.comment, changed.comment)
        try store.submit(restored)
        XCTAssertEqual(store.state.cards[id]?.comment, changed.comment)
        XCTAssertEqual(store.state.cards[id]?.body, "实际摘录")
    }

    func testUndoProtectsUnsavedFolderDraftAndHistory() throws {
        let folder = try store.createFolder("不能漏掉的项目")
        let operation = try XCTUnwrap(store.undoID)
        var draft = Draft(id: folder, folderID: folder, purpose: .addEntry)
        draft.body = "换个场地"
        try store.saveDraft(draft)
        XCTAssertThrowsError(try store.undo()) { error in
            XCTAssertTrue(error.localizedDescription.contains("草稿"))
        }
        XCTAssertEqual(store.undoID, operation)
        XCTAssertNil(store.redoName)
        XCTAssertNotNil(store.state.folder(folder))
        XCTAssertEqual(store.state.drafts[draft.key], draft)

        let other = try add([.text("别的资料")]).added[0]
        try store.removeCards([other], at: .distantPast)
        try restart()
        XCTAssertNil(store.state.cards[other])
        XCTAssertEqual(store.state.drafts[draft.key], draft)
        try store.submit(draft)
        XCTAssertEqual(store.state.notes(folder).first?.body, draft.body)
    }

    func testUndoProtectsEditedAndLinkedDraftsButAllowsEmptyDrafts() throws {
        let id = try add([.text("原文")]).added[0]
        var edit = Draft(id: id, folderID: inbox, purpose: .editCard)
        edit.comment = "未保存的想法"
        try store.saveDraft(edit)
        XCTAssertThrowsError(try store.undo())
        try store.discardDraft(edit)
        let folder = try store.createFolder("链接")
        var draft = Draft(id: folder, folderID: folder, purpose: .addEntry)
        draft.cardIDs = [id]
        try store.saveDraft(draft)
        XCTAssertThrowsError(try store.undo())
        draft.cardIDs = []
        draft.body = " \n"
        try store.saveDraft(draft)
        try store.undo()
        XCTAssertNil(store.state.drafts[draft.key])
        XCTAssertNil(store.state.folders[folder])
        try store.redo()
        XCTAssertNotNil(store.state.folder(folder))
        XCTAssertNil(store.state.drafts[draft.key])
    }

    func testPurgeRemovesOnlyDraftsOwnedByPurgedItems() throws {
        let legacyID = UUID()
        var old = Draft(id: legacyID, folderID: legacyID, purpose: .addNote)
        old.body = "旧版留下的无主草稿"
        try store.saveDraft(old)
        let folder = try store.createFolder("到期项目")
        var local = Draft(id: folder, folderID: folder, purpose: .addNote)
        local.body = "随项目清理"
        try store.saveDraft(local)
        let card = try add([.text("过期资料")], to: folder).added[0]
        var edit = Draft(id: card, folderID: folder, purpose: .editCard)
        edit.comment = "随卡片清理"
        try store.saveDraft(edit)
        try store.removeFolder(folder)
        try store.emptyTrash()
        try restart()
        XCTAssertEqual(store.state.drafts, [old.key: old])
    }

    func testLongFolderRenameOnRestoreAndExactEntry() throws {
        let full = String(repeating: "海", count: 100)
        let folder = try store.createFolder(full)
        try store.removeFolder(folder)
        try store.createFolder(full)
        try store.restore(try XCTUnwrap(store.state.trash.first))
        XCTAssertEqual(store.state.folder(folder)?.name.count, 100)
        XCTAssertTrue(store.state.folder(folder)?.name.hasSuffix(" 2") == true)
        var note = Draft(id: folder, folderID: folder, purpose: .addEntry)
        note.body = "续记"
        try store.submit(note)
        XCTAssertEqual(store.index.find("续记", current: inbox, filter: .entry).count, 1)
        let location = try Portable.backup(store.state, paths: store.paths, into: temp)
        XCTAssertEqual(try Portable.verify(location).entries, 1)
    }

    func testUndoReclaimsOnlyUnreferencedCopiesAtSessionBoundary() throws {
        let url = try picture()
        let first = try add([.file(url)])
        let file = try XCTUnwrap(store.state.cards[first.added[0]]?.image)
        let path = store.paths.url(file)
        try store.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
        try store.redo()
        try store.undo()
        store.endSession()
        XCTAssertNil(store.redoName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try restart()
        XCTAssertEqual(store.recovered, 0)
    }

    func testBackupRejectsChangedCountsVersionAndLink() throws {
        let folder = try store.createFolder("测试")
        try add([.file(picture()), .text("未改变")], to: folder)
        let stable = try XCTUnwrap(home.currentID)
        let backup = try Portable.backup(store.state, paths: store.paths, into: temp)
        let manifest = backup.appendingPathComponent("manifest.json")
        let hash = backup.appendingPathComponent("manifest.sha256")
        let original = try Data(contentsOf: manifest)
        func write(_ data: Data) throws {
            try data.write(to: manifest)
            try Media.checksum(data).write(to: hash, atomically: true, encoding: .utf8)
        }
        let initial = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var bad = initial
        bad["version"] = 200
        try write(JSONSerialization.data(withJSONObject: bad))
        XCTAssertThrowsError(try Portable.restore(backup, home: home))
        bad = initial
        var counts = try XCTUnwrap(initial["counts"] as? [String: Any])
        counts["cards"] = 7
        bad["counts"] = counts
        try write(JSONSerialization.data(withJSONObject: bad))
        XCTAssertThrowsError(try Portable.restore(backup, home: home))
        try write(original)
        let image = try XCTUnwrap(store.state.list(folder).first?.image)
        let path = backup.appendingPathComponent("Images").appendingPathComponent(image.resourceName)
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: store.paths.url(image))
        XCTAssertThrowsError(try Portable.restore(backup, home: home))
        XCTAssertEqual(home.currentID, stable)
        XCTAssertEqual(home.available.count, 1)
        XCTAssertEqual(store.state.list(folder).last?.body, "未改变")
    }
}

extension LibraryTests {
    func testStorageExhaustionRollsBackBatchAndRetainsSourceForRetry() throws {
        let stable = try add([.text("旧有资料")])
        let image = try picture()
        let prepared = try intake.prepare([.text(String(repeating: "本批待写入", count: 60_000)), .file(image)])
        let local = try XCTUnwrap(prepared.accepted.last?.temporary)
        let asset = store.paths.url(try XCTUnwrap(prepared.accepted.last?.card.image))
        // Limit this temporary database's page count instead of filling the user's disk.
        try store.database.execute("PRAGMA max_page_count=1")
        XCTAssertThrowsError(try store.insert(prepared, into: inbox)) { error in
            XCTAssertTrue(error.localizedDescription.contains("磁盘空间"), "\(error)")
        }
        XCTAssertEqual(store.undoID, stable.operationID)
        XCTAssertEqual(store.state.list(inbox).count, 1)
        XCTAssertEqual(store.index.find("本批待写入", current: inbox).count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: asset.path))
        try store.database.execute("PRAGMA max_page_count=100000")
        let retry = try store.insert(prepared, into: inbox)
        XCTAssertEqual(retry.added.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
        try restart()
        XCTAssertEqual(store.state.list(inbox).count, 3)
        XCTAssertEqual(store.index.find("本批待写入", current: inbox).count, 1)
        XCTAssertEqual(try Data(contentsOf: asset), try Data(contentsOf: image))
    }

    func testBackupReplacementWithSameCountsIsRejected() throws {
        try add([.text("旧内容")])
        let source = try Portable.backup(store.state, paths: store.paths, into: temp)
        let review = try Portable.review(source)
        let file = source.appendingPathComponent("manifest.json")
        let content = try String(contentsOf: file, encoding: .utf8)
        let altered = content.replacingOccurrences(of: "旧内容", with: "后来改过")
        let data = Data(altered.utf8)
        try data.write(to: file)
        try Media.checksum(data).write(
            to: source.appendingPathComponent("manifest.sha256"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try Portable.verify(source), review.counts)
        XCTAssertThrowsError(try Portable.restore(source, home: home, reviewed: review))
        XCTAssertEqual(home.available.count, 1)
        XCTAssertEqual(store.state.list(inbox).first?.body, "旧内容")
    }
    func testIndependentWriterAndTrashCollateral() throws {
        let existing = try add([.text("不可覆盖")])
        XCTAssertThrowsError(try home.open())
        try add([.text("另一个批次")])
        try store.removeCards(existing.added)
        try restart()
        XCTAssertEqual(store.state.list(inbox).first?.body, "另一个批次")
        try store.emptyTrash()
        XCTAssertTrue(store.index.find("不可覆盖", current: inbox).isEmpty)
        XCTAssertEqual(store.state.list(inbox).count, 1)
    }
}

extension LibraryTests {
    func testReimportRepairsMissingAndDamagedCopiesWithoutDuplicate() throws {
        let original = try picture()
        let bytes = try Data(contentsOf: original)
        let id = try add([.file(original)]).added[0]
        let file = try XCTUnwrap(store.state.cards[id]?.image)
        let asset = store.paths.url(file)
        try FileManager.default.removeItem(at: asset)
        var result = try add([.file(original)])
        XCTAssertEqual(result.repaired, [file.hash])
        XCTAssertEqual(result.duplicateIDs, [id])
        XCTAssertTrue(result.added.isEmpty)
        XCTAssertEqual(try Data(contentsOf: asset), bytes)
        result.duplicates.forEach { $0.discard() }
        var bad = bytes
        bad[bad.endIndex - 1] ^= 1
        try bad.write(to: asset)
        result = try add([.file(original)])
        XCTAssertEqual(result.repaired, [file.hash])
        XCTAssertEqual(result.duplicateIDs, [id])
        XCTAssertEqual(try Data(contentsOf: asset), bytes)
        XCTAssertEqual(store.state.list(inbox).count, 1)
        result.duplicates.forEach { $0.discard() }
        try restart()
        XCTAssertEqual(store.recovered, 0)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }
}
