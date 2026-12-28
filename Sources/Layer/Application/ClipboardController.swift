import AppKit
import LayerCore
import SwiftUI

/// Take keyboard input without activating Layer or bringing its other windows forward.
private final class ClipboardPanel: NSPanel {
    weak var controller: ClipboardController?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyUp { controller?.keyReleased(event) }
        if event.type == .keyDown, controller?.handle(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           controller?.handle(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class ClipboardController: NSObject, ObservableObject, NSWindowDelegate {
    private weak var host: AppDelegate?
    let history: ClipboardHistory
    @Published private(set) var panel: NSPanel?
    @Published var query = "" {
        didSet {
            if query != oldValue {
                matches = nil
                resetSelection()
            }
        }
    }
    @Published private(set) var selection: UUID?
    @Published private(set) var problem: String?
    @Published var confirmingClear = false
    @Published private(set) var showingPasteHelp = false
    private var target: ClipboardPasteTarget?
    private var pendingPaste: Task<Void, Never>?
    private let pasteEvents: ClipboardPasteEvents
    private var matches: (revision: UInt, indices: [Int])?

    init(host: AppDelegate, history: ClipboardHistory, testEvents: ClipboardPasteEvents? = nil) {
        self.host = host
        self.history = history
        pasteEvents = host.interactiveTest || history.board.name != .general ? (testEvents ?? .disabled) : .system
    }

    var results: [ClipboardEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = history.entries
        guard !term.isEmpty else { return entries }
        // Repeated navigation shouldn't rescan long text or retain old snapshots.
        if let matches, matches.revision == history.revision {
            return matches.indices.map { entries[$0] }
        }
        let indices = entries.indices.filter { entries[$0].matches(term) }
        matches = (history.revision, indices)
        return indices.map { entries[$0] }
    }

    func selected(in list: [ClipboardEntry]) -> ClipboardEntry? {
        // Eviction must not turn a deliberate selection into a paste of a different item.
        if let selection { return list.first { $0.id == selection } }
        return list.first
    }

    private var available: Bool {
        guard let host, let model = host.model else { return false }
        return !host.suspended && !model.enteringSheet && !model.captureKey && !model.outgoing
    }

    var shortcut: Shortcut? {
        guard let host, !host.settingsNavigation.clipboardKeyConflict,
              host.model.preferences.clipboardShortcut.enabled else { return nil }
        return host.model.preferences.clipboardShortcut
    }

    private func resetSelection() {
        selection = nil
        problem = nil
        confirmingClear = false
        showingPasteHelp = false
    }

    func showOrAdvance() {
        guard available, let host, let screen = AppDelegate.pointerScreen else { return }
        if let panel {
            guard !confirmingClear, (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
            showingPasteHelp = false
            move(1)
            return
        }
        if history.isRecording { history.capture() }
        guard available, panel == nil else { return }
        pendingPaste?.cancel()
        target = ClipboardPasteTarget()
        query = ""
        resetSelection()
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
        window.animationBehavior = .none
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
        pendingPaste?.cancel()
        target = nil
        guard let window = panel else { return }
        panel = nil
        window.makeFirstResponder(nil)
        window.orderOut(nil)
        query = ""
        resetSelection()
        host?.clipboardShortcut?.resetPress()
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

    var canPasteAcrossApps: Bool { pasteEvents.hasAccess() }

    @discardableResult
    func openPasteSettings() -> Bool {
        guard pasteEvents.beginSetup() else {
            if showingPasteHelp { problem = "无法自动打开系统设置，请按下方路径手动前往。" }
            return false
        }
        // Opening System Settings changes focus. Never paste into it or replay
        // the previous selection when the user returns from authorization.
        dismiss()
        return true
    }

    func clear() {
        history.clear()
        query = ""
        resetSelection()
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
        let index = entries.firstIndex(where: { $0.id == selection }) ?? (selection != nil && delta > 0 ? -1 : 0)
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
        guard panel != nil, available, history.isRecording, !confirmingClear, !showingPasteHelp else { return nil }
        let list = results
        guard let entry else { return selected(in: list) }
        return list.first { $0.id == entry.id }
    }

    func restoreSelection(_ entry: ClipboardEntry? = nil, paste: Bool = false) {
        guard let item = choice(entry) else { return }
        let destination = target
        do {
            try history.restore(item)
            if paste, destination?.needsPermission(pasteEvents) == true {
                selection = item.id
                problem = nil
                showingPasteHelp = true
                return
            }
            let change = history.board.changeCount
            dismiss()
            guard paste, let destination else { return }
            pendingPaste = Task { @MainActor [weak self] in
                // Give AppKit time to return keyboard focus after orderOut.
                do { try await Task.sleep(nanoseconds: 65_000_000) } catch { return }
                guard let self, self.panel == nil, self.available, self.history.isRecording,
                      self.history.board.changeCount == change else { return }
                if let message = destination.paste(from: self.history.board, events: self.pasteEvents) {
                    self.host?.inboxReceipt.show(message, error: true)
                }
            }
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

    func keyReleased(_ event: NSEvent) {
        // Modifiers may already be up when the letter is released.
        if let shortcut, shortcut.code == event.keyCode { host?.clipboardShortcut?.resetPress() }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let panel, event.type == .keyDown, (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else {
            return false
        }
        if shortcut?.matches(event) == true, let binding = host?.clipboardShortcut {
            if !event.isARepeat && available { binding.press(at: event.timestamp, fromPanel: true) }
            return true
        }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.keyCode == 53 || (flags == .command && key == "w") {
            if confirmingClear { confirmingClear = false } else { dismiss() }
            return true
        }
        if confirmingClear { return false }
        if showingPasteHelp {
            if flags.isEmpty && (event.keyCode == 36 || event.keyCode == 76) {
                if !event.isARepeat { dismiss() }
                return true
            }
            return false
        }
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
                if flags == .command { saveToInbox() } else { restoreSelection(paste: true) }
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
