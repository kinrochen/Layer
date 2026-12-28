#if DEBUG || LAYER_QA
import AppKit
import LayerCore
import Security

extension AppDelegate {
    /// Launch Services does not forward QA arguments from a sandbox. Keep both
    /// instances on the same disposable container, including a failed handoff.
    func configureClipboardRestartTest(afterRestart: Bool) {
        let prefix = "cn.chenstudio.Layer.historyqa.restart."
        guard let id = Bundle.main.bundleIdentifier, id.hasPrefix(prefix),
              let token = UUID(uuidString: String(id.dropFirst(prefix.count))) else { return }
        setenv("LAYER_QA_ROOT", "container", 1)
        setenv("LAYER_QA_TOKEN", token.uuidString, 1)
        setenv("LAYER_QA_WORKLOAD", afterRestart ? "clipboard-reopen" : "clipboard-restart", 1)
    }

    /// Run twice with the same isolated root and test bundle. Exercise the real
    /// keychain under a disposable service, never the login's Layer history.
    func inspectClipboardArchive(_ root: URL, reopen: Bool) async throws {
        guard interactiveTest, UUID(uuidString: ProcessInfo.processInfo.environment["LAYER_QA_TOKEN"] ?? "") != nil,
              let identifier = Bundle.main.bundleIdentifier, identifier.hasPrefix("cn.chenstudio.Layer.historyqa")
        else { throw LayerError("需要独立的剪贴板历史测试应用") }
        let service = identifier + "." + root.lastPathComponent
        let archive = ClipboardArchive(root: root, service: service)
        let board = NSPasteboard.withUniqueName()
        let history = ClipboardHistory(board: board)
        clipboard = ClipboardController(host: self, history: history)
        defer {
            if reopen {
                history.stop()
                board.releaseGlobally()
                let item: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: "ClipboardHistory"
                ]
                SecItemDelete(item as CFDictionary)
            }
        }
        func check(_ condition: Bool, _ detail: String) throws {
            if !condition { throw LayerError("剪贴板保存 · " + detail) }
        }
        func waitForLoad() async throws {
            for _ in 0..<400 where history.isRestoring { try await Task.sleep(for: .milliseconds(25)) }
            try check(!history.isRestoring, "恢复历史超时")
        }
        let marker = "LayerClipboardArchive-QA-0123456789"
        history.attach(archive)
        if !reopen {
            try await ClipboardHistory.inspect()
            history.start()
            try Exchange.copyString(marker, to: board)
            history.capture()
            try check(await history.flushArchive(), history.archiveIssue ?? "保存失败")
            guard let first = history.entries.first else { throw LayerError("未捕获文字") }
            history.togglePin(first.id)
            guard let image = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
            else { throw LayerError("无法准备测试图片") }
            board.clearContents()
            board.setData(try Media.png(image), forType: .png)
            history.capture()
            try check(history.hasPendingSave && history.entries.count == 2, "退出前缺少待保存的图片")
            print("QA clipboard exiting with pinned text and pending image save")
            return
        }

        try check(history.canClear && history.entries.isEmpty, "关闭时提前读取历史或无法清空")
        let sealed = try Data(contentsOf: archive.file)
        try check(sealed.range(of: Data(marker.utf8)) == nil && !sealed.starts(with: "bplist".utf8), "磁盘中含有明文")
        try Exchange.copyString("退出期间", to: board)
        let change = board.changeCount
        history.start()
        try await waitForLoad()
        history.capture()
        try check(history.archiveIssue == nil && history.entries.count == 2 && history.entries.first?.title == marker
            && history.entries.first?.isPinned == true && history.entries.last?.thumbnail != nil
            && board.changeCount == change, "跨进程恢复后记录、顺序、图片或剪贴板错误")
        print("QA clipboard encrypted quit/reopen preserved pin, image and pasteboard")
        model.preferences.clipboardShortcut.enabled = true
        sleep(.screenLock)
        sleep()
        wake()
        try check(!history.isRecording && suspended, "尚未解锁就开始记录")
        try Exchange.copyString("锁屏期间", to: board)
        wake(.screenLock)
        history.capture()
        model.preferences.clipboardShortcut.enabled = false
        try Exchange.copyString("停用期间", to: board)
        model.preferences.clipboardShortcut.enabled = true
        history.capture()
        try check(history.entries.count == 2 && history.entries.first?.isPinned == true
            && history.entries.last?.thumbnail != nil && history.isRecording, "锁屏或停用时记录发生变化")
        print("QA clipboard lock, sleep, wake while locked, unlock and opt-out passed")
        history.stop()
        var damaged = sealed
        damaged[0] ^= 1
        try damaged.write(to: archive.file, options: .atomic)
        let other = ClipboardHistory(board: board)
        other.attach(archive)
        other.start()
        while other.isRestoring { try await Task.sleep(for: .milliseconds(25)) }
        try Exchange.copyString("不能覆盖旧文件", to: board)
        other.capture()
        let unchanged = try Data(contentsOf: archive.file)
        try check(other.archiveIssue != nil && other.entries.isEmpty && unchanged == damaged, "异常存档被覆盖")
        other.stop()
        try sealed.write(to: archive.file, options: .atomic)
        history.start()
        try Exchange.copyString("清空前最后一次复制", to: board)
        history.capture()
        await Task.yield()
        clipboard.reset()
        clipboard.clear()
        try check(await history.flushArchive() && !FileManager.default.fileExists(atPath: archive.file.path),
                  "停用后主动清空被旧写入覆盖")
        print("QA clipboard corrupt archive protection and clear during pending save passed")
    }
}
#endif
