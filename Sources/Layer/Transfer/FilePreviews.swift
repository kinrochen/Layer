import AVFoundation
import AppKit
import ImageIO
import LayerCore
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Only the visible portion of a reference is cached, in memory, never in its backup.
/// The lease is retained until the last asynchronous Quick Look or AVFoundation call finishes.
struct FilePreview: @unchecked Sendable {
    var image: CGImage?
    var text: String?
    var caption = ""
    var heading: String?
    var subtitle: String?
    var byteCount: Int {
        let pixels = image.map { $0.bytesPerRow * $0.height } ?? 0
        return pixels + (text?.utf8.count ?? 0) + (heading?.utf8.count ?? 0) + (subtitle?.utf8.count ?? 0) + 256
    }

    nonisolated static func inlineCover(_ data: Data?, size: Int) -> CGImage? {
        if let data,
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let type = CGImageSourceGetType(source) as String?,
            [UTType.jpeg, .png, .webP, .gif].contains(where: { $0.identifier == type }),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let x = properties[kCGImagePropertyPixelWidth] as? Int,
            let y = properties[kCGImagePropertyPixelHeight] as? Int,
            x > 50, y > 40, x <= Limits.imagePixels / y
        {
            return Media.thumbnail(source, maxPixels: size)
        }
        return nil
    }

    nonisolated static func make(_ original: Original) async -> FilePreview {
        guard !Task.isCancelled, let lease = References.resolve(original) else { return FilePreview() }
        defer { withExtendedLifetime(lease) {} }
        let url = lease.url
        let kind = DocumentKind(url.lastPathComponent)
        if kind == .pdf {
            if let output = try? PDFRaster.render(lease, pageNumber: 1, maxEdge: 860) {
                return FilePreview(image: output.picture, caption: "\(output.count) 页")
            }
            return FilePreview()
        }
        if WebPageExcerpt.supports(url.lastPathComponent) {
            guard let page = try? WebPageExcerpt(url: url), !Task.isCancelled else { return FilePreview() }
            let picture = inlineCover(page.inlineImage, size: 790)
            return FilePreview(
                image: picture, text: page.summary, heading: page.title.isEmpty ? nil : page.title,
                subtitle: page.subtitle.isEmpty ? nil : page.subtitle)
        }
        if kind.readable, let value = try? DocumentText(url: url, limit: 4096) {
            return FilePreview(text: String(value.contents.prefix(700)))
        }
        if kind == .photo, let image = Media.thumbnail(url, maxPixels: 1250) {
            let pixels = original.pixels ?? Media.pixelSize(url)
            return FilePreview(image: image, caption: pixels.map { "\($0.width) × \($0.height)" } ?? "")
        }
        if kind == .video || kind == .audio {
            let asset = AVURLAsset(url: url)
            let duration = (try? await asset.load(.duration))?.seconds ?? 0
            var time = ""
            if duration.isFinite && duration > 0 && duration < 1e9 {
                let seconds = Int(duration.rounded())
                time = String(format: "%d:%02d", seconds / 60, seconds % 60)
            }
            if kind == .video {
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 880, height: 880)
                let t = duration.isFinite && duration > 0 ? min(1, duration * 0.10) : 0
                if let frame = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)) {
                    return FilePreview(image: frame.image, caption: time)
                }
            }
            if kind == .audio {
                let metadata = (try? await asset.load(.commonMetadata)) ?? []
                if let artwork = AVMetadataItem.metadataItems(
                    from: metadata, filteredByIdentifier: .commonIdentifierArtwork
                ).first,
                    let data = try? await artwork.load(.dataValue),
                    let src = CGImageSourceCreateWithData(data as CFData, nil),
                    let cover = Media.thumbnail(src, maxPixels: 720)
                {
                    return FilePreview(image: cover, caption: time)
                }
                return FilePreview(caption: time)
            }
        }
        guard !Task.isCancelled else { return FilePreview() }
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: .init(width: 424, height: 424), scale: 2, representationTypes: .thumbnail)
        let generator = QLThumbnailGenerator.shared
        let image = try? await generator.generateBestRepresentation(for: request)
        guard let image, image.type != .icon else { return FilePreview() }
        return FilePreview(image: image.cgImage)
    }
}

