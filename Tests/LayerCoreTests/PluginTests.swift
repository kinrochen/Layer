import XCTest
@testable import LayerCore

final class PluginTests: XCTestCase {
    private var home: LibraryHome!
    private var db: Library!
    private var package: PluginPackage!
    private var template: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PluginKit/templates/AspectRatio.layerplugin")
    }
    private let viewport = CGRect(x: 120, y: -30, width: 980, height: 640)
    private let inbox = Folder.inboxID
    private var manifest: PluginManifest { package.manifest }

    override func setUpWithError() throws {
        home = LibraryHome(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        db = try home.open()
        package = try PluginPackage(directory: template)
    }
    override func tearDownWithError() throws {
        db = nil
        if let home { try? FileManager.default.removeItem(at: home.root) }
    }
    private func add(_ folder: UUID, _ use: PluginUse = .new) throws -> UUID {
        try db.putPlugin(manifest, in: folder, use: use, viewport: viewport)
    }
    private func get(_ position: UUID) throws -> PluginInstance {
        let p = try XCTUnwrap(db.state.pluginPlacements[position])
        return try XCTUnwrap(db.state.pluginInstances[p.instanceID])
    }
    @discardableResult private func edit(_ position: UUID, _ width: Int) throws -> PluginInstance {
        let prior = try get(position)
        let value = try PluginState(settings: ["ratio": "4:3"], data: ["width": width, "empty": NSNull()])
        return try db.savePlugin(value, placement: position, instance: prior.id, baseRevision: prior.revision)
    }

    func testReuseSaveConflictMoveDetachAndUndo() throws {
        let other = try db.createFolder("视频")
        let a = try add(inbox)
        let saved = try edit(a, 1600)
        try db.undo()
        XCTAssertTrue(db.state.pluginInstances.isEmpty)
        try db.redo()
        XCTAssertEqual(try get(a), saved)
        let linked = try add(other, .linked(a))
        let independent = try add(other, .settings(a))
        let fresh = try add(other)
        XCTAssertEqual(try get(fresh).state, manifest.defaults)
        XCTAssertEqual(try get(independent).state, try PluginState(settings: ["ratio":"4:3"], data: ["width":1920]))
        XCTAssertEqual(try add(other, .linked(a)), linked)
        XCTAssertEqual(try add(other, .move(a)), linked)
        XCTAssertEqual(db.state.activePlugin(a)?.folderID, inbox)
        let latest = try edit(linked, 1280)
        XCTAssertThrowsError(try db.savePlugin(saved.state, placement: a, instance: saved.id, baseRevision: 1)) {
            XCTAssertEqual($0 as? PluginSaveError, .conflict)
        }
        XCTAssertEqual(try get(a), latest)
        try db.separatePlugin(linked, manifest: manifest)
        let separate = try edit(linked, 720)
        XCTAssertEqual(try get(a), latest)
        XCTAssertNotEqual(separate.id, saved.id)
        try db.undo()
        XCTAssertEqual(try get(linked), latest)
        try db.redo()
        XCTAssertEqual(try get(linked), separate)
        XCTAssertEqual(try add(inbox, .move(linked)), linked)
        XCTAssertEqual(db.state.activePlugin(linked)?.folderID, inbox)
        let layout = db.state.pluginPlacements
        db = nil
        db = try home.open()
        XCTAssertEqual(db.state.pluginPlacements, layout)
        XCTAssertEqual(try get(linked), separate)
    }

    func testTrashRestoreSharedAndIndependentExpiry() throws {
        let folder = try db.createFolder("设计")
        let a = try add(folder)
        let b = try add(inbox, .linked(a))
        let c = try add(folder)
        let date = Date()
        try db.removeFolder(folder, at: date)
        XCTAssertEqual(db.state.trash.count, 1)
        XCTAssertThrowsError(try edit(a, 5))
        let newest = try edit(b, 1280)
        try db.restore(XCTUnwrap(db.state.trash.first))
        XCTAssertEqual(try get(a), newest)
        try db.removeFolder(folder, at: date)
        try db.purge(expiredBefore: date)
        XCTAssertNil(db.state.pluginPlacements[c])
        XCTAssertEqual(db.state.pluginInstances.count, 1)
        try db.removePlugin(b)
        try db.restore(XCTUnwrap(db.state.trash.first))
        XCTAssertEqual(try get(b), newest)
        try db.removePlugin(b)
        try db.emptyTrash()
        XCTAssertTrue(db.state.pluginInstances.isEmpty)
    }

    func testBackupIsolatedGrantsAndArchive() throws {
        let empty = try Portable.backup(db.state, paths: db.paths, into: home.root)
        XCTAssertNil(try Portable.verify(empty).plugins)
        let old = try Portable.restore(empty, home: home)
        XCTAssertTrue(try Library(paths: home.paths(for: old)).state.pluginInstances.isEmpty)
        let store = PluginStore(home: home)
        let installed = try store.install(package)
        try store.approve(installed, in: db.paths)
        let folder = try db.createFolder("归档")
        let position = try add(folder)
        let shared = try add(inbox, .linked(position))
        let obsolete = try add(inbox)
        try db.removePlugin(obsolete)
        try db.archive(folder, archived: true)
        XCTAssertThrowsError(try edit(position, 200))
        let value = try edit(shared, 100)
        let backup = try Portable.backup(db.state, paths: db.paths, into: home.root)
        XCTAssertEqual(try Portable.verify(backup).plugins, 1)
        let id = try Portable.restore(backup, home: home)
        let other = try Library(paths: home.paths(for: id))
        XCTAssertEqual(other.state.pluginInstances[value.id], value)
        XCTAssertEqual(other.state.uses(of: value.id).count, 2)
        XCTAssertTrue(store.grants(in: other.paths).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Plugins").path))
    }

    func testLibraryIndependentInstallationAndReceipt() throws {
        let store = PluginStore(home: home), id = manifest.id
        let first = try store.install(package)
        try store.approve(first, in: db.paths)
        let p = try add(inbox)
        try store.setEnabled(false, id: id)
        XCTAssertFalse(try store.installed(id).enabled)
        try store.setEnabled(true, id: id)
        XCTAssertEqual(try store.installed(id).installation, first.installation)
        let script = home.root.appendingPathComponent("Plugins/\(id)/1.0.0/main.js")
        try (package.script + "\n").write(to: script, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.installed(id))
        try store.uninstall(id)
        XCTAssertEqual(try get(p).state, manifest.defaults)
        let replacement = try store.install(package)
        XCTAssertNotEqual(replacement.installation, store.grants(in: db.paths)[id])
        XCTAssertThrowsError(try store.approve(first, in: db.paths))
        XCTAssertThrowsError(try store.uninstall("../Libraries"))
    }

    func testSameVersionRepairRequiresOriginalPackageAndFreshApproval() throws {
        let store = PluginStore(home: home), id = manifest.id
        let first = try store.install(package)
        let position = try add(inbox)
        let saved = try edit(position, 1280)
        try store.approve(first, in: db.paths)
        try store.setEnabled(false, id: id)
        XCTAssertEqual(try store.install(package).installation, first.installation)

        let folder = home.root.appendingPathComponent("Plugins/\(id)/\(manifest.version)")
        let copy = home.root.appendingPathComponent("Modified.layerplugin")
        try (package.script + "\n").write(to: folder.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
        try FileManager.default.copyItem(at: folder, to: copy)
        let changed = try PluginPackage(directory: copy)
        XCTAssertThrowsError(try store.install(changed))
        XCTAssertThrowsError(try store.installed(id))

        let repaired = try store.install(package)
        XCTAssertEqual(repaired.package.digest, package.digest)
        XCTAssertFalse(repaired.enabled)
        XCTAssertNotEqual(repaired.installation, first.installation)
        XCTAssertNotEqual(store.grants(in: db.paths)[id], repaired.installation)
        XCTAssertThrowsError(try store.approve(first, in: db.paths))
        try store.approve(repaired, in: db.paths)
        XCTAssertEqual(try get(position), saved)
        try FileManager.default.removeItem(at: folder)
        XCTAssertEqual(try store.install(package).package.digest, package.digest)
        try Data("invalid".utf8).write(to: folder.deletingLastPathComponent().appendingPathComponent("current.json"))
        XCTAssertThrowsError(try store.install(package))
    }

    func testInvalidPackageAndState() throws {
        let copy = home.root.appendingPathComponent("My.layerplugin")
        try FileManager.default.copyItem(at: template, to: copy)
        for (name, bad) in [
            ("manifest.json", "{\"id\":\"other\"," + String(String(decoding: package.files["manifest.json"]!, as: UTF8.self).dropFirst())),
            ("main.js", "export function mount() {}"),
            ("main.js", package.script + "\nunknown("),
            ("view.html", "<div><input type=\"file\"/></div>"),
            ("style.css", "@import 'external.css';")
        ] {
            let file = copy.appendingPathComponent(name)
            try bad.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try PluginPackage(directory: copy), name)
            try package.files[name]?.write(to: file)
        }
        try FileManager.default.createSymbolicLink(at: copy.appendingPathComponent("extra"), withDestinationURL: template)
        XCTAssertThrowsError(try PluginPackage(directory: copy))
        XCTAssertThrowsError(try PluginState(settings: [:], data: ["constructor": 0]))
        XCTAssertThrowsError(try PluginState(settings: [:], data: ["a": String(repeating:"字", count: 12000)]))
        XCTAssertThrowsError(try PluginState(settings: [], data: [:]))
    }
}
