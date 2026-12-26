#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    /// Drive the real modal panel without ever opening a destination picker.
    func inspectExportPreview() throws {
        guard let model, interactiveTest else { throw LayerError("导出预览检查需要独立工作区") }
        model.open(Folder.inboxID, as: .tray)
        let card = Card(kind: .quote, title: "展映安排", body: "周六 19:00", comment: "私人备注", source: "https://example.org")
        let draft = try ExternalExport.Draft([card], paths: model.paths)
        func review(_ code: UInt16?) throws -> ExportChoice? {
            let act = Timer(timeInterval: 0.35, repeats: false) { _ in
                MainActor.assumeIsolated {
                    guard let panel = NSApp.modalWindow, panel.title == "对外导出预览" else { return }
                    guard let code else { panel.performClose(nil); return }
                    let key = code == 36 ? "\r" : "\u{1b}"
                    if let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)
                    {
                        NSApp.sendEvent(event)
                    }
                }
            }
            let timeout = Timer(timeInterval: 3, repeats: false) { _ in
                MainActor.assumeIsolated { NSApp.abortModal() }
            }
            RunLoop.main.add(act, forMode: .modalPanel)
            RunLoop.main.add(timeout, forMode: .modalPanel)
            defer { act.invalidate(); timeout.invalidate() }
            let choice = chooseExport(draft)
            guard !act.isValid, timeout.isValid, !model.enteringSheet, NSApp.modalWindow == nil else {
                throw LayerError("导出预览没有响应按键或没有恢复窗口")
            }
            return choice
        }
        guard try review(53) == nil, try review(nil) == nil,
            case .external(let preview) = try review(36), preview.items.count == 1,
            preview.items[0].fields.isEmpty, preview.items[0].content == card.body
        else { throw LayerError("导出预览取消或默认导出内容异常") }
        print("QA export preview Escape, close, reopen, Return and private defaults passed")
    }
}
#endif
