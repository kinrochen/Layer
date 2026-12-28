import AppKit
import LayerCore
import ServiceManagement
import SwiftUI

/// Keep one view tree for the lifetime of the settings window. Replacing an
/// active NSHostingView leaves pending pointer events aimed at its old controls.
@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var tab = 0
    @Published var presentation = 0
    @Published var recording: ShortcutAction = .toggle
    @Published var clipboardKeyConflict = false
    private var fittedTab: Int?

    /// Anchor the title bar while switching sections. The view remains
    /// scrollable on smaller displays and when additional controls appear.
    func fit(_ window: NSWindow?, contentHeight: CGFloat, for section: Int) {
        guard tab == section, let window, window.isVisible, contentHeight.isFinite, contentHeight > 0,
            let screen = window.screen ?? AppDelegate.pointerScreen
        else { return }
        let safe = screen.visibleFrame.insetBy(dx: 8, dy: 10)
        let old = window.frame
        let height = min(safe.height, max(360, ceil(contentHeight) + 82))
        let frame = CGRect(
            x: old.minX, y: max(safe.minY, min(safe.maxY, old.maxY) - height),
            width: old.width, height: height)
        let animate = fittedTab != nil && fittedTab != section && !Motion.reduced
        fittedTab = section
        if abs(old.height - frame.height) >= 1 { window.setFrame(frame, display: true, animate: animate) }
    }
    #if DEBUG || LAYER_QA
    @Published var inspectFooter = false
    #endif
}

extension AppDelegate {
    func showSettings(tab: Int? = nil) {
        clipboard.dismiss()
        if let tab { settingsNavigation.tab = tab }
        model.saveDraft()
        model.saveSoon()
        showingSettings = true
        edges?.update()
        if settings == nil {
            let available = (Self.pointerScreen?.visibleFrame.height ?? 820) - 60
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 616, height: min(655, max(385, available))),
                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Layer 设置"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            let root = NSHostingView(rootView: SettingsPanel(model: model, navigation: settingsNavigation))
            root.sizingOptions = []
            window.contentView = root
            window.center()
            settings = window
        }
        guard let settings else { return }
        settings.level = .floating
        settingsNavigation.presentation &+= 1
        settings.makeKeyAndOrderFront(nil)
        if handlesDesktopEvents { NSApp.activate() }
    }
}

private struct ClipboardPermissionHint: View {
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var controller: ClipboardController
    let presentation: Int
    @State private var failed = false

    var body: some View {
        if let issue = history.archiveIssue ?? history.issue {
            Text(issue).layerText(12, .medium, Ink.warning).fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("跨应用粘贴").layerText(14, .medium)
                Spacer()
                switch controller.pasteStatus {
                case .ready:
                    Label("已开启", systemImage: "checkmark.circle.fill").layerText(13, .medium, Ink.success)
                case .unknown, .checking:
                    Text("正在检测权限…").layerText(13, .regular, Ink.secondary)
                case .restartSuggested:
                    RestartLayerButton(controller: controller)
                case .needsPermission, .unavailableAfterRestart:
                    Button("在访达中显示 Layer") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }.buttonStyle(.plain).layerText(12, .medium, Ink.accent)
                    Pill("打开系统设置", "arrow.up.forward.square", height: 30) {
                        failed = !controller.openPasteSettings()
                    }
                }
            }
            if failed && controller.pasteStatus != .ready {
                Text("无法自动打开系统设置，请按下方路径前往。").layerText(12, .medium, Ink.warning)
            }
            PastePermissionDetail(controller: controller)
        }
        .onChange(of: presentation, initial: true) { _, _ in controller.refreshPastePermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshPastePermission()
        }
    }
}

private struct SettingsStorage: Sendable {
    var usage: StorageSummary
    var libraryID: UUID?
    var libraries: [(id: UUID, date: Date)]

    static func read(state: LibraryState, paths: LibraryPaths, home: LibraryHome) async -> Self {
        SettingsStorage(usage: Library.storageUsage(state: state, paths: paths), libraryID: home.currentID, libraries: home.available)
    }
}

