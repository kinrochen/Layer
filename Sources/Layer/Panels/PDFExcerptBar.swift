import LayerCore
import SwiftUI

struct PDFExcerptBar: View {
    @ObservedObject var model: Workspace
    let quote: Card
    let excerpt: PDFExcerpt
    @State private var locating = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
            if let card = model.state.activeCard(excerpt.sourceID), card.kind == .file {
                Text(card.filename).lineLimit(1).truncationMode(.middle).help(card.filename)
                Spacer(minLength: 0)
                if locating { ProgressView().controlSize(.small) }
                Button("回到 PDF 第 \(excerpt.pageNumber) 页") { locating = true }
                    .buttonStyle(.bordered).fixedSize().disabled(locating)
                    .task(id: locating) {
                        guard locating else { return }
                        await model.followPDFExcerpt(quote)
                        locating = false
                    }
            } else {
                Text("来源 PDF 已移除 · 第 \(excerpt.pageNumber) 页")
                Spacer()
            }
        }.font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16).frame(height: 44).background(Color(0x26292F))
    }
}
