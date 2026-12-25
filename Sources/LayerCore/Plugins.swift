import Foundation

public struct PluginInstance: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let pluginID, name: String
    public let stateVersion: Int
    public private(set) var revision: Int
    public private(set) var state: PluginState

    init(_ manifest: PluginManifest, state: PluginState) {
        id = UUID()
        pluginID = manifest.id
        name = manifest.name
        stateVersion = 1
        revision = 0
        self.state = state
    }
    var isValid: Bool {
        PluginManifest.validID(pluginID) && PluginManifest.validName(name) && stateVersion == 1
            && (0...9_007_199_254_740_991).contains(revision)
    }
    mutating func submit(_ value: PluginState, revision expected: Int) throws {
        guard revision == expected else { throw PluginSaveError.conflict }
        guard revision < 9_007_199_254_740_991 else { throw PluginSaveError.invalid }
        revision += 1
        state = value
    }
}

public struct PluginPlacement: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public internal(set) var instanceID, folderID: UUID
    /// The manifest describes the content. The frame includes a separate native title bar.
    public var position: Placement
    public internal(set) var deletedAt: Date?
    public static let titleHeight = 36.0
    var isValid: Bool {
        var content = position
        content.height -= Self.titleHeight
        return content.isValid && (deletedAt?.timeIntervalSinceReferenceDate.isFinite ?? true)
    }
}

public enum PluginUse: Sendable {
    case new, settings(UUID), linked(UUID), move(UUID)
}

public extension LibraryState {
    func plugins(in folderID: UUID) -> [PluginPlacement] {
        guard folder(folderID) != nil else { return [] }
        return pluginPlacements.values.filter { $0.folderID == folderID && $0.deletedAt == nil }
            .sorted { $0.position.z == $1.position.z ? $0.id.uuidString < $1.id.uuidString : $0.position.z < $1.position.z }
    }
    func activePlugin(_ id: UUID) -> PluginPlacement? {
        guard let p = pluginPlacements[id], p.deletedAt == nil, folder(p.folderID) != nil else { return nil }
        return p
    }
    func uses(of instanceID: UUID) -> [PluginPlacement] {
        pluginPlacements.values.filter { $0.instanceID == instanceID && activePlugin($0.id) != nil }
    }
    func boardPositions(_ folderID: UUID) -> [Placement] {
        onBoard(folderID).compactMap(\.placement) + plugins(in: folderID).map(\.position)
    }
    internal func validatePlugins() throws {
        var byFolder = [UUID: Set<UUID>]()
        var used = Set<UUID>()
        for p in pluginPlacements.values {
            guard p.isValid, pluginInstances[p.instanceID] != nil,
                p.deletedAt != nil || (folders[p.folderID] != nil && byFolder[p.folderID, default: []].insert(p.instanceID).inserted)
            else { throw LayerError("插件位置重复、越界或引用了不存在的数据。") }
            used.insert(p.instanceID)
        }
        guard used.count == pluginInstances.count, pluginInstances.values.allSatisfy(\.isValid) else {
            throw LayerError("插件数据或数据版本无效。")
        }
    }
}

public extension Library {
    @discardableResult
    func putPlugin(_ manifest: PluginManifest, in folder: UUID, use: PluginUse = .new,
                   viewport: CGRect, point: CGPoint? = nil) throws -> UUID {
        guard state.folder(folder)?.archived == false else { throw LayerError("请选择未归档的工作夹。") }
        let instance: PluginInstance
        var moved: PluginPlacement?
        switch use {
        case .new: instance = PluginInstance(manifest, state: manifest.defaults)
        case .settings(let id), .linked(let id), .move(let id):
            guard let source = state.activePlugin(id), let prior = state.pluginInstances[source.instanceID],
                prior.pluginID == manifest.id else { throw PluginSaveError.closed }
            if case .settings = use {
                let fresh = try PluginState(settings: prior.state.object["settings"]!, data: manifest.defaults.object["data"]!)
                instance = PluginInstance(manifest, state: fresh)
            } else {
                if let existing = state.plugins(in: folder).first(where: { $0.instanceID == prior.id }) { return existing.id }
                instance = prior
                if case .move = use { moved = source }
            }
        }
        let existing = state.boardPositions(folder)
        let width = moved?.position.width ?? Double(manifest.width)
        let height = moved?.position.height ?? (Double(manifest.height) + PluginPlacement.titleHeight)
        let center = point ?? CGPoint(x: viewport.midX, y: viewport.midY)
        var frame = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        if point == nil && existing.contains(where: { $0.rect.intersects(frame) }) {
            frame.origin = CGPoint(x: viewport.minX + 24, y: viewport.minY + 24)
            for _ in 0...(existing.count * 2) {
                let hit = existing.filter { $0.rect.intersects(frame.insetBy(dx: -12, dy: -12)) }
                guard let right = hit.map(\.rect.maxX).max(), let bottom = hit.map(\.rect.maxY).max() else { break }
                if right + 48 + width <= viewport.maxX { frame.origin.x = right + 24 }
                else { frame.origin = CGPoint(x: viewport.minX + 24, y: bottom + 24) }
            }
        }
        let p = PluginPlacement(id: moved?.id ?? UUID(), instanceID: instance.id, folderID: folder,
                                position: Placement(frame, z: (existing.map(\.z).max() ?? -1) + 1))
        return try change(moved == nil ? "添加插件" : "移动插件") { next in
            next.pluginInstances[instance.id] = instance
            next.pluginPlacements[p.id] = p
            if let moved { next.folders[moved.folderID]?.modified = Date() }
            next.folders[folder]?.modified = Date()
            return p.id
        }
    }
    func separatePlugin(_ id: UUID, manifest: PluginManifest) throws {
        guard let p = state.activePlugin(id), let original = state.pluginInstances[p.instanceID],
            original.pluginID == manifest.id,
            state.pluginPlacements.values.contains(where: { $0.id != id && $0.instanceID == p.instanceID })
        else { throw LayerError("该插件已经独立使用。") }
        let copy = PluginInstance(manifest, state: original.state)
        try change("转为独立使用") { next in
            next.pluginInstances[copy.id] = copy
            next.pluginPlacements[id]?.instanceID = copy.id
        }
    }
    func positionPlugin(_ id: UUID, in folder: UUID, at position: Placement) throws {
        guard let p = state.activePlugin(id), p.folderID == folder, p.position != position else { return }
        try change("调整插件位置与尺寸") { next in
            next.pluginPlacements[id]?.position = position
            next.folders[folder]?.modified = Date()
        }
    }
    func removePlugin(_ id: UUID, at time: Date = Date()) throws {
        guard let p = state.activePlugin(id) else { throw PluginSaveError.closed }
        try change("移除插件") { next in
            next.pluginPlacements[id]?.deletedAt = time
            next.folders[p.folderID]?.modified = time
        }
    }
    @discardableResult
    func savePlugin(_ value: PluginState, placement: UUID, instance: UUID, baseRevision: Int) throws -> PluginInstance {
        guard let p = state.activePlugin(placement), p.instanceID == instance,
            state.folder(p.folderID)?.archived == false, var current = state.pluginInstances[instance]
        else { throw PluginSaveError.closed }
        try current.submit(value, revision: baseRevision)
        // State writes are not layout edits. They must neither undo an unrelated move nor clear redo.
        try change("保存插件内容", undoable: false) { $0.pluginInstances[instance] = current }
        return current
    }
}
