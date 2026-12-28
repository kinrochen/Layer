import AppKit
import LayerCore
import SwiftUI
import WebKit

private struct ToolChrome: View {
    let title: String
    let linked: Bool
    let selected: Bool
    let zoom: Double
    let miniature: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 19 * zoom, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 7 * zoom) {
                Image(systemName: linked ? "link" : "puzzlepiece.extension")
                    .font(.system(size: 13 * zoom, weight: .medium)).foregroundStyle(Ink.secondary)
                Text(title).font(.system(size: 13 * zoom, weight: .semibold)).foregroundStyle(Ink.primary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 14 * zoom).padding(.trailing, 40 * zoom)
            .frame(height: PluginPlacement.titleHeight * zoom)
            if miniature {
                Spacer(minLength: 0)
                Image(systemName: "puzzlepiece.extension").font(.system(size: 31 * zoom)).foregroundStyle(Ink.secondary)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { FrostedPanel(radius: 19 * zoom, inWorkspace: true) }
            .overlay(shape.strokeBorder(selected ? Ink.accent : .clear, lineWidth: 1.6))
    }
}

final class PluginTile: NSView {
    weak var canvas: CanvasView?
    private(set) var placement: PluginPlacement
    private(set) var runtime: PluginRuntime?
    var model: Workspace? { canvas?.model }
    private let chrome: NSHostingView<ToolChrome>
    private let menuButton = NSButton()
    private let toolButton = NSButton()
    private let grip = NSImageView()
    private let fallback = NSButton()
    private var selected = false
    private var linked = false
    private var zoom = 1.0
    private var miniature = false
    private var title = ""
    private var hover = false
    private(set) var failure: String?
    private var track: NSTrackingArea?
    private var drag: (origin: CGPoint, before: Placement, resize: Bool)?
    private(set) var temporary: Placement?
    private var clippedAreas = [CGRect]()
    private var atFront = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(_ p: PluginPlacement, canvas: CanvasView) {
        self.placement = p
        self.canvas = canvas
        chrome = NSHostingView(rootView: ToolChrome(title: "", linked: false, selected: false, zoom: 1, miniature: false))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 15
        layer?.shadowOffset = CGSize(width: 0, height: -5)
        layer?.shadowOpacity = 0.18
        chrome.sizingOptions = []
        chrome.setAccessibilityElement(false)
        addSubview(chrome)
        menuButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "插件选项")
        menuButton.isBordered = false
        menuButton.bezelStyle = .circular
        menuButton.target = self
        menuButton.action = #selector(options)
        menuButton.toolTip = "复用、移动或移除插件"
        menuButton.setAccessibilityLabel("插件选项")
        addSubview(menuButton)
        toolButton.isBordered = false
        toolButton.contentTintColor = .controlAccentColor
        toolButton.imagePosition = .imageLeading
        toolButton.imageScaling = .scaleProportionallyDown
        toolButton.target = self
        toolButton.action = #selector(useTool)
        toolButton.isHidden = true
        addSubview(toolButton)
        grip.image = NSImage(systemSymbolName: "arrow.down.right", accessibilityDescription: "调整大小")
        grip.contentTintColor = .secondaryLabelColor
        grip.toolTip = "拖动调整尺寸"
        addSubview(grip)
        fallback.isBordered = false
        fallback.target = self
        fallback.action = #selector(resolve)
        fallback.font = .systemFont(ofSize: 13, weight: .medium)
        fallback.contentTintColor = .controlAccentColor
        fallback.isHidden = true
        addSubview(fallback)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func render(_ p: PluginPlacement, camera: Camera, focused: Bool, occlusion: [CGRect], elevated: Bool) {
        guard let model, let instance = model.state.pluginInstances[p.instanceID] else { return }
        if placement.instanceID != p.instanceID || placement.folderID != p.folderID { stop(); failure = nil }
        placement = p
        let rect = camera.project((temporary ?? p.position).rect)
        if frame != rect { frame = rect }
        let small = camera.zoom < 0.55 || rect.width < 110 || rect.height < 52
        let name = model.pluginTitle(p)
        let others = model.state.uses(of: p.instanceID).filter { $0.id != p.id }.compactMap { model.state.folder($0.folderID)?.name }
        let shared = !others.isEmpty
        toolTip = shared ? "与「" + others.joined(separator: "」「") + "」同步" : nil
        if zoom != camera.zoom || selected != focused || linked != shared || title != name || miniature != small {
            zoom = camera.zoom
            selected = focused
            linked = shared
            title = name
            miniature = small
            chrome.rootView = ToolChrome(title: title, linked: linked, selected: focused, zoom: zoom, miniature: miniature)
            setAccessibilityLabel(name + (shared ? "，同步使用" : ""))
        }
        atFront = elevated
        if clippedAreas != occlusion || !occlusion.isEmpty {
            clippedAreas = occlusion
            if occlusion.isEmpty {
                layer?.mask = nil
            } else {
                var shape = CGPath(rect: bounds.insetBy(dx: -24, dy: -24), transform: nil)
                for r in occlusion {
                    let radius = min(16 * zoom, min(r.width, r.height) / 2)
                    shape = shape.subtracting(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
                }
                let mask = CAShapeLayer()
                mask.frame = bounds
                mask.path = shape
                layer?.mask = mask
            }
        }
        let tool = model.installedPlugins[instance.pluginID]
        if runtime != nil && runtime?.installation != tool?.installation { stop(); failure = nil }
        var prompt: String?
        if miniature || model.current.archived {
            if !miniature { prompt = "已归档 · 暂停运行" }
        } else if model.floatingPrompter?.runtime.instance == p.instanceID {
            prompt = "提词器已置顶 · 显示悬浮窗"
        } else if let tool {
            if !tool.enabled { prompt = "已停用 · 启用" }
            else if model.pluginGrants[tool.id] != tool.installation { prompt = "允许使用数据…" }
            else if let failure { prompt = failure + " · 重试" }
            else if runtime == nil {
                let run = PluginRuntime(p, tool: tool, model: model)
                runtime = run
                run.onFailure = { [weak self] message in
                    self?.failure = message
                    self?.runtime = nil
                    self?.canvas?.needsDisplay = true
                }
                run.onReady = { [weak self] in self?.canvas?.needsDisplay = true }
                let web = run.start(tool.package)
                web.wantsLayer = true
                web.layer?.masksToBounds = true
                addSubview(web, positioned: .above, relativeTo: chrome)
            } else { runtime?.update(instance) }
        } else { prompt = "缺少插件 · 安装…" }
        if miniature || prompt != nil { stop() }
        fallback.isHidden = prompt == nil
        fallback.title = prompt ?? ""
        fallback.isEnabled = !model.current.archived
        let floating = model.floatingPrompter?.runtime.instance == p.instanceID
        if runtime?.canUseBundledAction == true, instance.pluginID == "studio.chen.palette" {
            configureTool("吸色", symbol: "eyedropper", help: "从屏幕吸色，按 Esc 取消")
        } else if !miniature, !model.current.archived, floating || runtime?.canUseBundledAction == true,
                  instance.pluginID == "studio.chen.teleprompter" {
            configureTool(floating ? "收回" : "置顶", symbol: floating ? "pin.slash" : "pin",
                          help: floating ? "暂停并收回提词器" : "悬浮置顶，切换应用后继续提词")
        } else {
            toolButton.isHidden = true
        }
        layoutContents()
    }
    private func configureTool(_ title: String, symbol: String, help: String) {
        toolButton.isHidden = false
        if toolButton.title != title {
            toolButton.title = title
            toolButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            toolButton.toolTip = help
            toolButton.setAccessibilityLabel(help)
        }
    }
    private func layoutContents() {
        chrome.frame = bounds
        let h = PluginPlacement.titleHeight * zoom
        let content = CGRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        let r = 19 * zoom
        layer?.cornerRadius = r
        layer?.cornerCurve = .continuous
        layer?.borderWidth = selected ? 1.6 : 0
        layer?.borderColor = NSColor(Ink.accent).cgColor
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        if let web = runtime?.web {
            if web.pageZoom != zoom { web.pageZoom = zoom }
            web.layer?.cornerRadius = r
            web.layer?.cornerCurve = .continuous
            web.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            if web.frame != content { web.frame = content }
        }
        fallback.frame = content
        menuButton.frame = CGRect(x: bounds.width - h, y: 0, width: h, height: h)
        if !toolButton.isHidden {
            toolButton.font = .systemFont(ofSize: 12 * zoom, weight: .medium)
            toolButton.frame = CGRect(x: bounds.width - h - 64 * zoom, y: 0, width: 64 * zoom, height: h)
        }
        grip.frame = CGRect(x: bounds.width - 21, y: bounds.height - 21, width: 15, height: 15)
        menuButton.isHidden = miniature || (!hover && !selected)
        grip.isHidden = miniature || !selected || atFront
    }

    func stop() {
        runtime?.stop()
        runtime = nil
    }
    @objc private func resolve() {
        guard let model, let instance = model.state.pluginInstances[placement.instanceID] else { return }
        if let floating = model.floatingPrompter, floating.runtime.instance == placement.instanceID {
            floating.show()
            return
        }
        guard let tool = model.installedPlugins[instance.pluginID] else { model.installLocalPlugin(); return }
        if !tool.enabled { model.setPluginEnabled(tool, true) }
        else if model.pluginGrants[tool.id] != tool.installation { _ = model.authorizePlugin(tool) }
        else { failure = nil; canvas?.needsDisplay = true }
    }
    @objc func useTool() {
        guard let model, !model.enteringSheet, !model.current.archived else { return }
        if let floating = model.floatingPrompter, floating.runtime.instance == placement.instanceID {
            floating.requestClose()
            return
        }
        guard let runtime, runtime.canUseBundledAction else { return }
        if runtime.pluginID == "studio.chen.palette", let host = model.host {
            Task { await host.paletteSampler.start(runtime) }
            return
        }
        guard runtime.pluginID == "studio.chen.teleprompter" else { return }
        if let floating = model.floatingPrompter {
            floating.show()
            model.inform("已有提词器置顶，请先收回当前悬浮窗")
            return
        }
        guard let floating = FloatingPrompter(runtime: runtime, onClose: { [weak model] closed in
            guard let model, model.floatingPrompter === closed else { return }
            model.floatingPrompter = nil
            model.canvas?.needsDisplay = true
        }) else { return }
        // Hand off the live view before the next canvas render can dispose of this tile.
        self.runtime = nil
        model.floatingPrompter = floating
        floating.show()
        canvas?.needsDisplay = true
    }
    @objc private func options() {
        canvas?.focusPlugin(placement.id)
        model?.placementMenu(placement.id).popUp(positioning: nil, at: NSPoint(x: bounds.maxX - 28, y: 32 * zoom), in: self)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let track { removeTrackingArea(track) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        track = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true; layoutContents() }
    override func mouseExited(with event: NSEvent) { hover = false; layoutContents() }
    private func resizing(at point: CGPoint) -> Bool {
        !grip.isHidden && grip.frame.insetBy(dx: -6, dy: -6).contains(point)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        if clippedAreas.contains(where: { $0.contains(local) }) { return nil }
        if resizing(at: local) || miniature { return self }
        let hit = super.hitTest(point)
        if hit == chrome || hit?.isDescendant(of: chrome) == true { return self }
        return hit
    }
    override func rightMouseDown(with event: NSEvent) { options() }
    override func mouseDown(with event: NSEvent) {
        guard let canvas, let model else { return }
        canvas.focusPlugin(placement.id)
        if event.modifierFlags.contains(.control) { options(); return }
        if event.clickCount > 1 || miniature { canvas.togglePluginZoom(); return }
        if atFront { return }
        let point = convert(event.locationInWindow, from: nil)
        let resize = resizing(at: point)
        guard resize || point.y <= PluginPlacement.titleHeight * zoom else { return }
        drag = (model.camera.unproject(canvas.convert(event.locationInWindow, from: nil)), placement.position, resize)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag, let canvas, let model else { return }
        let point = model.camera.unproject(canvas.convert(event.locationInWindow, from: nil))
        let delta = CGPoint(x: point.x - drag.origin.x, y: point.y - drag.origin.y)
        var next = drag.before
        if drag.resize {
            let manifest = model.state.pluginInstances[placement.instanceID].flatMap { model.installedPlugins[$0.pluginID]?.manifest }
            next.width = min(720, max(Double(manifest?.minWidth ?? 160), next.width + delta.x))
            next.height = min(2000 + PluginPlacement.titleHeight,
                              max(Double(manifest?.minHeight ?? 40) + PluginPlacement.titleHeight, next.height + delta.y))
        } else {
            next = next.offset(delta.x, delta.y)
            NSCursor.closedHand.set()
        }
        temporary = next
        canvas.needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let value = temporary, let model else { drag = nil; return }
        cancelDrag()
        model.modify { try model.library.positionPlugin(placement.id, in: placement.folderID, at: value) }
    }
    func cancelDrag() {
        drag = nil
        temporary = nil
        NSCursor.arrow.set()
        canvas?.needsDisplay = true
    }
}
