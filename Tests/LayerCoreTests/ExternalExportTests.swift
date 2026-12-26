import CoreGraphics
import Foundation
import XCTest

@testable import LayerCore

final class ExternalExportTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ preview: ExternalExport, into folder: URL) throws -> (URL, String) {
        let output = try Portable.export(preview, into: folder)
        let data = try Data(contentsOf: output.appendingPathComponent("资料.md"))
        XCTAssertEqual(data, Data(preview.items.map(\.markdown).joined().utf8))
        return (output, String(decoding: data, as: UTF8.self))
    }

    func testPreviewShowsSensitiveContentButOmitsPrivateFieldsAndOriginals() throws {
        let folder = try directory()
        let paths = LibraryPaths(root: folder.appendingPathComponent("私人工作夹"))
        let original = folder.appendingPathComponent("客户清单.txt")
        try Data("原件内容".utf8).write(to: original)
        let files = [
            Card(kind: .file, title: "清单", original: try References.make(original)),
            Card(kind: .file, title: "放映手册", original: Original(name: "失联手册.pdf", size: 100, identity: "私有标识"))
        ]
        let note = Card(
            kind: .note, title: "含客户名的标题", body: "第一行\n\n正文里的电话 123456", comment: "私人意见",
            source: "https://source.example/path?secret=123")
        let link = Card(kind: .link, title: "报名入口", body: "https://event.example/?token=456&mode=full#section")
        let cards = [note, link] + files
        let draft = try ExternalExport.Draft(cards, paths: paths)
        let preview = draft.preview
        XCTAssertEqual(preview.items.map(\.id), cards.map(\.id))
        XCTAssertEqual(preview.items[0].title, note.title)
        XCTAssertEqual(preview.items[0].content, note.body)
        XCTAssertEqual(preview.items[1].content, "<\(link.body)>")
        XCTAssertTrue(preview.items[2].content.contains("客户清单.txt"))
        XCTAssertTrue(preview.items[3].content.contains("失联手册.pdf"))
        XCTAssertTrue(preview.items.allSatisfy { $0.fields.isEmpty && $0.picture == nil })
        XCTAssertTrue(draft.has(.source, for: note.id))
        XCTAssertTrue(draft.has(.comment, for: note.id))
        XCTAssertFalse(draft.has(.source, for: link.id))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [original.lastPathComponent])

        let (output, markdown) = try write(preview, into: folder)
        XCTAssertEqual(output.lastPathComponent, "Layer 资料")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), ["资料.md"])
        for included in [note.title, note.body, link.body, files[0].filename, files[1].filename] {
            XCTAssertTrue(markdown.contains(included))
        }
        for excluded in ["私人工作夹", note.comment, "source.example", "secret=123", "原件内容", "私有标识", folder.path] {
            XCTAssertFalse(markdown.contains(excluded))
        }
    }

    func testPerCardOptInsAreFrozenAndResetForNextRecipient() throws {
        let folder = try directory(), paths = LibraryPaths(root: folder)
        var first = Card(kind: .quote, title: "同名", body: "原文甲", comment: "私注甲", source: "https://a.example/?key=1")
        let second = Card(kind: .note, title: "同名", body: "原文乙", comment: "私注乙", source: "https://b.example/?key=2&v=3")
        var draft = try ExternalExport.Draft([first, second], paths: paths)
        draft.setIncluded(true, .source, for: first.id)
        draft.setIncluded(false, .source, for: first.id)
        draft.setIncluded(true, .comment, for: first.id)
        draft.setIncluded(true, .source, for: second.id)
        draft.setIncluded(true, .comment, for: UUID())
        XCTAssertFalse(draft.isIncluded(.source, for: first.id))
        XCTAssertTrue(draft.isIncluded(.comment, for: first.id))
        XCTAssertTrue(draft.isIncluded(.source, for: second.id))
        XCTAssertFalse(draft.isIncluded(.comment, for: second.id))
        let reviewed = draft.preview
        draft.setIncluded(false, .comment, for: first.id)
        draft.setIncluded(true, .comment, for: second.id)
        first.body = "确认后修改"
        XCTAssertEqual(reviewed.items[0].fields, [.comment: "私注甲"])
        XCTAssertEqual(reviewed.items[1].fields, [.source: "https://b.example/?key=2&v=3"])
        XCTAssertEqual(reviewed.summary, "2 项资料 · 0 张图片 · 1 条来源 · 1 条备注")
        let (a, textA) = try write(reviewed, into: folder)
        XCTAssertTrue(textA.contains("原文甲\n\n备注\n\n私注甲"))
        XCTAssertTrue(textA.contains("原文乙\n\n来源 <https://b.example/?key=2&v=3>"))
        XCTAssertFalse(textA.contains("确认后修改") || textA.contains("私注乙") || textA.contains("a.example"))

        let fresh = try ExternalExport.Draft([second, first], paths: paths).preview
        XCTAssertTrue(fresh.items.allSatisfy { $0.fields.isEmpty })
        let (b, textB) = try write(fresh, into: folder)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(textB.contains("确认后修改"))
        XCTAssertFalse(textB.contains("私注") || textB.contains(".example"))
        XCTAssertEqual(try String(contentsOf: a.appendingPathComponent("资料.md"), encoding: .utf8), textA)
    }

    func testImageMatchesPreviewAndReplacementAbortsWithoutPartialFiles() throws {
        let folder = try directory()
        let paths = LibraryPaths(root: folder.appendingPathComponent("私人库"))
        try paths.prepare()
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let (image, bytes) = try Media.inspect(Media.png(XCTUnwrap(context.makeImage())))
        try bytes.write(to: paths.url(image))
        let card = Card(
            kind: .image, title: "对外展示", source: "https://private.example/",
            original: Original(name: "内部拍摄.png", size: Int64(bytes.count)), image: image)
        let preview = try ExternalExport.Draft([Card(kind: .quote, title: "一", body: "一"), card], paths: paths).preview
        let picture = try XCTUnwrap(preview.items[1].picture)
        XCTAssertEqual(picture.path, "Images/2.png")
        XCTAssertEqual(try picture.data(), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: paths.cache.path), [])
        let (output, text) = try write(preview, into: folder)
        XCTAssertTrue(text.contains("![图片](Images/2.png)"))
        XCTAssertFalse(text.contains("内部拍摄") || text.contains("private.example"))
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(picture.path)), bytes)
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: output.path)), ["资料.md", "Images"])
        let before = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
        var replacement = bytes
        replacement[0] ^= 1
        try replacement.write(to: paths.url(image))
        XCTAssertThrowsError(try picture.data())
        XCTAssertThrowsError(try Portable.export(preview, into: folder))
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)), before)
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(picture.path)), bytes)
    }

    func testCancelledAndInvalidSelectionsLeaveNoOutput() async throws {
        let folder = try directory(), paths = LibraryPaths(root: folder)
        var card = Card(kind: .note, title: "标题", body: "正文")
        XCTAssertThrowsError(try ExternalExport.Draft([], paths: paths))
        XCTAssertThrowsError(try ExternalExport.Draft([card, card], paths: paths))
        let preview = try ExternalExport.Draft([card], paths: paths).preview
        card.deletedAt = Date()
        XCTAssertThrowsError(try ExternalExport.Draft([card], paths: paths))
        let job = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try Portable.export(preview, into: folder)
        }
        do {
            _ = try await job.value
            XCTFail("取消后不应生成文件")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testPersonalExportKeepsFolderNameSourceCommentAndMissingList() throws {
        let folder = try directory()
        let card = Card(
            kind: .file, title: "手册", comment: "留给自己", source: "https://internal.example/",
            original: Original(name: "失联手册.pdf", size: 100))
        let output = try Portable.export([card], title: "私人工作夹", paths: LibraryPaths(root: folder), into: folder)
        XCTAssertEqual(output.lastPathComponent, "私人工作夹 · 导出")
        let text = try String(contentsOf: output.appendingPathComponent("资料.md"), encoding: .utf8)
        XCTAssertTrue(text.contains("# 私人工作夹") && text.contains("留给自己") && text.contains("internal.example"))
        let report = try String(contentsOf: output.appendingPathComponent("缺失引用.md"), encoding: .utf8)
        XCTAssertTrue(report.contains("失联手册.pdf"))
    }
}
