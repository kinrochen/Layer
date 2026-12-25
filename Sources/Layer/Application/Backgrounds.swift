import AppKit
import LayerCore
import UniformTypeIdentifiers

extension Workspace {
    func chooseBackdrop(_ mode: StudioBackdrop) {
        if mode == .custom && wallpaperPreview == nil {
            chooseWallpaperFile()
        } else {
            wallpaperProblem = nil
            preferences.backdrop = mode
        }
    }
    func chooseWallpaperFile(_ dialog: NSOpenPanel? = nil) {
        guard !wallpaperBusy, let host, !enteringSheet else { return }
        let panel = dialog ?? NSOpenPanel()
        panel.title = "选取背景图片"
        panel.prompt = "用作背景"
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        host.runPanel(panel) {
            if let url = panel.url { importWallpaper(url) }
        }
    }
    func importWallpaper(_ url: URL) {
        guard !wallpaperBusy else { return }
        let store = WallpaperStore(home: home)
        let initial = preferences.backdrop
        wallpaperProblem = nil
        wallpaperBusy = true
        Task {
            do {
                let (image, preview) = try await Task.detached(priority: .userInitiated) {
                    let image = try store.replace(from: url)
                    return (image, (try? store.read(preview: true)) ?? image)
                }.value
                wallpaperPreview = NSImage(cgImage: preview, size: .zero)
                if preferences.backdrop == initial { preferences.backdrop = .custom }
                wallpaperImage =
                    surface == .board && preferences.backdrop == .custom
                    ? NSImage(cgImage: image, size: .zero) : nil
            } catch {
                wallpaperError(error)
            }
            wallpaperBusy = false
            loadWallpaperIfNeeded()
        }
    }
    func removeWallpaper() {
        guard !wallpaperBusy else { return }
        do {
            try WallpaperStore(home: home).remove()
            wallpaperPreview = nil
            wallpaperImage = nil
            wallpaperProblem = nil
            if preferences.backdrop == .custom { preferences.backdrop = .ridge }
        } catch {
            wallpaperError(error)
        }
    }
    func restoreWallpaper() {
        guard WallpaperStore(home: home).exists else {
            if preferences.backdrop == .custom { preferences.backdrop = .ridge }
            return
        }
        readWallpaper(preview: true)
    }
    func loadWallpaperIfNeeded() {
        guard surface == .board, preferences.backdrop == .custom, wallpaperPreview != nil,
            wallpaperImage == nil, !wallpaperBusy
        else { return }
        readWallpaper(preview: false)
    }
    // Settings and an idle menu-bar process need only a small thumbnail. The
    // full-size image shares the canvas's cache lifetime.
    private func readWallpaper(preview: Bool) {
        let store = WallpaperStore(home: home)
        wallpaperBusy = true
        Task {
            do {
                let image = try await Task.detached(priority: preview ? .utility : .userInitiated) {
                    try store.read(preview: preview)
                }.value
                if preview {
                    wallpaperPreview = NSImage(cgImage: image, size: .zero)
                } else if surface == .board && preferences.backdrop == .custom {
                    wallpaperImage = NSImage(cgImage: image, size: .zero)
                }
            } catch {
                if preferences.backdrop == .custom { preferences.backdrop = .ridge }
                wallpaperPreview = nil
                wallpaperProblem = "上次的背景图片已不可用，请重新选取。"
            }
            wallpaperBusy = false
            if preview { loadWallpaperIfNeeded() }
        }
    }
    private func wallpaperError(_ error: Error) {
        wallpaperProblem = error.localizedDescription
        if host?.showingSettings != true { warn(error) }
    }
}
