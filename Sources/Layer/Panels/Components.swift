import AppKit
import LayerCore
import SwiftUI

struct ScrollMemory: NSViewRepresentable {
    let model: Workspace
    var search = false
    var token: Int = 0
    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.model = model
        v.search = search
        return v
    }
    func updateNSView(_ view: Probe, context: Context) {
        if view.token != token {
            view.token = token
            DispatchQueue.main.async { [weak view] in view?.attach(restore: true) }
        }
    }
    final class Probe: NSView {
        var token = -1
        weak var model: Workspace?
        var search = false
        weak var scroll: NSScrollView?
        var observer: NSObjectProtocol?
        private var restoring = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { DispatchQueue.main.async { [weak self] in self?.attach(restore: true) } }
        }
        func attach(restore: Bool) {
            guard let model, let scrollView = enclosingScrollView, window != nil else { return }
            if scroll !== scrollView {
                if let observer { NotificationCenter.default.removeObserver(observer) }
                scroll = scrollView
                if search { model.searchScroll = scrollView } else { model.trayScroll = scrollView }
                scrollView.contentView.postsBoundsChangedNotifications = true
                observer = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.remember() }
                }
            }
            if restore {
                if !search && model.jump != nil { return }
                let offset = search ? model.search.position : model.scrollY
                restoring = true
                let y = min(
                    offset, max(0, (scrollView.documentView?.frame.height ?? 0) - scrollView.contentView.bounds.height))
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
                scrollView.reflectScrolledClipView(scrollView.contentView)
                restoring = false
            }
        }
        func remember() {
            guard let model, let scroll, !restoring, window?.isVisible == true else { return }
            let p = max(0, scroll.contentView.bounds.minY)
            if search && model.page == .search {
                if abs(model.search.position - p) > 0.1 { model.search.position = p }
            } else if !search && model.surface == .tray && model.page == nil {
                if abs(model.scrollY - p) > 0.1 {
                    model.scrollY = p
                    model.saveSoon()
                }
            }
        }
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}

struct HeroFrame: NSViewRepresentable {
    let id: UUID
    let model: Workspace
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ v: Anchor, context: Context) {
        v.id = id
        v.host = model.host
        v.host?.anchors.setObject(v, forKey: id as NSUUID)
    }
    final class Anchor: NSView {
        var id: UUID?
        weak var host: AppDelegate?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let id, window != nil { host?.anchors.setObject(self, forKey: id as NSUUID) }
        }
    }
}

struct NoticeBar: View {
    @ObservedObject var model: Workspace
    let notice: Notice
    @FocusState private var focused: Bool
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: notice.error ? "exclamationmark.triangle" : "checkmark")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(notice.error ? Ink.warning : Ink.success)
            Text(notice.text).layerText(13, .medium, notice.error ? Ink.warning : Ink.primary)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if notice.action != nil {
                Button(notice.actionLabel) { model.act(notice) }
                    .buttonStyle(.plain).layerText(13, .semibold, Ink.accent)
                    .frame(minWidth: 32, minHeight: 30).focused($focused)
            }
            ToolButton("xmark", "关闭提示", side: 28, point: 11) { model.clearNotice() }
        }
        .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 5).paper(radius: 12)
        .onHover {
            hovering = $0
            model.pauseNotice($0 || focused)
        }
        .onChange(of: focused) { _, value in model.pauseNotice(value || hovering) }
        .onChange(of: notice.id) { _, _ in if focused || hovering { model.pauseNotice(true) } }
    }
}

struct RecognitionBar: View {
    @ObservedObject var model: Workspace
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(model.recognition ?? "识别图片文字").layerText(13, .medium)
            Spacer()
            Pill("取消", style: .quiet, height: 28) { model.cancelRecognition() }
        }.padding(.horizontal, 12).padding(.vertical, 6).paper(radius: 12)
    }
}

struct SavingBar: View {
    @ObservedObject var model: Workspace
    var body: some View {
        HStack(spacing: 10) {
            if !model.showImportProgress {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(Ink.accent)
                Text(model.importing > 1 ? "正在放入 \(model.importing) 项" : "正在放入…").layerText(13, .medium)
            } else if model.importing > 1 {
                Text("正在保存 \(min(model.importDone, model.importing))/\(model.importing)").layerText(13, .medium)
                ProgressView(value: Double(min(model.importDone, model.importing)), total: Double(model.importing)).frame(
                    maxWidth: 180)
            } else {
                ProgressView().controlSize(.small)
                Text("正在保存…").layerText(13, .medium)
            }
            Spacer(minLength: 0)
            Pill("取消", style: .quiet, height: 28) { model.importTask?.cancel() }
        }.padding(.horizontal, 12).padding(.vertical, 6).paper(radius: 12)
    }
}

