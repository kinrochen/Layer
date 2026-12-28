import AppKit
import LayerCore
import WebKit

/// Only the host starts the system eyedropper. The palette receives one user-selected sRGB value.
@MainActor
final class PaletteSampler {
    private var session: (id: UUID, model: Workspace, hidBoard: Bool)?
    var isSampling: Bool { session != nil }

    func start(
        _ runtime: PluginRuntime,
        sample: @MainActor () async -> NSColor? = { await NSColorSampler().sample() }
    ) async {
        guard !isSampling, runtime.pluginID == "studio.chen.palette", runtime.canUseBundledAction,
              let model = runtime.model, let host = model.host, let board = host.board, board.isVisible,
              !model.enteringSheet, !model.outgoing, !host.suspended, !host.showingSettings,
              let web = runtime.web, web.window === board, let frame = runtime.child,
              let revision = model.state.pluginInstances[runtime.instance]?.revision else { return }

        let id = UUID()
        session = (id, model, false)
        model.enteringSheet = true
        host.edges?.update()
        defer { if session?.id == id { cancel() } }

        func current() -> Bool {
            session?.id == id && !Task.isCancelled && runtime.canUseBundledAction &&
                runtime.web === web && runtime.child === frame && web.window === board &&
                model.state.pluginInstances[runtime.instance]?.revision == revision
        }

        do {
            let target = try await web.callAsyncJavaScript(
                Self.field, arguments: ["target": "", "hex": ""], in: frame, contentWorld: .page)
            guard current() else { return }
            guard let target = target as? String, !target.isEmpty else {
                model.inform("请先回到「我的配色」，选一个配色组或编辑单个颜色。")
                return
            }

            // Ordering out just this window keeps the live plugin and its uncommitted inputs intact.
            session?.hidBoard = true
            board.orderOut(nil)
            await Task.yield()
            guard current(), let color = await sample(), current() else { return }
            // Restore visibility before waking WebKit, which may have suspended an occluded page.
            restoreBoard()
            guard current() else { return }
            guard let rgb = color.usingColorSpace(.sRGB) else {
                model.inform("无法将该颜色转换为 sRGB。", error: true)
                return
            }
            let hex = "#" + [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
                String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded()))
            }.joined()
            let result = try await web.callAsyncJavaScript(
                Self.field, arguments: ["target": target, "hex": hex], in: frame, contentWorld: .page)
            if current(), result as? String != target { model.inform("色卡已切换，请重新吸色。") }
        } catch {
            if current() { model.inform("未能填入色值，请重试。", error: true) }
        }
    }

    func cancel() {
        guard let model = session?.model else { return }
        restoreBoard()
        session = nil
        model.enteringSheet = false
        model.host?.edges?.update()
    }

    private func restoreBoard() {
        guard let pending = session, pending.hidBoard else { return }
        session?.hidBoard = false
        guard pending.model.surface == .board, let host = pending.model.host, !host.suspended,
              let board = host.board, !board.isVisible else { return }
        if NSApp.isActive && !host.showingSettings {
            board.makeKeyAndOrderFront(nil)
        } else {
            board.orderBack(nil)
        }
    }

    // Preflight and delivery use the same check. Never put a sampled color in a group name.
    private static let field = """
        const $ = id => document.getElementById(id);
        const editing = !$('editor').hidden;
        const input = $(editing ? 'draft' : 'hex');
        if (($('palette').dataset.screen ?? 'mine') !== 'mine' || input.disabled ||
            (editing ? $('adjust').hidden : $('tools').hidden)) return '';
        const key = input.id + '/' + $('groups').value;
        if (!hex) return key;
        if (target !== key) return '';
        input.value = !editing && input.value.trim() ? input.value + ' ' + hex : hex;
        $(editing ? 'adjust' : 'picker').value = hex;
        input.dispatchEvent(new Event('input', {bubbles: true}));
        input.scrollTop = input.scrollHeight;
        input.scrollLeft = input.scrollWidth;
        return key;
        """
}
