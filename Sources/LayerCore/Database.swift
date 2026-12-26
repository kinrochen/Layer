import Darwin
import Foundation
import SQLite3

/// Only generated identifiers become path components under the private library.
public struct LibraryPaths: Equatable, Sendable {
    public let root: URL
    public var database: URL { root.appendingPathComponent("Layer.sqlite") }
    public var assets: URL { root.appendingPathComponent("Images", isDirectory: true) }
    public var cache: URL { root.appendingPathComponent("Previews", isDirectory: true) }
    public var pending: URL { root.appendingPathComponent("Pending", isDirectory: true) }
    public var outgoing: URL { root.appendingPathComponent("Outgoing", isDirectory: true) }
    public init(root: URL) { self.root = root }
    public func prepare() throws {
        for url in [root, assets, pending, cache, outgoing] {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attributes.isDirectory == true, attributes.isSymbolicLink != true else {
                throw LayerError("资料库目录不是普通文件夹。为保护原件，操作已停止。")
            }
        }
    }
    public func url(_ file: ImageFile) -> URL { assets.appendingPathComponent(file.resourceName) }
    public func thumbnail(_ image: ImageFile) -> URL { cache.appendingPathComponent(image.hash + ".png") }
}

public struct LibraryHome: Sendable {
    public let root: URL
    private var libraryRoot: URL { root.appendingPathComponent("Libraries", isDirectory: true) }
    private var pointer: URL { root.appendingPathComponent("Current") }
    public init(root: URL) { self.root = root }
    public static func local() throws -> LibraryHome {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return LibraryHome(root: support.appendingPathComponent("Layer", isDirectory: true))
    }
    public func paths(for id: UUID) -> LibraryPaths {
        LibraryPaths(root: libraryRoot.appendingPathComponent(id.uuidString, isDirectory: true))
    }
    public var currentID: UUID? {
        guard let name = try? String(contentsOf: pointer, encoding: .utf8) else { return nil }
        return UUID(uuidString: name.stripped)
    }
    public func select(_ id: UUID) throws {
        guard FileManager.default.fileExists(atPath: paths(for: id).database.path) else {
            throw LayerError("找不到对应的资料库。")
        }
        try id.uuidString.write(to: pointer, atomically: true, encoding: .utf8)
    }
    public func open() throws -> Library {
        if let id = currentID {
            let paths = paths(for: id)
            guard FileManager.default.fileExists(atPath: paths.database.path) else {
                throw LayerError("资料库文件不在原位。请从备份恢复或选择其他资料库。")
            }
            return try Library(paths: paths)
        }
        guard !FileManager.default.fileExists(atPath: pointer.path), available.isEmpty else {
            throw LayerError("无法确定上次使用的资料库，请重新选择。")
        }
        let id = UUID()
        let library = try Library(paths: paths(for: id))
        try select(id)
        return library
    }
    public var available: [(id: UUID, date: Date)] {
        let dirs =
            (try? FileManager.default.contentsOfDirectory(
                at: libraryRoot, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        return dirs.compactMap { dir -> (id: UUID, date: Date)? in
            guard let id = UUID(uuidString: dir.lastPathComponent),
                FileManager.default.fileExists(atPath: paths(for: id).database.path)
            else { return nil }
            return (id, (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }
}

/// A delta touches only changed rows. An undo never rolls back an entire copy of the library.
struct Edit<Key: Hashable, Value: Equatable> {
    let key: Key
    let before, after: Value?
    static func between(_ lhs: [Key: Value], _ rhs: [Key: Value]) -> [Edit] {
        var edits = [Edit]()
        for (key, value) in rhs where lhs[key] != value {
            edits.append(Edit(key: key, before: lhs[key], after: value))
        }
        for (key, value) in lhs where rhs[key] == nil {
            edits.append(Edit(key: key, before: value, after: nil))
        }
        return edits
    }
}

struct Changes {
    let id = UUID()
    let title: String
    let folders: [Edit<UUID, Folder>]
    let cards: [Edit<UUID, Card>]
    let entries: [Edit<UUID, Entry>]
    let drafts: [Edit<String, Draft>]
    var instances: [Edit<UUID, PluginInstance>]
    let placements: [Edit<UUID, PluginPlacement>]
    var isEmpty: Bool { folders.isEmpty && cards.isEmpty && entries.isEmpty && drafts.isEmpty && instances.isEmpty && placements.isEmpty }
    init(_ title: String, _ a: LibraryState, _ b: LibraryState, onlyDrafts: Bool = false) {
        self.title = title
        folders = onlyDrafts ? [] : Edit.between(a.folders, b.folders)
        cards = onlyDrafts ? [] : Edit.between(a.cards, b.cards)
        entries = onlyDrafts ? [] : Edit.between(a.entries, b.entries)
        instances = onlyDrafts ? [] : Edit.between(a.pluginInstances, b.pluginInstances)
        placements = onlyDrafts ? [] : Edit.between(a.pluginPlacements, b.pluginPlacements)
        drafts = Edit.between(a.drafts, b.drafts)
    }

    func applying(to state: LibraryState, reverse: Bool) -> LibraryState {
        var output = state
        for e in folders {
            var dest = reverse ? e.before : e.after
            if e.before != nil && e.after != nil, let current = state.folders[e.key] {
                // Browsing, zoom and selection are not editing commands.
                dest?.position = current.position
            }
            output.folders[e.key] = dest
        }
        for e in cards {
            var dest = reverse ? e.before : e.after
            if e.before?.original == e.after?.original, let current = state.cards[e.key] {
                dest?.original = current.original
                // A background rename may have happened since a move or layout edit.
                if current.kind == .file && e.before?.modified == e.after?.modified {
                    dest?.title = current.title
                    dest?.modified = current.modified
                }
            }
            output.cards[e.key] = dest
        }
        for e in entries { output.entries[e.key] = reverse ? e.before : e.after }
        for e in instances { output.pluginInstances[e.key] = reverse ? e.before : e.after }
        for e in placements { output.pluginPlacements[e.key] = reverse ? e.before : e.after }
        for e in drafts {
            if state.drafts[e.key] == (reverse ? e.after : e.before) {
                output.drafts[e.key] = reverse ? e.before : e.after
            }
        }
        // An in-progress revision can be newer than the operation being undone.
        // Keep its text, but follow the item back to its actual container.
        for edit in cards {
            let key = Draft.Purpose.editCard.rawValue + edit.key.uuidString
            guard let card = output.cards[edit.key] else { continue }
            output.drafts[key]?.folderID = card.folderID
            if edit.before?.original != edit.after?.original, let previous = state.cards[edit.key] {
                output.drafts[key]?.followReference(from: previous, to: card)
            }
        }
        for edit in entries {
            let key = Draft.Purpose.editEntry.rawValue + edit.key.uuidString
            if let owner = output.entries[edit.key]?.folderID { output.drafts[key]?.folderID = owner }
        }
        return output
    }
}

final class Database {
    private var db: OpaquePointer?
    private var lockFD: Int32 = -1
    private let encoder = PropertyListEncoder()
    private let decoder = PropertyListDecoder()
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private var diagnostic: LayerError {
        let code = sqlite3_errcode(db)
        switch code {
        case SQLITE_FULL: return LayerError("磁盘空间不足，未能保存。请腾出空间后重试。")
        case SQLITE_READONLY, SQLITE_PERM: return LayerError("资料库不可写，请检查存储位置的访问权限。")
        case SQLITE_CORRUPT, SQLITE_NOTADB: return LayerError("资料库校验失败。请从可信的备份恢复到新库。")
        default: return LayerError("未能读写资料库（错误 \(code)）。已保留原有记录。")
        }
    }
    init(paths: LibraryPaths) throws {
        try paths.prepare()
        lockFD = Darwin.open(paths.root.appendingPathComponent(".writer").path, O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            throw LayerError("资料库正在使用中，或当前无法访问。请退出另一个 Layer 后再试。")
        }
        guard
            sqlite3_open_v2(
                paths.database.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
                == SQLITE_OK
        else { throw diagnostic }
        sqlite3_busy_timeout(db, 1500)
        try execute("PRAGMA trusted_schema=OFF")
        let version = try scalar("PRAGMA user_version")
        guard version == "0" || version == "1" || version == "2" else { throw LayerError("资料库来自更高版本的 Layer。请升级后打开。") }
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA synchronous=FULL")
        try execute("PRAGMA secure_delete=ON")
        if version == "0" {
            try execute(
                "BEGIN IMMEDIATE; CREATE TABLE IF NOT EXISTS records(kind INTEGER NOT NULL, id TEXT NOT NULL, value BLOB NOT NULL, PRIMARY KEY(kind,id)) WITHOUT ROWID; PRAGMA user_version=1; COMMIT"
            )
        }
        guard try scalar("PRAGMA quick_check(1)") == "ok" else { throw LayerError("资料库未通过完整性检查，原文件已保留。") }
        encoder.outputFormat = .binary
    }
    deinit {
        if db != nil { sqlite3_close_v2(db) }
        if lockFD >= 0 { Darwin.close(lockFD) }
    }
    private func scalar(_ sql: String) throws -> String {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let s = sqlite3_column_text(statement, 0) else { throw diagnostic }
        return String(cString: s)
    }
    func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw diagnostic }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw diagnostic }
        return statement
    }
    func read() throws -> LibraryState {
        let stmt = try prepare("SELECT kind, id, value FROM records")
        defer { sqlite3_finalize(stmt) }
        var state = LibraryState()
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2),
                let rawKey = sqlite3_column_text(stmt, 1)
            else { throw diagnostic }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2)))
            let key = String(cString: rawKey)
            let invalid = LayerError("有一条记录损坏，现有资料未改变。")
            switch sqlite3_column_int(stmt, 0) {
            case 0:
                let f = try decoder.decode(Folder.self, from: data)
                guard f.id.uuidString == key, f.position.isValid else { throw invalid }
                state.folders[f.id] = f
            case 1:
                let c = try decoder.decode(Card.self, from: data)
                guard c.id.uuidString == key, c.image?.isValid != false, c.placement?.isValid != false,
                    c.rank > 0, c.rank < Int64.max / 2
                else { throw invalid }
                state.cards[c.id] = c
            case 2:
                let e = try decoder.decode(Entry.self, from: data)
                guard e.id.uuidString == key else { throw invalid }
                state.entries[e.id] = e
            case 3:
                let d = try decoder.decode(Draft.self, from: data)
                guard d.key == key else { throw invalid }
                state.drafts[d.key] = d
            case 4:
                let instance = try decoder.decode(PluginInstance.self, from: data)
                guard instance.id.uuidString == key else { throw invalid }
                state.pluginInstances[instance.id] = instance
            case 5:
                let p = try decoder.decode(PluginPlacement.self, from: data)
                guard p.id.uuidString == key else { throw invalid }
                state.pluginPlacements[p.id] = p
            default: throw invalid
            }
        }
        try state.validatePlugins()
        return state
    }
    func commit(_ changes: Changes) throws {
        guard !changes.isEmpty else { return }
        guard changes.folders.allSatisfy({ $0.after?.position.isValid != false }),
            changes.cards.allSatisfy({ edit in
                guard let card = edit.after else { return true }
                return card.placement?.isValid != false && card.image?.isValid != false
                    && card.rank > 0 && card.rank < Int64.max / 2
            })
        else { throw LayerError("资料位置或排序无效，未写入更改。") }
        let up = try prepare("INSERT OR REPLACE INTO records(kind, id, value) VALUES(?, ?, ?)")
        defer { sqlite3_finalize(up) }
        let del = try prepare("DELETE FROM records WHERE kind = ? AND id = ?")
        defer { sqlite3_finalize(del) }
        func write<V: Encodable>(_ value: V?, _ kind: Int32, _ id: String) throws {
            let stmt = value == nil ? del : up
            defer {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
            }
            guard sqlite3_bind_int(stmt, 1, kind) == SQLITE_OK,
                sqlite3_bind_text(stmt, 2, id, -1, transient) == SQLITE_OK
            else { throw diagnostic }
            if let value {
                let data = try encoder.encode(value)
                let status = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32($0.count), transient) }
                guard status == SQLITE_OK else { throw diagnostic }
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw diagnostic }
        }
        try execute("BEGIN IMMEDIATE")
        do {
            for e in changes.folders { try write(e.after, 0, e.key.uuidString) }
            for e in changes.cards { try write(e.after, 1, e.key.uuidString) }
            for e in changes.entries { try write(e.after, 2, e.key.uuidString) }
            for e in changes.drafts { try write(e.after, 3, e.key) }
            if changes.instances.contains(where: { $0.before == nil }) { try execute("PRAGMA user_version=2") }
            for e in changes.instances { try write(e.after, 4, e.key.uuidString) }
            for e in changes.placements { try write(e.after, 5, e.key.uuidString) }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
