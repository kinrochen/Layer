import AppKit
import Carbon.HIToolbox
import LayerCore
import ServiceManagement
import SwiftUI

/// Occupies the active display without creating a separate macOS Space or
/// moving windows owned by the user. Menu bar and Dock stay above it.
final class StudioWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let content = contentView {
            var target = content.hitTest(content.convert(event.locationInWindow, from: nil))
            while let view = target {
                if let tile = view as? PluginTile {
                    tile.canvas?.focusPlugin(tile.placement.id, keyboard: false)
                    break
                }
                target = view.superview
            }
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class TrayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    var model: Workspace!
    var status: NSStatusItem?
    var statusMenu: NSMenu?
    var trackingStatusMenu = false
    private var pendingEdgeLayout = false
    var tray: TrayPanel!
    var board: NSWindow!
    var quickPanel: TrayPanel?
    var quickSize: CGSize?
    var settings: NSWindow?
    var plainWindow: NSWindow?
    private var requestedOrdinary = false
    let settingsNavigation = SettingsNavigation()
    var shortcut: GlobalShortcut?
    var clipboardShortcut: GlobalShortcut?
    lazy var clipboard = ClipboardController(host: self, history: ClipboardHistory())
    var clipboardWindow: NSPanel?
    let inboxReceipt = InboxReceipt()
    var edges: EdgeController?
    var gestureMonitor: Any?
    var keyboardMonitor: Any?
    var clickMonitor: Any?
    var eventObservers: [NSObjectProtocol] = []
    var previousApp: NSRunningApplication?
    var outgoingDrag: CardDrag?
    var transitionManager = CardTransition()
    let paletteSampler = PaletteSampler()
    var anchors = NSMapTable<NSUUID, NSView>.strongToWeakObjects()
    var activeScreen: NSScreen?
    var trayAnimation = 0
    var draggingTray = false
    var showingSettings = false
    var switching = false
    var suspended = false
    enum Suspension { case sleep, screenLock, inactiveSession }
    var suspensions = Set<Suspension>()
    var interactiveTest = false
    private var restartCommitted = false
    // Scripted view checks supply their own inputs. A user's click in a different
    // application must not collapse the window being sampled or move their focus.
    var handlesDesktopEvents: Bool {
        #if DEBUG || LAYER_QA
        if interactiveTest {
            let env = ProcessInfo.processInfo.environment
            return env["LAYER_QA_LIVE"] != nil || env["LAYER_QA_WORKLOAD"] == "idle"
                || env["LAYER_QA_WORKLOAD"] == "board-focus"
        }
        #endif
        return true
    }
    var testRoot: URL?
    var mainWindow: NSWindow? {
        if plainWindow?.isVisible == true { return plainWindow }
        switch model?.surface {
        case .tray: return tray
        case .board: return board
        default: return nil
        }
    }
    var expectedBoardSize: CGSize {
        guard let board else { return CGSize(width: 1040, height: 602) }
        let insets = model.stageInsets
        let usable = board.frame.height - insets.top - insets.bottom
        return CGSize(
            width: max(280, board.frame.width - insets.leading - insets.trailing),
            height: max(125, usable - StudioMetrics.header(usable) - StudioMetrics.footer(usable)))
    }
    static var pointerScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        if LayerRelaunch.waitIfNeeded(completion: { [weak self] accepted in
            guard accepted else { NSApp.terminate(nil); return }
            self?.launch(afterClipboardRestart: true)
        }) { return }
        launch(afterClipboardRestart: false)
    }

    private func launch(afterClipboardRestart: Bool) {
        #if DEBUG || LAYER_QA
        configureClipboardRestartTest(afterRestart: afterClipboardRestart)
        #endif
        do {
            let defaults: UserDefaults
            let home: LibraryHome
            #if DEBUG || LAYER_QA
            if let directory = ProcessInfo.processInfo.environment["LAYER_QA_ROOT"], !directory.isEmpty {
                interactiveTest = true
                let token = UUID(uuidString: ProcessInfo.processInfo.environment["LAYER_QA_TOKEN"] ?? "") ?? UUID()
                testRoot =
                    directory == "container"
                    ? FileManager.default.temporaryDirectory.appendingPathComponent(
                        "Layer-Tests-" + token.uuidString, isDirectory: true)
                    : URL(fileURLWithPath: directory, isDirectory: true)
                print("QA results " + testRoot!.path)
                home = LibraryHome(root: testRoot!.appendingPathComponent("Data", isDirectory: true))
                defaults =
                    directory == "container"
                    ? .standard : UserDefaults(suiteName: "layer.qa." + testRoot!.lastPathComponent)!
            } else {
                home = try LibraryHome.local()
                defaults = .standard
            }
            #else
            home = try LibraryHome.local()
            defaults = .standard
            #endif
            let library: Library
            do { library = try home.open() } catch {
                guard let recovered = try recoverLaunch(home: home, problem: error) else {
                    NSApp.terminate(nil)
                    return
                }
                library = recovered
            }
            model = Workspace(home: home, library: library, defaults: defaults)
            model.host = self
            createWindows()
            if !interactiveTest {
                clipboard.history.attach(ClipboardArchive(root: home.root))
                makeMenus()
                installShortcuts()
                edges = EdgeController(model: model)
                edges?.rebuild()
                model.quickNotice = { [weak self] message in self?.edges?.notice(message) }
            }
            if handlesDesktopEvents { installObservers() }
            #if DEBUG || LAYER_QA
            if interactiveTest {
                configureTesting()
                return
            }
            #endif
            let launchEvent = NSAppleEventManager.shared().currentAppleEvent
            let login =
                launchEvent?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
                || launchEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                    == OSType(keyAELaunchedAsLogInItem)
            presentInitialSurface(automatic: login || afterClipboardRestart)
            if afterClipboardRestart { clipboard.refreshPastePermission(afterRestart: true) }
            if library.recovered > 0 {
                model.inform("已清理上次中断的临时文件，请重新添加未保存的资料。", error: true, seconds: 9)
            } else if model.keyConflict {
                model.inform("快捷键已被占用，仍可从菜单栏打开", error: true, action: .shortcut, seconds: 7)
            } else if settingsNavigation.clipboardKeyConflict {
                model.inform("剪贴板快捷键已被占用，可从菜单栏打开历史", error: true, action: .shortcut, seconds: 7)
            }
        } catch {
            showProblem(error)
            NSApp.terminate(nil)
        }
    }
    func presentInitialSurface(automatic: Bool) {
        guard !automatic else { return }
        let first = !model.preferences.introSeen
        if first {
            model.introduction = true
            model.preferences.introSeen = true
        }
        model.open(as: model.openingSurface, screen: Self.pointerScreen)
    }
    func createWindows() {
        tray = TrayPanel(
            contentRect: CGRect(x: 0, y: 0, width: 360, height: 638),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        tray.title = "Layer"
        tray.isMovableByWindowBackground = false
        tray.backgroundColor = .clear
        tray.isOpaque = false
        tray.level = .floating
        tray.hasShadow = true
        tray.hidesOnDeactivate = false
        tray.isReleasedWhenClosed = false
        tray.isRestorable = false
        tray.becomesKeyOnlyIfNeeded = false
        tray.acceptsMouseMovedEvents = true
        tray.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        tray.animationBehavior = .none
        let trayView = ReceivingHost(rootView: MainView(model: model, kind: .tray))
        trayView.sizingOptions = []
        trayView.install(model)
        tray.contentView = trayView
        tray.delegate = self

        let rect = Self.pointerScreen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        board = StudioWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        board.title = "Layer"
        board.isRestorable = false
        board.isReleasedWhenClosed = false
        board.isOpaque = false
        board.backgroundColor = .clear
        board.hasShadow = false
        board.isMovable = false
        board.acceptsMouseMovedEvents = true
        board.animationBehavior = .none
        board.level = .normal
        board.hidesOnDeactivate = false
        board.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .managed]
        let canvas = ReceivingHost(rootView: MainView(model: model, kind: .board))
        canvas.sizingOptions = []
        canvas.install(model)
        board.contentView = canvas
        if let screen = Self.pointerScreen { positionBoard(on: screen) }
        board.delegate = self
    }
    func trayFrame(on screen: NSScreen) -> CGRect {
        let s = model.preferences
        let slot = EdgeSlot.resolve(
            screen: screen.frame, visible: screen.visibleFrame, neighbors: NSScreen.screens.map(\.frame),
            side: s.side, position: s.position)
        let visible = screen.visibleFrame
        let fallback =
            s.side.isHorizontal
            ? visible.minX + s.position * visible.width : visible.maxY - s.position * visible.height
        let edge = EdgeSlot.tray(
            visible: visible, side: s.side, at: slot?.coordinate ?? fallback,
            width: s.width, height: model.trayHeight)
        return s.trayPosition?.frame(visible: screen.visibleFrame, size: edge.size) ?? edge
    }
    private func rememberFrontApplication() {
        if let front = NSWorkspace.shared.frontmostApplication,
            front.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            previousApp = front
        }
    }
    var boardInBackground: Bool {
        // A drop target can accept a card without activating its application.
        // In that case the board has given up key focus even if Layer is active.
        guard model?.surface == .board else { return false }
        return !NSApp.isActive || !board.isVisible || !board.isOnActiveSpace
            || (!board.isKeyWindow && quickPanel?.isKeyWindow != true)
    }
    /// Returning to the same window must preserve the field editor, page stack and preview.
    func recallBoard() {
        guard !suspended, model.surface == .board, !model.enteringSheet, !model.outgoing else { return }
        rememberFrontApplication()
        board.makeKeyAndOrderFront(nil)
        quickPanel?.makeKeyAndOrderFront(nil)
        if handlesDesktopEvents { NSApp.activate() }
        status?.button?.toolTip = statusHint
    }
    func showMain(_ surface: Surface, on screen: NSScreen?, activate: Bool = true) {
        clipboard.dismiss()
        guard !suspended, let screen = screen ?? activeScreen ?? Self.pointerScreen else { return }
        switching = true
        defer { switching = false }
        trayAnimation += 1
        transitionManager.finish()
        rememberFrontApplication()
        activeScreen = screen
        edges?.hideFeedback()
        edges?.update()
        if surface == .tray && (requestedOrdinary || plainWindow != nil) {
            presentOrdinary(on: screen)
        } else if surface == .tray {
            restoreTrayContent()
            board.orderOut(nil)
            let new = !tray.isVisible
            let reversing = !new && tray.ignoresMouseEvents
            tray.setFrame(trayFrame(on: screen), display: true)
            tray.ignoresMouseEvents = false
            if !reversing { tray.alphaValue = new ? 0 : 1 }
            if new {
                tray.contentView?.wantsLayer = true
                tray.contentView?.layer?.removeAllAnimations()
            }
            if activate {
                tray.makeKeyAndOrderFront(nil)
                if !interactiveTest { NSApp.activate() }
                tray.makeKey()
            } else {
                tray.orderFrontRegardless()
            }
            if new || reversing { animateTray(enter: true) } else { WindowMotion.reset(tray) }
        } else {
            restoreTrayContent()
            tray.orderOut(nil)
            tray.alphaValue = 1
            positionBoard(on: screen)
            board.ignoresMouseEvents = false
            WindowMotion.reset(board)
            let entering = !board.isVisible
            board.makeKeyAndOrderFront(nil)
            if entering {
                board.contentView?.layoutSubtreeIfNeeded()
                WindowMotion.play(board, entering: true, duration: Motion.reduced ? 0.065 : 0.25)
                model.canvas?.welcome()
            }
            if !interactiveTest { NSApp.activate() }
            board.makeKey()
        }
        focusPanel()
        if handlesDesktopEvents { startOutsideMonitoring() }
        refreshChrome()
    }
    func positionBoard(on screen: NSScreen) {
        let frame = screen.frame
        let safe = screen.visibleFrame
        let insets = EdgeInsets(
            top: max(screen.safeAreaInsets.top, frame.maxY - safe.maxY),
            leading: max(0, safe.minX - frame.minX),
            bottom: max(0, safe.minY - frame.minY),
            trailing: max(0, frame.maxX - safe.maxX))
        if model.stageInsets != insets { model.stageInsets = insets }
        if board.frame != frame { board.setFrame(frame, display: board.isVisible) }
        if model.surface == .board { model.resizedBoard(to: expectedBoardSize) }
    }
    /// End field editing while its text field and input context still belong
    /// to the window. Removing a focused SwiftUI field during layout can
    /// otherwise tear down the system input panel in the middle of that pass.
    func finishPanelEditing() {
        guard let window = mainWindow, let text = window.firstResponder as? NSTextView, text.isEditable else { return }
        window.makeFirstResponder(nil)
    }
    func focusPanel() {
        let closingPanel = quickPanel != nil
        synchronizeQuickView()
        if quickPanel != nil { return }
        guard let window = mainWindow else { return }
        if closingPanel && window.isVisible { window.makeKey() }
        window.makeFirstResponder(nil)
        if window == board && model.page == nil { window.makeFirstResponder(model.canvas) }
    }
    func hideMain(_ previous: Surface, restoreFocus: Bool, immediately: Bool) {
        draggingTray = false
        dismissQuickView()
        stopOutsideMonitoring()
        transitionManager.finish()
        let wasOrdinary = plainWindow != nil
        restoreTrayContent()
        if immediately || wasOrdinary {
            trayAnimation += 1
            tray.orderOut(nil)
            board.orderOut(nil)
        } else if previous == .tray {
            animateTray(enter: false)
        } else if transitionManager.collapse(host: self) {
            WindowMotion.play(board, entering: false, duration: 0.17)
            finishHiding(board, after: 0.17)
        } else {
            let duration = Motion.reduced ? 0.065 : 0.14
            WindowMotion.play(board, entering: false, duration: duration)
            finishHiding(board, after: duration)
        }
        if handlesDesktopEvents && restoreFocus && !showingSettings, let app = previousApp, !app.isTerminated,
            NSApp.isActive
        {
            app.activate(options: [])
        }
        previousApp = nil
        activeScreen = nil
        edges?.update()
    }
    private func finishHiding(_ window: NSWindow, after duration: TimeInterval) {
        let token = trayAnimation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak window] in
            guard let self, let window, self.trayAnimation == token, self.model.surface == .hidden else { return }
            window.orderOut(nil)
            WindowMotion.reset(window)
        }
    }
    private func animateTray(enter: Bool) {
        trayAnimation += 1
        let duration: Double = Motion.reduced ? 0.065 : (enter ? 0.18 : 0.14)
        let normal = model.preferences.trayPosition == nil ? model.preferences.side.normal : .zero
        let offset = CGPoint(x: normal.x * 20, y: normal.y * 20)
        WindowMotion.play(tray, entering: enter, duration: duration, offset: offset)
        if !enter { finishHiding(tray, after: duration) }
    }
    func transition(from: Surface, to: Surface, hero: Card?) {
        guard let screen = activeScreen ?? Self.pointerScreen else { return }
        if plainWindow != nil {
            model.surface = to
            showMain(to, on: screen)
            return
        }
        switching = true
        trayAnimation += 1
        transitionManager.move(host: self, from: from, to: to, hero: hero, screen: screen)
        switching = false
        focusPanel()
        refreshChrome()
    }
    func refreshChrome() {
        guard model != nil, tray != nil else { return }
        if model.surface == .tray, !draggingTray, let screen = activeScreen, plainWindow == nil {
            let target = trayFrame(on: screen)
            if tray.frame != target {
                tray.setFrame(target, display: true)
                tray.invalidateShadow()
            }
        }
        edges?.update()
        status?.button?.toolTip = statusHint
    }
    func updateProgress() {
        if model.surface != .hidden {
            refreshChrome()
            return
        }
        if model.importing > 0 { edges?.showProgress() } else if model.notice == nil { edges?.hideFeedback() }
    }
    func preferencesChanged(from old: Preferences) {
        guard let model else { return }
        let next = model.preferences
        if old.clipboardShortcut.enabled != next.clipboardShortcut.enabled {
            if next.clipboardShortcut.enabled && !suspended {
                clipboard.history.start()
            } else {
                clipboard.reset()
            }
        }
        // A recorded key has already been registered and checked before saving.
        if !model.captureKey {
            // Release the clipboard key before restoring the default toggle.
            for action in [ShortcutAction.clipboard, .toggle] {
                guard old[keyPath: action.preference] != next[keyPath: action.preference] else { continue }
                if action == settingsNavigation.recording { model.keyHint = nil }
                restoreShortcut(action)
            }
        }
        if old.placement != next.placement || old.paused != next.paused || old.edgeOpening != next.edgeOpening
            || old.showHandle != next.showHandle || old.dwellSeconds != next.dwellSeconds
        {
            // Dragging in the position editor should move the preview, without
            // creating a new panel and two new event monitors for every pixel.
            if showingSettings { pendingEdgeLayout = true } else { edges?.rebuild() }
        }
        refreshChrome()
    }
    func showOrdinary() {
        guard !suspended, !model.enteringSheet, !model.outgoing else { return }
        requestedOrdinary = true
        defer { requestedOrdinary = false }
        if model.surface == .tray {
            showMain(.tray, on: activeScreen ?? Self.pointerScreen)
        } else {
            model.open(as: .tray, screen: Self.pointerScreen)
        }
    }
    private func presentOrdinary(on screen: NSScreen) {
        board.orderOut(nil)
        tray.orderOut(nil)
        tray.alphaValue = 1
        if let ordinary = plainWindow {
            if ordinary.isMiniaturized { ordinary.deminiaturize(nil) }
            ordinary.makeKeyAndOrderFront(nil)
            if !interactiveTest { NSApp.activate() }
            return
        }
        tray.contentView?.layer?.removeAllAnimations()
        let height = min(650, max(300, screen.visibleFrame.height - 66))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: model.preferences.width, height: height),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false, screen: screen)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = "Layer"
        let shared = tray.contentView
        tray.contentView = nil
        window.contentView = shared
        window.delegate = self
        window.center()
        plainWindow = window
        window.makeKeyAndOrderFront(nil)
        if !interactiveTest { NSApp.activate() }
    }
    func restoreTrayContent() {
        guard let ordinary = plainWindow else { return }
        ordinary.orderOut(nil)
        let shared = ordinary.contentView
        ordinary.contentView = nil
        tray.contentView = shared
        plainWindow = nil
    }
    func closeAuxiliary() {
        dismissQuickView()
        if model.surface == .hidden {
            // Conceal immediately even when the previous window has a pending exit animation.
            trayAnimation += 1
            tray.orderOut(nil)
            board.orderOut(nil)
        }
        settings?.orderOut(nil)
        showingSettings = false
        cancelShortcutRecording()
        inboxReceipt.hide()
        edges?.hideFeedback()
        restoreTrayContent()
        clearMenuContents()
        transitionManager.finish()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === quickPanel {
            model.back()
            return false
        }
        if sender === board || sender === tray || sender === plainWindow {
            model.collapse()
            return false
        }
        return true
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settings {
            showingSettings = false
            cancelShortcutRecording()
            if model.surface != .hidden { (quickPanel ?? mainWindow)?.makeKeyAndOrderFront(nil) }
            if pendingEdgeLayout {
                pendingEdgeLayout = false
                edges?.rebuild()
            } else {
                edges?.update(force: true)
            }
        }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        if model?.surface == .board { status?.button?.toolTip = statusHint }
    }
    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settings { cancelShortcutRecording() }
    }
    func windowDidResize(_ notification: Notification) {
        if let w = notification.object as? NSWindow, w === quickPanel, w.inLiveResize { quickSize = w.frame.size }
        guard let w = notification.object as? NSWindow, w === board, model?.surface == .board else { return }
        model.resizedBoard(to: expectedBoardSize)
    }
    func windowDidChangeScreen(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === board || w === plainWindow, w.isVisible, let screen = w.screen
        else { return }
        activeScreen = screen
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if model?.surface == .hidden {
            model.open(as: model.openingSurface, screen: Self.pointerScreen)
        } else if model?.surface == .board {
            recallBoard()
        } else {
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        return false
    }
    func applicationDidResignActive(_ notification: Notification) {
        transitionManager.finish()
        guard handlesDesktopEvents, let model, !paletteSampler.isSampling else { return }
        if model.surface == .board {
            // A later click directly on the board may come from a different app.
            previousApp = nil
            status?.button?.toolTip = statusHint
            if !switching, !model.enteringSheet, !model.outgoing, board.isVisible, board.isOnActiveSpace {
                board.orderBack(nil)
            }
            return
        }
        guard model.surface == .tray, !switching, !model.enteringSheet, !showingSettings, !model.outgoing,
            !trackingStatusMenu, !pointerOverStatusItem,
            !model.pinned, plainWindow == nil
        else { return }
        if model.keepsTrayOpen {
            model.yieldToDestination()
            return
        }
        model.collapse(restoreFocus: false)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if model?.surface == .board { status?.button?.toolTip = statusHint }
        if model?.surface != .hidden { model?.checkOriginals() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    private func confirmQuit() -> Bool {
        guard let model else { return true }
        model.flush()
        #if DEBUG || LAYER_QA
        if interactiveTest && ProcessInfo.processInfo.environment["LAYER_QA_LIVE"] == nil { return true }
        #endif
        if model.importing > 0 || model.busyMessage != nil || model.editorError != nil || model.interruptedDraft != nil
            || model.report?.pending != nil || model.reportHistory.contains(where: { $0.pending != nil })
        {
            return confirm("仍有内容未保存", detail: "立即退出会中断未完成的操作。已保存的资料会保留，原件不受影响。", action: "仍然退出")
        }
        return true
    }

    func restartForClipboard() async throws {
        guard !suspended, clipboard.history.isRecording, !Task.isCancelled else { return }
        let request = try await LayerRelaunch.request()
        let history = clipboard.history
        defer {
            if !restartCommitted {
                request.cancel()
                if !suspended && model.preferences.clipboardShortcut.enabled { history.start() }
            }
        }
        guard !suspended, history.isRecording, !model.enteringSheet, !Task.isCancelled else { return }
        if clipboard.canPasteAcrossApps { clipboard.refreshPastePermission(); return }
        history.capture()
        history.stop()
        guard await history.flushArchive() else {
            throw LayerError("历史未能保存，已取消重启。请检查钥匙串和磁盘后重试。")
        }
        // An import or an edit could have started while the replacement launched.
        guard !suspended, !Task.isCancelled, !model.enteringSheet, confirmQuit(),
              !Task.isCancelled, !suspended, model.preferences.clipboardShortcut.enabled,
              !history.hasPendingSave else { return }
        try request.commit()
        restartCommitted = true
        NSApp.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model != nil, !restartCommitted else { return .terminateNow }
        guard confirmQuit() else { return .terminateCancel }
        let history = clipboard.history
        history.capture()
        guard history.hasPendingSave else { return .terminateNow }
        clipboard.reset()
        history.saveBeforeQuit { [self] saved in
            let quit = saved || confirm("剪贴板历史尚未保存",
                detail: "退出会丢失最近的修改。可以取消退出，检查钥匙串和磁盘后重试。", action: "仍然退出")
            if !quit && !suspended && model.preferences.clipboardShortcut.enabled { history.start() }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) {
        clipboard.reset()
        model?.floatingPrompter?.close()
        model?.flush()
        model?.canvas?.stopPlugins()
        model?.importTask?.cancel()
        model?.fileOperation?.cancel()
        model?.releaseReports()
        model?.library.endSession()
        if let gestureMonitor { NSEvent.removeMonitor(gestureMonitor) }
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
        stopOutsideMonitoring()
        edges?.stop()
    }
}
