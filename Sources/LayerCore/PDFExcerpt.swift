import CryptoKit
import Darwin
import Foundation
import PDFKit

/// A quote owns its text. This optional reference contains no URL, bookmark, inode, or copy of the PDF.
public struct PDFExcerpt: Codable, Equatable, Sendable {
    public let sourceID: UUID
    public var pageNumber: Int { position.pageNumber }
    let checksum: String
    let position: Position

    struct Position: Codable, Equatable, Sendable {
        let pageNumber: Int
        let ranges: [NSRange]
        let bounds: CGRect

        static let mismatch = LayerError("无法核对原文位置，已保留摘录。")

        init(_ selection: PDFSelection, in document: PDFDocument) throws {
            guard selection.pages.count == 1, let page = selection.pages.first, page.document === document else {
                throw LayerError("请在同一页内选择要摘录的文字。")
            }
            let index = document.index(for: page)
            let count = selection.numberOfTextRanges(on: page)
            guard (0..<document.pageCount).contains(index), (1...4096).contains(count) else { throw Self.mismatch }
            pageNumber = index + 1
            ranges = (0..<count).map { selection.range(at: $0, on: page) }
            bounds = selection.bounds(for: page)
            guard !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull, page.bounds(for: .cropBox).intersects(bounds)
            else { throw Self.mismatch }
        }

        /// Recreate the native selection only at the recorded offsets, never by searching for a similar string.
        func selection(in document: PDFDocument, text: String) throws -> PDFSelection {
            guard !document.isLocked, document.allowsCopying, pageNumber > 0, pageNumber <= document.pageCount,
                let page = document.page(at: pageNumber - 1), (1...4096).contains(ranges.count),
                bounds.width > 0, bounds.height > 0
            else { throw Self.mismatch }
            let length = page.numberOfCharacters
            var end = 0
            let parts = try ranges.map { range in
                // PDFKit clamps out-of-page ranges. Reject those and overflowing offsets before calling it.
                guard range.location >= end, range.location < length, range.length > 0,
                    range.length <= length - range.location, let part = page.selection(for: range)
                else { throw Self.mismatch }
                end = range.location + range.length
                return part
            }
            let result = parts[0]
            if parts.count > 1 { result.add(Array(parts.dropFirst())) }
            guard result.string?.utf8.elementsEqual(text.utf8) == true else { throw Self.mismatch }
            let actual = try Position(result, in: document)
            guard actual.pageNumber == pageNumber, actual.ranges == ranges,
                abs(actual.bounds.minX - bounds.minX) < 0.25, abs(actual.bounds.maxX - bounds.maxX) < 0.25,
                abs(actual.bounds.minY - bounds.minY) < 0.25, abs(actual.bounds.maxY - bounds.maxY) < 0.25
            else { throw Self.mismatch }
            return result
        }
    }

    public func selection(in document: PDFDocument, text: String) throws -> PDFSelection {
        try position.selection(in: document, text: text)
    }
}

/// Snapshot PDFKit's live selection on the UI thread. Only values cross to the file reader.
public struct PDFPassage: Sendable {
    public let text: String
    let position: PDFExcerpt.Position
    fileprivate let documentURL: URL?

    public init(_ selection: PDFSelection?, in document: PDFDocument) throws {
        guard !document.isLocked, document.allowsCopying else { throw LayerError("这份 PDF 不允许复制文字。") }
        guard let selection else { throw LayerError("请先在同一页内选中文字。") }
        position = try PDFExcerpt.Position(selection, in: document)
        guard let value = selection.string else { throw LayerError("选区内没有可摘录的文字。") }
        documentURL = document.documentURL
        text = try Addresses.checkedText(value)
        _ = try position.selection(in: document, text: text)
    }
}

/// The version is local to a single open preview. Only the content checksum survives a move or backup.
public struct PDFSource: Sendable {
    public let lease: FileLease
    private let version: Version?
    private static let changed = LayerError("PDF 原件已变化，无法核对摘录位置。")
    public static let missing = LayerError("PDF 原件暂不可用，请重新定位。")

    private struct Version: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified: Int
        let nanoseconds: Int
        let changed: Int
        let changeNanoseconds: Int

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
            changed = info.st_ctimespec.tv_sec
            changeNanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    public init(_ lease: FileLease) {
        self.lease = lease
        version = Version(lease.url)
    }

    private func verifyVersion() throws {
        guard let version, version == Version(lease.url) else { throw Self.changed }
    }

    /// Stream only on explicit save / return. Ordinary preview never hashes the file.
    private func checksum() throws -> String {
        try Task.checkCancellation()
        try verifyVersion()
        let handle = try FileHandle(forReadingFrom: lease.url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            digest.update(data: data)
        }
        try verifyVersion()
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func quote(_ passage: PDFPassage, from card: Card) throws -> Card {
        guard card.kind == .file, card.documentKind == .pdf, card.deletedAt == nil,
            let current = References.resolve(card.original)
        else { throw Self.missing }
        defer { withExtendedLifetime(current) {} }
        guard let url = passage.documentURL, let version, version == Version(url), version == Version(current.url)
        else { throw Self.changed }
        let digest = try checksum()
        var quote = Card(folderID: card.folderID, kind: .quote, title: passage.text.layerTitle, body: passage.text)
        quote.pdfExcerpt = PDFExcerpt(sourceID: card.id, checksum: digest, position: passage.position)
        return quote
    }

    public static func reopen(_ quote: Card, from card: Card) throws -> (PDFSource, PDFDocument) {
        guard quote.kind == .quote, quote.deletedAt == nil, let excerpt = quote.pdfExcerpt,
            excerpt.sourceID == card.id, card.kind == .file, card.deletedAt == nil, card.documentKind == .pdf
        else { throw changed }
        guard let lease = References.resolve(card.original) else { throw missing }
        let source = PDFSource(lease)
        guard try source.checksum() == excerpt.checksum, let document = PDFDocument(url: lease.url) else { throw changed }
        _ = try excerpt.selection(in: document, text: quote.body)
        try source.verifyVersion()
        return (source, document)
    }
}
