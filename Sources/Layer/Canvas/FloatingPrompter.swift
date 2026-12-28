import AppKit
import LayerCore
import WebKit

private final class PrompterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The canvas relinquishes the running view, so a switch of windows never starts a second reader.
@MainActor
final class FloatingPrompter: NSObject, NSWindowDelegate {
    let runtime: PluginRuntime
    let panel: NSPanel
    private let web: WKWebView
    private let onClose: (FloatingPrompter) -> Void
    private var saving = false
    private var closed = false

    init?(runtime: PluginRuntime, onClose: @escaping (FloatingPrompter) -> Void) {
        guard runtime.ready, let web = runtime.web,
              let manifest = runtime.model?.installedPlugins[runtime.pluginID]?.manifest,
              let screen = web.window?.screen ?? AppDelegate.pointerScreen else { return nil }
        self.runtime = runtime
        self.web = web
        self.onClose = onClose
        let safe = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let minimum = NSSize(width: CGFloat(manifest.minWidth), height: CGFloat(manifest.minHeight))
        let width = max(minimum.width, min(safe.width, web.bounds.width / web.pageZoom))
        let height = max(minimum.height, min(safe.height * 0.72, web.bounds.height / web.pageZoom))
        let panel = PrompterPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        self.panel = panel
        super.init()
        panel.title = "提词器 · 悬浮置顶"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentMinSize = minimum
        panel.setFrameTopLeftPoint(NSPoint(x: (safe.midX - panel.frame.width / 2).rounded(), y: safe.maxY))
        panel.delegate = self
        runtime.onReady = nil
        runtime.onFailure = { [weak self] message in
            guard let self else { return }
            self.close()
            self.runtime.model?.inform("提词器已停止。\(message)", error: true)
        }
    }

    func show() {
        guard !closed, let content = panel.contentView else { return }
        if web.superview !== content {
            web.removeFromSuperview()
            web.pageZoom = 1
            web.layer?.cornerRadius = 0
            web.frame = content.bounds
            web.autoresizingMask = [.width, .height]
            content.addSubview(web)
            panel.initialFirstResponder = web
        }
        panel.orderFrontRegardless()
        if NSApp.isActive {
            panel.makeKey()
            panel.makeFirstResponder(web)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        requestClose()
        return false
    }

    /// Normal close must include time since the last checkpoint, even during scrolling or editing.
    func requestClose() {
        guard !closed, !saving, panel.attachedSheet == nil else { return }
        guard runtime.ready, let child = runtime.child else { close(); return }
        saving = true
        web.callAsyncJavaScript("""
            const $ = id => document.getElementById(id);
            if ($('play').textContent === '暂停') $('play').click();
            $('script').blur();
            $('script').dispatchEvent(new Event('change'));
            for (let i = 0; i < 60; ++i) {
                if (!$('notice').hidden || $('status').dataset.error === 'yes') return false;
                if ($('status').textContent === '已保存') return true;
                await new Promise(resolve => setTimeout(resolve, 30));
            }
            return false;
            """, arguments: [:], in: child, in: .page) { [weak self] result in
            guard let self, !self.closed else { return }
            self.saving = false
            if case .success(let saved) = result, saved as? Bool == true {
                self.close()
            } else {
                self.confirmDiscard()
            }
        }
    }

    private func confirmDiscard() {
        let alert = NSAlert()
        alert.messageText = "提词器还有未确认保存的改动"
        alert.informativeText = "请检查稿件或重试保存。直接关闭会丢失未保存的内容或阅读进度。"
        alert.addButton(withTitle: "返回检查")
        alert.addButton(withTitle: "放弃并关闭")
        alert.beginSheetModal(for: panel) { [weak self] answer in
            if answer == .alertSecondButtonReturn { self?.close() }
        }
    }

    /// Revocation, lock and termination end the session immediately, without waiting on JavaScript.
    func close() {
        guard !closed else { return }
        if let sheet = panel.attachedSheet { panel.endSheet(sheet) }
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard !closed else { return }
        closed = true
        runtime.stop()
        panel.delegate = nil
        onClose(self)
    }
}