/// Avoid opening a hundred PDF or media readers when zooming out on a large board.
private actor PreviewQueue {
    static let shared = PreviewQueue()
    private var available = 3
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func render(_ original: Original) async -> FilePreview {
        if available > 0 { available -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        defer {
            if waiting.isEmpty { available += 1 } else { waiting.removeFirst().resume() }
        }
        return await FilePreview.make(original)
    }
}

@MainActor
final class FilePreviews: ObservableObject {
    static let shared = FilePreviews()
    @Published private(set) var generation = 0
    private var saved: [UUID: (Original, FilePreview)] = [:]
    private var loading: [UUID: (Original, Task<FilePreview, Never>)] = [:]
    private var keys: [UUID] = []
    private var cost = 0

    func clear() {
        for (_, t) in loading.values { t.cancel() }
        loading.removeAll()
        saved.removeAll()
        keys.removeAll()
        cost = 0
        generation &+= 1
    }

    func cached(_ card: Card) -> FilePreview? {
        guard let (source, result) = saved[card.id], source == card.original else { return nil }
        return result
    }

    func load(_ card: Card) async -> FilePreview? {
        if let result = cached(card) { return result }
        guard let source = card.original, source.bookmark != nil, card.kind == .file else { return nil }
        let task: Task<FilePreview, Never>
        if let pending = loading[card.id], pending.0 == source {
            task = pending.1
        } else {
            loading[card.id]?.1.cancel()
            task = Task.detached(priority: .userInitiated) { await PreviewQueue.shared.render(source) }
            loading[card.id] = (source, task)
        }
        let result = await task.value
        guard !task.isCancelled else { return nil }
        if loading[card.id]?.1 == task {
            loading[card.id] = nil
            cost -= saved[card.id]?.1.byteCount ?? 0
            saved[card.id] = (source, result)
            cost += result.byteCount
            keys.removeAll { $0 == card.id }
            keys.append(card.id)
            while keys.count > 70 || cost > 38 * 1024 * 1024 && keys.count > 1 {
                cost -= saved.removeValue(forKey: keys.removeFirst())?.1.byteCount ?? 0
            }
        }
        return result
    }
}

struct FileThumbnail: View {
    let card: Card
    var missing = false
    var compact = false
    @ObservedObject private var cache = FilePreviews.shared
    @State private var preview: FilePreview?
    private struct Revision: Equatable {
        let id: UUID
        let original: Original?
        let generation: Int
        let missing: Bool
    }
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(0xF3F1E9, 0x35383D)
                if missing {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.warning)
                } else if let image = preview?.image {
                    Image(decorative: image, scale: 2).resizable().interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top).clipped()
                    if card.documentKind == .video {
                        Image(systemName: "play.circle.fill").font(.system(size: compact ? 20 : 32))
                            .foregroundStyle(.white).shadow(radius: 6)
                    }
                } else if let text = preview?.text {
                    let reading = [preview?.heading, preview?.subtitle, text].compactMap { $0 }.filter { !$0.isEmpty }
                        .joined(separator: "\n")
                    Text(reading.isEmpty ? (card.isHTMLDocument ? card.title : "空白文件") : reading)
                        .font(.system(size: compact ? 7 : 12, design: card.isHTMLDocument ? .default : .monospaced))
                        .lineSpacing(3).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(compact ? 5 : 12)
                } else {
                    Image(
                        nsImage: NSWorkspace.shared.icon(
                            for: UTType(filenameExtension: (card.filename as NSString).pathExtension) ?? .data)
                    )
                    .resizable().scaledToFit().padding(compact ? 3 : 13)
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }
        .accessibilityHidden(true)
        .task(id: Revision(id: card.id, original: card.original, generation: cache.generation, missing: missing)) {
            preview = nil
            guard !missing else { return }
            let result = await cache.load(card)
            guard !Task.isCancelled else { return }
            preview = result
        }
    }
}
