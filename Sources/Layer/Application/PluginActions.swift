import AppKit
import LayerCore

/// Cache the exact bundled bytes for both installation review and host feature checks.
struct BundledPlugin: Identifiable {
    let id, name, symbol, summary: String
    let url: URL
    let package: PluginPackage
    var version: String { package.manifest.version }
    var digest: String { package.digest }
    var installTitle: String { "安装\(name)…" }

    static let all: [BundledPlugin] = [
        BundledPlugin("NightTrain", id: "studio.chen.night-train", name: "夜班列车",
                      symbol: "tram.fill", summary: "选一条线路，专注一程，到站收下车票。"),
        BundledPlugin("Teleprompter", id: "studio.chen.teleprompter", name: "提词器",
                      symbol: "text.viewfinder", summary: "悬浮置顶，切换应用继续读稿，随时调速和重读。"),
        BundledPlugin("Palette", id: "studio.chen.palette", name: "色卡配色收藏",
                      symbol: "paintpalette.fill", summary: "预览内置配色，收藏项目色卡，取用 HEX 或 RGB 色值。"),
    ].compactMap { $0 }

    private init?(_ resource: String, id: String, name: String, symbol: String, summary: String) {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "layerplugin"),
              let package = try? PluginPackage(directory: url),
              package.manifest.id == id, package.manifest.name == name else { return nil }
        self.id = id
        self.name = name
        self.symbol = symbol
        self.summary = summary
        self.url = url
        self.package = package
    }

    static func matches(_ tool: InstalledPlugin) -> Bool {
        all.contains { $0.id == tool.id && $0.digest == tool.package.digest }
    }

    static func update(for tool: InstalledPlugin) -> BundledPlugin? {
        all.first { $0.id == tool.id && $0.version.compare(tool.manifest.version, options: .numeric) == .orderedDescending }
    }

    static func symbol(for id: String) -> String {
        all.first { $0.id == id }?.symbol ?? "puzzlepiece.extension"
    }
}

extension Workspace {
    private var pluginUpgradeNote: String {
        "首次添加插件会升级当前资料库，Layer 1.3 及更早版本将无法打开它。建议先在「设置 → 存储与备份」中备份。"
    }
    var boardCount: String {
        let count = pluginFrames.count
        if count == 0 { return "\(items.count) 项" }
        return (items.isEmpty ? "" : "\(items.count) 项 · ") + "\(count) 个插件"
    }
    var pluginList: [InstalledPlugin] {
        installedPlugins.values.sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
    }
    var availablePlugins: [BundledPlugin] {
        BundledPlugin.all.filter { installedPlugins[$0.id] == nil }
    }
    func pluginTitle(_ p: PluginPlacement) -> String {
        guard let instance = state.pluginInstances[p.instanceID] else { return "插件" }
        return installedPlugins[instance.pluginID]?.manifest.name ?? instance.name
    }
    func places(for id: String) -> [PluginPlacement] {
        state.pluginPlacements.values.filter {
            state.activePlugin($0.id) != nil && state.pluginInstances[$0.instanceID]?.pluginID == id
        }.sorted { (state.folder($0.folderID)?.name ?? "") < (state.folder($1.folderID)?.name ?? "") }
    }
    func installLocalPlugin() {
        host?.directory(message: "选择包含 manifest.json 的 .layerplugin 文件夹", prompt: "检查插件", create: false) { url in
            self.reviewPlugin(url)
        }
    }

