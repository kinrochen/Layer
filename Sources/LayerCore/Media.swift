import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum Incoming: Sendable {
    case file(URL, referenceOnly: Bool = false)
    case bitmap(Data, name: String? = nil, origin: String? = nil)
    case web(String, title: String?)
    case text(String)
    case unsupported(String)
    public var label: String {
        switch self {
        case .file(let url, _): return url.lastPathComponent
        case .bitmap(_, let name, _): return name ?? "图片"
        case .web(let address, let title): return title ?? address.layerTitle
        case .text(let body): return body.layerTitle.isEmpty ? "文字" : body.layerTitle
        case .unsupported: return "未识别的内容"
        }
    }
}

public struct InputIssue: Identifiable, Sendable {
    public let id = UUID()
    public let input: Incoming
    public let reason: String
    public let canReference: Bool
    public init(_ input: Incoming, _ reason: String, canReference: Bool = false) {
        self.input = input
        self.reason = reason
        self.canReference = canReference
    }
}

public struct StagedCard: Sendable {
    public var card: Card
    public let temporary: URL?
    // Compared on the intake worker, without blocking AppKit on a second 50 MB read.
    internal var damagedExistingImage = false
    public init(card: Card, temporary: URL? = nil) {
        self.card = card
        self.temporary = temporary
    }
    public func discard() {
        if let url = temporary, url.deletingLastPathComponent().lastPathComponent == "Pending",
            UUID(uuidString: url.lastPathComponent) != nil
        {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public struct Preparation: Sendable {
    public var accepted: [StagedCard] = []
    public var failures: [InputIssue] = []
    public var cancelled = 0
    public init() {}
    public func discard() { accepted.forEach { $0.discard() } }
}

public enum Addresses {
    public static func web(_ address: String) -> URL? {
        guard !address.isEmpty, address.utf8.count <= Limits.textBytes,
            !address.contains(where: { $0.isWhitespace || $0.isNewline || $0 == "\\" }),
            let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
            ["https", "http"].contains(scheme), let host = parts.host, !host.isEmpty,
            host != ".", !host.hasPrefix("."), !host.contains(".."),
            parts.port.map({ (1...65535).contains($0) }) ?? true,
            let url = parts.url, url.host != nil
        else { return nil }
        return url
    }
    public static func checkedText(_ text: String) throws -> String {
        guard text.utf8.count <= Limits.textBytes else { throw LayerError("文字超过 1 MB，请分段添加。") }
        guard !text.stripped.isEmpty else { throw LayerError("没有可放入的文字。") }
        return text
    }
}

public extension ImageFile {
    var isValid: Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            && ["png", "jpg", "heic"].contains(format) && pixelWidth > 0 && pixelHeight > 0
            && pixelWidth <= Limits.imagePixels / pixelHeight && (1...Limits.imageBytes).contains(byteCount)
    }
}

public enum Media {
    public static func checksum(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    public static func png(_ image: CGImage) throws -> Data {
        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw LayerError("无法建立图片副本。")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw LayerError("无法转换成 PNG，请选取原始文件。") }
        return output as Data
    }
    public static func thumbnail(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
            ] as CFDictionary)
    }
    public static func thumbnail(_ url: URL, maxPixels: Int = 1100) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return thumbnail(src, maxPixels: maxPixels)
    }
    /// Read only the header. In particular a referenced WebP keeps its original
    /// file identity and access scope; no extra image copy is created.
    public static func pixelSize(_ url: URL) -> PixelSize? {
        guard DocumentKind(url.lastPathComponent) == .photo,
            let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = properties[kCGImagePropertyPixelWidth] as? Int,
            let h = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let rotated = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
        let size = PixelSize(width: rotated ? h : w, height: rotated ? w : h)
        return size.isValid ? size : nil
    }
    public static func inspect(_ bytes: Data, bitmap: Bool = false, preserveEncodedFile: Bool = false) throws -> (ImageFile, Data) {
        guard !bytes.isEmpty, bytes.count <= Limits.imageBytes || (bitmap && bytes.count <= 210_000_000) else {
            throw LayerError("单张图片不能超过 50 MB。")
        }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) > 0,
            let identifier = CGImageSourceGetType(source),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else {
            throw LayerError("无法读取图片，请尝试另存为 PNG。")
        }
        guard width <= Limits.imagePixels / height else { throw LayerError("图片超过 5,000 万像素。") }
        let type = identifier as String
        let format: String
        switch type {
        case UTType.png.identifier: format = "png"
        case UTType.jpeg.identifier: format = "jpg"
        case UTType.heic.identifier, UTType.heif.identifier: format = "heic"
        default:
            guard bitmap,
                [UTType.tiff.identifier, UTType.bmp.identifier, UTType.gif.identifier, UTType.webP.identifier].contains(
                    type)
            else {
                throw LayerError("图片格式暂不支持，请另存为 PNG 或 JPEG。")
            }
            format = "bitmap"
        }
        let rotate = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        // A named file captured from the clipboard may already be a storage-ready
        // JPEG or HEIC. Keep its bytes and orientation, just as for a file import.
        if bitmap && format != "png" && (!preserveEncodedFile || format == "bitmap") {
            guard let cg = thumbnail(source, maxPixels: max(width, height)) else { throw LayerError("无法读取位图，请尝试选取原文件。") }
            return try inspect(png(cg))
        }
        guard bytes.count <= Limits.imageBytes else { throw LayerError("单张图片不能超过 50 MB。") }
        guard CGImageSourceGetStatus(source) == .statusComplete,
            thumbnail(source, maxPixels: 160) != nil,
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else {
            throw LayerError("图片数据不完整，请重新选择原文件。")
        }
        let file = ImageFile(
            hash: checksum(bytes), format: format, pixelWidth: rotate ? height : width,
            pixelHeight: rotate ? width : height, byteCount: bytes.count)
        return (file, bytes)
    }
}

