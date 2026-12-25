import AppKit
import LayerCore
import SwiftUI

/// Draw semantic blocks with the same selectable, searchable TextKit surface
/// as other local documents. Only one downsampled embedded cover is retained.
struct LocalArticle: @unchecked Sendable {
    let lines: [WebReading.Line]
    let cover: CGImage?
    let clipped: Bool
    let text: String
    let source: DocumentText

    nonisolated init?(url: URL) {
        guard let page = try? DocumentText(url: url, limit: 4_194_304), !Task.isCancelled else { return nil }
        let content = WebReading(source: page.contents)
        guard !Task.isCancelled else { return nil }
        let picture = FilePreview.inlineCover(content.inlineImage, size: 1480)
        let words = content.lines.filter { $0.style != .cover }.map(\.text).joined(separator: "\n")
        guard !words.isEmpty || picture != nil else { return nil }
        if page.contents.utf8.count > 1_048_576 {
            guard let code = try? DocumentText(url: url) else { return nil }
            source = code
        } else {
            source = page
        }
        cover = picture
        text = words
        lines = content.lines
        clipped = page.truncated || content.clipped
    }

    @MainActor func render(size: CGFloat, width: CGFloat, ink: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for line in lines {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = size * 0.36
            paragraph.paragraphSpacing = size * 0.55
            var font: NSFont = .systemFont(ofSize: size)
            var color = ink
            var value = line.text
            switch line.style {
            case .heading:
                font = .systemFont(ofSize: size * 2.12, weight: .bold)
                paragraph.paragraphSpacingBefore = result.length > 0 ? size * 0.9 : 0
                paragraph.paragraphSpacing = size * 0.24
            case .section, .subheading:
                font = .systemFont(ofSize: line.style == .section ? size * 1.43 : size * 1.16, weight: .semibold)
                paragraph.paragraphSpacingBefore = size * 0.5
            case .row:
                font = .systemFont(ofSize: size * 0.94)
                paragraph.paragraphSpacing = size * 0.45
                paragraph.headIndent = size
            case .bullet:
                value = "•   " + line.text
                paragraph.headIndent = size
            case .caption:
                font = .systemFont(ofSize: size * 0.82, weight: .medium)
                color = NSColor(layer: 0x57616F)
                paragraph.paragraphSpacing = size * 0.82
            case .cover:
                guard let cover else { continue }
                let aspect = CGFloat(cover.width) / CGFloat(cover.height)
                let w = min(max(80, width - 18), 740, 470 * aspect, CGFloat(cover.width))
                let art = NSImage(cgImage: cover, size: CGSize(width: w, height: w / aspect))
                let attachment = NSTextAttachment()
                attachment.attachmentCell = NSTextAttachmentCell(imageCell: art)
                paragraph.alignment = .center
                paragraph.paragraphSpacingBefore = size * 0.55
                paragraph.paragraphSpacing = size * 0.40
                let figure = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
                figure.append(NSAttributedString(string: "\n"))
                figure.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: figure.length))
                result.append(figure)
                continue
            case .text: break
            }
            result.append(
                NSAttributedString(
                    string: value + "\n",
                    attributes: [
                        .paragraphStyle: paragraph, .font: font, .foregroundColor: color
                    ]))
        }
        return result
    }
}
