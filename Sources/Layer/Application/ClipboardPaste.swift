import AppKit
import ApplicationServices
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

    func needsPermission(_ events: ClipboardPasteEvents) -> Bool {
        guard !local, let application, application.isActive, !application.isTerminated,
              NSWorkspace.shared.frontmostApplication == application else { return false }
        return !events.hasAccess()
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
        // Permission or focus may change between closing the panel and posting.
        guard events.hasAccess() else { return manual }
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
    let openURL: (URL) -> Bool
    let post: (CGEvent, pid_t) -> Void
    var hasGlobalControl: () -> Bool = { false }

    // This signal can justify suggesting a relaunch, never posting a key.
    // Resolve the two public 27.3 constants at runtime for older SDK builds.
    private static func checkGlobalControl() -> Bool {
        if #available(macOS 27.3, *) {
            func constant(_ name: String) -> CFString? {
                guard let bundle = CFBundleGetBundleWithIdentifier("com.apple.HIServices" as CFString),
                      let pointer = CFBundleGetDataPointerForName(bundle, name as CFString) else { return nil }
                return pointer.load(as: CFString.self)
            }
            guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
                  let all = constant("kAXTrustedCheckTargetAllApplications") else { return false }
            return AXIsProcessTrustedWithOptions([target as String: all] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    static var settingsPath: String {
        if #available(macOS 27.3, *) { return "隐私与安全 → 系统与App保护覆盖" }
        if #available(macOS 27, *) { return "隐私与安全 → 设备控制与数据访问" }
        return "隐私与安全性 → 辅助功能"
    }

    // PostEvent is one system-wide grant. AXIsProcessTrusted can also be true
    // for a single app on 27.3, which doesn't establish permission to send ⌘V.
    // Only request on an explicit click. Some versions show no native prompt.
    func beginSetup() -> Bool {
        if hasAccess() { return true }
        requestAccess()
        if hasAccess() { return true }
        let privacy = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        return openURL(URL(string: privacy + "?Privacy_Accessibility")!) || openURL(URL(string: privacy)!)
    }

    static let system = ClipboardPasteEvents(
        hasAccess: { CGPreflightPostEventAccess() },
        requestAccess: { _ = CGRequestPostEventAccess() },
        openURL: { NSWorkspace.shared.open($0) },
        post: { event, pid in event.postToPid(pid) },
        hasGlobalControl: { checkGlobalControl() })
    static let disabled = ClipboardPasteEvents(hasAccess: { false }, requestAccess: {}, openURL: { _ in false }, post: { _, _ in })
}
