import Foundation

/// Receipts are per installation. Approval belongs to one library and never goes into backups.
public struct InstalledPlugin: Identifiable, Sendable {
    public var id: String { package.manifest.id }
    public var manifest: PluginManifest { package.manifest }
    public let package: PluginPackage
    public let installation: UUID
    public let enabled: Bool
}

public struct PluginStore: Sendable {
    private struct Receipt: Codable {
        let id, version, digest: String
        let installation: UUID
        var enabled: Bool
        func matches(_ package: PluginPackage) -> Bool {
            id == package.manifest.id && version == package.manifest.version && digest == package.digest
        }
    }
    private let root: URL
    public init(home: LibraryHome) { root = home.root.appendingPathComponent("Plugins", isDirectory: true) }

    private func directory(_ id: String, create: Bool = false) throws -> URL {
        guard PluginManifest.validID(id) else { throw LayerError("插件编号无效。") }
        let folder = root.appendingPathComponent(id, isDirectory: true)
        for url in [root, folder] {
            if create && !FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            }
            try PluginPackage.checkDirectory(url)
        }
        return folder
    }
    private func receipt(_ id: String) throws -> Receipt {
        let url = try directory(id).appendingPathComponent("current.json")
        let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: url))
        guard receipt.id == id, PluginManifest.validVersion(receipt.version) else { throw LayerError("插件安装记录无效。") }
        return receipt
    }
    private func write(_ record: Receipt) throws {
        let url = try directory(record.id).appendingPathComponent("current.json")
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
    }

    public func installed(_ id: String) throws -> InstalledPlugin {
        let record = try receipt(id)
        let package = try PluginPackage(reading: directory(id).appendingPathComponent(record.version, isDirectory: true))
        guard record.matches(package) else { throw LayerError("插件内容与安装时不同，已停止加载。请重新安装。") }
        return InstalledPlugin(package: package, installation: record.installation, enabled: record.enabled)
    }
    public var identifiers: [String] {
        guard (try? PluginPackage.checkDirectory(root)) != nil else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter(PluginManifest.validID).sorted()
    }

    @discardableResult
    public func install(_ package: PluginPackage) throws -> InstalledPlugin {
        let m = package.manifest, fm = FileManager.default
        let folder = try directory(m.id, create: true)
        let target = folder.appendingPathComponent(m.version, isDirectory: true)
        let hasReceipt = fm.fileExists(atPath: folder.appendingPathComponent("current.json").path)
        let old = hasReceipt ? try receipt(m.id) : nil
        if let old {
            guard m.version.compare(old.version, options: .numeric) != .orderedAscending else {
                throw LayerError("已安装较新版本 \(old.version)，未降级。")
            }
            if old.version == m.version {
                guard old.matches(package) else { throw LayerError("这个版本已安装且内容不同。请提升版本号再安装。") }
                // A healthy reinstall is a no-op. A damaged copy can only be
                // rebuilt from the exact package the receipt recorded.
                if let current = try? installed(m.id) { return current }
            }
        }
        let stage = folder.appendingPathComponent(".staging-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
        for (name, data) in package.files { try data.write(to: stage.appendingPathComponent(name), options: .withoutOverwriting) }
        let record = Receipt(id: m.id, version: m.version, digest: package.digest, installation: UUID(), enabled: old?.enabled ?? true)
        guard try record.matches(PluginPackage(reading: stage)) else { throw LayerError("插件写入校验失败。") }
        if old?.version == m.version {
            // Invalidate old grants before the replacement becomes executable.
            // Never run the version cleanup below against the repaired folder.
            try write(record)
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: stage, options: .usingNewMetadataOnly)
            } else {
                try fm.moveItem(at: stage, to: target)
            }
            return try installed(m.id)
        }
        // The receipt is the commit point. Nothing executing can observe a partial update.
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: stage, to: target)
        try write(record)
        if let old { try? fm.removeItem(at: folder.appendingPathComponent(old.version)) }
        return InstalledPlugin(package: package, installation: record.installation, enabled: record.enabled)
    }
    public func setEnabled(_ enabled: Bool, id: String) throws {
        var record = try receipt(id)
        record.enabled = enabled
        try write(record)
    }
    public func uninstall(_ id: String) throws {
        let folder = try directory(id)
        try FileManager.default.removeItem(at: folder)
    }

    public func grants(in library: LibraryPaths) -> [String: UUID] {
        let url = library.root.appendingPathComponent("PluginAccess.json")
        return (try? JSONDecoder().decode([String: UUID].self, from: Data(contentsOf: url))) ?? [:]
    }
    public func approve(_ plugin: InstalledPlugin, in library: LibraryPaths) throws {
        guard try receipt(plugin.id).installation == plugin.installation else { throw PluginSaveError.closed }
        var approvals = grants(in: library)
        approvals[plugin.id] = plugin.installation
        try JSONEncoder().encode(approvals).write(to: library.root.appendingPathComponent("PluginAccess.json"), options: .atomic)
    }
}