/// A lease balances every successful security scope start with a matching stop, including drag cancellation.
public final class FileLease: @unchecked Sendable {
    public let url: URL
    public let stale: Bool
    private let scoped: Bool
    public init(_ url: URL, stale: Bool = false) {
        self.url = url
        self.stale = stale
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

public enum References {
    public static func regular(_ url: URL) throws -> URLResourceValues {
        guard url.isFileURL else { throw LayerError("仅支持本地文件。") }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isDirectoryKey, .isPackageKey, .fileSizeKey,
            .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey, .isSymbolicLinkKey, .isAliasFileKey
        ]
        let values = try url.resourceValues(forKeys: keys)
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.isAliasFile != true,
            values.isDirectory != true, values.isPackage != true
        else {
            throw LayerError("暂不支持文件夹、应用包或替身，请选择普通文件。")
        }
        guard values.ubiquitousItemDownloadingStatus != .notDownloaded, FileManager.default.isReadableFile(atPath: url.path)
        else {
            throw LayerError("文件尚未下载或没有读取权限，请在 Finder 中检查。")
        }
        return values
    }
    public static func identity(_ url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
            let device = attrs[.systemNumber] as? NSNumber, let inode = attrs[.systemFileNumber] as? NSNumber
        else { return nil }
        return "\(device.uint64Value)-\(inode.uint64Value)"
    }
    public static func make(_ url: URL) throws -> Original {
        let lease = FileLease(url)
        defer { withExtendedLifetime(lease) {} }
        let values = try regular(url)
        let data: Data
        do {
            data = try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            // Non-sandboxed Swift package runs can still create a normal relocatable bookmark.
            data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        var original = Original(
            name: url.lastPathComponent, size: Int64(values.fileSize ?? 0),
            identity: identity(url), bookmark: data, modified: values.contentModificationDate)
        original.pixels = Media.pixelSize(url)
        return original
    }
    public static func resolve(_ original: Original?) -> FileLease? {
        guard let data = original?.bookmark else { return nil }
        var stale = false
        let opts: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        guard
            let url =
                (try? URL(
                    resolvingBookmarkData: data, options: opts.union(.withSecurityScope), relativeTo: nil,
                    bookmarkDataIsStale: &stale))
                    ?? (try? URL(resolvingBookmarkData: data, options: opts, relativeTo: nil, bookmarkDataIsStale: &stale)),
            url.isFileURL
        else { return nil }
        let lease = FileLease(url, stale: stale)
        guard (try? regular(url)) != nil else { return nil }
        return lease
    }
}

public struct Intake: Sendable {
    public let paths: LibraryPaths
    public init(paths: LibraryPaths) { self.paths = paths }

    public func prepare(
        _ inputs: [Incoming], isCancelled: () -> Bool = { false },
        progress: (Int) -> Void = { _ in }
    ) throws -> Preparation {
        guard !inputs.isEmpty else { throw LayerError("没有可接收的内容。请粘贴文字或选择原文件。") }
        guard inputs.count <= Limits.count else { throw LayerError("一次最多放入 50 项。本批未保存，请分批添加。") }
        var result = Preparation()
        for (index, input) in inputs.enumerated() {
            if isCancelled() {
                result.cancelled = inputs.count - index
                break
            }
            autoreleasepool {
                do { result.accepted.append(try prepareOne(input)) } catch {
                    var canReference = false
                    if case .file(let url, false) = input, isImage(url), (try? References.regular(url)) != nil {
                        canReference = true
                    }
                    result.failures.append(InputIssue(input, error.localizedDescription, canReference: canReference))
                }
            }
            progress(index + 1)
        }
        return result
    }
    private func isImage(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "jpe", "heic", "heif"].contains(url.pathExtension.lowercased())
    }
    public func prepareOne(_ input: Incoming) throws -> StagedCard {
        switch input {
        case .unsupported(let reason): throw LayerError(reason)
        case .web(let raw, let title):
            guard let url = Addresses.web(raw), let host = url.host else {
                throw LayerError("需要有效的 HTTP 或 HTTPS 网址。")
            }
            let display = title?.layerTitle ?? ""
            return StagedCard(card: Card(kind: .link, title: display.isEmpty ? host : display, body: raw))
        case .text(let raw):
            let text = try Addresses.checkedText(raw)
            if Addresses.web(text) != nil { return try prepareOne(.web(text, title: nil)) }
            return StagedCard(card: Card(kind: .quote, title: text.layerTitle, body: text))
        case .bitmap(let data, let name, let origin):
            return try stageImage(data, bitmap: true, name: name, source: origin)
        case .file(let url, let referenceOnly):
            let lease = FileLease(url)
            defer { withExtendedLifetime(lease) {} }
            let values = try References.regular(url)
            if !referenceOnly && isImage(url) {
                guard (values.fileSize ?? Int.max) <= Limits.imageBytes else { throw LayerError("图片超过 50 MB，可改为仅引用原件。") }
                let data = try Data(contentsOf: url)
                return try stageImage(data, bitmap: false, name: url.lastPathComponent, source: nil)
            }
            let original = try References.make(url)
            return StagedCard(card: Card(kind: .file, title: original.name, original: original))
        }
    }
    private func stageImage(_ bytes: Data, bitmap: Bool, name: String?, source: String?) throws -> StagedCard {
        let (file, data) = try Media.inspect(bytes, bitmap: bitmap, preserveEncodedFile: name != nil)
        let tmp = paths.pending.appendingPathComponent(UUID().uuidString)
        do {
            try data.write(to: tmp, options: [.atomic])
            let saved = try Data(contentsOf: tmp, options: .mappedIfSafe)
            guard saved.count == data.count, saved == data else { throw LayerError("图片副本校验失败，请重试。") }
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH.mm.ss"
            let suggested = name.map { ($0 as NSString).lastPathComponent }?.layerTitle ?? ""
            let filename = suggested.isEmpty ? "图片 \(formatter.string(from: Date())).\(file.format)" : suggested
            let origin = source.flatMap { Addresses.web($0) != nil ? $0 : nil }
            let c = Card(
                kind: .image, title: filename, source: origin,
                original: Original(name: filename, size: Int64(file.byteCount)), image: file)
            var staged = StagedCard(card: c, temporary: tmp)
            let existing = paths.url(file)
            if FileManager.default.fileExists(atPath: existing.path) {
                let values = try existing.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                guard values.isSymbolicLink != true, values.isRegularFile == true else {
                    throw LayerError("已有副本不是普通文件，已停止写入。")
                }
                staged.damagedExistingImage =
                    values.fileSize != data.count || (try? Data(contentsOf: existing, options: .mappedIfSafe)) != data
            }
            return staged
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}

public extension LibraryPaths {
    func checkedImage(_ image: ImageFile) throws -> Data {
        let damaged = LayerError("图片副本缺失或损坏。请重新放入相同图片，或从备份恢复。")
        guard image.isValid else { throw damaged }
        let source = url(image)
        guard let info = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == image.byteCount,
            let data = try? Data(contentsOf: source, options: .mappedIfSafe),
            Media.checksum(data) == image.hash
        else { throw damaged }
        return data
    }

    /// Only disposable copies are handed to apps which request a file instead of image bytes.
    /// The resource hash lets permanent deletion reclaim just the released assets.
    func transferCopy(_ image: ImageFile, named filename: String, data: Data) throws -> URL {
        guard image.isValid, data.count == image.byteCount else { throw LayerError("图片副本不完整。") }
        var name = Portable.safeName(filename, fallback: "图片.\(image.format)")
        let ext = (name as NSString).pathExtension.lowercased()
        if ext != image.format && !(image.format == "jpg" && ext == "jpeg") && !(image.format == "heic" && ext == "heif") {
            name = (name as NSString).deletingPathExtension + "." + image.format
        }
        let dir = outgoing.appendingPathComponent(UUID().uuidString + "." + image.hash, isDirectory: true)
        let copy = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        do {
            try data.write(to: copy, options: .withoutOverwriting)
            return copy
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }
}