    func reviewPlugin(_ url: URL, bundled: Bool = false, add: Bool = false, point: CGPoint? = nil) {
        guard let host else { return }
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        do {
            let package: PluginPackage
            if bundled {
                guard let tool = BundledPlugin.all.first(where: { $0.url == url }) else {
                    throw LayerError("找不到随附插件，请重新安装 Layer。")
                }
                package = tool.package
            } else {
                package = try PluginPackage(directory: url)
            }
            let m = package.manifest
            let old = installedPlugins[m.id]
            let source = bundled ? "Layer 随附" : url.path(percentEncoded: false)
            let label = old == nil ? "安装" : "更新"
            let current = old.map { "已安装 \($0.manifest.version)。更新会影响所有资料库，其他资料库需要重新授权。\n" } ?? ""
            let access = state.pluginInstances.values.contains { $0.pluginID == m.id }
                ? "确认后可使用本资料库中此插件已有的数据。请核实来源，编号相同不代表作者相同。" : "请只安装你信任的插件。"
            let upgrade = add && state.pluginInstances.isEmpty ? "\n\n" + pluginUpgradeNote : ""
            guard host.confirm("\(label)「\(m.name)」 \(m.version)？",
                detail: "\(source)\n\(m.id) · \(package.digest.prefix(12))\n\n\(current)插件在本机运行，Layer 会拦截外部请求。\(access)\(upgrade)",
                action: add ? "安装并添加" : label) else { return }
            canvas?.stopPlugins(id: m.id)
            defer { reloadPlugins() }
            let installed = try pluginStore.install(package)
            try pluginStore.approve(installed, in: paths)
            if add {
                reloadPlugins()
                if installed.enabled { addPlugin(m.id, point: point, confirmedUpgrade: true) }
            }
        } catch { host.showProblem(error) }
    }
    @discardableResult func authorizePlugin(_ tool: InstalledPlugin) -> Bool {
        if pluginGrants[tool.id] == tool.installation { return true }
        guard host?.confirm("允许「\(tool.manifest.name)」使用本资料库的数据？",
            detail: "\(tool.id) · \(tool.manifest.version)\n只允许它读写本资料库中自己的插件数据。确认来源可信后再继续。", action: "允许") == true else { return false }
        do {
            try pluginStore.approve(tool, in: paths)
            reloadPlugins()
            return true
        } catch { host?.showProblem(error); return false }
    }
    func setPluginEnabled(_ tool: InstalledPlugin, _ enabled: Bool) {
        if enabled && !authorizePlugin(tool) { return }
        canvas?.stopPlugins(id: tool.id)
        do { try pluginStore.setEnabled(enabled, id: tool.id) } catch { host?.showProblem(error) }
        reloadPlugins()
    }
    func uninstallPlugin(_ id: String) {
        guard host?.confirm("卸载「\(installedPlugins[id]?.manifest.name ?? id)」？",
            detail: "这会移除这台 Mac 上的插件程序。所有资料库中的位置、设置和内容都会保留，重新安装并授权后可继续使用。",
            action: "卸载") == true else { return }
        canvas?.stopPlugins(id: id)
        do { try pluginStore.uninstall(id) } catch { host?.showProblem(error) }
        reloadPlugins()
    }
    func locatePlugin(_ id: UUID) {
        guard let p = state.activePlugin(id) else { return }
        if host?.showingSettings == true { host?.settings?.performClose(nil) }
        if currentID != p.folderID || surface != .board || page != nil { open(p.folderID, as: .board) }
        guard currentID == p.folderID, surface == .board else { return }
        selection = []
        if !CGRect(origin: .zero, size: boardSize).insetBy(dx: 12, dy: 12).contains(camera.project(p.position.rect)) || camera.zoom < 0.72 {
            camera = BoardLayout.fit([p.position], in: boardSize, maximum: 1)
        }
        canvas?.sync()
        canvas?.focusPlugin(id)
        saveSoon()
    }
    func addPlugin(_ id: String, use: PluginUse = .new, folder: UUID? = nil, point: CGPoint? = nil, confirmedUpgrade: Bool = false) {
        guard let tool = installedPlugins[id], tool.enabled, authorizePlugin(tool) else { return }
        let destination = folder ?? currentID
        guard let f = state.folder(destination), !f.archived else { inform("请先取消归档再添加插件", error: true); return }
        if state.pluginInstances.isEmpty && !confirmedUpgrade {
            guard host?.confirm("将「\(tool.manifest.name)」添加到「\(f.name)」？",
                                detail: pluginUpgradeNote, action: "升级并添加") == true else { return }
        }
        let camera = destination == currentID ? self.camera : f.position.camera
        let area = CGRect(origin: camera.unproject(.zero), size: CGSize(width: boardSize.width / camera.zoom, height: boardSize.height / camera.zoom))
        do {
            let previous = library.undoID
            let place = try library.putPlugin(tool.manifest, in: destination, use: use, viewport: area, point: point)
            refresh()
            locatePlugin(place)
            if previous == library.undoID { inform("这里已在使用同一份数据，已定位到原位置") }
        } catch { host?.showProblem(error) }
    }
    func populatePlugins(_ menu: NSMenu, point: CGPoint? = nil) {
        for plugin in pluginList where plugin.enabled {
            menu.command(plugin.manifest.name, symbol: BundledPlugin.symbol(for: plugin.id)) { [weak self] in
                self?.addPlugin(plugin.id, point: point)
            }
        }
        for tool in availablePlugins {
            menu.command(tool.installTitle, symbol: tool.symbol) { [weak self] in
                self?.reviewPlugin(tool.url, bundled: true, add: true, point: point)
            }
        }
        if !menu.items.isEmpty { menu.split() }
        menu.command("插件库…", symbol: "puzzlepiece.extension") { [weak self] in self?.host?.showSettings(tab: 3) }
        menu.command("安装本地插件…", symbol: "plus") { [weak self] in self?.installLocalPlugin() }
    }

