import AppKit
import LayerCore
import SwiftUI

enum Surface: Equatable { case hidden, tray, board }
enum Page: Equatable {
    case linked(UUID), references(UUID), organize
    case folders, archive, trash, search, timeline, draft, preview(UUID)
    case reading(ReadingAction)
    case folderForm(FolderOperation), move, checklist, report, guide, gallery, confirmRemoval
}
enum FolderOperation: Equatable { case new, rename, save }
enum NoticeAction: Equatable { case undo, report, relink(UUID), shortcut, backToReading }
struct Notice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var error = false
    var action: NoticeAction?
    var operationID: UUID?
    var actionLabel: String {
        switch action {
        case .undo: "撤销"
        case .report: "查看"
        case .relink: "重新定位"
        case .shortcut: "重设"
        case .backToReading: "返回"
        case nil: ""
        }
    }
}
struct Location {
    var id: UUID
    var view: ReadingPosition
}
struct SearchData {
    var word = ""
    var scope: SearchScope = .all
    var filter: SearchFilter = .all
    var archived = false
    var results: [SearchResult] = []
    var focus = 0
    var pendingFocus: Int?
    var hasMore = false
    var position: Double = 0
    var count = 120
    var busy = false
    var openAfterSearch = false
}
enum Removal {
    case items([UUID]), entry(UUID), folder(UUID), emptyTrash
}
/// A drop has one address, even if a previous batch is still writing, the user
/// changes folders, or a failed write needs to be retried later.
struct ImportDestination {
    enum Origin: Equatable {
        case folder(UUID)
        case inboxPaste
    }
    let folderID: UUID
    let viewport: CGRect?
    let point: CGPoint?
    let sample: Folder?
    let origin: Origin
    var isInboxPaste: Bool { origin == .inboxPaste }
}
struct ImportReport {
    let destination: ImportDestination
    var target: UUID { destination.folderID }
    var batch: BatchResult
    var pending: Preparation?
}

