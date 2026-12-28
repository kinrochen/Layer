import AppKit
import SwiftUI

/// Independent of the current page, which may be behind another application.
/// Never display clipboard content. Routine receipts pass mouse events through.
@MainActor
final class InboxReceipt {
    private var dismissal: DispatchWorkItem?
    private(set) var panel: NSPanel?
    private(set) var recent = [Notice]()

    func show(_ text: String, error: Bool, restart: (() -> Void)? = nil) {
        guard let screen = AppDelegate.pointerScreen else { return }
        dismissal?.cancel()
        // Keep rapid consecutive receipts legible even when imports finish together.
        recent = Array(recent.suffix(2)) + [Notice(text: text, error: error)]
        let view = NSHostingView(rootView: InboxReceiptView(messages: recent, restart: restart).fixedSize())
        let size = view.fittingSize
        let bounds = screen.visibleFrame
        let frame = NSRect(
            x: bounds.midX - size.width / 2, y: bounds.maxY - size.height - 18,
            width: size.width, height: size.height).integral
        let window = panel ?? NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = restart == nil
        window.isRestorable = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.contentView = view
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        panel = window
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        let dismiss = DispatchWorkItem { [weak self] in self?.hide() }
        dismissal = dismiss
        let seconds = restart != nil ? 12 : (recent.contains(where: \.error) ? 4 : 2.4)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: dismiss)
    }

    func hide() {
        dismissal?.cancel()
        panel?.orderOut(nil)
        recent.removeAll()
    }
}

private struct InboxReceiptView: View {
    let messages: [Notice]
    let restart: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(messages) { message in
                HStack(spacing: 9) {
                    Image(systemName: message.error ? "exclamationmark.triangle" : "tray.and.arrow.down")
                        .foregroundStyle(message.error ? Ink.warning : Ink.accent)
                    Text(message.text).layerText(14, .medium).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let restart {
                Pill("重启 Layer", "arrow.clockwise", style: .accent, height: 30, action: restart)
            }
        }
        .frame(maxWidth: 345, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(ShellBackground(radius: 16))
    }
}
