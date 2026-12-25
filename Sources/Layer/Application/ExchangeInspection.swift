#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    func exchangeInspection(verifyOnly: Bool) throws {
        guard let model, let token = ProcessInfo.processInfo.environment["LAYER_QA_TOKEN"], UUID(uuidString: token) != nil
        else {
            throw LayerError("外部传输测试需要独立标识")
        }
        func board(_ name: String) -> NSPasteboard {
            NSPasteboard(name: NSPasteboard.Name("cn.chenstudio.Layer.exchange.\(token).\(name)"))
        }
        func send(_ cards: [Card], _ name: String) throws { try Exchange.send(cards, paths: model.paths, to: board(name)) }
        if verifyOnly {
            let cards = model.state.list(Folder.inboxID)
            guard cards.count == 4, let pdf = cards.first(where: { $0.kind == .file }),
                let lease = References.resolve(pdf.original),
                try Data(contentsOf: lease.url).starts(with: Data("%PDF".utf8))
            else {
                throw LayerError("跨进程交付的文件在重启后不可读取")
            }
            print("QA external bookmark reopened")
            return
        }
        let input = try Exchange.read(board("in"))
        guard input.count == 4 else { throw LayerError("外部格式被重复计入或遗漏，实际 \(input.count) 项。") }
        let prepared = try Intake(paths: model.paths).prepare(input)
        for failure in prepared.failures { print("QA input failure \(failure.reason)") }
        guard prepared.accepted.map(\.card.kind) == [.image, .quote, .link, .file] else {
            throw LayerError("沙盒来源未能完整接收。\(prepared.accepted.map(\.card.kind))")
        }
        let result = try model.library.insert(prepared, into: Folder.inboxID)
        guard result.added.count == 4 else { throw LayerError("跨进程传输写入失败") }
        let cards = model.state.list(Folder.inboxID)
        try send([cards[0]], "picture")
        try send([cards[1]], "text")
        try send([cards[2]], "link")
        try send([cards[3]], "reference")
        try send([cards[1], cards[2]], "merged")
        try send([cards[0], cards[3]], "files")
        let drag = try Exchange.representations([cards[0]], paths: model.paths, dragging: true)
        let pb = board("drag")
        pb.clearContents()
        guard pb.writeObjects(drag.items) else { throw LayerError("拖出格式写入失败") }
        print("QA external representations produced")
    }
}
#endif