@MainActor
final class Workspace: ObservableObject {
    weak var host: AppDelegate?
    let home: LibraryHome
    let defaults: UserDefaults
    var library: Library {
        didSet {
            imageIndexing.cancel()
            cancelRecognition()
        }
    }
    let pluginStore: PluginStore
    var floatingPrompter: FloatingPrompter?
    @Published private(set) var installedPlugins: [String: InstalledPlugin] = [:]
    @Published private(set) var pluginGrants: [String: UUID] = [:]
    @Published private(set) var damagedPlugins = [String]()
    var pluginFrames: [PluginPlacement] { state.plugins(in: currentID) }
    var boardEmpty: Bool { items.isEmpty && pluginFrames.isEmpty }
    var boardPositions: [Placement] { spread.compactMap(\.placement) + pluginFrames.map(\.position) }
    func reloadPlugins() {
        var available = [String: InstalledPlugin](), damaged = [String]()
        for id in pluginStore.identifiers {
            do { available[id] = try pluginStore.installed(id) } catch { damaged.append(id) }
        }
        installedPlugins = available
        pluginGrants = pluginStore.grants(in: paths)
        damagedPlugins = damaged
        validatePrompter()
        canvas?.sync()
        canvas?.needsDisplay = true
    }
    @Published var preferences: Preferences {
        didSet {
            guard oldValue != preferences else { return }
            preferences.save(defaults)
            if preferences.imageText != oldValue.imageText {
                if preferences.imageText == true {
                    imageIndexing.start(self)
                } else {
                    imageIndexing.cancel()
                    cancelRecognition()
                }
                if pages.contains(.search) { query() }
            }
            host?.preferencesChanged(from: oldValue)
            if preferences.backdrop != oldValue.backdrop {
                if preferences.backdrop != .custom { wallpaperImage = nil }
                loadWallpaperIfNeeded()
            }
        }
    }
    @Published var wallpaperPreview: NSImage?
    @Published var wallpaperImage: NSImage?
    @Published var wallpaperBusy = false
    @Published var wallpaperProblem: String?
    var lastAtlas: StudioAtlas.Snapshot?
    private var expireCache: DispatchWorkItem?
    private func forgetArtwork() {
        lastAtlas = nil
        canvas?.discardRecent()
    }
    func clearVisualCaches() {
        expireCache?.cancel()
        expireCache = nil
        forgetArtwork()
        if surface != .board { wallpaperImage = nil }
        Thumbnails.shared.clear()
        canvas?.resetPreviews()
    }
    @Published var surface: Surface = .hidden {
        didSet {
            guard surface != oldValue else { return }
            if surface != .board { canvas?.stopPlugins() }
            if surface == .board { loadWallpaperIfNeeded() }
            expireCache?.cancel()
            expireCache = nil
            guard oldValue == .board || surface == .hidden else { return }
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.surface != .board else { return }
                self.forgetArtwork()
                self.wallpaperImage = nil
                self.expireCache = nil
            }
            expireCache = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: item)
        }
    }
    @Published var pinned = false
    @Published var history = FolderHistory() {
        didSet {
            if history != oldValue, let data = try? JSONEncoder().encode(history) {
                defaults.set(data, forKey: historyKey)
            }
        }
    }
    var transferFromBoard: Page?
    var takingSearchResult = false
    var lastDragFolder: UUID?
    var keepsTrayOpen: Bool {
        pinned || underlyingPage == .checklist || (underlyingPage == .search && takingSearchResult)
    }
    @Published var currentID = Folder.inboxID
    private(set) var stacks = BoardStacks([])
    @Published var items = [Card]() {
        didSet { stacks = BoardStacks(items) }
    }
    var spread: [Card] { stacks.visible(items) }
    @Published var revision = 0 {
        didSet {
            forgetArtwork()
            // Inbox-only imports also update revision without rebuilding the workspace.
            imageIndexing.start(self)
        }
    }
    @Published var selection = Set<UUID>()
    var workflowHover: UUID?
    @Published var pages: [Page] = [] {
        didSet { if pages.last != oldValue.last { workflowHover = nil } }
    }
    @Published var notice: Notice?
    @Published var importDone = 0
    @Published var importing = 0
    @Published var showImportProgress = false
    var importID: UUID?
    var arrivals: (ids: Set<UUID>, time: TimeInterval)?
    @Published var report: ImportReport?
    @Published var search = SearchData()
    @Published var returnToSearch: Location?
    @Published var editor: Draft?
    @Published var editorError: String?
    @Published var noteMode: NoteMode = .write
    @Published var noteDetails = false
    var editingNote: Bool {
        guard let editor else { return false }
        return editor.purpose == .addNote || (editor.purpose == .editCard && state.cards[editor.id]?.kind == .note)
    }
    @Published var formName = ""
    @Published var formError: String?
    @Published var removal: Removal?
    @Published var chosen: [UUID] = []
    // nil means the tray has not been marked yet. An empty set explicitly selects nothing.
    @Published var takeoutSelection: Set<UUID>?
    var takeoutAnchor: UUID?
    #if DEBUG || LAYER_QA
    var takeoutTestBoard: NSPasteboard?
    #endif
    @Published var organizingIDs = Set<UUID>()
    @Published var inboxFilter: Kind?
    var readingIDs = [UUID]()
    @Published var readingAnchor: (Location, Page, [UUID])?
    @Published var foundEntry: UUID?
    @Published var offline: Set<UUID> = []
    @Published var keyConflict = false
    @Published var captureKey = false
    @Published var keyHint: String?
    @Published var dropText: String?
    @Published var dropInvalid = false
    @Published var outgoing = false
    @Published var introduction = false
    @Published var busyMessage: String?
    @Published var statusInfo: String?
    @Published var mainTransitionID: UUID?
    @Published var jump: UUID?
    @Published var scrollRequest = 0
    // Pan and pinch must not invalidate the tray, settings and every card on each hardware event.
    let zoomReadout = ZoomReadout()
    let studioMotion = StudioMotion()
    // A second opening can start before the previous SwiftUI transition ends.
    // It needs a fresh task even with exactly the same filters and revision.
    private(set) var atlasGeneration: UInt = 0
    @Published var atlasLevel: Depth = .folders
    @Published var atlasPeriod: Date?
    @Published var atlasFocus: UUID?
    var camera = Camera() {
        didSet {
            guard camera != oldValue else { return }
            if !fittingWindow { resizeStart = nil }
            canvas?.moveCamera(camera)
            let pct = Int((camera.zoom * 100).rounded())
            if pct != zoomReadout.percentage { zoomReadout.percentage = pct }
        }
    }
    var scrollY: Double = 0
    @Published var stageInsets = EdgeInsets()
    var openingSurface: Surface { preferences.prefersTray ? .tray : .board }

    /// Only user mode choices update this preference. Search, preview, a
    /// standard window must never become the new default.
    func chooseMode(_ target: Surface, on screen: NSScreen?) {
        guard !outgoing, !enteringSheet, target != .hidden else { return }
        if target == .board, surface == .board {
            host?.recallBoard()
        } else {
            open(as: target, screen: screen)
        }
        if surface == target { preferences.lastModeIsTray = target == .tray }
    }
    @Published var boardSize = CGSize(width: 1040, height: 592)
    private var fittingWindow = false
    private var resizeStart: (viewport: CGSize, camera: Camera)?
    var trayHover: UUID?
    var previewSequence = [UUID]()
    let previewControls = PreviewControls()
    var anchor: UUID?
    var lastID: UUID?
    var editorTimer: DispatchWorkItem?
    var saveTimer: DispatchWorkItem?
    var noticeTimer: DispatchWorkItem?
    @Published var recognition: String?
    let imageIndexing = ImageTextIndexing()
    var recognitionJob: Task<Void, Never>?
    var recognitionID: UUID?
    var indexing: Task<Void, Never>?
    var importTask: Task<Void, Never>?
    var checkTask: Task<Void, Never>?
    var fileOperation: Task<Void, Never>?
    var pausedNotice = false
    var enteringSheet = false
    var closeAfterDrag = false
    var quickNotice: ((Notice?) -> Void)?
    var pendingRemoval: Removal?
    var reportHistory = [ImportReport]()
    var queuedBatches: [(inputs: [Incoming], destination: ImportDestination)] = []
    var quickCard: Card?
    var capturedDraft: Draft?
    var interruptedDraft: Draft?
    weak var canvas: CanvasView?
    weak var trayScroll: NSScrollView?
    weak var searchScroll: NSScrollView?
    var paths: LibraryPaths { library.paths }
    var state: LibraryState { library.state }
    var current: Folder { state.folder(currentID) ?? state.folders[Folder.inboxID]! }
    var page: Page? { pages.last }
    var selected: [Card] { items.filter { selection.contains($0.id) } }
    var activeCard: Card? {
        if let id = lastID, selection.contains(id), let card = items.first(where: { $0.id == id }) { return card }
        return selected.first
    }
    var listForSave: [Card] { selection.isEmpty ? items : selected }
    var currentNotes: [Entry] { state.notes(currentID) }
    var trayHeight: Double {
        if underlyingPage == .folders { return 700 }
        if let underlyingPage { return pageHeight(underlyingPage, onBoard: false) }
        if items.isEmpty {
            let extra: CGFloat = notice != nil || importing > 0 || recognition != nil ? 54 : 0
            let above: CGFloat = current.isInbox ? (report == nil ? 0 : 38) : 78
            return 407 + above + extra + (resumeFolder == nil ? 0 : 66)
        }
        let content = items.prefix(7).reduce(0.0) { sum, item in
            sum
                + (item.image == nil
                    ? (item.kind == .file ? 94 : 81) * max(1, preferences.textScale * 0.81)
                    : (preferences.width - 48) * 0.52 + 59)
        }
        let header = current.isInbox && currentNotes.isEmpty ? 151.0 : 189.0
        let banner = notice == nil && importing == 0 && recognition == nil ? 0.0 : 52.0
        let wrap = preferences.width < 350 && items.prefix(6).contains { $0.kind.isText && $0.title.count > 10 } ? 22.0 : 0
        let extra = resumeFolder == nil ? 0.0 : 66.0
        return min(742, max(246, content + header + banner + wrap + extra))
    }
    var position: ReadingPosition {
        var p = ReadingPosition()
        p.selection = items.compactMap { selection.contains($0.id) ? $0.id : nil }
        p.camera = canvas?.savedCamera ?? camera
        p.scrollY = max(0, scrollY)
        p.onBoard = surface == .board || transferFromBoard != nil
        return p
    }
    var visibleRegion: CGRect? {
        guard surface == .board else { return nil }
        return CGRect(
            origin: camera.unproject(.zero),
            size: CGSize(width: boardSize.width / camera.zoom, height: boardSize.height / camera.zoom))
    }

    init(home: LibraryHome, library: Library, defaults: UserDefaults = .standard) {
        self.home = home
        pluginStore = PluginStore(home: home)
        self.library = library
        self.defaults = defaults
        preferences = Preferences.load(defaults)
        loadHistory()
        currentID = history.lastOpenedID
        items = library.state.onBoard(currentID)
        stacks = BoardStacks(items)
        restoreWallpaper()
        reloadPlugins()
        imageIndexing.start(self)
    }
    func refresh() {
        validatePrompter()
        var cleaned = history
        cleaned.prune(state)
        if cleaned != history { history = cleaned }
        if state.folder(currentID) == nil {
            currentID = Folder.inboxID
            selection.removeAll()
            camera = Camera()
            scrollY = 0
        }
        items = state.onBoard(currentID)
        selection.formIntersection(Set(items.map(\.id)))
        if pages.contains(.checklist), let marks = takeoutSelection {
            let valid = marks.intersection(inChecklist.map(\.id))
            if valid != marks {
                takeoutSelection = valid
                clearNotice()
            }
        }
        revision &+= 1
        if page == .search { query() }
        if surface != .hidden { checkOriginals() }
        host?.refreshChrome()
    }
    private func validatePrompter() {
        guard let floatingPrompter else { return }
        guard floatingPrompter.runtime.canUseBundledAction,
              let instance = state.pluginInstances[floatingPrompter.runtime.instance] else {
            floatingPrompter.close()
            return
        }
        floatingPrompter.runtime.update(instance)
    }
    func modify(_ change: () throws -> Void, success: String? = nil, undo: Bool = false) {
        do {
            try change()
            refresh()
            if let success { inform(success, action: undo ? .undo : nil) }
        } catch { warn(error) }
    }
    func saveSoon() {
        saveTimer?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.saveView() }
        saveTimer = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: task)
    }
    func saveView() {
        saveTimer?.cancel()
        guard surface != .hidden else { return }
        do { try library.savePosition(position, in: currentID) } catch { warn(error) }
    }
    func flush() {
        saveTimer?.cancel()
        saveDraft()
        saveView()
    }
    func open(
        _ id: UUID? = nil, as requested: Surface? = nil, screen: NSScreen? = nil,
        restoring: ReadingPosition? = nil, forSearch: Bool = false
    ) {
        guard host?.suspended != true, !outgoing else { return }
        if surface != .hidden {
            host?.finishPanelEditing()
            flush()
            guard editorError == nil || editor == nil else { return }
        }
        let interrupted = interruptedDraft
        // Changing presentation keeps the visible folder. A normal reveal also
        // works after relaunch, when only the per-library history is available.
        let destination = surface == .hidden ? history.lastOpenedID : currentID
        let target = interrupted?.folderID ?? id ?? destination
        guard let folder = state.folder(target) else { return }
        let restoreBoard = transferFromBoard != nil
        transferFromBoard = nil
        takingSearchResult = false
        history.didOpen(folder)
        if id != nil && !folder.isInbox && !folder.archived { lastDragFolder = nil }
        readingAnchor = nil
        readingIDs = []
        previewSequence = []
        atlasFocus = nil
        trayHover = nil
        if !forSearch {
            returnToSearch = nil
            search = SearchData()
        }
        if surface != .hidden && target != currentID { clearNotice() }
        indexing?.cancel()
        pages = []
        atlasLevel = .folders
        atlasPeriod = nil
        studioMotion.reset()
        editor = nil
        editorError = nil
        formError = nil
        pinned = false
        foundEntry = nil
        dropText = nil
        if currentID != target { canvas?.stopPlugins() }
        currentID = target
        resizeStart = nil
        items = state.onBoard(target)
        let saved = restoring ?? folder.position
        selection = Set(saved.selection).intersection(items.map(\.id))
        lastID = saved.selection.first
        anchor = lastID
        camera = saved.camera
        scrollY = saved.scrollY
        jump = nil
        let next =
            requested ?? (restoreBoard && restoring == nil ? .board : nil)
            ?? (restoring != nil
                ? (saved.onBoard ? Surface.board : .tray) : (surface == .hidden ? openingSurface : surface))
        if next == .board {
            if let screen = screen ?? host?.activeScreen ?? AppDelegate.pointerScreen { host?.positionBoard(on: screen) }
            ensureBoard()
        }
        surface = next
        host?.showMain(next, on: screen)
        checkOriginals()
        scrollRequest &+= 1
        if let interrupted {
            interruptedDraft = nil
            editor = interrupted
            capturedDraft = state.drafts[interrupted.key]
            push(.draft)
            saveDraft()
            if editorError == nil { inform("已保留上次中断的草稿") }
        }
    }
    func toggle(screen: NSScreen? = nil) {
        if surface == .hidden {
            open(as: openingSurface, screen: screen)
        } else if let host, host.boardInBackground {
            host.recallBoard()
        } else {
            collapse()
        }
    }
    func collapse(restoreFocus: Bool = true, immediately: Bool = false) {
        guard surface != .hidden else { return }
        if outgoing && !immediately {
            closeAfterDrag = true
            return
        }
        host?.finishPanelEditing()
        flush()
        if let error = editorError, editor != nil, !immediately {
            inform(error, error: true)
            return
        }
        if editorError != nil, let editor { interruptedDraft = editor }
        cancelRecognition()
        let source = surface
        trayHover = nil
        previewSequence = []
        readingIDs = []
        readingAnchor = nil
        host?.hideMain(source, restoreFocus: restoreFocus, immediately: immediately)
        surface = .hidden
        transferFromBoard = nil
        takingSearchResult = false
        studioMotion.reset()
        pinned = false
        pages = []
        editor = nil
        dropText = nil
        returnToSearch = nil
        foundEntry = nil
        indexing?.cancel()
        search = SearchData()
        checkTask?.cancel()
        if introduction { dismissIntroduction() }
        clearNotice()
        host?.refreshChrome()
    }
    func changeSurface() {
        guard page == nil, surface != .hidden else { return }
        saveView()
        let next: Surface = surface == .board ? .tray : .board
        let primary =
            selected.first(where: { $0.kind == .image }) ?? items.first(where: { $0.kind == .image }) ?? activeCard
            ?? items.first
        if next == .board {
            if let screen = host?.activeScreen ?? AppDelegate.pointerScreen { host?.positionBoard(on: screen) }
            ensureBoard()
        }
        pinned = false
        host?.transition(from: surface, to: next, hero: primary)
        if surface == next { preferences.lastModeIsTray = next == .tray }
        saveSoon()
    }
    func ensureBoard() {
        boardSize = host?.expectedBoardSize ?? boardSize
        do {
            let initial = pluginFrames.isEmpty && items.allSatisfy { $0.placement == nil }
            // All callers have already populated items. Avoid sorting the library
            // and rebuilding the same stacks twice on every return to the board.
            if items.contains(where: { $0.placement == nil }) {
                try library.ensureLayout(currentID, in: boardSize)
                items = state.onBoard(currentID)
            }
            let rects = boardPositions
            let bounds = CGRect(origin: .zero, size: boardSize)
            if initial && !rects.isEmpty {
                camera = BoardLayout.fit(rects, in: boardSize)
            } else if !rects.isEmpty && !rects.contains(where: { bounds.intersects(camera.project($0.rect)) }) {
                camera = BoardLayout.fit(rects, in: boardSize)
            }
        } catch { warn(error) }
    }
    /// A resize only changes the camera. Fit an existing overview into a narrower
    /// window, but keep the same reading point when the user zoomed into detail.
    func resizedBoard(to size: CGSize) {
        guard size != boardSize, size.width > 80, size.height > 90 else { return }
        let initial = resizeStart ?? (viewport: boardSize, camera: camera)
        resizeStart = initial
        boardSize = size
        guard surface == .board, !boardEmpty else { return }
        let rects = boardPositions
        let spread = rects.reduce(CGRect.null) { $0.union($1.rect) }
        guard !spread.isNull else { return }
        let image = initial.camera.project(spread)
        func fits(_ dimensions: CGSize) -> Bool {
            CGRect(x: 10, y: 10, width: dimensions.width - 20, height: dimensions.height - 62).contains(image)
        }
        fittingWindow = true
        defer { fittingWindow = false }
        if fits(size) {
            camera = initial.camera
        } else if fits(initial.viewport) {
            camera = BoardLayout.fit(rects, in: size, maximum: initial.camera.zoom)
        } else {
            var adjusted = initial.camera
            adjusted.x += (size.width - initial.viewport.width) / 2
            adjusted.y += (size.height - initial.viewport.height) / 2
            camera = adjusted
        }
        saveSoon()
    }
    func dismissIntroduction() {
        introduction = false
        preferences.introSeen = true
    }
    func finishLesson() {
        if !preferences.taught { preferences.taught = true }
        dismissIntroduction()
    }
    func push(_ next: Page) {
        if page == next { return }
        host?.finishPanelEditing()
        if page == .draft {
            saveDraft()
            guard editorError == nil else { return }
        }
        if next == .gallery, let first = pages.firstIndex(of: .gallery) {
            let discarded = pages.suffix(from: first + 1)
            if discarded.contains(.draft) {
                editor = nil
                capturedDraft = nil
            }
            if discarded.contains(.search) {
                indexing?.cancel()
                search = SearchData()
            }
            if discarded.contains(.timeline) { foundEntry = nil }
            previewSequence = []
            readingIDs = []
            pages = Array(pages.prefix(first + 1))
            formError = nil
            clearNotice()
            host?.focusPanel()
            host?.refreshChrome()
            return
        }
        if case .preview(let id) = next, !previewSequence.contains(id) {
            previewSequence = items.map(\.id)
        }
        if pages.isEmpty {
            if case .preview = next { saveSoon() } else { saveView() }
        }
        if next == .gallery { atlasGeneration &+= 1 }
        pages.append(next)
        formError = nil
        clearNotice()
        host?.refreshChrome()
        host?.focusPanel()
    }
    func back() {
        guard let page else {
            if returnToSearch != nil {
                resumeSearch()
            } else if readingAnchor != nil {
                returnToReading()
            } else {
                collapse()
            }
            return
        }
        host?.finishPanelEditing()
        if page == .draft {
            saveDraft()
            guard editorError == nil else { return }
            let recheck = editor?.purpose == .editCard
            editor = nil
            if recheck { checkOriginals() }
        }
        if page == .search {
            takingSearchResult = false
            indexing?.cancel()
            search = SearchData()
        }
        if page == .timeline { foundEntry = nil }
        if page == .gallery && rewindAtlas() { return }
        pages.removeLast()
        if transferFromBoard == page { restoreTransferBoard() }
        if page == .gallery {
            atlasLevel = .folders
            atlasPeriod = nil
            atlasFocus = nil
            studioMotion.reset()
        }
        if case .preview = page { previewSequence = [] }
        if case .reading = page { readingIDs = [] }
        formError = nil
        host?.focusPanel()
        host?.refreshChrome()
    }
    func clearPages() {
        host?.finishPanelEditing()
        if editor != nil {
            saveDraft()
            guard editorError == nil else { return }
        }
        if pages.contains(.gallery) {
            atlasLevel = .folders
            atlasPeriod = nil
            atlasFocus = nil
            studioMotion.reset()
        }
        previewSequence = []
        readingIDs = []
        pages = []
        takingSearchResult = false
        if transferFromBoard != nil { restoreTransferBoard() }
        editor = nil
        editorError = nil
        formError = nil
        host?.focusPanel()
        host?.refreshChrome()
    }
    // A cover can represent a single search hit or a selection made in the tray.
    // Only an explicit selection of the cover should add its other members.
    func selectedMember(of id: UUID) -> UUID? {
        if selection.contains(id) { return id }
        guard surface == .board, stacks.isFolded(id) else { return nil }
        return stacks.members(id).first(where: selection.contains)
    }
    func select(_ id: UUID, flags: NSEvent.ModifierFlags = [], dragging: Bool = false, single: Bool = false) {
        guard items.contains(where: { $0.id == id }) else { return }
        if dragging && selection.contains(id) { return }
        if !single && surface == .board && stacks.isFolded(id) && !flags.contains(.shift) {
            let members = Set(stacks.members(id))
            if flags.contains(.command) {
                if selection.isDisjoint(with: members) { selection.formUnion(members) } else { selection.subtract(members) }
            } else {
                selection = members
            }
            lastID = id
            anchor = id
            if camera.zoom < 0.5 { reveal(id) }
            saveSoon()
            return
        }
        if flags.contains(.shift), let root = anchor,
            let ids = selectionRange(from: root, to: id)
        {
            if flags.contains(.command) { selection.formUnion(ids) } else { selection = ids }
        } else if flags.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = id
        } else {
            selection = [id]
            anchor = id
        }
        lastID = id
        if surface == .board && camera.zoom < 0.5 { reveal(id) }
        saveSoon()
    }
    private func selectionRange(from root: UUID, to id: UUID) -> Set<UUID>? {
        let board = surface == .board
        let list = board ? spread : items
        let first = board ? stacks.cover(root) : root
        let last = board ? stacks.cover(id) : id
        guard let start = list.firstIndex(where: { $0.id == first }),
            let end = list.firstIndex(where: { $0.id == last }) else { return nil }
        let ids = Set(list[min(start, end)...max(start, end)].map(\.id))
        return board ? stacks.expanding(ids) : ids
    }
    func step(_ change: Int, extend: Bool) {
        let list = surface == .board ? spread : items
        guard !list.isEmpty else { return }
        let selectedID = activeCard?.id
        let cursor = surface == .board ? selectedID.map(stacks.cover) : selectedID
        let index = list.firstIndex { $0.id == cursor } ?? (change > 0 ? -1 : list.count)
        let id = list[min(max(0, index + change), list.count - 1)].id
        select(id, flags: extend ? .shift : [])
        reveal(id)
    }
    func reveal(_ id: UUID) {
        if surface == .board, let placement = items.first(where: { $0.id == stacks.cover(id) })?.placement {
            let rect = camera.project(placement.rect)
            let bounds = CGRect(origin: .zero, size: boardSize).insetBy(dx: 16, dy: 24)
            if !bounds.contains(rect) || camera.zoom < 0.5 {
                camera = BoardLayout.fit([placement], in: boardSize, maximum: max(1, camera.zoom))
            }
        } else {
            jump = id
            scrollRequest &+= 1
        }
        saveSoon()
    }
    func undo(_ redo: Bool = false) {
        let label = redo ? library.redoName : library.undoName
        guard let label else { return }
        // A menu or notice can arrive before the editor's delayed autosave.
        if editor != nil {
            host?.finishPanelEditing()
            saveDraft()
            guard editorError == nil else { return }
        }
        do {
            if redo { try library.redo() } else { try library.undo() }
            if state.folder(currentID) == nil, surface != .hidden { open(Folder.inboxID, as: surface) }
            refresh()
            if surface == .board { ensureBoard() }
            if case .preview(let id) = page, !items.contains(where: { $0.id == id }) { back() }
            inform((redo ? "已重做" : "已撤销") + "「" + label + "」")
        } catch { warn(error) }
    }
    func inform(
        _ text: String, error: Bool = false, action: NoticeAction? = nil, seconds: Double? = nil
    ) {
        guard host?.suspended != true else { return }
        noticeTimer?.cancel()
        let message = Notice(
            text: text, error: error, action: action,
            operationID: action == .undo ? library.undoID : nil)
        notice = message
        if surface == .hidden { quickNotice?(message) } else { host?.refreshChrome() }
        if !pausedNotice { expireNotice(seconds ?? (surface == .hidden ? 1.6 : (error || action == .report ? 9 : 3.5))) }
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: message.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
    func expireNotice(_ after: Double) {
        noticeTimer?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.clearNotice() }
        noticeTimer = task
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: task)
    }
    func pauseNotice(_ paused: Bool) {
        pausedNotice = paused
        if paused { noticeTimer?.cancel() } else if notice != nil { expireNotice(surface == .hidden ? 1.6 : 3) }
    }
    func clearNotice() {
        noticeTimer?.cancel()
        pausedNotice = false
        notice = nil
        quickCard = nil
        quickNotice?(nil)
        host?.refreshChrome()
    }
    func act(_ notice: Notice) {
        clearNotice()
        switch notice.action {
        case .undo:
            if notice.operationID == library.undoID { undo() } else { inform("已有更新的操作，请按顺序撤销。") }
        case .report:
            if surface == .hidden { open(as: .tray) }
            push(.report)
        case .relink(let id): reconnect(id)
        case .shortcut: host?.showSettings(tab: 1)
        case .backToReading: returnToReading()
        case nil: break
        }
    }
    func warn(_ error: Error) { inform(error.localizedDescription, error: true) }
}
