import Foundation

/// A static reading card, not a browsing context. We only keep headings, a
/// short paragraph and one embedded raster. No URL is resolved or opened.
public struct WebPageExcerpt: Sendable, Equatable {
    public let title: String
    public let subtitle: String
    public let summary: String
    public let inlineImage: Data?

    public static func supports(_ name: String) -> Bool {
        ["html", "htm", "xhtml"].contains((name as NSString).pathExtension.lowercased())
    }

    public init(url: URL) throws {
        try self.init(source: DocumentText(url: url, limit: 1_048_576).contents)
    }

    public init(source: String) {
        var reader = ExcerptReader()
        reader.read(source)
        let values = reader.values
        let title = values["h1"] ?? values["title"] ?? values["h2"] ?? ""
        let sub = values["h2"] ?? ""
        self.title = String(title.prefix(150))
        subtitle = sub == title ? "" : String(sub.prefix(130))
        let body = values["p"] ?? values["description"] ?? ""
        summary = (body == title || body == sub) ? "" : String(body.prefix(380))
        inlineImage = reader.cover
    }
}

private struct ExcerptReader {
    var values = [String: String]()
    var cover: Data?
    var article: ArticleBuilder?
    private var recording: String?
    private var capture = ""
    private var inMain = false
    private static let fields: Set<String> = ["h1", "h2", "title", "p"]
    private static let ignore: Set<String> = [
        "style", "script", "svg", "noscript", "nav", "template", "aside", "footer", "iframe", "textarea", "pre"
    ]

    mutating func read(_ source: String) {
        var tail = source[...]
        var count = 0
        let limit = article == nil ? 5000 : 32000
        while !tail.isEmpty, count < limit, !Task.isCancelled, article?.clipped != true {
            count += 1
            let edge = tail.firstIndex(of: "<") ?? tail.endIndex
            article?.append(tail[..<edge])
            if recording != nil && capture.utf8.count < 2048 {
                capture += tail[..<edge].prefix(700)
            }
            guard edge < tail.endIndex else { break }
            tail = tail[tail.index(after: edge)...]
            if tail.hasPrefix("!--") {
                guard let end = tail.range(of: "-->") else { break }
                tail = tail[end.upperBound...]
                continue
            }
            guard let end = Self.tagEnd(tail) else { break }
            let tag = tail[..<end]
            tail = tail[tail.index(after: end)...]
            let token = tag.prefix(18).prefix { !$0.isWhitespace }.lowercased()
            let closing = token.hasPrefix("/")
            let name = token.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if name.isEmpty { continue }
            article?.tag(name, closing: closing)
            if closing {
                if recording == name || name == "body" || name == "main" { finish() }
                if name == "main", inMain { break }
            } else if Self.ignore.contains(name) {
                guard !tag.hasSuffix("/") else { continue }
                guard let close = tail.range(of: "</" + name, options: [.caseInsensitive, .literal]),
                    let stop = tail[close.upperBound...].firstIndex(of: ">")
                else { break }
                tail = tail[tail.index(after: stop)...]
            } else if name == "main" && !inMain {
                finish()
                inMain = true
                if article != nil { article = ArticleBuilder() }
                for key in ["h1", "h2", "p"] { values[key] = nil }
                cover = nil
            } else if Self.fields.contains(name) {
                finish()
                if values[name] == nil { recording = name }
            } else if name == "br" && recording != nil {
                capture.append(" ")
            } else if name == "meta", values["description"] == nil,
                Self.attribute("name", in: tag)?.lowercased() == "description",
                let content = Self.attribute("content", in: tag)
            {
                values["description"] = Self.clean(String(content.prefix(700)))
            } else if name == "img", cover == nil, let src = Self.attribute("src", in: tag),
                src.prefix(11).lowercased() == "data:image/", let comma = src.prefix(38).firstIndex(of: ","),
                ["data:image/png;base64", "data:image/jpeg;base64", "data:image/webp;base64", "data:image/gif;base64"]
                    .contains(src[..<comma].lowercased())
            {
                let encoded = src[src.index(after: comma)...]
                if encoded.utf8.count <= 2_800_000 {
                    cover = Data(base64Encoded: String(encoded), options: .ignoreUnknownCharacters)
                    if cover != nil { article?.cover() }
                }
            }
            if article == nil, cover != nil, values["h1"] != nil, values["p"] != nil, inMain { break }
        }
        if count == limit { article?.clipped = true }
        finish()
    }

    private mutating func finish() {
        defer {
            recording = nil
            capture = ""
        }
        guard let name = recording else { return }
        let cleaned = Self.clean(capture)
        if !cleaned.isEmpty { values[name] = cleaned }
    }

    /// Skip quoted attributes without interpreting their contents as tags.
    private static func tagEnd(_ raw: Substring) -> String.Index? {
        var index = raw.startIndex
        while index < raw.endIndex {
            let c = raw[index]
            if c == ">" { return index }
            index = raw.index(after: index)
            if c == "'" || c == "\"" {
                guard let close = raw[index...].firstIndex(of: c) else { return nil }
                index = raw.index(after: close)
            }
        }
        return nil
    }

