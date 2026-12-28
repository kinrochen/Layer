import AppKit
import LayerCore
import SwiftUI

struct QuickView: View {
    @ObservedObject var model: Workspace
    @State private var info = false
    @EnvironmentObject private var controls: PreviewControls
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private var opaque: Bool {
        #if DEBUG || LAYER_QA
        if Motion.testSolid { return true }
        #endif
        return reduceTransparency || contrast == .increased
    }

    private func index(_ card: Card) -> Int { model.previewSequence.firstIndex(of: card.id) ?? 0 }
    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(spacing: 0) {
            if let id = model.previewID, let card = model.previewContent(id) {
                header(card)
                GeometryReader { geometry in
                    let compact = geometry.size.width < 724
                    let narrow = compact && card.kind == .file && [.audio, .video, .quickLook].contains(card.documentKind)
                    HStack(spacing: 0) {
                        content(card).id(card.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(0x101114))
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.13), lineWidth: 0.7)
                                    .allowsHitTesting(false)
                            )
                            .padding(.horizontal, 10)
                            .overlay(alignment: .top) {
                                if let notice = model.notice {
                                    NoticeBar(model: model, notice: notice).frame(maxWidth: 440).padding(.top, 14)
                                }
                            }
                        if info && !narrow {
                            inspector(card).frame(width: compact ? 192 : 228).padding(.trailing, compact ? 12 : 18)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }.frame(width: geometry.size.width, height: geometry.size.height)
                        .overlay(alignment: .trailing) {
                            if info && narrow {
                                inspector(card).frame(width: 228).padding(.horizontal, 14)
                                    .background(Color(0x1D2127), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13).strokeBorder(GlassSurface.rim, lineWidth: 1)
                                            .allowsHitTesting(false)
                                    )
                                    .shadow(color: .black.opacity(0.34), radius: 14, x: -6, y: 4)
                                    .padding(.trailing, 10)
                                    .transition(.move(edge: .trailing).combined(with: .opacity))
                            }
                        }
                }
                footer(card)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if !opaque { DesktopFrost() }
            Color(0x181C22).opacity(opaque ? 1 : 0.59)
        }
        .clipShape(frame)
        .overlay(frame.strokeBorder(GlassSurface.rim, lineWidth: 1).allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .ignoresSafeArea()
        .onReceive(model.previewControls.action) { command in
            if case .info = command { withAnimation(Motion.ease()) { info.toggle() } }
        }
        .onChange(of: model.recognition) { before, after in
            if before != nil && after == nil, let id = model.previewID, let card = model.state.cards[id],
                model.library.imageWords[card] != nil, model.preferences.imageText == true
            {
                info = true
            }
        }
    }
    private func header(_ card: Card) -> some View {
        HStack(spacing: 6) {
            ToolButton("xmark", "关闭预览  空格", side: 30, point: 12) { model.back() }
                .background(.white.opacity(0.10), in: Circle()).padding(.trailing, 8)
            if let jump = controls.pdfJump, jump.card.id == card.id {
                ToolButton("arrow.uturn.backward", "返回摘录") { model.returnToExcerpt(jump) }
            }
            Text(card.title).font(.system(size: 15, weight: .semibold))
                .lineLimit(1).truncationMode(.middle).help(card.title)
            Spacer(minLength: 4)
            if card.kind == .image {
                if model.recognition != nil {
                    ProgressView().controlSize(.small)
                    ToolButton("stop.circle", "取消识别") { model.cancelRecognition() }
                } else {
                    ToolButton("text.viewfinder", "识别图中文字", point: 17) {
                        if model.preferences.imageText == true, model.library.imageWords[card] != nil {
                            info = true
                        } else {
                            model.recognize([card])
                        }
                    }
                }
            }
            if let search = controls.textSearch {
                ToolButton("magnifyingglass", "在本文中查找  ⌘F", point: 15) { search.show() }
            }
            ToolButton("info.circle", "显示资料信息  ⌘I", point: 17, active: info) {
                withAnimation(Motion.ease()) { info.toggle() }
            }
            if card.folderID == model.currentID && model.state.cards[card.id] != nil {
                ToolButton("pencil", card.kind == .note ? "编辑便笺" : "编辑标题与备注", point: 16) {
                    model.startEdit(.editCard, for: card.id)
                }
            }
            ToolButton("doc.on.doc", "复制  ⌘C", point: 16) { model.copy([card]) }.disabled(model.offline.contains(card.id))
            if card.kind == .file && model.offline.contains(card.id) {
                action("重新定位…") { model.reconnect(card.id) }
            } else if [.link, .file].contains(card.kind) {
                action(card.kind == .link ? "在浏览器中打开" : "打开原件") { model.openItem(card) }
            }
            if card.folderID == model.currentID && model.state.cards[card.id] != nil {
                MenuGlyph { CardCommands(model: model, cards: [card]) }
            }
        }
        .padding(.horizontal, 16).frame(height: 56).background(WindowMover())
    }
    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 14).frame(height: 32)
        }.buttonStyle(.plain).frosted(16, tint: 0.22, interactive: true).fixedSize()
    }
    private func caption(_ card: Card) -> String {
        if model.state.cards[card.id] == nil { return "续记   ·   \(card.body.count) 字" }
        if let image = card.image {
            return "\(image.pixelWidth) × \(image.pixelHeight)   ·   "
                + ByteCountFormatter.string(fromByteCount: Int64(image.byteCount), countStyle: .file)
        }
        if card.kind == .file {
            return "\(card.extensionLabel)   ·   仅引用"
        }
        if card.kind.isText { return "\(card.kind.label)   ·   \(card.body.count) 字" }
        return card.host ?? "网址"
    }
    private func footer(_ card: Card) -> some View {
        HStack(spacing: 0) {
            Text(caption(card)).lineLimit(1).truncationMode(.middle).font(.system(size: 12)).foregroundStyle(
                .white.opacity(0.78)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                ToolButton("chevron.left", "上一项  ←", side: 30, point: 13) { model.previewStep(-1) }.disabled(
                    index(card) == 0)
                Text("\(index(card) + 1) / \(max(1,model.previewSequence.count))").monospacedDigit()
                    .font(.system(size: 13, weight: .medium)).frame(minWidth: 50)
                ToolButton("chevron.right", "下一项  →", side: 30, point: 13) { model.previewStep(1) }
                    .disabled(index(card) + 1 >= model.previewSequence.count)
            }
            HStack(spacing: 6) {
                if let marks = model.previewMarks(for: card.id) {
                    let marked = marks.contains(card.id)
                    let action = marked ? "取消勾选" : "勾选"
                    Text("已选 \(marks.count) 项").monospacedDigit().accessibilityHidden(true)
                    Button {
                        model.togglePreviewMark(card.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 15)).foregroundStyle(marked ? Color(0x91C9FF) : .white)
                            Text(marked ? "取消" : "勾选").fontWeight(.medium)
                            footerKey("M")
                        }
                        .foregroundStyle(.white).padding(.horizontal, 9).frame(height: 30)
                        .background(.white.opacity(0.12), in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(.plain).help("\(action)当前资料  M")
                    .accessibilityLabel("\(action)「\(card.title)」")
                    .accessibilityValue("\(marked ? "已勾选" : "未勾选")，共选 \(marks.count) 项")
                    .accessibilityAddTraits(marked ? .isSelected : [])
                    .accessibilityHint("也可以按 M 键")
                } else {
                    footerKey("空格")
                    Text("收起")
                }
            }.font(.system(size: 12)).foregroundStyle(.white.opacity(0.74)).fixedSize()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(.horizontal, 22).frame(height: 47)
    }
    private func footerKey(_ key: String) -> some View {
        Text(key).padding(.horizontal, 6).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.36), lineWidth: 0.8))
    }
    private func inspector(_ card: Card) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(card.title).font(.title3.bold()).textSelection(.enabled)
                infoRow("工作夹", model.state.folder(card.folderID)?.name ?? "暂存区")
                infoRow(model.state.cards[card.id] == nil ? "写下时间" : "放入时间", card.created.exact)
                if model.state.cards[card.id] == nil && card.modified > card.created {
                    infoRow("最近更正", card.modified.exact)
                }
                if !card.comment.isEmpty { infoRow("备注", card.comment) }
                if model.preferences.imageText == true, let text = model.library.imageWords[card] {
                    infoRow("图片文字", text)
                    action("复制图片文字") {
                        do {
                            try Exchange.copyString(text, to: .general)
                            model.inform("已复制图片文字")
                        } catch { model.warn(error) }
                    }
                }
                if let source = card.source, let url = Addresses.web(source) {
                    Link(destination: url) { Label(source, systemImage: "arrow.up.right") }.tint(Color(0x91C9FF))
                }
                if let original = card.original {
                    infoRow("文件名", original.name)
                    infoRow(
                        card.kind == .file ? "原件大小" : "副本大小",
                        ByteCountFormatter.string(fromByteCount: original.size, countStyle: .file))
                    if card.kind == .file && !model.offline.contains(card.id) {
                        action("在 Finder 中显示") { model.openItem(card, inFinder: true) }
                    }
                }
                if card.folderID == model.currentID && model.state.cards[card.id] != nil {
                    Label("拖出这份资料", systemImage: "arrow.up.forward.square").font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 42).background(
                            .white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12)
                        )
                        .overlay { PickUpArea(model: model, card: card, previewOnly: true) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).padding(.vertical, 12)
        }
    }
    private func infoRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.64))
            Text(value).textSelection(.enabled).font(.system(size: 14)).lineSpacing(4)
        }
    }
    @ViewBuilder private func content(_ card: Card) -> some View {
        switch card.kind {
        case .image:
            if let image = card.image {
                QuickCopy(image: image, paths: model.paths)
            }
        case .file:
            if let jump = controls.pdfJump, jump.card.id == card.id {
                BookReader(jump.document, source: jump.source, model: model, card: card, jump: jump)
                    .onChange(of: card.original) { _, original in
                        if original != jump.card.original {
                            model.returnToExcerpt(jump)
                            model.inform("PDF 引用已变化，请重新核对原文。", error: true)
                        }
                    }
            } else {
                QuickReference(model: model, card: card)
            }
        case .note, .quote:
            VStack(spacing: 0) {
                // Timeline entries are presented as temporary note cards, but contain plain text.
                let saved = model.state.cards[card.id]
                QuickText(
                    text: card.body, kind: saved?.kind == .note ? .markdown : .text,
                    scale: model.preferences.textScale, note: card, noteLabel: saved == nil ? "续记" : nil)
                if card.kind == .quote, let excerpt = card.pdfExcerpt {
                    PDFExcerptBar(model: model, quote: card, excerpt: excerpt)
                }
            }
        case .link:
            LinkReader(model: model, card: card)
        }
    }
}

