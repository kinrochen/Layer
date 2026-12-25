import AppKit
import LayerCore
import SwiftUI

struct QuickTable: View {
    let table: TableContent
    let document: DocumentText
    let scale: Double
    @State private var raw = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(table.rows.count) 行    \(table.headers.count) 列").font(.system(size: 13, weight: .medium))
                if table.truncated || document.truncated { Text("已截取").foregroundStyle(.secondary) }
                Spacer()
                Picker("显示方式", selection: $raw) {
                    Text("表格").tag(false)
                    Text("原文").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 148)
            }.lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 12).frame(height: 42)
            if raw {
                QuickText(text: document.contents, kind: .code, scale: scale, truncated: document.truncated)
            } else {
                GeometryReader { geo in
                    GridReader(table: table, scale: scale)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                Text("首行作为列名。选中行可按 ⌘C 复制，指向单元格可读完整内容。")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 9)
            }
        }
    }
}

final class PreviewTableView: NSTableView {
    var table: TableContent?
    func selectionText() -> String? {
        guard let table, !selectedRowIndexes.isEmpty else { return nil }
        return selectedRowIndexes.compactMap { id -> String? in
            guard table.rows.indices.contains(id) else { return nil }
            return table.rows[id].joined(separator: "\t")
        }.joined(separator: "\n")
    }
}

private struct GridReader: NSViewRepresentable {
    let table: TableContent
    let scale: Double
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var table: TableContent
        let font: NSFont
        init(_ table: TableContent, scale: Double) {
            self.table = table
            font = .systemFont(ofSize: 14 * scale)
        }
        func numberOfRows(in tableView: NSTableView) -> Int { table.rows.count }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let column = tableColumn, let index = Int(column.identifier.rawValue), table.rows.indices.contains(row)
            else { return nil }
            let id = NSUserInterfaceItemIdentifier("cell")
            let view: NSTableCellView
            if let saved = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
                view = saved
            } else {
                view = NSTableCellView()
                view.identifier = id
                let text = NSTextField(labelWithString: "")
                text.lineBreakMode = .byTruncatingTail
                text.maximumNumberOfLines = 1
                text.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(text)
                view.textField = text
                NSLayoutConstraint.activate([
                    text.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
                    text.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    text.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8)
                ])
            }
            let value = index < 0 ? "\(row + 1)" : index < table.rows[row].count ? table.rows[row][index] : ""
            view.textField?.font = index < 0 ? .monospacedDigitSystemFont(ofSize: 12, weight: .medium) : font
            view.textField?.stringValue = value
            view.textField?.textColor = index < 0 ? .secondaryLabelColor : .labelColor
            view.toolTip = String(value.prefix(2400))
            return view
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(table, scale: scale) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        let view = PreviewTableView()
        view.table = table
        view.style = .fullWidth
        view.allowsColumnReordering = false
        view.allowsMultipleSelection = true
        view.usesAlternatingRowBackgroundColors = true
        view.rowHeight = 33 * scale
        view.columnAutoresizingStyle = .noColumnAutoresizing
        view.gridStyleMask = [.solidVerticalGridLineMask]
        view.setAccessibilityLabel("表格内容")
        let font = context.coordinator.font
        for col in -1..<table.headers.count {
            let column = NSTableColumn(identifier: .init(String(col)))
            column.title = col < 0 ? "#" : String(table.headers[col].prefix(160))
            column.minWidth = col < 0 ? 60 : 106
            if col >= 0 {
                var longest = CGFloat(110)
                for value in [column.title]
                    + table.rows.prefix(60).compactMap({ row in row.indices.contains(col) ? row[col] : nil })
                {
                    longest = max(
                        longest, (String(value.prefix(70)) as NSString).size(withAttributes: [.font: font]).width + 34)
                }
                column.width = min(420, longest)
            } else {
                column.width = 60
            }
            column.isEditable = false
            view.addTableColumn(column)
        }
        view.delegate = context.coordinator
        view.dataSource = context.coordinator
        scroll.documentView = view
        view.reloadData()
        return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}
