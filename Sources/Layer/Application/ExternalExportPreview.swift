import AppKit
import ImageIO
import LayerCore
import SwiftUI

enum ExportChoice {
    case external(ExternalExport)
    case personal
}

private final class ExportPanel: NSPanel {
    private(set) var choice: ExportChoice?

    func finish(_ choice: ExportChoice?) {
        guard NSApp.modalWindow === self else { return }
        self.choice = choice
        NSApp.stopModal(withCode: choice == nil ? .cancel : .OK)
    }

    override func cancelOperation(_ sender: Any?) { finish(nil) }
    override func close() {
        finish(nil)
        super.close()
    }
}

extension AppDelegate {
    func chooseExport(_ draft: ExternalExport.Draft) -> ExportChoice? {
        guard !model.enteringSheet, !suspended else { return nil }
        model.enteringSheet = true
        edges?.update()
        NSApp.activate()
        let frame = (mainWindow?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 720)
        let width = min(730, frame.width - 40), height = min(680, frame.height - 76)
        let panel = ExportPanel(
            contentRect: NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
            model.enteringSheet = false
            edges?.update()
        }
        panel.title = "对外导出预览"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
        panel.contentMinSize = NSSize(width: min(540, width), height: min(380, height))
        let content = NSHostingView(rootView: ExportReview(draft: draft) { [weak panel] in panel?.finish($0) })
        content.sizingOptions = []
        panel.contentView = content
        guard NSApp.runModal(for: panel) == .OK, !suspended else { return nil }
        return panel.choice
    }
}

private struct ExportReview: View {
    @State var draft: ExternalExport.Draft
    let finish: (ExportChoice?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("\(ExternalExport.folderName) / \(ExternalExport.documentName)", systemImage: "folder")
                        .font(.headline)
                    Spacer()
                    Button("改为个人留存…") { finish(.personal) }
                        .help("另存包含工作夹名、全部来源、备注和缺失引用清单的个人副本")
                }
                Text("不含工作夹名和引用原件。要附上来源或备注，请在对应资料下勾选。")
                    .foregroundStyle(.secondary)
                Label("标题、正文、网址、文件名和图片都可能包含私人信息。图片会保留原有元数据。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(draft.preview.items) { item in
                        row(item)
                        if item.number < draft.preview.items.count { Divider() }
                    }
                }
                .padding(.horizontal, 22)
            }
            .background(Ink.paper)
            Divider()
            HStack {
                Text(draft.preview.summary).font(.callout).monospacedDigit()
                Spacer()
                Button("取消") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button("按预览导出…") { finish(.external(draft.preview)) }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
    }

    private func row(_ item: ExternalExport.Item) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("\(item.number) · \(item.kind.label)", systemImage: item.kind.symbol)
                .font(.callout).foregroundStyle(Ink.secondary)
            Text(verbatim: item.title).font(.headline).textSelection(.enabled)
            if let picture = item.picture {
                ExportPicture(picture: picture)
                Text(verbatim: picture.path).font(.callout.monospaced()).textSelection(.enabled)
            } else {
                Text(verbatim: item.content).lineSpacing(3).textSelection(.enabled)
            }
            if draft.has(.source, for: item.id) || draft.has(.comment, for: item.id) {
                HStack(spacing: 18) {
                    option("附上来源", .source, item)
                    option("附上备注", .comment, item)
                }
                .toggleStyle(.checkbox).padding(.top, 3)
            }
            if let source = item.fields[.source] {
                Text(verbatim: "来源 <\(source)>").textSelection(.enabled)
            }
            if let comment = item.fields[.comment] {
                Text(verbatim: "备注\n\n" + comment).lineSpacing(3).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 18)
    }

    @ViewBuilder private func option(_ label: String, _ field: ExternalExport.Field, _ item: ExternalExport.Item) -> some View {
        if draft.has(field, for: item.id) {
            Toggle(
                label,
                isOn: Binding(
                    get: { draft.isIncluded(field, for: item.id) },
                    set: { draft.setIncluded($0, field, for: item.id) }
                ))
            .accessibilityLabel("第 \(item.number) 项\(label)")
        }
    }
}

/// Avoid creating thumbnails on disk for a preview the user may cancel.
private struct ExportPicture: View {
    let picture: ExternalExport.Picture
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Ink.weak
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else if failed {
                Label("无法读取图片副本，请检查后再导出。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Ink.warning)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(height: 240)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: picture.image.hash) {
            let task = Task.detached(priority: .userInitiated) { [picture] () -> CGImage? in
                guard !Task.isCancelled, let data = try? picture.data(), !Task.isCancelled,
                    let source = CGImageSourceCreateWithData(data as CFData, nil)
                else { return nil }
                return Media.thumbnail(source, maxPixels: 1440)
            }
            let result = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
        .onDisappear { image = nil }
    }
}