    func placementMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let p = state.activePlugin(id), let instance = state.pluginInstances[p.instanceID] else { return menu }
        let siblings = state.uses(of: p.instanceID).filter { $0.id != id }
        if let tool = installedPlugins[instance.pluginID], tool.enabled, current.archived == false {
            let folders = [state.folder(Folder.inboxID)].compactMap { $0 } + state.collections()
            let use = menu.child("在其他空间使用")
            let move = menu.child("移到")
            for f in folders where f.id != p.folderID {
                let options = use.child(f.name)
                options.command("沿用设置 · 内容独立", symbol: "doc.on.doc") { [weak self] in
                    self?.addPlugin(tool.id, use: .settings(id), folder: f.id)
                }
                options.command("同步使用 · 共享设置和内容", symbol: "link") { [weak self] in
                    self?.addPlugin(tool.id, use: .linked(id), folder: f.id)
                }
                move.command(f.name) { [weak self] in self?.addPlugin(tool.id, use: .move(id), folder: f.id) }
            }
            if folders.count == 1 {
                for sub in [use, move] { sub.command("新建工作夹…") { [weak self] in self?.folderForm(.new) } }
            }
            if state.pluginPlacements.values.contains(where: { $0.id != id && $0.instanceID == p.instanceID }) {
                menu.command("转为独立使用", symbol: "link.badge.plus") { [weak self] in
                    guard let self else { return }
                    self.modify({ try self.library.separatePlugin(id, manifest: tool.manifest) }, success: "已独立保存当前设置和内容", undo: true)
                }
            }
            menu.split()
        }
        if !siblings.isEmpty {
            let others = menu.child("同步位置")
            for place in siblings {
                others.command(state.folder(place.folderID)?.name ?? "工作夹") { [weak self] in self?.locatePlugin(place.id) }
            }
        }
        menu.command("移到最前", symbol: "square.3.layers.3d.top.filled") { [weak self] in self?.orderPlugin(p, front: true) }
        menu.command("移到最后", symbol: "square.3.layers.3d.bottom.filled") { [weak self] in self?.orderPlugin(p, front: false) }
        menu.command("管理插件…", symbol: "gearshape") { [weak self] in self?.host?.showSettings(tab: 3) }
        menu.split()
        menu.command("从此空间移除", symbol: "minus.circle") { [weak self] in self?.removePluginPosition(id) }
        return menu
    }
    func removePluginPosition(_ id: UUID) {
        modify({ try library.removePlugin(id) }, success: "已移到最近删除，插件仍在插件库中", undo: true)
    }
    private func orderPlugin(_ p: PluginPlacement, front: Bool) {
        let levels = boardPositions.map(\.z)
        var position = p.position
        position.z = front ? (levels.max() ?? 0) + 1 : (levels.min() ?? 0) - 1
        modify({ try library.positionPlugin(p.id, in: currentID, at: position) })
    }
}
