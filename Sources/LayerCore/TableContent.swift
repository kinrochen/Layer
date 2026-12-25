import Foundation

/// A read-only spreadsheet preview. Cell contents are displayed literally,
/// including leading "=". Never evaluate a formula or fetch a URL.
public struct TableContent: Sendable, Equatable {
    public let headers: [String]
    public let rows: [[String]]
    public let truncated: Bool
    public let separator: Character

    public init?(_ input: String, tsv: Bool = false, maxRows: Int = 5000, maxColumns: Int = 128) {
        guard maxRows > 0, maxColumns > 0, !input.isEmpty else { return nil }
        let line = input.prefix { !$0.isNewline }
        let separator: Character =
            tsv ? "\t" : (line.filter { $0 == ";" }.count > line.filter { $0 == "," }.count ? ";" : ",")
        var table = [[String]](), row = [String](), cell = ""
        var quoted = false, closing = false, hasContent = false, shortened = false, tooWide = false
        func field() {
            if row.count < maxColumns { row.append(cell) } else { tooWide = true }
            cell = ""
            closing = false
        }
        func record() {
            field()
            if hasContent {
                if table.count <= maxRows { table.append(row) } else { shortened = true }
            }
            row = []
            hasContent = false
        }
        for c in input {
            if shortened { break }
            if c == "\"" {
                if quoted {
                    quoted = false
                    closing = true
                    continue
                }
                if closing {
                    cell.append("\"")
                    quoted = true
                    closing = false
                    continue
                }
                if cell.isEmpty {
                    hasContent = true
                    quoted = true
                    continue
                }
            }
            if !quoted && c == separator {
                hasContent = true
                field()
            } else if !quoted && c.isNewline {
                record()
            } else {
                cell.append(c)
                hasContent = true
                closing = false
            }
        }
        if hasContent { record() }
        guard !quoted, let first = table.first, let n = table.map(\.count).max(), n > 1 else { return nil }
        self.separator = separator
        self.truncated = shortened || tooWide
        self.headers = (0..<n).map { col in
            if col < first.count && !first[col].stripped.isEmpty { return first[col] }
            return "第 \(col+1) 列"
        }
        self.rows = Array(table.dropFirst())
    }
}
