import AppKit
import LayerCore
import SwiftUI

/// Import only the typographic information needed to read the local document.
/// Attachments, executable links, layout objects and tracking metadata stay out
/// of the text view. Original layout is an explicit Quick Look option.
struct DocumentWriting: Sendable {
    struct Span: Sendable {
        let range: NSRange
        let size: CGFloat
        let bold: Bool
        let italic: Bool
        let underline: Bool
        let alignment: NSTextAlignment
    }
    let text: String
    let spans: [Span]
    nonisolated init(_ source: NSAttributedString) throws {
        let plain = source.string.replacingOccurrences(of: "\u{fffc}", with: " ")
        guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LayerError("文档中没有可提取的文字。")
        }
        var runs = [Span]()
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { marks, range, stop in
            // Fall back to the uniform reading font on unusually fragmented documents.
            guard runs.count < 4_096 else {
                runs.removeAll()
                stop.pointee = true
                return
            }
            let font = marks[.font] as? NSFont
            let traits = font?.fontDescriptor.symbolicTraits
            let pointSize = font?.pointSize ?? 12
            runs.append(
                Span(
                    range: range, size: pointSize.isFinite ? max(8, min(36, pointSize)) : 12,
                    bold: traits?.contains(.bold) == true, italic: traits?.contains(.italic) == true,
                    underline: (marks[.underlineStyle] as? NSNumber)?.intValue ?? 0 > 0,
                    alignment: (marks[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural))
        }
        text = plain
        spans = runs
    }

    @MainActor func render(scale: Double, ink: NSColor) -> NSAttributedString {
        let base = NSMutableParagraphStyle()
        base.lineSpacing = scale * 0.38
        base.paragraphSpacing = scale * 0.32
        let result = NSMutableAttributedString(
            string: text,
            attributes: [
                .foregroundColor: ink, .font: NSFont.systemFont(ofSize: scale), .paragraphStyle: base
            ])
        for run in spans where NSMaxRange(run.range) <= result.length {
            let size = scale * max(0.83, min(2.05, run.size / 12))
            let font = NSFont.systemFont(ofSize: size, weight: run.bold ? .semibold : .regular)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = base.lineSpacing
            paragraph.paragraphSpacing = base.paragraphSpacing
            paragraph.alignment = run.alignment
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
            if run.italic { attributes[.obliqueness] = 0.15 }
            if run.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            result.addAttributes(attributes, range: run.range)
        }
        return result
    }
}

struct DocumentReader: View {
    let lease: FileLease
    let scale: Double
    @EnvironmentObject private var controls: PreviewControls
    @State private var bodyOnly = true
    @State private var content: DocumentWriting?
    @State private var issue: String?
    @State private var retry = 0

    private var allowsReading: Bool { Self.docType(lease.url) != nil }
    nonisolated private static func docType(_ url: URL) -> NSAttributedString.DocumentType? {
        switch url.pathExtension.lowercased() {
        case "docx": .officeOpenXML
        case "doc": .docFormat
        case "odt": .openDocument
        case "rtf": .rtf
        default: nil
        }
    }

    nonisolated private static func read(_ source: FileLease) throws -> DocumentWriting {
        defer { withExtendedLifetime(source) {} }
        guard let kind = docType(source.url) else { throw LayerError("该格式仅支持系统快速查看。") }
        let limit = 16 * 1024 * 1024
        let handle = try FileHandle(forReadingFrom: source.url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else {
            throw LayerError("文件超过 16 MB，请切回快速查看或打开原件。")
        }
        guard !data.isEmpty,
            let words = try? NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil),
            words.length > 0
        else { throw LayerError("文档可能已加密或没有可提取的正文。") }
        guard words.length <= 1_048_576 else {
            throw LayerError("正文较长，请切回快速查看或打开原件阅读。")
        }
        return try DocumentWriting(words)
    }

    var body: some View {
        VStack(spacing: 0) {
            if allowsReading && bodyOnly {
                Group {
                    if let content {
                        QuickText(text: content.text, kind: .text, scale: scale, writing: content)
                    } else if let issue {
                        VStack(spacing: 12) {
                            Image(systemName: "doc.text").font(.largeTitle)
                            Text(issue).multilineTextAlignment(.center)
                            Pill("用系统快速查看") { bodyOnly = false }
                        }.padding(20)
                    } else {
                        ProgressView("正在读取正文").controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    guard content == nil else { return }
                    issue = nil
                    let source = lease
                    do {
                        let text = try await Task.detached(priority: .userInitiated) {
                            try Self.read(source)
                        }.value
                        if !Task.isCancelled { content = text }
                    } catch {
                        if !Task.isCancelled { issue = error.localizedDescription }
                    }
                }
            } else {
                SystemPreview(lease: lease).id(retry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if allowsReading {
                HStack(spacing: 8) {
                    Picker("文档显示", selection: $bodyOnly) {
                        Text("阅读正文").tag(true)
                        Text("快速查看").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 185).help("切换快速查看与正文  ⇧⌘T")
                    Spacer(minLength: 2)
                    if !bodyOnly {
                        ViewThatFits(in: .horizontal) {
                            Text("加载较慢时可返回正文").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
                            Color.clear.frame(width: 1, height: 1)
                        }
                        ToolButton("arrow.clockwise", "重新载入预览", side: 28, point: 13) { retry += 1 }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text("正文排版").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
                            Color.clear.frame(width: 1, height: 1)
                        }
                    }
                }.padding(.horizontal, 14).frame(height: 42)
            }
        }
        .onReceive(controls.action) { command in
            if case .documentText = command, allowsReading { bodyOnly.toggle() }
        }
    }
}
