import AppKit
import LayerCore

/// Shared by the editor and saved notes. Only explicit web links reach TextKit.
/// No HTML, text attachments or remote images are loaded during preview.
@MainActor
enum NoteMarkdown {
    static let byteLimit = 196_608

    static func render(_ text: String, size: CGFloat, dark: Bool) -> NSAttributedString {
        let ink = NSColor(layer: dark ? 0xEFF2F8 : 0x222936)
        let muted = NSColor(layer: dark ? 0xB7C8DB : 0x536277)
        let accent = NSColor(layer: dark ? 0xA5CAFF : 0x1D5592)
        let codeFill = NSColor(layer: dark ? 0x374455 : 0xE6EBF0)
        let body = NSFont.systemFont(ofSize: size)
        let mono = NSFont.monospacedSystemFont(ofSize: size * 0.91, weight: .regular)
        guard text.utf8.count <= byteLimit else {
            return NSAttributedString(string: text, attributes: [.font: mono, .foregroundColor: ink])
        }
        let output = NSMutableAttributedString()
        var fence: String?
        var paragraphBreak = false

        for row in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
            if let marker = fence {
                if trimmed.hasPrefix(marker),
                    trimmed.dropFirst(marker.count).allSatisfy({ $0 == marker.first || $0.isWhitespace }) {
                    fence = nil
                    paragraphBreak = true
                    continue
                }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix { $0 == trimmed.first })
                paragraphBreak = true
                continue
            } else if trimmed.isEmpty {
                paragraphBreak = true
                continue
            }

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = size * 0.33
            paragraph.paragraphSpacing = size * 0.24
            if paragraphBreak, output.length > 0 { paragraph.paragraphSpacingBefore = size * 0.55 }
            paragraphBreak = false
            var attributes: [NSAttributedString.Key: Any] = [
                .font: body, .foregroundColor: ink, .paragraphStyle: paragraph
            ]
            if fence != nil {
                attributes[.font] = mono
                attributes[.backgroundColor] = codeFill
                paragraph.paragraphSpacing = 0
                paragraph.lineSpacing = size * 0.18
                paragraph.firstLineHeadIndent = size * 0.65
                paragraph.headIndent = paragraph.firstLineHeadIndent
                output.append(NSAttributedString(string: String(row) + "\n", attributes: attributes))
                continue
            }

            var line = String(row)
            let heading = trimmed.prefix { $0 == "#" }.count
            if (1...6).contains(heading), trimmed.dropFirst(heading).first?.isWhitespace == true {
                let factors: [CGFloat] = [1.64, 1.32, 1.15, 1.08, 1.02, 1.0]
                attributes[.font] = NSFont.systemFont(ofSize: size * factors[heading - 1], weight: .bold)
                if output.length > 0 { paragraph.paragraphSpacingBefore = size * 0.72 }
                line = String(trimmed.dropFirst(heading).drop(while: \.isWhitespace))
            } else if isDivider(trimmed) {
                paragraph.alignment = .center
                attributes[.foregroundColor] = muted.withAlphaComponent(0.5)
                line = "────────────"
            } else if trimmed.first == ">" {
                paragraph.headIndent = size * 1.15
                attributes[.foregroundColor] = muted
                line = "▎ " + trimmed.dropFirst().drop(while: \.isWhitespace)
            } else if let (marker, content) = listItem(trimmed) {
                let indent = min(8, row.distance(from: row.startIndex, to: trimmed.startIndex))
                paragraph.firstLineHeadIndent = CGFloat(indent) * size * 0.55
                let width = (marker as NSString).size(withAttributes: [.font: body]).width
                paragraph.headIndent = paragraph.firstLineHeadIndent + max(size * 1.45, width + size * 0.45)
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent, options: [:])]
                var bullet = attributes
                bullet[.foregroundColor] = accent
                output.append(NSAttributedString(string: marker + "\t", attributes: bullet))
                line = String(content)
            }
            appendInline(line, to: output, attributes: attributes, accent: accent, codeFill: codeFill)
            output.append(NSAttributedString(string: "\n", attributes: attributes))
        }
        if output.length > 0 { output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1)) }
        return output
    }

    private static func isDivider(_ line: Substring) -> Bool {
        guard let first = line.first, "-*_".contains(first) else { return false }
        let marks = line.filter { !$0.isWhitespace }
        return marks.count >= 3 && marks.allSatisfy { $0 == first }
    }

    private static func listItem(_ line: Substring) -> (String, Substring)? {
        let marker: String
        var content: Substring
        if let first = line.first, "-*+".contains(first) {
            marker = "•"
            content = line.dropFirst()
        } else {
            let digits = line.prefix { $0.isASCII && $0.isNumber }
            guard (1...9).contains(digits.count), let suffix = line.dropFirst(digits.count).first,
                suffix == "." || suffix == ")" else { return nil }
            marker = String(digits) + String(suffix)
            content = line.dropFirst(digits.count + 1)
        }
        guard content.first?.isWhitespace == true else { return nil }
        content = content.drop(while: \.isWhitespace)
        if content.hasPrefix("[ ] ") || content.hasPrefix("[x] ") || content.hasPrefix("[X] ") {
            return (content.hasPrefix("[ ]") ? "☐" : "☑", content.dropFirst(4))
        }
        return (marker, content)
    }

    private static func appendInline(
        _ line: String, to output: NSMutableAttributedString, attributes: [NSAttributedString.Key: Any],
        accent: NSColor, codeFill: NSColor
    ) {
        guard line.contains(where: { "*_`[~<\\&".contains($0) }),
            let base = attributes[.font] as? NSFont,
            let parsed = try? AttributedString(
                markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        else {
            output.append(NSAttributedString(string: line, attributes: attributes))
            return
        }
        for run in parsed.runs {
            var style = attributes
            let intent = run.inlinePresentationIntent
            if intent?.contains(.code) == true {
                style[.font] = NSFont.monospacedSystemFont(ofSize: base.pointSize * 0.91, weight: .regular)
                style[.backgroundColor] = codeFill
            } else if intent?.contains(.stronglyEmphasized) == true {
                style[.font] = NSFont.systemFont(ofSize: base.pointSize, weight: .bold)
            }
            if intent?.contains(.emphasized) == true { style[.obliqueness] = 0.18 }
            if intent?.contains(.strikethrough) == true { style[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link, let web = Addresses.web(link.absoluteString), web.user == nil, web.password == nil {
                style[.link] = web
                style[.foregroundColor] = accent
                style[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            output.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: style))
        }
    }
}
