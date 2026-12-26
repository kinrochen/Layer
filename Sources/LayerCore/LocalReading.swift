import CoreGraphics
import Foundation

public struct Nearby: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let folderID: UUID
    public let title: String
    public let detail: String
    public let reason: String
    public let date: Date
    public let isEntry: Bool
    fileprivate var score: Double
}

/// A small, explainable search over saved material. It is never started by a
/// drop, a paste, or a background timer. No embedding service or account is used.
public enum LocalReading {
    static let stop: Set<String> = [
        "https", "http", "www", "com", "org", "cn", "html", "pdf", "jpg", "jpeg", "png", "heic", "docx", "xlsx", "pptx",
        "mov", "mp4", "txt",
        "the", "and", "for", "with", "this", "that", "from", "have", "but", "文件", "图片", "截图", "内容", "一个", "可以", "这个", "我们",
        "什么", "需要",
        "自己", "进行", "已经", "不是", "时候", "还是", "他们", "因为", "所以", "以及", "这样", "一下", "工作", "准备", "笔记", "放在"
    ]
    /// Word boundaries for Western scripts and overlapping bigrams for Han text.
    static func terms(_ value: String, limit: Int = 2200) -> Set<String> {
        var result = Set<String>(), word = "", previous: Character?
        func finish() {
            if (2...45).contains(word.count), !stop.contains(word), !word.allSatisfy(\.isNumber) { result.insert(word) }
            word = ""
        }
        for c in String(value.prefix(limit)).normalizedSearch {
            if let scalar = c.unicodeScalars.first, scalar.properties.isIdeographic {
                finish()
                if let before = previous {
                    let token = String([before, c])
                    if !stop.contains(token) { result.insert(token) }
                }
                previous = c
            } else {
                previous = nil
                if c.isLetter || c.isNumber { word.append(c) } else { finish() }
            }
        }
        finish()
        return result
    }