    private static func attribute(_ key: String, in tag: Substring) -> Substring? {
        var parts = tag.drop(while: { !$0.isWhitespace })
        while !parts.isEmpty {
            parts = parts.drop(while: { $0.isWhitespace || $0 == "/" })
            let name = parts.prefix(while: { !$0.isWhitespace && $0 != "=" })
            if name.isEmpty { break }
            parts = parts[name.endIndex...].drop(while: { $0.isWhitespace })
            guard parts.first == "=" else { continue }
            parts = parts.dropFirst().drop(while: { $0.isWhitespace })
            guard let first = parts.first else { break }
            let quoted = first == "'" || first == "\""
            if quoted { parts = parts.dropFirst() }
            let value = parts.prefix { quoted ? $0 != first : !$0.isWhitespace }
            if name.lowercased() == key { return value }
            parts = parts[value.endIndex...].dropFirst(quoted ? 1 : 0)
        }
        return nil
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "mdash": "—", "ndash": "–", "middot": "·", "copy": "©", "hellip": "…",
        "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’"
    ]
    static func clean(_ text: String) -> String {
        var output = "", rest = text[...]
        while let head = rest.firstIndex(of: "&") {
            output += rest[..<head]
            rest = rest[rest.index(after: head)...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else {
                output += "&"
                continue
            }
            let k = String(rest[..<end])
            if let value = named[k] {
                output += value
            } else if k.hasPrefix("#") {
                let hex = k.prefix(2).lowercased() == "#x"
                if let n = UInt32(k.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), let scalar = Unicode.Scalar(n), n >= 32 {
                    output.unicodeScalars.append(scalar)
                }
            } else {
                output += "&" + k + ";"
            }
            rest = rest[rest.index(after: end)...]
        }
        output += rest
        return output.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Text-only structure for the native reader. Never shares a browser, runs
/// scripts, or resolves a resource URL. The cover can only be an inline raster.
public struct WebReading: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public enum Style: Sendable { case heading, section, subheading, text, bullet, caption, row, cover }
        public let style: Style
        public let text: String
    }
    public let lines: [Line]
    public let inlineImage: Data?
    public let clipped: Bool

    public init(source: String) {
        var reader = ExcerptReader()
        reader.article = ArticleBuilder()
        reader.read(source)
        var article = reader.article ?? ArticleBuilder()
        article.endLine()
        if let title = reader.values["title"], !article.lines.contains(where: { $0.style == .heading }),
            !article.lines.contains(where: { $0.text == title })
        {
            article.lines.insert(Line(style: .heading, text: title), at: 0)
        }
        lines = article.lines
        inlineImage = reader.cover
        clipped = article.clipped
    }
}

private struct ArticleBuilder {
    var lines: [WebReading.Line] = []
    var clipped = false
    var count = 0
    var buffer = ""
    var style = WebReading.Line.Style.text
    var inHead = false
    var inTableRow = false
    private static let boundaries: Set<String> = [
        "div", "section", "article", "address", "blockquote", "figure", "main", "ul", "ol", "dl",
        "h1", "h2", "h3", "h4", "h5", "h6", "p", "figcaption", "li", "dt", "dd", "table", "tr", "hr", "br"
    ]

    mutating func append(_ segment: Substring) {
        guard !inHead, !clipped, !segment.isEmpty else { return }
        let room = 196_608 - count
        let piece = segment.prefix(room)
        count += piece.count
        buffer += piece
        if piece.endIndex != segment.endIndex { clipped = true }
    }

    mutating func endLine() {
        defer {
            buffer = ""
            style = .text
        }
        let value = ExcerptReader.clean(buffer)
        if !value.isEmpty { lines.append(.init(style: style, text: value)) }
        if lines.count >= 3_000 { clipped = true }
    }

    mutating func tag(_ name: String, closing: Bool) {
        if name == "head" || name == "title" {
            inHead = !closing
            return
        }
        if name == "body" {
            inHead = false
            return
        }
        if name == "td" || name == "th" {
            if !closing && !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { buffer += "  ·  " }
            return
        }
        if name == "tr" { inTableRow = !closing }
        if inTableRow && name != "tr" {
            if Self.boundaries.contains(name) { buffer += " " }
            return
        }
        guard Self.boundaries.contains(name) else { return }
        endLine()
        if closing { return }
        switch name {
        case "h1": style = .heading
        case "h2": style = .section
        case "h3", "h4", "h5", "h6", "dt": style = .subheading
        case "figcaption": style = .caption
        case "li": style = .bullet
        case "tr": style = .row
        default: break
        }
    }

    mutating func cover() {
        endLine()
        lines.append(.init(style: .cover, text: ""))
    }
}