struct SettingsPanel: View {
    @ObservedObject var model: Workspace
    @ObservedObject var navigation: SettingsNavigation
    private var tab: Int { navigation.tab }
    @State private var autoLaunch: Bool?
    @State private var launchProblem: String?
    @State private var storageInfo: SettingsStorage?
    @State private var storageRevision = 0
    var body: some View {
        VStack(spacing: 0) {
            heading
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        switch tab {
                        case 0: general
                        case 1: edge
                        case 3: PluginSettings(model: model)
                        default: storage
                        }
                    }
                    .padding(.horizontal, 23).padding(.top, 7).padding(.bottom, 20)
                    .id("settings-panel")
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                        let section = navigation.tab
                        Task { @MainActor in
                            navigation.fit(model.host?.settings, contentHeight: height, for: section)
                        }
                    }
                }
                .onChange(of: tab) { _, _ in
                    reader.scrollTo("settings-panel", anchor: .top)
                }
                .onChange(of: navigation.presentation) { _, _ in
                    reader.scrollTo("settings-panel", anchor: .top)
                }
                #if DEBUG || LAYER_QA
                .onChange(of: navigation.inspectFooter) { _, bottom in
                    reader.scrollTo("settings-panel", anchor: bottom ? .bottom : .top)
                }
                #endif
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { FrostedPanel(radius: 20).ignoresSafeArea() }
            .ignoresSafeArea()
            .foregroundStyle(Ink.primary).tint(Ink.accent)
            .onChange(of: tab) { _, v in
                if v != 1 { model.host?.cancelShortcutRecording() }
            }
            .onChange(of: navigation.presentation) { _, _ in
                launchProblem = nil
                refresh()
            }
            .onChange(of: model.revision) { _, _ in refresh() }
            .onChange(of: model.busyMessage) { _, _ in refresh() }
    }
    private func refresh() {
        if tab == 2 && model.host?.showingSettings == true { storageRevision &+= 1 }
    }
    func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(.horizontal, 18).padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading).paper(radius: 18)
    }
    func caption(_ text: String) -> some View {
        Text(text).lineSpacing(3).layerText(12, .regular, Ink.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private var heading: some View {
        HStack(spacing: 8) {
            if let image = NSApp.applicationIconImage {
                Image(nsImage: image).resizable().frame(width: 43, height: 43).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Layer").layerText(17, .semibold)
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .layerText(11, .regular, Ink.secondary).monospacedDigit()
            }
            Spacer(minLength: 4)
            SettingsSegments(
                label: "设置", value: $navigation.tab,
                options: [(0, "通用", "gearshape"), (1, "边缘与快捷键", "keyboard"), (2, "存储与备份", "externaldrive"), (3, "插件", "puzzlepiece.extension")],
                bar: true)
            Spacer(minLength: 4)
            ToolButton("questionmark.circle", "使用帮助", side: 30, point: 17) {
                model.host?.settings?.performClose(nil)
                model.host?.presentPage(.guide)
            }
        }
        .padding(.horizontal, 23).padding(.top, 29).padding(.bottom, 10)
    }
    private var openingHint: String {
        switch model.preferences.openTrayFirst {
        case true: "每次呼出都打开托盘。拖动顶部把手可以调整它的位置。"
        case false: "每次呼出都进入工作台。按 ⌘B 可以切换到托盘。"
        default: "记住上次手动切换的模式。临时取用资料不会影响下次打开。"
        }
    }
    var general: some View {
        VStack(alignment: .leading, spacing: 13) {
            group {
                SettingSwitch(
                    "登录时启动 Layer",
                    isOn: Binding(
                        get: { autoLaunch ?? false },
                        set: { v in
                            do {
                                if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                                let status = SMAppService.mainApp.status
                                autoLaunch = status == .enabled
                                launchProblem = status == .requiresApproval ? "请在系统设置中允许 Layer 登录时启动。" : nil
                            } catch { launchProblem = "无法更改登录项。请将 Layer 移至「应用程序」后重试。" }
                        })
                ).disabled(autoLaunch == nil)
                .task(id: navigation.presentation) {
                    let previous = autoLaunch
                    let enabled = await Task.detached(priority: .utility) { SMAppService.mainApp.status == .enabled }.value
                    if !Task.isCancelled, autoLaunch == previous { autoLaunch = enabled }
                }
                if let launchProblem {
                    caption(launchProblem)
                    Button("打开系统登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                }
                Divider()
                HStack {
                    Text("默认打开").layerText(14, .medium)
                    Spacer()
                    SettingsSegments(
                        label: "默认打开", value: $model.preferences.openTrayFirst,
                        options: [(nil, "跟随上次", nil), (false, "整个空间", nil), (true, "紧凑托盘", nil)])
                }
                caption(openingHint)
            }
            group {
                BackdropChoices(model: model)
                Divider()
                SettingSwitch(
                    "工作台显示定位点",
                    isOn: Binding(
                        get: { model.preferences.showDots ?? false }, set: { model.preferences.showDots = $0 }))
                HStack {
                    Text("资料文字大小").layerText(14, .medium)
                    Spacer()
                    SettingsSegments(
                        label: "文字大小", value: $model.preferences.textScale,
                        options: [(1, "100%", nil), (1.25, "125%", nil), (1.5, "150%", nil), (2, "200%", nil)])
                }
                caption("外观、透明度、动态效果和对比度跟随系统设置。")
            }
            group {
                RecognitionSettings(model: model)
                Divider()
                ReadingSettings(model: model)
            }
            Label("资料保存在这台 Mac 上。仅在开启剪贴板历史后，Layer 才会自动记录新复制的内容。", systemImage: "lock")
                .layerText(12, .regular, Ink.secondary).padding(.horizontal, 6)
                .fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 14))
    }
    private var edgeHint: String {
        let preferences = model.preferences
        if preferences.paused { return "已暂停屏边唤起和拖入。仍可单击菜单栏图标或使用快捷键打开。" }
        let screens = NSScreen.screens
        let enabled = screens.filter { screen in
            EdgeSlot.resolve(
                screen: screen.frame, visible: screen.visibleFrame, neighbors: screens.map(\.frame),
                side: preferences.side, position: preferences.position) != nil
        }
        if enabled.isEmpty { return "这一侧被 Dock 或相邻显示器占用，请换一条边。" }
        if !preferences.showHandle { return "把手已隐藏，仍可向这个位置拖入资料。" }
        if enabled.count != screens.count { return "只在选定一侧有空位的显示器上显示把手，自动避开多屏接缝。" }
        if preferences.side == .top { return "把手位于菜单栏下方。关掉设置后，可直接拖动把手换边。" }
        if preferences.side == .bottom { return "把手会避开 Dock。关掉设置后，可直接拖动把手换边。" }
        return "拖动示意图，或关掉设置后直接拖动屏边把手。松手后自动贴到最近的可用边缘。"
    }
    @ViewBuilder private func shortcutRow(_ action: ShortcutAction) -> some View {
        let binding = model.preferences[keyPath: action.preference]
        let recording = model.captureKey && navigation.recording == action
        let conflict = action == .toggle ? model.keyConflict : navigation.clipboardKeyConflict
        HStack(spacing: 16) {
            Text(action.title).layerText(14, .medium)
            Spacer()
            if action == .clipboard, binding.enabled {
                Pill("查看历史", "clock", height: 32) { model.host?.clipboard.showOrAdvance() }
                    .disabled(model.captureKey)
            }
            Pill(recording ? "请按组合键…" : binding.combination, "keyboard", height: 32) {
                if recording {
                    model.host?.cancelShortcutRecording()
                } else {
                    model.host?.beginShortcutRecording(action)
                }
            }
            .disabled(!binding.enabled)
            .accessibilityLabel("修改「\(action.title)」快捷键，\(binding.combination)")
            Toggle(action.title + "全局快捷键", isOn: Binding(
                get: { model.preferences[keyPath: action.preference].enabled },
                set: { enabled in
                    model.host?.cancelShortcutRecording()
                    model.preferences[keyPath: action.preference].enabled = enabled
                })
            ).labelsHidden().toggleStyle(.switch)
                .accessibilityLabel(action == .clipboard ? "记录剪贴板历史并启用快捷键" : "启用呼出或收起 Layer 快捷键")
        }
        if navigation.recording == action, let hint = model.keyHint {
            Text(hint).layerText(12, .medium, conflict ? Ink.warning : Ink.secondary)
        } else if conflict {
            Text("快捷键不可用，请换一个组合键。仍可使用菜单栏。").layerText(12, .medium, Ink.warning)
        } else if action == .toggle {
            caption("点按组合键可修改。空间在后台时，按快捷键或单击菜单栏图标可回到原处。")
        } else {
            caption("最近 50 条记录在本机加密保存。退出后保留，锁屏或关闭时暂停记录。可在历史小窗中清空。")
        }
        if action == .clipboard, binding.enabled {
            caption("再按快捷键或用 ↑↓ 选择预览。单击记录或按回车粘贴，⌘↵ 暂存，⌘P 置顶。")
            if let host = model.host {
                ClipboardPermissionHint(history: host.clipboard.history, controller: host.clipboard, presentation: navigation.presentation)
            }
        }
    }
    var edge: some View {
        VStack(alignment: .leading, spacing: 13) {
            group {
                EdgePositionEditor(preferences: $model.preferences)
                caption(edgeHint)
                Divider()
                VStack(spacing: 10) {
                    HStack {
                        Text("鼠标唤起").layerText(14, .medium)
                        Spacer()
                        SettingsSegments(
                            label: "鼠标唤起", value: $model.preferences.edgeOpening,
                            options: [(.dwell, "悬停打开", nil), (.click, "单击打开", nil), (.off, "仅拖入", nil)],
                            stretch: true
                        ).frame(width: 253)
                    }
                    if model.preferences.edgeOpening == .dwell {
                        HStack {
                            Text("停留时间").layerText(14, .medium)
                            Spacer()
                            SettingsSegments(
                                label: "停留时间", value: $model.preferences.dwellSeconds,
                                options: [(0.25, "0.25 秒", nil), (0.4, "0.4 秒", nil), (0.65, "0.65 秒", nil)],
                                stretch: true
                            ).frame(width: 253)
                        }
                    } else if model.preferences.edgeOpening == .click {
                        caption("在屏边稍停，等把手展开后单击打开。")
                    }
                }
                .disabled(model.preferences.paused || !model.preferences.showHandle)
                .opacity(model.preferences.paused || !model.preferences.showHandle ? 0.55 : 1)
                Divider()
                HStack(spacing: 22) {
                    SettingSwitch("显示把手", isOn: $model.preferences.showHandle).disabled(model.preferences.paused)
                    Divider().frame(height: 18)
                    SettingSwitch("暂停边缘", isOn: $model.preferences.paused)
                }
            }
            group {
                HStack(spacing: 10) {
                    Text("托盘宽度").layerText(14, .medium)
                    Slider(
                        value: Binding(get: { model.preferences.width }, set: { model.preferences.width = $0.rounded() }),
                        in: 320...440
                    ).accessibilityLabel("托盘宽度")
                    Text("\(Int(model.preferences.width)) pt").monospacedDigit().frame(width: 62, alignment: .trailing)
                }
                HStack {
                    Text("托盘位置").layerText(14, .medium)
                    Spacer()
                    Text(model.preferences.trayPosition == nil ? "跟随边缘" : "自由摆放").foregroundStyle(Ink.secondary)
                    Pill("回到屏边", "arrow.uturn.backward", height: 29) { model.preferences.trayPosition = nil }
                        .disabled(model.preferences.trayPosition == nil)
                }
                caption("拖动托盘顶部或空白处可自由摆放，双击把手回到屏幕边缘。")
            }
            group {
                shortcutRow(.toggle)
                Divider()
                shortcutRow(.clipboard)
            }
            HStack {
                Spacer()
                Pill("恢复默认值", style: .regular, height: 32) {
                    model.host?.cancelShortcutRecording()
                    model.keyHint = nil
                    var p = model.preferences
                    p.width = 360
                    p.position = 0.5
                    p.trayPosition = nil
                    p.side = Preferences.defaultSide
                    p.paused = false
                    p.shortcut = Shortcut()
                    p.clipboardShortcut = .clipboardDefault
                    p.showHandle = true
                    p.edgeOpening = .dwell
                    p.dwellDelay = nil
                    model.preferences = p
                }
            }
        }.font(.system(size: 14))
    }
    var storage: some View {
        let usage = storageInfo?.usage
        let libraries = storageInfo?.libraries ?? []
        let libraryID = storageInfo?.libraryID
        return VStack(alignment: .leading, spacing: 14) {
            group {
                HStack {
                    Label("本机存储", systemImage: "internaldrive").layerText(14, .semibold)
                    Spacer()
                    Text(usage.map { "\($0.cardCount) 项资料" } ?? "正在统计…").layerText(12, .medium, Ink.secondary)
                }
                Divider()
                HStack {
                    sizeLabel("图片副本", usage?.images)
                    Divider()
                    sizeLabel("缩略图缓存", usage?.previews)
                    Divider()
                    sizeLabel("最近删除", usage?.trash)
                }.frame(height: 52)
                HStack {
                    Pill("清除缓存", style: .flat, height: 31) {
                        do {
                            model.clearVisualCaches()
                            try model.library.clearCache()
                            refresh()
                            model.statusInfo = "缓存已清除，浏览时会重新生成缩略图。"
                        } catch { model.host?.showProblem(error) }
                    }
                    Spacer()
                    Pill("查看最近删除", style: .quiet, height: 31) {
                        model.host?.settings?.performClose(nil)
                        model.host?.presentPage(.trash)
                    }
                }
                caption("最近删除保留 30 天。容量按内容估算，重复图片只计算一份。")
            }
            group {
                Label("备份与恢复", systemImage: "clock.arrow.circlepath").layerText(14, .semibold)
                if let referenceCount = usage?.referenceCount, referenceCount > 0 {
                    caption("有 \(referenceCount) 项资料仅引用原件。请在 Finder 里另存这些文件。")
                }
                HStack(spacing: 10) {
                    Pill("备份资料库…", "externaldrive", style: .accent, fill: true, height: 34) { model.backup() }
                    Pill("从备份恢复…", "arrow.counterclockwise", style: .flat, fill: true, height: 34) { model.restoreBackup() }
                }.disabled(model.busyMessage != nil || model.importing != 0)
                caption(Portable.omissions + "恢复会创建独立新库。")
                if libraries.count > 1 {
                    Divider()
                    HStack {
                        Text("当前资料库")
                        Spacer()
                        Menu {
                            ForEach(libraries, id: \.id) { info in
                                Button(
                                    (libraryID == info.id ? "✓  " : "") + info.date.exact + "  ·  "
                                        + info.id.uuidString.prefix(6)
                                ) {
                                    model.switchLibrary(info.id)
                                }.disabled(info.id == libraryID)
                            }
                        } label: {
                            Text("切换资料库…")
                        }.frame(width: 175)
                            .disabled(model.busyMessage != nil || model.importing > 0)
                    }
                    if let current = libraries.first(where: { $0.id == libraryID }) {
                        caption(current.date.exact + "  ·  " + current.id.uuidString.prefix(6))
                    }
                }
                if let message = model.busyMessage {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(message)
                        Spacer()
                        Button("取消") { model.fileOperation?.cancel() }
                    }
                } else if let text = model.statusInfo {
                    caption(text)
                }
            }
        }.task(id: storageRevision) {
            // Coalesce notifications for a single import or library switch.
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            guard model.host?.showingSettings == true else { return }
            let library = model.library
            let result = await SettingsStorage.read(state: library.state, paths: library.paths, home: model.home)
            guard !Task.isCancelled, model.library === library, model.host?.showingSettings == true else { return }
            storageInfo = result
        }
    }
    func sizeLabel(_ name: String, _ bytes: Int64?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).layerText(12, .medium, Ink.secondary)
            Text(bytes.map { $0 == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—").monospacedDigit()
                .layerText(16, .semibold)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
