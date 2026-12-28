import CryptoKit
import Foundation
import LayerCore
import Security

/// Lives outside Libraries, so switching, exporting and restoring a library never
/// move clipboard content. Only encrypted bytes are written to the file system.
actor ClipboardArchive {
    nonisolated let file: URL
    private let service: String
    private var key: SymmetricKey?

    init(root: URL, service: String = (Bundle.main.bundleIdentifier ?? "Layer") + ".clipboard") {
        file = root.appendingPathComponent("Clipboard", isDirectory: true).appendingPathComponent("History")
        self.service = service
    }

    private func encryptionKey(create: Bool) throws -> SymmetricKey {
        if let key { return key }
        // Use the local login keychain. Never generate a replacement if the key
        // for an existing archive is unavailable or access has been denied.
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "ClipboardHistory"
        ]
        var query = item
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        let result: SymmetricKey
        if status == errSecSuccess, let data = value as? Data, data.count == 32 {
            result = SymmetricKey(data: data)
        } else if status == errSecItemNotFound && create {
            result = SymmetricKey(size: .bits256)
            var add = item
            add[kSecValueData as String] = result.withUnsafeBytes { Data($0) }
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
                throw LayerError("无法在钥匙串中保存剪贴板密钥。")
            }
        } else {
            throw LayerError("无法从钥匙串读取剪贴板密钥。")
        }
        key = result
        return result
    }

    func load() throws -> ClipboardHistory.Snapshot? {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: file)
        } catch CocoaError.fileReadNoSuchFile { return nil }
        defer { try? handle.close() }
        let limit = ClipboardHistory.encodedByteLimit + 28 // AES.GCM nonce + tag
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit else {
            throw LayerError("剪贴板历史文件无效。")
        }
        let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: encryptionKey(create: false))
        return try ClipboardHistory.Snapshot(data: bytes)
    }

    func save(_ snapshot: ClipboardHistory.Snapshot?) throws {
        try Task.checkCancellation()
        let manager = FileManager.default
        guard let snapshot else {
            do { try manager.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
            return
        }
        var directory = file.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        let box = try AES.GCM.seal(snapshot.encoded(), using: encryptionKey(create: true))
        guard let data = box.combined else { throw LayerError("无法加密剪贴板历史。") }
        try data.write(to: file, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