    private static func line(_ card: Card, words: [UUID: String]) -> String {
        [
            String(card.title.prefix(220)), String(card.comment.prefix(500)),
            String(card.body.prefix(1300)), String((words[card.id] ?? "").prefix(800))
        ].joined(separator: " ")
    }
    public static func find(
        _ chosen: [Card], in state: LibraryState, paths: LibraryPaths? = nil,
        recognized: [UUID: String] = [:], excluding: Set<UUID> = [], ignoring: Set<UUID> = [],
        includeArchive: Bool = false
    ) -> [Nearby] {
        let bases = chosen.filter {
            $0.deletedAt == nil && state.folder($0.folderID) != nil && !excluding.contains($0.folderID)
        }
        guard let first = bases.first else { return [] }
        let ids = Set(bases.map(\.id))
        let basis = Set(bases.flatMap { terms(line($0, words: recognized)) })
        let titleWords = Set(bases.flatMap { terms($0.title) })
        let hosts = Set(bases.compactMap { $0.host?.lowercased() })
        let fingerprints = Set(bases.compactMap { $0.image?.hash })
        let originals = Set(bases.filter { $0.kind == .file }.compactMap { $0.original?.identity })
        let links = Set(bases.filter { $0.kind == .link }.map(\.body))
        let selectedText = Set(bases.filter { $0.kind.isText }.map(\.body))
        let available = Set(
            state.folders.values.filter {
                $0.deletedAt == nil && !excluding.contains($0.id) && (includeArchive || !$0.archived)
            }.map(\.id))
        var scores = [Nearby]()
        let patterns: [Sample] =
            paths.map { p in bases.compactMap(\.image).prefix(5).compactMap { Sample($0, paths: p) } } ?? []
        var pictures = 0
        let live = state.cards.values.filter {
            !ids.contains($0.id) && !ignoring.contains($0.id) && $0.deletedAt == nil && available.contains($0.folderID)
        }.sorted { $0.rank > $1.rank }
        func relevance(_ text: String) -> (Double, String)? {
            guard !basis.isEmpty else { return nil }
            let words = terms(text)
            let overlap = words.intersection(basis)
            let title = overlap.intersection(titleWords)
            guard !overlap.isEmpty && (overlap.count > 1 || !title.isEmpty || words.count < 12) else { return nil }
            let strongest = title.isEmpty ? overlap : title
            let names = strongest.sorted { ($0.count == $1.count) ? $0 < $1 : $0.count > $1.count }
            let count = Double(overlap.count)
            let relative = count / sqrt(Double(max(1, basis.count * words.count)))
            return (
                min(76, 12 + min(25, count * 5) + Double(min(3, title.count)) * 6 + 28 * relative),
                "共同提到「" + names.prefix(2).joined(separator: "」「") + "」"
            )
        }
        for card in live {
            if Task.isCancelled { return [] }
            var hit: (Double, String)?
            if let hash = card.image?.hash, fingerprints.contains(hash) {
                hit = (110, "同一张图片")
            } else if card.kind == .file, let identity = card.original?.identity, originals.contains(identity) {
                hit = (110, "引用同一份原件")
            } else if card.kind == .link, links.contains(card.body) {
                hit = (110, "相同的网址")
            } else if card.kind.isText, selectedText.contains(card.body) {
                hit = (108, "相同的原文")
            } else if let host = card.host?.lowercased(), hosts.contains(host) {
                hit = (86, "同一来源 · \(host)")
            } else {
                if !patterns.isEmpty, let file = card.image, let paths, pictures < 240 {
                    pictures += 1
                    if let sample = Sample(file, paths: paths),
                        let d = patterns.map({ sample.distance($0) }).min(), d < 0.107
                    {
                        hit = (98 - d * 90, "构图和色彩相近")
                    }
                }
                if hit == nil { hit = relevance(line(card, words: recognized)) }
            }
            if let (score, reason) = hit {
                scores.append(
                    Nearby(
                        id: card.id, folderID: card.folderID, title: card.title,
                        detail: String((card.kind.isText || card.kind == .link ? card.body : card.comment).prefix(160)),
                        reason: reason, date: card.modified, isEntry: false,
                        score: score + (card.folderID == first.folderID ? 0 : 5)))
            }
        }
        for entry in state.entries.values
        where entry.deletedAt == nil && !ignoring.contains(entry.id) && available.contains(entry.folderID) {
            if Task.isCancelled { return [] }
            if let (score, reason) = relevance(entry.body) {
                scores.append(
                    Nearby(
                        id: entry.id, folderID: entry.folderID, title: entry.body.layerTitle,
                        detail: String(entry.body.prefix(160)),
                        reason: reason, date: entry.modified, isEntry: true,
                        score: score + (entry.folderID == first.folderID ? 0 : 5)))
            }
        }
        scores.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.date != b.date { return a.date > b.date }
            return a.id.uuidString < b.id.uuidString
        }
        return Array(scores.prefix(3))
    }

    private struct Sample {
        let ratio: Double
        var colors: [UInt8]
        init?(_ image: ImageFile, paths: LibraryPaths) {
            guard let thumbnail = Media.thumbnail(paths.url(image), maxPixels: 72) else { return nil }
            ratio = image.aspect
            var buffer = [UInt8](repeating: 0, count: 10 * 10 * 4)
            let ready = buffer.withUnsafeMutableBytes { bytes -> Bool in
                guard
                    let context = CGContext(
                        data: bytes.baseAddress, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.interpolationQuality = .high
                context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: 10, height: 10))
                return true
            }
            guard ready else { return nil }
            colors = buffer
        }
        func distance(_ other: Sample) -> Double {
            var sum = 0.0
            for i in colors.indices {
                let difference = (Double(colors[i]) - Double(other.colors[i])) / 255.0
                sum += difference * difference
            }
            return sqrt(sum / Double(colors.count)) + min(0.2, abs(log(ratio / other.ratio)) * 0.08)
        }
    }

    /// Each line is traceable to an excerpt. Nothing outside the supplied material is invented.
    public static func digest(_ cards: [Card], text: [UUID: String] = [:]) -> [Passage] {
        var included = Set<UUID>()
        let selected = cards.filter { $0.deletedAt == nil && included.insert($0.id).inserted }
        let maxLines = selected.count == 1 ? 4 : selected.count < 5 ? 2 : 1
        var result = [Passage]()
        for c in selected {
            if Task.isCancelled { return [] }
            // Comments are private annotations and never supply source text.
            let body: String
            switch c.kind {
            case .note, .quote: body = String(c.body.prefix(18000))
            case .image, .file: body = String((text[c.id] ?? "").prefix(16000)).stripped
            case .link: body = ""
            }
            if body.isEmpty {
                let label = c.kind == .link ? c.body : c.filename
                result.append(Passage(id: c.id, source: c.title, lines: [label], reference: true))
                continue
            }
            var sentences = [String](), sentence = ""
            func flush() {
                let s = sentence.stripped
                if !s.isEmpty { sentences.append(s) }
                sentence = ""
            }
            for ch in body {
                sentence.append(ch)
                if "！。？!?\n".contains(ch) || ch == "." && sentence.count >= 40 || sentence.count >= 184 { flush() }
            }
            flush()
            let heading = terms(c.title)
            let sets = sentences.map { terms($0) }
            var frequency = [String: Int]()
            for tokens in sets { for token in tokens { frequency[token, default: 0] += 1 } }
            var ranks: [(Int, Double)] = []
            for i in sentences.indices {
                let tokens = sets[i]
                var central = 0
                for token in tokens { central += min(4, frequency[token, default: 0]) - 1 }
                let overlap = tokens.intersection(heading).count
                let lead: Double = i == 0 ? 2.0 : 0.0
                let weight: Double = sqrt(Double(max(1, tokens.count)))
                let score: Double = lead + Double(central + 3 * overlap) / weight
                ranks.append((i, score))
            }
            ranks.sort { lhs, rhs in
                if lhs.1 == rhs.1 { return lhs.0 < rhs.0 }
                return lhs.1 > rhs.1
            }
            // Deduplicate only within this card. Another card can quote the same sentence.
            var seen = Set<String>()
            var indexes = [Int]()
            for (i, _) in ranks {
                guard seen.insert(sentences[i]).inserted else { continue }
                indexes.append(i)
                if indexes.count == maxLines { break }
            }
            if !indexes.isEmpty {
                let source = c.kind == .image ? "图片识字 · " + c.title : c.title
                result.append(
                    Passage(id: c.id, source: source, lines: indexes.sorted().map { sentences[$0] }, reference: false))
            }
        }
        // Disambiguate identical labels by selection order, without copying folder names or paths.
        let groups = Dictionary(grouping: result.indices) { index in
            let passage = result[index]
            return passage.reference ? passage.lines[0] : passage.source
        }
        for group in groups.values where group.count > 1 {
            for index in group { result[index].ordinal = index + 1 }
        }
        return result
    }
}

public struct Passage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let source: String
    public let lines: [String]
    public let reference: Bool
    fileprivate var ordinal: Int?
    public var sourcePrefix: String { ordinal.map { "第 \($0) 项 · " } ?? "" }
    public var plainText: String {
        let body = lines.map { "• " + $0 }.joined(separator: "\n")
        if reference { return "• " + sourcePrefix + lines[0] }
        if ordinal == nil && lines.contains(source) { return body }
        return sourcePrefix + source + "\n" + body
    }
}
