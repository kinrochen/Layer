import AppKit
import LayerCore
import SwiftUI

/// The plus inside Layer's details only adds individual destinations.
struct PastePermissionSteps: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ClipboardPasteEvents.settingsPath).layerText(13, .semibold)
            if #available(macOS 27.3, *) {
                step(1, "在主列表点「＋」，添加当前的 Layer.app。")
                step(2, "选「覆盖系统保护」并确认，无需逐个添加应用。")
                Text("看到「无项目」？点「完成」回到主列表，移除受限的 Layer 条目后再重新添加。")
                    .layerText(12, .regular, Ink.secondary)
                Label("此授权允许控制整台 Mac 和所有 App，范围超出粘贴。", systemImage: "exclamationmark.shield")
                    .layerText(12, .medium, Ink.warning)
            } else {
                Text("允许 Layer 发送 ⌘V。列表里找不到 Layer 时，点「＋」添加当前的 Layer.app。")
                    .layerText(13, .regular, Ink.secondary)
            }
        }
        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ number: Int, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "\(number).circle.fill").foregroundStyle(Ink.accent)
            Text(detail)
        }.layerText(13, .regular)
    }
}

struct RestartLayerButton: View {
    @ObservedObject var controller: ClipboardController
    var body: some View {
        Pill(controller.restarting ? "正在重启…" : "重启 Layer", "arrow.clockwise", style: .accent, height: 32) {
            controller.restartForPaste()
        }.disabled(controller.restarting)
    }
}

