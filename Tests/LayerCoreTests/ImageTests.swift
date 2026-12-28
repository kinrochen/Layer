import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import LayerCore

final class ImageTests: XCTestCase {
    private func encoded(_ type: UTType, orientation: Int = 1) throws -> Data {
        let bitmap = try XCTUnwrap(
            CGContext(
                data: nil, width: 192, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.setFillColor(red: 0.94, green: 0.31, blue: 0.18, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 192, height: 128))
        bitmap.setFillColor(red: 0.09, green: 0.17, blue: 0.36, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 96, height: 128))
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(
            destination, try XCTUnwrap(bitmap.makeImage()),
            [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    func testJPEGAndHEICOriginalBytesSurviveRelaunchAndSourceRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = LibraryHome(root: root)
        let payloads = [try encoded(.jpeg, orientation: 6), try encoded(.heic)]
        let sources = ["侧拍.jpeg", "正面.heic"].map { root.appendingPathComponent($0) }
        do {
            let library = try home.open()
            for (data, file) in zip(payloads, sources) { try data.write(to: file) }
            let intake = try Intake(paths: library.paths).prepare(sources.map { .file($0) })
            XCTAssertEqual(intake.failures.map(\.reason), [])
            let result = try library.insert(intake, into: Folder.inboxID)
            XCTAssertEqual(result.added.count, 2)
            for file in sources { try FileManager.default.removeItem(at: file) }
        }
        let reopened = try home.open()
        let images = reopened.state.list(Folder.inboxID).compactMap(\.image)
        XCTAssertEqual(images.map(\.format), ["jpg", "heic"])
        XCTAssertEqual(images.map(\.pixelWidth), [128, 192])
        XCTAssertEqual(images.map(\.pixelHeight), [192, 128])
        for (image, payload) in zip(images, payloads) {
            let local = reopened.paths.url(image)
            XCTAssertEqual(try Data(contentsOf: local), payload)
            let preview = try XCTUnwrap(Media.thumbnail(local, maxPixels: 192))
            XCTAssertEqual(preview.width, image.pixelWidth)
            XCTAssertEqual(preview.height, image.pixelHeight)
        }
    }

    func testClipboardImageFileSnapshotPreservesJPEGAndHEICBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LibraryHome(root: root).open()
        let jpeg = try encoded(.jpeg, orientation: 6), heic = try encoded(.heic)
        let prep = try Intake(paths: library.paths).prepare([.bitmap(jpeg, name: "临时.jpg"), .bitmap(heic, name: "预览.heic")])
        XCTAssertEqual(prep.failures.map(\.reason), [])
        let result = try library.insert(prep, into: Folder.inboxID)
        let images = result.added.compactMap { library.state.cards[$0]?.image }
        XCTAssertEqual(images.map(\.format), ["jpg", "heic"])
        XCTAssertEqual(images.map(\.pixelWidth), [128, 192])
        XCTAssertEqual(try images.map { try library.paths.checkedImage($0) }, [jpeg, heic])
    }

    func testClipboardBitmapNormalizesRotationOnceAndConvertsToPNG() throws {
        for type in [UTType.jpeg, .tiff] {
            let bytes = try encoded(type, orientation: 6)
            let (metadata, png) = try Media.inspect(bytes, bitmap: true)
            XCTAssertEqual(metadata.format, "png")
            XCTAssertEqual(metadata.pixelWidth, 128)
            XCTAssertEqual(metadata.pixelHeight, 192)
            let (readBack, persisted) = try Media.inspect(png)
            XCTAssertEqual(readBack, metadata)
            XCTAssertEqual(png, persisted)
        }
    }

    func testOnlyExplicitImageTextCanBeFoundAndItNeverShipsInBackups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = LibraryHome(root: root)
        var library: Library! = try home.open()
        let original = root.appendingPathComponent("画面.jpg")
        try encoded(.jpeg).write(to: original)
        let inbox = Folder.inboxID
        let intake = try Intake(paths: library.paths).prepare([.file(original), .text("这是标题")])
        let ids = try library.insert(intake, into: inbox).added
        let card = try XCTUnwrap(library.state.cards[ids[0]])
        let image = try XCTUnwrap(card.image)
        let words = "海港放映计划"
        let privateFile = library.paths.root.appendingPathComponent("ImageWords.plist")
        XCTAssertFalse(FileManager.default.fileExists(atPath: privateFile.path))
        try library.setImageWords([ids[0]: words, ids[1]: "不会被记录", UUID(): "无效"])
        XCTAssertEqual(library.imageWords.count, 1)
        XCTAssertEqual(library.imageWords[card], words)
        XCTAssertTrue(library.index.find(words, current: inbox).isEmpty)
        XCTAssertEqual(library.index.find(words, current: inbox, imageWords: library.imageWords.text).map(\.id), [card.id])
        var mismatch = card
        mismatch.image = nil
        XCTAssertNil(library.imageWords[mismatch])
        library.endSession()
        library = nil
        library = try home.open()
        XCTAssertEqual(library.imageWords[card], words)
        let backup = try Portable.backup(library.state, paths: library.paths, into: root)
        let restoredID = try Portable.restore(backup, home: home)
        let restored = try Library(paths: home.paths(for: restoredID))
        XCTAssertEqual(restored.imageWords.count, 0)
        XCTAssertNotNil(restored.state.cards[ids[0]]?.image)
        try library.clearImageWords()
        XCTAssertFalse(FileManager.default.fileExists(atPath: privateFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.paths.url(image).path))
        try library.setImageWords([card.id: words])
        try library.removeCards([card.id])
        XCTAssertTrue(library.index.find(words, current: inbox, imageWords: library.imageWords.text).isEmpty)
        try library.emptyTrash()
        XCTAssertEqual(library.imageWords.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: privateFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }

    func testLocalColorSimilarityUsesSavedPicturesOnlyOnRequest() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LibraryHome(root: root).open()
        let one = root.appendingPathComponent("A.jpg")
        let two = root.appendingPathComponent("B.png")
        try encoded(.jpeg).write(to: one)
        try encoded(.png).write(to: two)
        let intake = try Intake(paths: library.paths).prepare([.file(one), .file(two)])
        let ids = try library.insert(intake, into: Folder.inboxID).added
        let card = try XCTUnwrap(library.state.cards[ids[0]])
        XCTAssertEqual(LocalReading.find([card], in: library.state).count, 0)
        let result = LocalReading.find([card], in: library.state, paths: library.paths)
        XCTAssertEqual(result.first?.reason, "构图和色彩相近")
        XCTAssertEqual(result.first?.id, ids[1])
    }

