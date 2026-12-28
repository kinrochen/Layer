import AppKit
import LayerCore
import SwiftUI

/// Take keyboard input without activating Layer or bringing its other windows forward.
private final class ClipboardPanel: NSPanel {
    weak var controller: ClipboardController?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, controller?.handle(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), controller?.handle(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class ClipboardController: NSObject, ObservableObject, NSWindowDelegate {
    private weak var host: AppDelegate?
    let history: ClipboardHistory
    @Published private(set) var panel: NSPanel?
    @Published var query = "" {
        didSet { selection = nil; problem = nil; confirmingClear = false }
    }
    @Published private(set) var selection: UUID?
    @Published private(set) var problem: String?
    @Published var confirmingClear = false

    init(host: AppDelegate, history: ClipboardHistory) {
        self.host = host
        self.history = history
    }

    var results: [ClipboardEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? history.entries : history.entries.filter { $0.matches(term) }
    }

    func selected(in list: [ClipboardEntry]) -> ClipboardEntry? {
        if let selection, let entry = list.first(where: { $0.id == selection }) { return entry }
        return list.first
    }

    private var available: Bool {
        guard let host, let model = host.model else { return false }
        return !host.suspended && !model.enteringSheet && !model.captureKey && !model.outgoing
    }

    func showOrAdvance() {
        guard available, let host, let screen = AppDelegate.pointerScreen else { return }
        if history.isRecording { history.capture() }
        guard available else { return }
        guard panel == nil else { move(1); return }
        query = ""
        let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let size = NSSize(width: min(area.width, 496), height: min(area.height, 464))
        let frame = NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + (area.height - size.height) * 0.08,
                           width: size.width, height: size.height).integral
        // Keep one field editor alive across rapid recalls. The input method can still have
        // pending cursor callbacks when the user sends a record and immediately reopens.
        let window = host.clipboardWindow ?? makePanel(frame)
        host.clipboardWindow = window
        window.setFrame(frame, display: false)
        panel = window
        host.edges?.update()
        window.makeKeyAndOrderFront(nil)
    }

    private func makePanel(_ frame: NSRect) -> NSPanel {
        let window = ClipboardPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        window.title = "剪贴板历史"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isFloatingPanel = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.collectionBehavior = [.moveToActiveSpace, .canJoinAllApplications, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.controller = self
        window.delegate = self
        let view = NSHostingView(rootView: ClipboardHistoryView(controller: self, history: history))
        view.sizingOptions = []
        window.contentView = view
        return window
    }

    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === panel { dismiss() }
    }

    func dismiss() {
        guard let window = panel else { return }
        panel = nil
        window.makeFirstResponder(nil)
        window.orderOut(nil)
        query = ""
        host?.edges?.update()
    }

    func reset() {
        dismiss()
        history.stop()
        history.clear()
    }

    func enable() {
        guard available, let host else { return }
        host.model.preferences.clipboardShortcut.enabled = true
        if host.settingsNavigation.clipboardKeyConflict {
            problem = "快捷键被占用，请在设置中更换。"
        }
    }

    func settings() {
        dismiss()
        host?.showSettings(tab: 1)
    }

    func clear() {
        history.clear()
        query = ""
    }

    func select(_ entry: ClipboardEntry) {
        guard let item = choice(entry) else { return }
        selection = item.id
        problem = nil
    }

    func togglePin(_ entry: ClipboardEntry? = nil) {
        guard let item = choice(entry) else { return }
        selection = item.id
        history.togglePin(item.id)
        problem = nil
    }

    private func move(_ delta: Int) {
        let entries = results
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex(where: { $0.id == selection }) ?? 0
        selection = entries[(index + entries.count + delta) % entries.count].id
        problem = nil
        confirmingClear = false
    }

    func remove(_ entry: ClipboardEntry) {
        let list = results
        guard let index = list.firstIndex(where: { $0.id == entry.id }) else { return }
        let removingCurrent = selected(in: list)?.id == entry.id
        history.remove(entry.id)
        if removingCurrent {
            let remaining = results
            selection = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        }
        problem = nil
    }

    /// Use the chosen snapshot even if another app has changed the pasteboard in the meantime.
    private func choice(_ entry: ClipboardEntry?) -> ClipboardEntry? {
        guard panel != nil, available, history.isRecording, !confirmingClear else { return nil }
        let list = results
        guard let entry else { return selected(in: list) }
        return list.first { $0.id == entry.id }
    }

    func restoreSelection(_ entry: ClipboardEntry? = nil) {
        guard let item = choice(entry) else { return }
        do {
            try history.restore(item)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }

    func numberHint(_ number: Int) -> Bool {
        (1...9).contains(number) && host?.model.preferences.clipboardShortcut.historyNumber != number
    }

    func copyNumber(_ number: Int) {
        guard numberHint(number) else { return }
        let list = results
        if list.indices.contains(number - 1) { restoreSelection(list[number - 1]) }
    }

    func saveToInbox(_ entry: ClipboardEntry? = nil) {
        guard let item = choice(entry) else { return }
        dismiss()
        host?.model.collectInboxPaste(item.inputs)
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let panel, event.type == .keyDown, (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else {
            return false
        }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.keyCode == 53 || (flags == .command && key == "w") {
            if confirmingClear { confirmingClear = false } else { dismiss() }
            return true
        }
        if confirmingClear { return false }
        if flags == .command && key == "p" {
            if !event.isARepeat { togglePin() }
            return true
        }
        if flags.isEmpty && (event.keyCode == 125 || event.keyCode == 126) {
            move(event.keyCode == 125 ? 1 : -1)
            return true
        }
        if (event.keyCode == 36 || event.keyCode == 76) && (flags.isEmpty || flags == .command) {
            if !event.isARepeat {
                if flags == .command { saveToInbox() } else { restoreSelection() }
            }
            return true
        }
        if flags == .command, let key, let number = Int(key), (1...9).contains(number) {
            copyNumber(number)
            return true
        }
        if flags == .command && event.keyCode == 51, let item = selected(in: results) {
            if !event.isARepeat { remove(item) }
            return true
        }
        return false
    }
}
