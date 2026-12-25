import Foundation
import UniformTypeIdentifiers

/// Formats we render locally. Quick Look handles the remaining document types.
/// Raw markup is read as text so even an HTML file with external resources stays local.
public enum DocumentKind: Equatable, Sendable {
    case pdf, photo, video, audio, text, code, markdown, quickLook
    public init(_ name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "md", "mdown", "mdx", "markdown": self = .markdown
        case "pdf": self = .pdf
        case "mov", "m4v", "mp4", "webm", "avi", "mkv", "mpeg", "mpg", "3gp": self = .video
        case "aif", "aiff", "caf", "m4a", "m4b", "mp3", "wav", "ogg", "opus", "flac", "aac": self = .audio
        case "m3u", "m3u8", "html", "htm", "xhtml", "css", "swift", "go", "sql", "m", "mm", "ts", "tsx", "js", "jsx",
            "toml", "rs", "json", "jsonl", "yaml", "yml", "xml", "vue", "py", "rb", "kt", "sh", "zsh", "ini", "c",
            "cpp", "h", "hpp", "fish", "java", "php", "tex", "srt", "vtt", "log", "tsv":
            self = .code
        case "txt", "text", "asc", "csv": self = .text
        case "gif", "webp", "tif", "tiff", "heif", "avif", "bmp", "ico", "png", "jpg", "jpeg", "heic": self = .photo
        default:
            if let type = UTType(filenameExtension: ext), type.conforms(to: .plainText) {
                self = type.conforms(to: .sourceCode) ? .code : .text
            } else if ext.isEmpty
                && ["readme", "makefile", "license", "changelog", "dockerfile"].contains(name.lowercased())
            {
                self = .text
            } else {
                self = .quickLook
            }
        }
    }
    public var readable: Bool { self == .text || self == .markdown || self == .code }
    public var label: String {
        switch self {
        case .pdf: "PDF"
        case .photo: "图像"
        case .audio: "音频"
        case .video: "视频"
        case .text: "文本"
        case .code: "源文件"
        case .markdown: "Markdown"
        case .quickLook: "本地文件"
        }
    }
}

public struct DocumentText: Sendable, Equatable {
    public let contents: String
    public let truncated: Bool

    public init(url: URL, limit: Int = 1_048_576) throws {
        guard (1...4_194_304).contains(limit) else { throw LayerError("预览大小无效") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let raw = try file.read(upToCount: limit + 1) ?? Data()
        self.truncated = raw.count > limit
        let bytes = raw.prefix(limit)
        let encoding: String.Encoding
        if bytes.starts(with: [0xFE, 0xFF]) || bytes.starts(with: [0xFF, 0xFE]) {
            encoding = .utf16
        } else {
            encoding = .utf8
        }
        // The bounded read may end inside a Unicode scalar.
        for n in 0...(truncated ? min(3, bytes.count) : 0) {
            if var value = String(data: bytes.dropLast(n), encoding: encoding), !value.utf8.contains(0) {
                if value.first == "\u{feff}" { value.removeFirst() }
                contents = value
                return
            }
        }
        throw LayerError("未能解码文本，改用系统快速查看。")
    }
}

extension Card {
    public var documentKind: DocumentKind { DocumentKind(filename) }
    public var isHTMLDocument: Bool { kind == .file && WebPageExcerpt.supports(filename) }
    public var pictureAspect: Double? {
        if let image { return image.aspect }
        guard kind == .file, let pixels = original?.pixels, pixels.isValid, documentKind == .photo else { return nil }
        return pixels.aspect
    }
    public var extensionLabel: String {
        let ext = (filename as NSString).pathExtension
        return ext.isEmpty || ext.count > 8 ? documentKind.label : ext.uppercased()
    }
}
