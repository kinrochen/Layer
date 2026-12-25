import Foundation

/// The text view and the PDF reader both use UTF-16 ranges. Pages are read
/// lazily in display order, so finding the first match never needs a whole
/// document string, an index, or a retained list of matches.
public enum DocumentFind {
    public struct Match: Sendable, Equatable {
        public let page: Int
        public let range: NSRange
        public init(page: Int, range: NSRange) {
            self.page = page
            self.range = range
        }
    }

    public static func find(
        _ query: String, pages: Int, startingAt start: Int, after prior: Match? = nil,
        backward: Bool = false, text: (Int) throws -> String?
    ) rethrows -> Match? {
        guard pages > 0, !query.isEmpty else { return nil }
        let valid = prior.flatMap { (0..<pages).contains($0.page) ? $0 : nil }
        let first = valid?.page ?? min(pages - 1, max(0, start))
        var page = first
        var options: NSString.CompareOptions = [.caseInsensitive, .widthInsensitive]
        if backward { options.insert(.backwards) }
        for step in 0...pages {
            // With an existing selection a single extra pass over its page
            // implements wraparound, including the single-result case.
            if step == pages, valid == nil { break }
            if let source = try text(page) as NSString? {
                var area = NSRange(location: 0, length: source.length)
                if step == 0, let range = valid?.range, range.location >= 0,
                    range.location <= source.length, range.length >= 0, range.length <= source.length - range.location
                {
                    if backward {
                        area.length = range.location
                    } else {
                        area.location = NSMaxRange(range)
                        area.length = source.length - area.location
                    }
                }
                if area.length > 0 {
                    let hit = source.range(of: query, options: options, range: area)
                    if hit.location != NSNotFound, hit.length > 0 {
                        return Match(page: page, range: hit)
                    }
                }
            }
            if backward { page = page == 0 ? pages - 1 : page - 1 } else { page = page == pages - 1 ? 0 : page + 1 }
        }
        return nil
    }
}