struct DropPlate: View {
    let name: String
    let description: String
    let invalid: Bool
    var edge = false
    var body: some View {
        let color = invalid ? Ink.warning : Ink.accent
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Ink.shell)
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(color.opacity(0.54), lineWidth: 1)
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(color, style: StrokeStyle(lineWidth: 1.6, dash: invalid ? [] : [6, 4])).padding(8)
            VStack(spacing: 10) {
                Image(systemName: invalid ? "nosign" : "tray.and.arrow.down")
                    .font(.system(size: 29, weight: .medium)).foregroundStyle(color)
                    .overlay(alignment: .bottomTrailing) {
                        if !invalid {
                            Image(systemName: "plus.circle.fill").font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Ink.success).background(Ink.shell, in: Circle()).offset(x: 7, y: 4)
                        }
                    }
                Text(invalid ? "无法放入" : "放入" + name)
                    .layerText(17, .semibold, color).multilineTextAlignment(.center)
                    .lineLimit(edge ? 3 : 8).minimumScaleFactor(0.73).help(name)
                Text(description).layerText(13, .regular, Ink.secondary).multilineTextAlignment(.center)
            }.padding(18)
        }.allowsHitTesting(false)
    }
}

struct AddMenu: View {
    @ObservedObject var model: Workspace
    var onBoard = false
    @State private var hover = false
    var body: some View {
        Menu {
            Button("粘贴") { model.accept(.general) }
                .keyboardShortcut("v")
            Button("添加文件…") { model.addFiles() }.keyboardShortcut("o")
            Menu("插件") { PluginMenuItems(model: model) }
            Button("新建便笺…") { model.startEdit(.addNote) }.keyboardShortcut("n")
            if !model.current.isInbox { Button("追加续记…") { model.startEdit(.addEntry) } }
            Divider()
            Button("新建工作夹…") { model.folderForm(.new) }
            Button("存为工作夹…") { model.folderForm(.save) }.disabled(model.items.isEmpty)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                Text("添加").font(.system(size: onBoard ? 14 : 13, weight: .medium))
            }
            .foregroundStyle(onBoard ? Ink.primary : Ink.accent).padding(.horizontal, onBoard ? 14 : 5)
            .frame(height: onBoard ? 36 : 28)
            .background(hover ? Ink.selected : (onBoard ? Ink.weak : .clear), in: Capsule())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().onHover { hover = $0 }.help("添加文件、便笺或粘贴内容")
    }
}

struct TitleSwitch: View {
    @ObservedObject var model: Workspace
    var onBoard = false
    var body: some View {
        Button {
            model.push(.folders)
        } label: {
            HStack(spacing: 7) {
                if !onBoard {
                    if !model.current.isInbox, let file = model.state.cover(model.currentID)?.image {
                        Photo(file: file, paths: model.paths).frame(width: 28, height: 23).clipShape(
                            RoundedRectangle(cornerRadius: 5))
                    } else {
                        LayerMark(size: 24)
                    }
                }
                Text(model.current.name).layerText(17, .semibold).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
            }.padding(.horizontal, 3).frame(height: 34)
        }
        .buttonStyle(ButtonInk())
        .accessibilityLabel("\(model.current.name)，切换或管理工作夹").help(model.current.name + " · 切换工作夹")
    }
}

struct BlankSlate: View {
    @ObservedObject var model: Workspace
    @State private var hover = false
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                FolderObject(example: true, open: hover, symbol: "arrow.down")
                    .frame(width: 129, height: 110)
                    .padding(.bottom, 18)
                    .accessibilityHidden(true)
                Text(model.current.isInbox ? "把资料拖到这里" : "放入第一份资料")
                    .layerText(18 * min(1.3, model.preferences.textScale), .semibold)
                    .multilineTextAlignment(.center)
                HStack(spacing: 6) {
                    Text("也可以按")
                    Text("⌘ V").font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Ink.paper.opacity(0.44), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.line, lineWidth: 0.75))
                    Text("粘贴")
                }.layerText(13, .regular, Ink.secondary).padding(.top, 7)
            }
            .frame(maxWidth: .infinity)
            .overlay(TrayMoveZone(model: model).accessibilityHidden(true))
            .onHover { hover = $0 }
            HStack(spacing: 10) {
                TrayButton(name: "添加文件", symbol: "plus", prominent: true) { model.addFiles() }
                    .help("从 Finder 选择文件  ⌘O")
                TrayButton(name: "写便笺", symbol: "square.and.pencil") { model.startEdit(.addNote) }
                    .help("新建便笺  ⌘N")
            }.padding(.top, 20)
        }.padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity)
    }
}

struct SimpleEmpty: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 29, weight: .light)).foregroundStyle(Ink.secondary).padding(
                .bottom, 4)
            Text(title).layerText(16, .semibold)
            Text(detail).layerText(13, .regular, Ink.secondary).lineSpacing(3)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(24)
    }
}
