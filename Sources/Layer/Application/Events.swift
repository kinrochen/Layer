import AppKit
import LayerCore

extension AppDelegate {
    func installObservers() {
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }
        gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { [weak self] event in
            guard let self, let model = self.model, event.window === self.board, model.surface == .board,
                model.page == .gallery || model.page == nil, !model.outgoing, !model.enteringSheet
            else { return event }
            if event.type == .magnify {
                if event.phase == .ended || event.phase == .cancelled {
                    model.studioMotion.settle()
                    return nil
                }
                let point = model.canvas?.convert(event.locationInWindow, from: nil) ?? .zero
                model.magnifyStudio(max(0.1, 1 + event.magnification), at: point)
                return nil
            }
            if event.modifierFlags.contains(.command) {
                guard event.momentumPhase.isEmpty else { return nil }
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 0.008 : 0.18
                let point = model.canvas?.convert(event.locationInWindow, from: nil) ?? .zero
                model.magnifyStudio(exp(event.scrollingDeltaY * scale), at: point, gesture: event.hasPreciseScrollingDeltas)
                return nil
            }
            return event
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let system = NotificationCenter.default
        let session = DistributedNotificationCenter.default()
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping (AppDelegate) -> Void) {
            eventObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { if let self { action(self) } }
                })
        }
        observe(system, NSApplication.didChangeScreenParametersNotification) { $0.screensChanged() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { app in
            app.clipboard.dismiss()
            app.transitionManager.finish()
            app.edges?.rebuild()
            if app.model.surface == .tray && !app.model.pinned && app.plainWindow == nil && !app.model.enteringSheet {
                app.model.collapse(restoreFocus: false, immediately: true)
            }
            app.status?.button?.toolTip = app.statusHint
        }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.sleep() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sleep(.inactiveSession) }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.wake() }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.wake(.inactiveSession) }
        observe(session, Notification.Name("com.apple.screenIsLocked")) { $0.sleep(.screenLock) }
        observe(session, Notification.Name("com.apple.screenIsUnlocked")) { $0.wake(.screenLock) }
        observe(workspace, NSWorkspace.didMountNotification) { $0.model.checkOriginals() }
        observe(workspace, NSWorkspace.didUnmountNotification) { $0.model.checkOriginals() }
        observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { app in
            app.model.revision &+= 1
            app.transitionManager.finish()
            app.edges?.update()
            app.model.canvas?.invalidateAppearance()
        }
    }
    func startOutsideMonitoring() {
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
                [weak self] _ in
                guard let self, let model = self.model, !model.enteringSheet, !self.showingSettings, !self.switching,
                    model.surface == .tray, self.plainWindow == nil, !model.keepsTrayOpen,
                    !self.trackingStatusMenu, !self.pointerOverStatusItem
                else { return }
                if !model.outgoing { model.collapse(restoreFocus: false) }
            }
        }
    }
    func stopOutsideMonitoring() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }
    func sleep(_ reason: Suspension = .sleep) {
        suspensions.insert(reason)
        guard !suspended else { return }
        suspended = true
        model.imageIndexing.cancel()
        model.cancelRecognition()
        clipboard.reset()
        paletteSampler.cancel()
        model.floatingPrompter?.close()
        model.flush()
        model.outgoing = false
        model.pinned = false
        if model.enteringSheet, let panel = NSApp.modalWindow {
            panel.orderOut(nil)
            NSApp.abortModal()
        }
        model.collapse(restoreFocus: false, immediately: true)
        model.clearVisualCaches()
        closeAuxiliary()
        edges?.stop()
    }
    func wake(_ reason: Suspension = .sleep) {
        // Waking the machine doesn't necessarily unlock the screen.
        suspensions.remove(reason)
        guard suspensions.isEmpty else { return }
        // Locking the desktop can swallow the release of a held shortcut.
        if suspended { clipboardShortcut?.resetPress() }
        suspended = false
        model.imageIndexing.start(model)
        if model.preferences.clipboardShortcut.enabled && !clipboard.history.isRecording {
            clipboard.history.start()
        }
        edges?.rebuild()
    }
    private func screensChanged() {
        clipboard.dismiss()
        transitionManager.finish()
        if model.surface == .tray && !model.enteringSheet && plainWindow == nil {
            draggingTray = false
            activeScreen = tray.screen ?? Self.pointerScreen
            refreshChrome()
        }
        if model.surface == .board, let screen = board.screen ?? Self.pointerScreen {
            activeScreen = screen
            positionBoard(on: screen)
        }
        edges?.rebuild()
    }
    func installShortcuts() {
        shortcut = GlobalShortcut(.toggle)
        clipboardShortcut = GlobalShortcut(.clipboard)
        if model.preferences.clipboardShortcut.enabled { clipboard.history.start() }
        for action in ShortcutAction.allCases {
            binding(for: action)?.onPress = { [weak self] in
                self?.performShortcut(action)
            }
            restoreShortcut(action)
        }
    }

    private func binding(for action: ShortcutAction) -> GlobalShortcut? {
        action == .toggle ? shortcut : clipboardShortcut
    }

    private func setConflict(_ conflict: Bool, for action: ShortcutAction) {
        switch action {
        case .toggle: model.keyConflict = conflict
        case .clipboard: settingsNavigation.clipboardKeyConflict = conflict
        }
    }

    func restoreShortcut(_ action: ShortcutAction) {
        let saved = model.preferences[keyPath: action.preference]
        setConflict(!(binding(for: action)?.update(saved) ?? true), for: action)
    }

    func performShortcut(_ action: ShortcutAction) {
        guard let model, !suspended, !model.enteringSheet else { return }
        let saved = model.preferences[keyPath: action.preference]
        guard saved.enabled else { return }
        if model.captureKey {
            // The other binding stays registered during recording. Carbon may
            // deliver that combination here instead of to the local key monitor.
            if settingsNavigation.recording != action, settings?.isKeyWindow == true {
                finishShortcutRecording(saved)
            }
            return
        }
        switch action {
        case .toggle:
            if !model.keyConflict {
                // An existing global ⌘1…9 takes precedence over a panel key equivalent.
                if clipboard.panel?.isKeyWindow == true, let number = saved.historyNumber {
                    clipboard.copyNumber(number)
                    return
                }
                clipboard.dismiss()
                model.toggle(screen: Self.pointerScreen)
            }
        case .clipboard:
            if !settingsNavigation.clipboardKeyConflict { clipboard.showOrAdvance() }
        }
    }

    func beginShortcutRecording(_ action: ShortcutAction) {
        cancelShortcutRecording()
        var saved = model.preferences[keyPath: action.preference]
        guard saved.enabled else { return }
        saved.enabled = false
        binding(for: action)?.update(saved)
        settingsNavigation.recording = action
        model.captureKey = true
        model.keyHint = "按 Esc 取消录制。"
    }

    func cancelShortcutRecording() {
        guard model.captureKey else { return }
        model.captureKey = false
        model.keyHint = nil
        restoreShortcut(settingsNavigation.recording)
    }

    private func finishShortcutRecording(_ candidate: Shortcut) {
        let key = binding(for: settingsNavigation.recording)
        finishShortcutRecording(candidate) { key?.update($0) ?? false }
    }

    // Only persist a replacement after the system accepts it.
    func finishShortcutRecording(_ candidate: Shortcut, register: (Shortcut) -> Bool) {
        let action = settingsNavigation.recording
        let other: ShortcutAction = action == .toggle ? .clipboard : .toggle
        let previous = model.preferences[keyPath: action.preference]
        defer { model.captureKey = false }
        let collision = candidate.conflicts(with: model.preferences[keyPath: other.preference])
        guard !collision, register(candidate) else {
            let restored = register(previous)
            setConflict(!restored, for: action)
            let reason = collision ? "组合键已用于「\(other.title)」。" : "组合键已被占用。"
            model.keyHint = reason + (restored ? "仍可使用 \(previous.label)。" : "原快捷键也不可用，请重新设置。")
            return
        }
        setConflict(false, for: action)
        model.keyHint = nil
        model.preferences[keyPath: action.preference] = candidate
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let model, !model.enteringSheet else { return false }
        if clipboard.panel?.isKeyWindow == true { return false }
        let code = event.keyCode, key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let command = event.modifierFlags.contains(.command)
        let esc = code == 53
        if esc, edges?.cancelHandlePress() == true { return true }
        if model.captureKey, NSApp.keyWindow == settings {
            if event.isARepeat { return true }
            if esc {
                cancelShortcutRecording()
            } else if let value = Shortcut(event: event) {
                finishShortcutRecording(value)
            } else {
                model.keyHint = "请用 ⌥、⌃ 或 ⌘ 配合字母、数字或空格。"
            }
            return true
        }
        if NSApp.keyWindow == settings, showingSettings {
            if esc || (command && key == "w") {
                settings?.performClose(nil)
                return true
            }
            return false
        }
        // A direct return through Mission Control can give the parent key focus
        // while its preview is still open. Esc still belongs to that top page.
        guard model.surface != .hidden, let window = NSApp.keyWindow,
            window === (quickPanel ?? mainWindow) || (esc && model.surface == .board && window === board)
        else { return false }
        return routeKey(event, in: window)
    }
    func routeKey(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard let model, !suspended, !model.enteringSheet, model.surface != .hidden else { return false }
        let code = event.keyCode, key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let enter = code == 36 || code == 76
        let esc = code == 53
        let input = window.firstResponder as? NSTextView
        if input?.hasMarkedText() == true || model.outgoing { return false }
        if model.surface == .board, model.page == nil, let canvas = model.canvas {
            if canvas.editingPlugin {
                if esc { window.makeFirstResponder(canvas); return true }
                if !(command && ["w", ","].contains(key)) { return false }
            } else if canvas.pluginKey(event) { return true }
        }
        if let id = model.previewID {
            if let find = model.previewControls.textSearch {
                if command && key == "f" {
                    find.show()
                    return true
                }
                if find.visible {
                    if esc {
                        find.hide()
                        return true
                    }
                    if (command && key == "g") || (enter && input?.isEditable == true) {
                        find.search(backward: shift)
                        return true
                    }
                    // Let the search field type spaces, move the caret and edit
                    // the current query without opening or advancing a card.
                    if input?.isEditable == true && !(command && ["w", "y"].contains(key)) {
                        if command {
                            switch key {
                            case "a": input?.selectAll(nil)
                            case "c": input?.copy(nil)
                            case "x": input?.cut(nil)
                            case "v": input?.paste(nil)
                            default: return false
                            }
                            return true
                        }
                        return false
                    }
                }
            }
            if (code == 49 && !command) || (command && key == "y") {
                if !event.isARepeat { model.back() }
                return true
            }
            if esc || (command && key == "w") {
                model.back()
                return true
            }
            if !command && (code == 123 || code == 124) {
                model.previewStep(code == 123 ? -1 : 1)
                return true
            }
            if key == "m", event.modifierFlags.intersection([.command, .option, .control, .shift, .function]).isEmpty,
                window === quickPanel, model.previewControls.textSearch?.visible != true,
                input?.isEditable != true, (input?.selectedRange().length ?? 0) == 0,
                !(window.firstResponder is PreviewTableView), window.contentView?.descendantPDF?.currentSelection == nil,
                model.previewMarks(for: id) != nil
            {
                if !event.isARepeat { model.togglePreviewMark(id) }
                return true
            }
            if command && shift && key == "t" {
                if !event.isARepeat { model.previewControls.action.send(.documentText) }
                return true
            }
            if command && key == "i" {
                if !event.isARepeat { model.previewControls.action.send(.info) }
                return true
            }
            if command && ["+", "=", "-", "−", "0"].contains(key) {
                let amount: CGFloat = key == "0" ? 1 : key == "-" || key == "−" ? 1 / 1.4 : 1.4
                model.previewControls.action.send(.zoom(amount))
                return true
            }
            if model.state.cards[id]?.documentKind == .pdf && [116, 121, 125, 126].contains(code) {
                model.previewControls.action.send(.page(code == 125 || code == 121 ? 1 : -1))
                return true
            }
            if !command && key == "k", let item = model.state.cards[id], item.kind == .file,
                item.documentKind == .audio || item.documentKind == .video
            {
                if !event.isARepeat { model.previewControls.action.send(.play) }
                return true
            }
            if command && key == "a" {
                if let input {
                    input.selectAll(nil)
                    return true
                }
                if let table = window.firstResponder as? PreviewTableView {
                    table.selectAll(nil)
                    return true
                }
            }
            if command && key == "c", let card = model.previewContent(id) {
                if let input, input.selectedRange().length > 0 {
                    input.copy(nil)
                    return true
                }
                if let table = window.firstResponder as? PreviewTableView, let selected = table.selectionText() {
                    do {
                        try Exchange.copyString(selected, to: .general)
                        model.inform("已复制所选行")
                    } catch { model.warn(error) }
                    return true
                }
                if let pdf = quickPanel?.contentView?.descendantPDF, pdf.currentSelection != nil {
                    pdf.copy(nil)
                    return true
                }
                model.copy([card])
                return true
            }
            if enter, let card = model.state.cards[id], [.file, .link].contains(card.kind) {
                model.openItem(card)
                return true
            }
            return false
        }
        if esc {
            if model.canvas?.cancelInteraction() == true { return true }
            if model.dropText != nil {
                model.dropText = nil
                return false
            }
            model.back()
            return true
        }
        if command && key == "w" {
            model.back()
            return true
        }
        if command && key == "," {
            showSettings()
            return true
        }
        if model.page == .draft, model.editingNote, command, shift, key == "p" {
            if !event.isARepeat {
                finishPanelEditing()
                model.noteMode = model.noteMode == .preview ? .write : .preview
            }
            return true
        }
        if model.page == .draft && command && (enter || (model.editingNote && key == "s" && !shift)) {
            if model.editingNote && model.editor?.body.stripped.isEmpty != false { return true }
            model.submitEditor()
            return true
        }
        if input?.isEditable != true && model.canPreviewWorkflow,
            (code == 49 && !command) || (command && key == "y")
        {
            if !event.isARepeat { model.previewWorkflow() }
            return true
        }
        if model.page == .search {
            if command && key == "c" && !shift && (input?.selectedRange().length ?? 0) == 0
                && model.canCopySearchResult
            {
                model.copySearchResult()
                return true
            }
            if (command && key == "y") || (input == nil && code == 49 && !command) {
                if !event.isARepeat { model.previewResult() }
                return true
            }
            if code == 125 || code == 126 {
                model.stepSearch(code == 125 ? 1 : -1)
                return true
            }
            if enter, !model.search.word.stripped.isEmpty {
                model.openFocusedResult()
                return true
            }
        }
        if case .folderForm(let operation) = model.page, enter {
            model.submitFolder(operation)
            return true
        }
        if command, key == "f", model.page == .timeline || model.page == .gallery || model.page == .folders {
            model.beginSearch()
            return true
        }
        if input != nil {
            if command {
                switch key {
                case "a": input?.selectAll(nil)
                case "z":
                    if shift { input?.undoManager?.redo() } else { input?.undoManager?.undo() }
                case "x": input?.cut(nil)
                case "v": input?.paste(nil)
                case "c": input?.copy(nil)
                default: return false
                }
                return true
            }
            return false
        }
        if model.surface == .board && (model.page == nil || model.page == .gallery), command,
            let n = Int(key), let depth = Depth(rawValue: n - 1)
        {
            model.go(to: depth)
            return true
        }
        if model.surface == .board, model.page == .gallery {
            if command && code == 125 && model.depth == .months {
                if model.studioMotion.review == nil { model.reviewMonth() } else { model.activateReview(preview: false) }
                return true
            }
            if command && code == 126 && model.studioMotion.review != nil {
                model.closeMonth()
                return true
            }
            if (code == 49 && !command) || (command && key == "y") {
                if !event.isARepeat { model.previewAtlas() }
                return true
            }
            if !command && [123, 124, 125, 126].contains(code) {
                model.navigateAtlas(code)
                return true
            }
            if command && ["=", "+"].contains(key) {
                model.closer()
                return true
            }
            if command && ["-", "−"].contains(key) {
                model.farther()
                return true
            }
            if command && key == "0" {
                model.go(to: .desk)
                model.fitBoard()
                return true
            }
            if command && key == "b" {
                model.toTray()
                return true
            }
            if command && shift && key == "n" {
                model.folderForm(.new)
                return true
            }
            if enter {
                model.closer()
                return true
            }
        }
        if code == 48 {
            if shift { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
            return true
        }
        if let page = model.page {
            switch page {
            case .checklist:
                if command && key == "a" {
                    model.selectTakeoutAll()
                    return true
                }
                if command && key == "c" {
                    model.copyTakeout()
                    return true
                }
                if command && enter {
                    model.copyChecklist()
                    return true
                }
            case .timeline:
                if (code == 49 && !command) || (command && key == "y") {
                    let entries = model.currentNotes
                    if !event.isARepeat, let entry = entries.first(where: { $0.id == model.foundEntry }) ?? entries.first {
                        model.lookEntry(entry, sequence: entries.map(\.id))
                    }
                    return true
                }
                if command && (key == "n" || enter) {
                    model.startEdit(.addEntry)
                    return true
                }
            default: break
            }
            return false
        }
        if command {
            switch key {
            case "v": model.accept(.general)
            case "o": model.addFiles()
            case "y": if !event.isARepeat { model.look() }
            case "a":
                model.selection = Set(model.items.map(\.id))
                model.saveSoon()
            case "c": if shift { model.makeChecklist(model.selected) } else { model.copy(model.selected) }
            case "f": model.beginSearch()
            case "z": model.undo(shift)
            case "n": if shift { model.folderForm(.new) } else { model.startEdit(.addNote) }
            case "s": if !model.items.isEmpty { model.folderForm(.save) }
            case "j": model.push(shift ? .gallery : .folders)
            case "r": model.push(.timeline)
            case "g" where model.surface == .board:
                if shift { model.unstackSelection() } else { model.stackSelection() }
            case "b": model.changeSurface()
            case "0" where model.surface == .board: model.fitBoard()
            case "=", "+": if model.surface == .board { model.zoom(1.15) } else { return false }
            case "-", "−": if model.surface == .board { model.zoom(1 / 1.15) } else { return false }
            default:
                if code == 51 || code == 117 { model.askRemoval(.items(model.selected.map(\.id))) } else { return false }
            }
            return true
        }
        if enter {
            if let item = model.activeCard {
                model.openItem(item)
                return true
            }
            if model.items.isEmpty {
                model.addFiles()
                return true
            }
        }
        if code == 49, !model.items.isEmpty {
            if !event.isARepeat { model.look() }
            return true
        }
        if [123, 124, 125, 126].contains(code) {
            model.step(code == 123 || code == 126 ? -1 : 1, extend: shift)
            return true
        }
        return false
    }
}
