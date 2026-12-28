import AppKit
import Carbon.HIToolbox

/// Capture the destination before the nonactivating panel takes keyboard focus.
/// Never activate an app or retry a paste after the user has moved elsewhere.
@MainActor
final class ClipboardPasteTarget {
    private let application = NSWorkspace.shared.frontmostApplication
    private weak var window: NSWindow?
    private weak var editor: NSTextView?
    private let local: Bool

    init() {
        let key = NSApp.keyWindow
        local = key?.isKeyWindow == true || application?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        if local {
            window = key
            editor = key?.firstResponder as? NSTextView
        }
    }

    func paste(from board: NSPasteboard, events: ClipboardPasteEvents) -> String? {
        let manual = "已复制。请回到原来的输入框按 ⌘V 粘贴。"
        guard let application, !application.isTerminated,
              NSWorkspace.shared.frontmostApplication == application else { return manual }
        if local {
            guard let window, let editor, editor.window === window, window.isVisible,
                  window.firstResponder === editor, editor.isEditable, !editor.hasMarkedText(),
                  NSApp.keyWindow == nil || NSApp.keyWindow === window else { return manual }
            if !window.isKeyWindow { window.makeKey() }
            guard window.isKeyWindow, window.firstResponder === editor else { return manual }
            if board.name == .general {
                editor.paste(nil)
            } else if !editor.readSelection(from: board) {
                return manual
            }
            return nil
        }
        guard NSApp.keyWindow == nil, application.isActive else { return manual }
        guard events.hasAccess() else {
            events.requestAccess()
            return "已复制，可按 ⌘V 粘贴。在系统设置的「隐私与安全性」中允许 Layer 发送按键后，下次可直接粘贴。"
        }
        // Post only Command-V, addressed to this process. Never synthesize the
        // copied characters or send a global shortcut to an unknown target.
        let pid = application.processIdentifier
        guard pid > 0, let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
              NSWorkspace.shared.frontmostApplication == application, !application.isTerminated else { return manual }
        down.flags = .maskCommand
        up.flags = .maskCommand
        events.post(down, pid)
        events.post(up, pid)
        return nil
    }
}

/// Private pasteboards and isolated UI checks never post real keys or request access.
@MainActor
struct ClipboardPasteEvents {
    let hasAccess: () -> Bool
    let requestAccess: () -> Void
    let post: (CGEvent, pid_t) -> Void

    static let system = ClipboardPasteEvents(
        hasAccess: { CGPreflightPostEventAccess() },
        requestAccess: { _ = CGRequestPostEventAccess() },
        post: { event, pid in event.postToPid(pid) })
    static let disabled = ClipboardPasteEvents(hasAccess: { false }, requestAccess: {}, post: { _, _ in })
}
