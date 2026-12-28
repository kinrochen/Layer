import AppKit
import LayerCore
import SwiftUI

struct PluginAddMenu: View {
    @ObservedObject var model: Workspace
    var welcome = false
    @State private var hover = false

    var body: some View {
        Menu {
            Button("添加文件…") { model.addFiles() }.keyboardShortcut("o")
            Menu("插件") { PluginMenuItems(model: model) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: welcome ? 14 : 18, weight: .medium))
                if welcome {
                    Text("添加").font(.system(size: 14, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
            }
            .padding(.horizontal, welcome ? 16 : 0).frame(width: welcome ? nil : 38, height: 38)
            .foregroundStyle(welcome ? Color(0x182635) : .white)
            .background(.white.opacity(welcome ? (hover ? 1 : 0.94) : (hover ? 0.14 : 0)), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("添加文件或插件").accessibilityLabel("添加文件或插件").onHover { hover = $0 }
    }
}

struct PluginMenuItems: View {
    @ObservedObject var model: Workspace
    var body: some View {
        ForEach(model.pluginList.filter(\.enabled)) { tool in
            Button(tool.manifest.name) { model.addPlugin(tool.id) }
        }
        ForEach(model.availablePlugins) { tool in
            Button(tool.installTitle) { model.reviewPlugin(tool.url, bundled: true, add: true) }
        }
        Divider()
        Button("插件库…") { model.host?.showSettings(tab: 3) }
        Button("安装本地插件…") { model.installLocalPlugin() }
    }
}

@MainActor
enum PluginDevelopmentGuide {
    static func copy(to board: NSPasteboard = .general) throws {
        guard let url = Bundle.main.url(forResource: "LayerPluginGuide", withExtension: "md"),
              let guide = try? String(contentsOf: url, encoding: .utf8),
              guide.contains("apiVersion"), guide.contains("unmount") else {
            throw LayerError("应用内的开发规范缺失或损坏，请重新安装 Layer。")
        }
        try Exchange.copyString(guide, to: board)
    }
}

struct PluginSettings: View {
    @ObservedObject var model: Workspace
    @State private var copyReceipt: UUID?

    private func copyGuide() {
        do {
            try PluginDevelopmentGuide.copy()
            copyReceipt = UUID()
        } catch {
            copyReceipt = nil
            model.host?.showProblem(error)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("插件库").layerText(17, .semibold)
                    Text("安装一次，可在任意空间添加。").layerText(13, .regular, Ink.secondary)
                }
                Spacer()
                Pill(copyReceipt == nil ? "复制开发规范" : "已复制", copyReceipt == nil ? "doc.on.doc" : "checkmark",
                     fill: true, height: 32, action: copyGuide)
                    .frame(width: 132)
                    .help("复制可直接发给 AI 的开发要求、接口和完整示例")
                    .accessibilityIdentifier("copy-plugin-guide")
                    .task(id: copyReceipt) {
                        guard let receipt = copyReceipt else { return }
                        try? await Task.sleep(nanoseconds: 2_200_000_000)
                        if !Task.isCancelled && copyReceipt == receipt { copyReceipt = nil }
                    }
                Pill("安装本地插件…", "plus", style: .accent, height: 32) { model.installLocalPlugin() }
            }.padding(.horizontal, 4)
            ForEach(model.availablePlugins) { tool in
                HStack(spacing: 13) {
                    icon(tool.symbol)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(tool.name).layerText(14, .semibold)
                        Text(tool.summary).layerText(12, .regular, Ink.secondary)
                    }
                    Spacer()
                    Pill("安装", height: 30) { model.reviewPlugin(tool.url, bundled: true) }
                }.padding(16).paper(radius: 18)
            }
            ForEach(model.pluginList) { tool in row(tool) }
            ForEach(model.damagedPlugins, id: \.self) { id in
                HStack {
                    Label(id + " 校验失败，已停止加载", systemImage: "exclamationmark.triangle")
                        .layerText(13, .medium, Ink.warning)
                    Spacer()
                    Pill("卸载…", height: 30) { model.uninstallPlugin(id) }
                }.padding(16).paper(radius: 18)
            }
            Label("插件只在本地运行。移除空间中的插件不会卸载程序。停用和卸载会影响所有资料库，已保存的数据会保留。",
                  systemImage: "lock").layerText(12, .regular, Ink.secondary).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
    }
    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(Ink.accent)
            .frame(width: 42, height: 42).background(Ink.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
    }
    private func row(_ tool: InstalledPlugin) -> some View {
        let approved = model.pluginGrants[tool.id] == tool.installation
        let places = model.places(for: tool.id)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                icon(BundledPlugin.symbol(for: tool.id)).overlay {
                    if tool.enabled && approved && model.surface == .board && model.page == nil {
                        PluginDragHandle(id: tool.id).help("拖到工作台指定位置")
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(tool.manifest.name).layerText(14, .semibold).lineLimit(1)
                    Text(tool.manifest.version + "  ·  " + (tool.enabled ? (approved ? "已启用" : "待授权") : "已停用"))
                        .layerText(12, .regular, Ink.secondary)
                }.help(tool.id + "\n" + String(tool.package.digest.prefix(16)))
                Spacer(minLength: 2)
                if let update = BundledPlugin.update(for: tool) {
                    Pill("更新至 \(update.version)…", height: 30) { model.reviewPlugin(update.url, bundled: true) }
                        .help("更新为 Layer 随附的「\(update.name)」，保留已有位置和内容")
                        .accessibilityIdentifier("update-" + tool.id)
                }
                if !tool.enabled {
                    Pill("启用", height: 30) { model.setPluginEnabled(tool, true) }
                } else if !approved {
                    Pill("授权…", height: 30) { _ = model.authorizePlugin(tool) }
                } else {
                    Pill("添加到当前空间", "plus", style: .accent, height: 30) { model.addPlugin(tool.id) }
                        .disabled(model.current.archived)
                }
                MenuGlyph("ellipsis", "管理" + tool.manifest.name) {
                    if tool.enabled { Button("停用") { model.setPluginEnabled(tool, false) } }
                    Button("卸载…", role: .destructive) { model.uninstallPlugin(tool.id) }
                }
            }
            if !places.isEmpty {
                Divider()
                DisclosureGroup("正在使用 · \(places.count) 处") {
                    ForEach(places) { p in
                        Button {
                            model.locatePlugin(p.id)
                        } label: {
                            HStack {
                                let f = model.state.folder(p.folderID)
                                Label(f?.name ?? "工作夹", systemImage: f?.archived == true ? "archivebox" : "folder")
                                if model.state.uses(of: p.instanceID).count > 1 {
                                    Image(systemName: "link").accessibilityLabel("同步使用")
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }.contentShape(Rectangle()).padding(.vertical, 5)
                        }.buttonStyle(.plain).foregroundStyle(Ink.accent)
                    }
                }.layerText(13, .regular, Ink.secondary)
            }
        }.padding(16).paper(radius: 18)
    }
}

/// Only in-process drags can add an installed plugin. File drops never install or launch code.
struct PluginDragHandle: NSViewRepresentable {
    let id: String
    static let type = NSPasteboard.PasteboardType("cn.chenstudio.Layer.installed-plugin")
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.id = id }

    final class Handle: NSView, NSDraggingSource {
        var id = ""
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            let paste = NSPasteboardItem()
            paste.setString(id, forType: PluginDragHandle.type)
            let item = NSDraggingItem(pasteboardWriter: paste)
            let image = NSImage(systemSymbolName: "puzzlepiece.extension.fill", accessibilityDescription: nil)
            item.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .copy : []
        }
    }
}