struct PastePermissionDetail: View {
    @ObservedObject var controller: ClipboardController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch controller.pasteStatus {
            case .checking:
                Text("正在确认 Layer 能否发送 ⌘V…")
            case .restartSuggested:
                Text("已检测到系统授权，Layer 仍无法发送 ⌘V。重启后将自动复检，剪贴板历史和置顶记录都会保留。")
            case .unavailableAfterRestart:
                Text("重启后仍无法发送 ⌘V。请确认系统设置中授权的是当前这份 Layer.app。")
                    .foregroundStyle(Ink.warning)
                Text(ClipboardPasteEvents.settingsPath)
            case .needsPermission:
                PastePermissionSteps()
                HStack {
                    Text("已授权但粘贴仍不可用？")
                    Button("重启 Layer 后复检") { controller.restartForPaste() }
                        .buttonStyle(.plain).foregroundStyle(Ink.accent).disabled(controller.restarting)
                }
            case .ready, .unknown:
                EmptyView()
            }
        }.layerText(13, .regular, Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ClipboardHistoryView: View {
    @ObservedObject var controller: ClipboardController
    @ObservedObject var history: ClipboardHistory
    @FocusState private var searching: Bool
    @State private var hover: UUID?

    var body: some View {
        let entries = controller.results
        let current = controller.selected(in: entries)
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.accent)
                Text("剪贴板历史").layerText(16, .semibold)
                if history.isRecording {
                    Text("\(history.entries.count) / 50").monospacedDigit().layerText(12, .regular, Ink.secondary)
                        .padding(.leading, 4)
                }
                Spacer()
                if history.canClear, !controller.confirmingClear, !controller.showingPasteHelp {
                    ToolButton("trash", "清空历史", side: 28, point: 14) { controller.confirmingClear = true }
                }
                ToolButton("gearshape", "剪贴板设置", side: 28, point: 15) { controller.settings() }
                ToolButton("xmark", "关闭  Esc", side: 28, point: 13) { controller.dismiss() }
            }.padding(.leading, 19).padding(.trailing, 12).padding(.vertical, 12)
            if let issue = history.archiveIssue {
                HStack {
                    Text(issue).layerText(13, .medium, Ink.warning)
                    Spacer()
                    Pill("重试", height: 28) { history.retryArchive() }
                }.padding(.horizontal, 18).padding(.bottom, 10)
            } else if let issue = controller.problem ?? history.issue {
                Text(issue).layerText(13, .medium, Ink.warning).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 10)
            }
            if controller.showingPasteHelp {
                pasteHelp
            } else if controller.confirmingClear {
                empty("trash", "清空全部历史？", "置顶记录也会清除。系统剪贴板和暂存区会保留。") {
                    HStack {
                        Pill("取消") { controller.confirmingClear = false }
                        Pill("清空历史", style: .accent) { controller.clear() }
                    }
                }
            } else if history.isRestoring {
                Spacer()
                ProgressView("正在恢复剪贴板历史…")
                Spacer()
            } else if !history.isRecording {
                empty("doc.on.clipboard", history.canClear ? "剪贴板历史已暂停" : "从下一次复制开始",
                      "最近 50 条记录在本机加密保存。\n关闭期间不记录新内容，重新开启后可查看已有记录。") {
                    Pill("开启剪贴板历史", style: .accent) { controller.enable() }
                }
            } else {
                search
                if history.entries.isEmpty, history.archiveIssue != nil {
                    empty("lock", "历史暂不可用", "重新读取前，已保存的记录会原样保留。") { EmptyView() }
                } else if history.entries.isEmpty {
                    empty("square.on.square", "还没有复制记录", "在其他应用复制文字、链接、图片或文件后，\n按快捷键回来查看。") { EmptyView() }
                } else if entries.isEmpty {
                    empty("magnifyingglass", "没有找到匹配的记录", "换个关键词，或清除搜索查看全部。") {
                        Pill("清除搜索") { controller.query = ""; searching = true }
                    }
                } else {
                    list(entries, current: current?.id)
                    if let image = current?.thumbnail {
                        Divider()
                        Image(nsImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .padding(.vertical, 8).padding(.horizontal, 16)
                            .frame(maxWidth: .infinity)
                            .frame(height: min(150, (controller.panel?.contentLayoutRect.height ?? 464) * 0.31))
                            .background(Color.black.opacity(0.09))
                            .accessibilityLabel("所选图片预览")
                    }
                }
                Divider()
                footer.disabled(current == nil)
            }
        }
        .foregroundStyle(Ink.primary)
        .background(ShellBackground(radius: 20))
        .onChange(of: controller.panel != nil) { _, visible in
            searching = visible && history.isRecording
            hover = nil
        }
    }

    private var pasteHelp: some View {
        VStack(spacing: 14) {
            ScrollView {
                VStack(spacing: 12) {
                    LayerMark(size: 40)
                    Text(controller.pasteStatus == .needsPermission ? "一次授权，跨应用粘贴" : "跨应用粘贴")
                        .layerText(18, .semibold)
                    Text("所选内容已复制。也可以关闭小窗，按 ⌘V 手动粘贴。")
                        .layerText(13, .regular, Ink.secondary)
                    PastePermissionDetail(controller: controller)
                        .padding(15).background(Ink.tool, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 10) {
                Pill("先手动粘贴  ↵") { controller.dismiss() }
                if controller.pasteStatus == .restartSuggested {
                    RestartLayerButton(controller: controller)
                } else if controller.pasteStatus != .checking {
                    Pill("打开系统设置", "arrow.up.forward.square", style: .accent) { controller.openPasteSettings() }
                }
            }
        }.padding(.horizontal, 22).padding(.bottom, 20)
    }

    private var search: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.secondary)
            TextField("搜索内容、网址或文件名", text: $controller.query)
                .textFieldStyle(.plain).font(.system(size: 14)).focused($searching)
                .onAppear { searching = controller.panel != nil }
            if !controller.query.isEmpty {
                ToolButton("xmark.circle.fill", "清除搜索", side: 24) { controller.query = ""; searching = true }
            }
        }
        .padding(.horizontal, 11).frame(height: 36)
        .background(Ink.tool, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(searching ? Ink.accent.opacity(0.44) : Ink.line))
        .padding(.horizontal, 14).padding(.bottom, 8)
    }

    private func list(_ entries: [ClipboardEntry], current: UUID?) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                        row(item, index: index, selected: item.id == current).id(item.id)
                    }
                }.padding(.horizontal, 10).padding(.vertical, 2)
            }
            .onChange(of: current) { _, id in
                if let id { reader.scrollTo(id) }
            }
            .onChange(of: entries.firstIndex { $0.id == current }) { _, index in
                if let index, let current { reader.scrollTo(current, anchor: index == 0 ? .top : nil) }
            }
            .onChange(of: controller.panel != nil) { _, visible in
                if visible, let current { reader.scrollTo(current, anchor: current == entries.first?.id ? .top : nil) }
            }
        }
    }

    private func row(_ item: ClipboardEntry, index: Int, selected: Bool) -> some View {
        HStack(spacing: 4) {
            Button {
                controller.restoreSelection(item, paste: true)
            } label: {
                HStack(spacing: 11) {
                    if let image = item.thumbnail {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 44, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        Image(systemName: item.symbol).font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Ink.accent).frame(width: 36, height: 36)
                            .background(Ink.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).layerText(14, .medium).lineLimit(1)
                            .truncationMode(item.thumbnail == nil ? .tail : .middle)
                        HStack(spacing: 6) {
                            Text(item.subtitle).lineLimit(1)
                            Text("·")
                            Text(item.date, style: .time).fixedSize()
                        }.font(.system(size: 12)).foregroundStyle(Ink.secondary)
                    }
                    Spacer(minLength: 0)
                    if controller.numberHint(index + 1) {
                        Text("⌘\(index + 1)").monospacedDigit().layerText(12, .medium, Ink.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).help("单击粘贴到原应用")
                .accessibilityHint("粘贴这条记录到原应用")
            ToolButton(item.isPinned ? "pin.fill" : "pin", item.isPinned ? "取消置顶  ⌘P" : "置顶  ⌘P", side: 26, point: 14) {
                controller.togglePin(item)
            }
            .foregroundStyle(item.isPinned ? Ink.accent : Ink.secondary)
            ToolButton("tray.and.arrow.down", "放入暂存区", side: 28, point: 15) { controller.saveToInbox(item) }
            if hover == item.id || selected {
                ToolButton("xmark", "删除这条记录", side: 24, point: 11) { controller.remove(item) }
            } else {
                Color.clear.frame(width: 24)
            }
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: 58)
        .background(selected ? Ink.selected : hover == item.id ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 11))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { hover = item.id } else if hover == item.id { hover = nil }
        }
    }

    private var footer: some View {
        HStack(spacing: 9) {
            ViewThatFits(in: .horizontal) {
                if let shortcut = controller.shortcut {
                    Text("\(shortcut.combination)  下一条").fixedSize()
                }
                Text("↑ ↓  选择")
            }.layerText(12, .regular, Ink.secondary)
            Spacer()
            Pill("放入暂存区  ⌘↵", "tray.and.arrow.down", height: 30) { controller.saveToInbox() }
            Pill("仅复制", height: 30) { controller.restoreSelection() }
            Pill("粘贴  ↵", style: .accent, height: 30) { controller.restoreSelection(paste: true) }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private func empty<Actions: View>(_ icon: String, _ title: String, _ detail: String,
                                     @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(Ink.accent).padding(.bottom, 5)
            Text(title).layerText(16, .semibold)
            Text(detail).layerText(13, .regular, Ink.secondary).multilineTextAlignment(.center).lineSpacing(4)
            actions().padding(.top, 7)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 24)
    }
}
