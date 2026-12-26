import Foundation

public struct BackupCounts: Codable, Equatable, Sendable {
    public let folders: Int, cards: Int, entries: Int, images: Int
    public internal(set) var plugins: Int? = nil
    public var summary: String {
        "\(folders) 个工作夹、\(cards) 项资料、\(entries) 条续记、\(images) 份图片副本"
            + (plugins.map { "、\($0) 份插件数据" } ?? "")
    }
}

/// Binds the user's confirmation to the exact manifest which was inspected.
public struct BackupReview: Sendable {
    public let counts: BackupCounts
    fileprivate let checksum: String
}

private struct Manifest: Codable {
    let version: Int
    let created: Date
    let folders: [Folder]
    let cards: [Card]
    let entries: [Entry]
    let counts: BackupCounts
    let instances: [PluginInstance]?
    let placements: [PluginPlacement]?
    init(_ state: LibraryState) {
        let active = state.pluginPlacements.values.filter { $0.deletedAt == nil && state.folder($0.folderID) != nil }
        let ids = Set(active.map(\.instanceID))
        version = active.isEmpty ? 1 : 2
        placements = active.isEmpty ? nil : active.sorted { $0.id.uuidString < $1.id.uuidString }
        instances = active.isEmpty ? nil : ids.compactMap { state.pluginInstances[$0] }.sorted { $0.id.uuidString < $1.id.uuidString }
        created = Date()
        let visible = state.cards.values.filter { $0.deletedAt == nil && state.folder($0.folderID) != nil }
        let membership = Dictionary(grouping: visible, by: \.folderID)
        folders = state.folders.values.filter { $0.deletedAt == nil }.map { f in
            var copy = f
            let members = Set((membership[f.id] ?? []).map(\.id))
            if let cover = f.coverID, !members.contains(cover) { copy.coverID = nil }
            copy.position.selection = copy.position.selection.filter(members.contains)
            return copy
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        cards = visible.map { card in
            var portable = card
            portable.original?.identity = nil
            portable.original?.bookmark = nil
            return portable
        }.sorted { $0.rank > $1.rank }
        entries = state.entries.values.filter { $0.deletedAt == nil && state.folder($0.folderID) != nil }.sorted {
            $0.created < $1.created
        }
        counts = BackupCounts(
            folders: folders.count - 1, cards: cards.count, entries: entries.count,
            images: Set(cards.compactMap(\.image)).count, plugins: instances?.count)
    }
    func checkedState() throws -> LibraryState {
        guard (version == 1 && instances == nil && placements == nil) ||
            (version == 2 && instances != nil && placements != nil) else { throw LayerError("备份版本 \(version) 不兼容。请用对应版本的 Layer 打开。") }
        let images = Set(cards.compactMap(\.image))
        guard
            counts
                == BackupCounts(
                    folders: folders.count - 1, cards: cards.count, entries: entries.count, images: images.count, plugins: instances?.count),
            Set(images.map(\.resourceName)).count == images.count
        else { throw LayerError("备份中的资料数量不一致。") }
        var state = LibraryState()
        var allIDs = Set<UUID>(), ranks = Set<Int64>(), names = Set<String>()
        for f in folders {
            let p = f.position
            guard allIDs.insert(f.id).inserted, f.deletedAt == nil, !f.name.stripped.isEmpty, f.name.count <= 100,
                names.insert(f.name).inserted, !f.name.contains(where: \.isNewline),
                p.isValid, f.modified.timeIntervalSinceReferenceDate.isFinite
            else {
                throw LayerError("工作夹名称、编号或视图无效。")
            }
            state.folders[f.id] = f
        }
        guard let inbox = state.folder(Folder.inboxID), !inbox.archived, inbox.name == "暂存区" else {
            throw LayerError("未找到有效的暂存区。")
        }
        for c in cards {
            guard allIDs.insert(c.id).inserted, state.folder(c.folderID) != nil, c.deletedAt == nil,
                c.original?.identity == nil, c.original?.bookmark == nil,
                c.rank > 0, c.rank < Int64.max / 2, ranks.insert(c.rank).inserted,
                c.body.utf8.count <= Limits.textBytes, !c.title.isEmpty, c.title.count <= Limits.titleLength,
                c.comment.utf8.count <= Limits.textBytes,
                c.source.map({ Addresses.web($0) != nil }) ?? true
            else {
                throw LayerError("资料编号、格式或归属校验失败。")
            }
            if c.placement?.isValid == false { throw LayerError("工作台包含无效的卡片位置。") }
            if let name = c.original?.name {
                guard name == (name as NSString).lastPathComponent, !["", ".", ".."].contains(name), !name.contains("\0"),
                    c.original!.size >= 0, c.original?.pixels?.isValid ?? true
                else { throw LayerError("附件文件名或大小无效。") }
            }
            guard (c.kind == .image) == (c.image != nil), (c.kind.isAttachment == (c.original != nil)),
                c.image?.isValid ?? true
            else { throw LayerError("图片或引用记录不完整。") }
            if c.kind == .link, Addresses.web(c.body) == nil { throw LayerError("备份中发现无效网址。") }
            if c.kind.isText && c.body.stripped.isEmpty { throw LayerError("备份中发现空白文本。") }
            state.cards[c.id] = c
        }
        for f in folders {
            let targets = f.position.selection + [f.coverID].compactMap { $0 }
            guard targets.allSatisfy({ state.cards[$0]?.folderID == f.id }) else { throw LayerError("工作夹与封面不匹配。") }
        }
        for e in entries {
            guard allIDs.insert(e.id).inserted, state.folder(e.folderID) != nil,
                Set(e.cardIDs ?? []).count == (e.cardIDs?.count ?? 0),
                e.deletedAt == nil, !e.body.stripped.isEmpty, e.body.utf8.count <= Limits.textBytes
            else {
                throw LayerError("备份中的续记无效。")
            }
            state.entries[e.id] = e
        }
        for instance in instances ?? [] {
            guard allIDs.insert(instance.id).inserted else { throw LayerError("插件数据编号重复。") }
            state.pluginInstances[instance.id] = instance
        }
        for p in placements ?? [] {
            guard allIDs.insert(p.id).inserted, p.deletedAt == nil, state.folder(p.folderID) != nil else {
                throw LayerError("备份中的插件位置或归属无效。")
            }
            state.pluginPlacements[p.id] = p
        }
        try state.validatePlugins()
        return state
    }
}

public enum Portable {
    public static let omissions = "不包含引用原件、插件程序与授权、访问凭据、未提交的草稿和最近删除的内容。请保存到可信位置。"
    public static func checklist(_ cards: [Card]) -> String {
        cards.map(\.listText).joined(separator: "\n\n")
    }
    private static func ensure(_ url: URL, directory: Bool) throws {
        let v = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey])
        guard v.isSymbolicLink != true, v.isAliasFile != true, directory ? v.isDirectory == true : v.isRegularFile == true
        else {
            throw LayerError("备份包含替身、符号链接或不支持的对象。")
        }
    }
    private static func read(_ url: URL, limit: Int) throws -> Data {
        try ensure(url, directory: false)
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= limit else {
            throw LayerError("备份文件大小异常。")
        }
        let bytes = try Data(contentsOf: url)
        guard bytes.count == size else { throw LayerError("备份文件在读取过程中已改变。") }
        return bytes
    }
    public static func safeName(_ raw: String, fallback: String) -> String {
        let input = raw.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(
            separator: "-")
        let plain = input.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
        guard !plain.isEmpty else { return fallback }
        var safe = plain
        if safe.utf8.count > 180 {
            let suffix = (plain as NSString).pathExtension
            safe = ""
            for char in plain {
                if safe.utf8.count + String(char).utf8.count > 154 { break }
                safe.append(char)
            }
            if !suffix.isEmpty && suffix.utf8.count < 24 { safe += "." + suffix }
        }
        return safe.isEmpty ? fallback : safe
    }
    private static func writeDirectory(in parent: URL, name: String, action: (URL) throws -> Void) throws -> URL {
        try Task.checkCancellation()
        let manager = FileManager.default
        let stage = parent.appendingPathComponent(".Layer-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { if manager.fileExists(atPath: stage.path) { try? manager.removeItem(at: stage) } }
        try action(stage)
        try Task.checkCancellation()
        var final = parent.appendingPathComponent(name, isDirectory: true), i = 2
        while manager.fileExists(atPath: final.path) {
            try Task.checkCancellation()
            final = parent.appendingPathComponent(name + " \(i)", isDirectory: true)
            i += 1
        }
        try manager.moveItem(at: stage, to: final)
        return final
    }
    static func exportImage(_ file: ImageFile, paths: LibraryPaths) throws -> Data {
        guard file.isValid else { throw LayerError("找不到图片副本。") }
        let data = try read(paths.url(file), limit: Limits.imageBytes)
        guard data.count == file.byteCount, Media.checksum(data) == file.hash else { throw LayerError("图片副本校验失败。") }
        return data
    }
    public static func export(_ preview: ExternalExport, into directory: URL) throws -> URL {
        try writeDirectory(in: directory, name: ExternalExport.folderName) { staging in
            let document = staging.appendingPathComponent(ExternalExport.documentName)
            try Data().write(to: document, options: .withoutOverwriting)
            let output = try FileHandle(forWritingTo: document)
            defer { try? output.close() }
            for item in preview.items {
                try Task.checkCancellation()
                try output.write(contentsOf: Data(item.markdown.utf8))
                if let picture = item.picture {
                    let url = staging.appendingPathComponent(picture.path)
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let data = try picture.data()
                    try Task.checkCancellation()
                    try data.write(to: url, options: .withoutOverwriting)
                }
            }
            try output.synchronize()
        }
    }
    public static func export(_ cards: [Card], title: String, paths: LibraryPaths, into directory: URL) throws -> URL {
        guard !cards.isEmpty else { throw LayerError("请先选择要导出的资料。") }
        return try writeDirectory(in: directory, name: safeName(title, fallback: "Layer") + " · 导出") { staging in
            let images = staging.appendingPathComponent("Images", isDirectory: true)
            var document = "# \(title)\n\n", missing = [String]()
            for (idx, card) in cards.enumerated() {
                if Task.isCancelled { throw CancellationError() }
                document += "## \(card.title)\n\n"
                switch card.kind {
                case .note, .quote: document += card.body
                case .link: document += "<\(card.body)>"
                case .image:
                    guard let file = card.image else { throw LayerError("找不到图片副本。") }
                    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
                    let filename = "\(idx + 1)-\(file.hash.prefix(12)).\(file.format)"
                    let data = try exportImage(file, paths: paths)
                    try data.write(to: images.appendingPathComponent(filename))
                    document += "![\(card.filename.replacingOccurrences(of: "]", with: "\\]"))](Images/\(filename))"
                case .file:
                    let linked = References.resolve(card.original) != nil
                    document += "\(card.filename) · 仅引用" + (linked ? "" : " · 原件暂不可用")
                    if !linked { missing.append("- " + card.filename) }
                }
                if let source = card.source { document += "\n\n来源 <\(source)>" }
                if !card.comment.isEmpty { document += "\n\n备注\n\n" + card.comment }
                document += "\n\n"
            }
            document += "---\n\n工作夹导出不含插件数据。\n" + omissions + "\n"
            try document.write(to: staging.appendingPathComponent("资料.md"), atomically: true, encoding: .utf8)
            let report = missing.isEmpty ? "没有缺失的原件。" : missing.joined(separator: "\n")
            try ("# 缺失引用\n\n" + report + "\n").write(
                to: staging.appendingPathComponent("缺失引用.md"), atomically: true, encoding: .utf8)
        }
    }

    public static func backup(_ state: LibraryState, paths: LibraryPaths, into directory: URL) throws -> URL {
        try Task.checkCancellation()
        let manifest = Manifest(state)
        _ = try manifest.checkedState()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Layer 备份 " + fmt.string(from: manifest.created)
        return try writeDirectory(in: directory, name: name) { staging in
            let images = staging.appendingPathComponent("Images", isDirectory: true)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: false)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            let data = try encoder.encode(manifest)
            try Task.checkCancellation()
            guard data.count <= 256_000_000 else { throw LayerError("资料库清单超过 256 MB，请先分批导出。") }
            try data.write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
            try Media.checksum(data).write(
                to: staging.appendingPathComponent("manifest.sha256"), atomically: true, encoding: .utf8)
            for image in Set(manifest.cards.compactMap(\.image)) {
                if Task.isCancelled { throw CancellationError() }
                let data = try read(paths.url(image), limit: Limits.imageBytes)
                guard data.count == image.byteCount, Media.checksum(data) == image.hash else {
                    throw LayerError("图片副本不完整，备份未完成。")
                }
                try data.write(to: images.appendingPathComponent(image.resourceName), options: .atomic)
            }
            try ("Layer 资料库备份\n\n" + manifest.counts.summary + "\n\n" + omissions + "\n导入后，请重新定位引用文件。\n")
                .write(to: staging.appendingPathComponent("说明.txt"), atomically: true, encoding: .utf8)
        }
    }

    private static func readManifest(_ folder: URL) throws -> (Manifest, String) {
        try Task.checkCancellation()
        try ensure(folder, directory: true)
        let data = try read(folder.appendingPathComponent("manifest.json"), limit: 256_000_000)
        let checksum = try read(folder.appendingPathComponent("manifest.sha256"), limit: 128)
        let digest = Media.checksum(data)
        try Task.checkCancellation()
        guard digest == String(data: checksum, encoding: .utf8)?.stripped else {
            throw LayerError("备份清单校验失败，现有资料未改变。")
        }
        do { return (try JSONDecoder().decode(Manifest.self, from: data), digest) } catch {
            throw LayerError("清单格式不兼容或缺少必要字段。")
        }
    }
    @discardableResult
    private static func verifyImages(_ state: LibraryState, folder: URL, copyTo: LibraryPaths?) throws -> Int {
        try Task.checkCancellation()
        let root = folder.appendingPathComponent("Images", isDirectory: true)
        try ensure(root, directory: true)
        let images = Set(state.cards.values.compactMap(\.image))
        let files = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        guard Set(files.map(\.lastPathComponent)) == Set(images.map(\.resourceName)) else {
            throw LayerError("图片副本缺失或数量不符，请选择完整的备份文件夹。")
        }
        for image in images {
            if Task.isCancelled { throw CancellationError() }
            try autoreleasepool {
                let bytes = try read(root.appendingPathComponent(image.resourceName), limit: Limits.imageBytes)
                guard bytes.count == image.byteCount, try Media.inspect(bytes).0 == image else {
                    throw LayerError("备份中的图片校验失败，原资料库未改变。")
                }
                try Task.checkCancellation()
                if let paths = copyTo { try bytes.write(to: paths.url(image), options: .atomic) }
            }
        }
        return images.count
    }
    public static func verify(_ folder: URL) throws -> BackupCounts {
        try review(folder).counts
    }
    public static func review(_ folder: URL) throws -> BackupReview {
        let (manifest, digest) = try readManifest(folder)
        try verifyImages(manifest.checkedState(), folder: folder, copyTo: nil)
        return BackupReview(counts: manifest.counts, checksum: digest)
    }
    /// Always stage a complete, independent library. Only the caller can make it current.
    public static func restore(
        _ folder: URL, home: LibraryHome, expected: BackupCounts? = nil, reviewed: BackupReview? = nil
    ) throws -> UUID {
        let (manifest, digest) = try readManifest(folder)
        guard expected == nil || manifest.counts == expected, reviewed == nil || reviewed?.checksum == digest else {
            throw LayerError("备份内容已变化，请重新校验。")
        }
        let data = try manifest.checkedState()
        try Task.checkCancellation()
        let id = UUID()
        let paths = home.paths(for: id)
        let temp = LibraryPaths(
            root: paths.root.deletingLastPathComponent().appendingPathComponent(
                ".restoring-\(id.uuidString)", isDirectory: true))
        defer {
            if FileManager.default.fileExists(atPath: temp.root.path) { try? FileManager.default.removeItem(at: temp.root) }
        }
        try temp.prepare()
        try verifyImages(data, folder: folder, copyTo: temp)
        try Task.checkCancellation()
        try autoreleasepool {
            let db = try Database(paths: temp)
            try db.commit(Changes("还原资料库", LibraryState(), data))
            guard try db.read() == data else { throw LayerError("写入校验失败，原资料库未改变。") }
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temp.root, to: paths.root)
        return id
    }
}
