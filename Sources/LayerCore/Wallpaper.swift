import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One private, orientation-corrected still outside all of the user's libraries.
/// There is no bookmark, source URL, or path from a backup in the stored state.
public struct WallpaperStore: Sendable {
    let file: URL
    public init(home: LibraryHome) {
        file = home.root.appendingPathComponent("WorkspaceBackground.png")
    }
    public var exists: Bool { FileManager.default.fileExists(atPath: file.path) }
    private static let maximumEdge = 5120
    private static let maximumPixels = 16_000_000
    private static let unreadable = LayerError("无法读取这张图片，请选取另一张或另存为 PNG。")

    public func replace(from url: URL) throws -> CGImage {
        guard url.isFileURL else { throw Self.unreadable }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            values.isRegularFile == true, let size = values.fileSize, size > 0
        else { throw Self.unreadable }
        guard size <= Limits.imageBytes else { throw LayerError("背景图片不能超过 50 MB。") }
        let image = try decode(url, longestEdge: Self.maximumEdge)
        let data = try Media.png(image)
        // Read and convert completely before committing. A bad choice or a full
        // disk leaves the existing background intact.
        try checkDestination()
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            throw LayerError("无法保存背景图片，请检查可用磁盘空间。")
        }
        return image
    }
    public func read(preview: Bool = false) throws -> CGImage {
        try checkDestination()
        return try decode(file, longestEdge: preview ? 320 : Self.maximumEdge)
    }
    public func remove() throws {
        guard exists else { return }
        try checkDestination()
        try FileManager.default.removeItem(at: file)
    }
    private func checkDestination() throws {
        guard exists else { return }
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw LayerError("背景副本的位置不可用，请检查 Layer 的本机存储。")
        }
    }
    private func decode(_ url: URL, longestEdge: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) > 0, let identifier = CGImageSourceGetType(source),
            UTType(identifier as String)?.conforms(to: .image) == true,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { throw Self.unreadable }
        guard width <= Limits.imagePixels / height else { throw LayerError("背景图片超过 5,000 万像素。") }
        let scale = min(1, sqrt(Double(Self.maximumPixels) / Double(width * height)))
        let bound = min(longestEdge, max(1, Int(Double(max(width, height)) * scale)))
        guard let image = Media.thumbnail(source, maxPixels: bound),
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw Self.unreadable }
        return image
    }
}
