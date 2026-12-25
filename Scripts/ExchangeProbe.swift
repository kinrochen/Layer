import AppKit
import Foundation

/// Independent sender and reader; intentionally doesn't import LayerCore.
@main
enum TestProbe {
    enum Failure: Error { case invalid(String) }

    @MainActor static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("PROBE FAILED \(error)\n".utf8))
            exit(1)
        }
    }
    @MainActor private static func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        guard let token = ProcessInfo.processInfo.environment["LAYER_QA_TOKEN"], UUID(uuidString: token) != nil,
            let original = Bundle.main.url(forResource: "Tide", withExtension: "png"),
            let document = Bundle.main.url(forResource: "Guide", withExtension: "pdf")
        else { throw Failure.invalid("fixture") }
        func board(_ name: String) -> NSPasteboard {
            NSPasteboard(name: NSPasteboard.Name("cn.chenstudio.Layer.exchange.\(token).\(name)"))
        }
        let snippet = "夜场时间\n保留换行与标点。", href = "https://tide.example/festival?day=2#today"
        let title = "展映日程"
        let titleType = NSPasteboard.PasteboardType("public.url-name")
        let png = try Data(contentsOf: original), pdf = try Data(contentsOf: document)
        switch CommandLine.arguments.last {
        case "write":
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(token, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let page = root.appendingPathComponent("Film.pdf")
            try pdf.write(to: page, options: .atomic)
            let image = NSPasteboardItem()
            image.setData(png, forType: .png)
            image.setString("https://tide.example/asset", forType: .URL)
            let quote = NSPasteboardItem()
            quote.setString(snippet, forType: .string)
            let link = NSPasteboardItem()
            link.setString(href, forType: .URL)
            link.setString(title, forType: titleType)
            link.setString(href, forType: .string)
            link.setData(png, forType: .png)
            let input = board("in")
            input.clearContents()
            guard input.writeObjects([image, quote, link, page as NSURL]) else { throw Failure.invalid("write") }
            print("PROBE supplied four objects")
        case "read":
            func files(_ name: String) throws -> [Data] {
                let pb = board(name)
                guard
                    let items = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
                else {
                    throw Failure.invalid("file-url \(name)")
                }
                return try items.map { url in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url)
                }
            }
            guard board("picture").data(forType: .png) == png,
                board("text").string(forType: .string) == snippet,
                board("link").string(forType: .URL) == href,
                board("link").string(forType: titleType) == title,
                board("merged").string(forType: .string) == snippet + "\n\n" + href
            else { throw Failure.invalid("value mismatch") }
            print("PROBE received image, quote, URL, merged text")
            guard try files("reference") == [pdf], try files("files") == [png, pdf],
                try files("drag") == [png], board("drag").data(forType: .png) == png
            else { throw Failure.invalid("attachment mismatch") }
            print("PROBE received reference, multiple files, drag copy")
        case "clear":
            for name in ["in", "picture", "text", "link", "reference", "merged", "files", "drag"] {
                board(name).releaseGlobally()
            }
            let page = FileManager.default.temporaryDirectory.appendingPathComponent(token, isDirectory: true)
                .appendingPathComponent("Film.pdf")
            if FileManager.default.fileExists(atPath: page.path) { try FileManager.default.removeItem(at: page) }
        default: throw Failure.invalid("mode")
        }
    }
}