private struct QuickCopy: View {
    let image: ImageFile
    let paths: LibraryPaths
    @State private var picture: NSImage?
    @State private var failed = false
    var body: some View {
        ZStack {
            if let picture {
                QuickPicture(image: picture)
            } else if failed {
                Label("图片副本暂不可用", systemImage: "exclamationmark.triangle")
            } else {
                ProgressView().controlSize(.small)
            }
        }.task(id: image.hash) {
            picture = Thumbnails.shared.cached(image)
            let file = paths.url(image)
            let frame = await Task.detached(priority: .userInitiated) { Media.thumbnail(file, maxPixels: 5120) }.value
            guard !Task.isCancelled else { return }
            if let frame {
                picture = NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
            } else {
                failed = true
            }
        }
    }
}

struct LinkReader: View {
    @ObservedObject var model: Workspace
    let card: Card
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "link").font(.system(size: 36, weight: .medium)).frame(width: 80, height: 80).frosted(26)
                Text(card.title).font(.system(size: 27, weight: .semibold)).textSelection(.enabled)
                Text(card.body).font(.system(size: 16, design: .monospaced)).lineSpacing(5)
                    .textSelection(.enabled).foregroundStyle(Color(0xBBD8FF))
                if !card.comment.isEmpty { Text(card.comment).textSelection(.enabled) }
                Pill("在浏览器中打开", "arrow.up.right") { model.openItem(card) }
                Text("只保存网址，未自动访问此网页。").font(.system(size: 12)).foregroundStyle(.secondary)
            }.multilineTextAlignment(.center).frame(maxWidth: 600).padding(.horizontal, 36).padding(.vertical, 54)
                .frame(maxWidth: .infinity)
        }
    }
}