    func testWallpaperRotatesOnceAndSurvivesRemovingOriginalAndSwitchingLibraries() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = LibraryHome(root: root)
        let first = try home.open()
        let source = root.appendingPathComponent("相机.jpeg")
        let data = try encoded(.jpeg, orientation: 6)
        try data.write(to: source)
        let store = WallpaperStore(home: home)
        let image = try store.replace(from: source)
        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 192)
        XCTAssertEqual(try Data(contentsOf: source), data)
        XCTAssertFalse(store.file.path.hasPrefix(first.paths.root.path))
        XCTAssertTrue(first.state.cards.isEmpty)
        try FileManager.default.removeItem(at: source)
        let id = UUID()
        let other = try Library(paths: home.paths(for: id))
        try home.select(id)
        XCTAssertTrue(other.state.cards.isEmpty)
        let restored = try WallpaperStore(home: home).read()
        XCTAssertEqual(restored.width, 128)
        XCTAssertEqual(restored.height, 192)
        XCTAssertEqual(try store.read(preview: true).height, 192)
    }

    func testWallpaperRejectsInvalidReplacementAndRemovesOnlyCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WallpaperStore(home: LibraryHome(root: root))
        let image = root.appendingPathComponent("valid.png")
        let invalid = root.appendingPathComponent("bad.png")
        try encoded(.png).write(to: image)
        try Data("bad".utf8).write(to: invalid)
        _ = try store.replace(from: image)
        let old = try Data(contentsOf: store.file)
        XCTAssertThrowsError(try store.replace(from: invalid))
        XCTAssertThrowsError(try store.replace(from: root))
        XCTAssertThrowsError(try store.replace(from: XCTUnwrap(URL(string: "https://example.org/image.png"))))
        XCTAssertEqual(try Data(contentsOf: store.file), old)
        let second = root.appendingPathComponent("second.heic")
        let data = try encoded(.heic)
        try data.write(to: second)
        _ = try store.replace(from: second)
        XCTAssertNotEqual(try Data(contentsOf: store.file), old)
        try store.remove()
        try store.remove()
        XCTAssertFalse(store.exists)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        XCTAssertEqual(try Data(contentsOf: second), data)
    }

    func testWallpaperCapsPanoramaAndMaintainsAspectRatio() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WallpaperStore(home: LibraryHome(root: root))
        let file = root.appendingPathComponent("wide.png")
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 6400, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        try Media.png(XCTUnwrap(context.makeImage())).write(to: file)
        let large = try store.replace(from: file)
        XCTAssertEqual(large.width, 5120)
        XCTAssertEqual(large.height, 512)
        let small = try store.read(preview: true)
        XCTAssertEqual(small.width, 320)
        XCTAssertEqual(small.height, 32)
    }

    func testWallpaperWillNotReplaceUnrelatedFolderOrSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WallpaperStore(home: LibraryHome(root: root))
        let file = root.appendingPathComponent("original.png")
        try FileManager.default.createDirectory(at: store.file, withIntermediateDirectories: true)
        let original = try encoded(.png)
        try original.write(to: file)
        XCTAssertThrowsError(try store.remove())
        XCTAssertThrowsError(try store.replace(from: file))
        try FileManager.default.removeItem(at: store.file)
        try FileManager.default.createSymbolicLink(at: store.file, withDestinationURL: file)
        XCTAssertThrowsError(try store.read())
        XCTAssertThrowsError(try store.remove())
        XCTAssertThrowsError(try store.replace(from: file))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }
}
