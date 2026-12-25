import Foundation
import JavaScriptCore

/// Values cross the web boundary as JSON, never as a native object graph or file URL.
public struct PluginState: Equatable, Codable, Sendable {
    public let bytes: Data
    public var object: [String: Any] { (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] ?? [:] }

    public init(settings: Any, data: Any) throws {
        guard let preferences = settings as? [String: Any], let content = data as? [String: Any] else {
            throw PluginSaveError.invalid
        }
        let value = ["settings": preferences, "data": content]
        try Self.check(value, depth: 0)
        let compact = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        guard compact.count <= 32_768 else { throw PluginSaveError.tooLarge }
        bytes = compact
    }

    private static func check(_ value: Any, depth: Int) throws {
        guard depth <= 12 else { throw PluginSaveError.invalid }
        switch value {
        case let map as [String: Any]:
            for (key, item) in map {
                guard !["constructor", "__proto__", "prototype"].contains(key) else { throw PluginSaveError.invalid }
                try check(item, depth: depth + 1)
            }
        case let array as [Any]:
            for item in array { try check(item, depth: depth + 1) }
        case let number as NSNumber:
            guard number.doubleValue.isFinite, abs(number.doubleValue) <= 9_007_199_254_740_991 else {
                throw PluginSaveError.invalid
            }
        case is String, is NSNull: break
        default: throw PluginSaveError.invalid
        }
    }

    public init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer().decode(Data.self)
        guard data.count <= 32_768, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            json.count == 2, let settings = json["settings"], let content = json["data"]
        else { throw PluginSaveError.invalid }
        try self.init(settings: settings, data: content)
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(bytes)
    }
}

public enum PluginSaveError: String, LocalizedError {
    case invalid = "INVALID", tooLarge = "TOO_LARGE", conflict = "CONFLICT", closed = "CLOSED"
    public var errorDescription: String? {
        switch self {
        case .invalid: "插件数据格式无效。请检查设置和内容。"
        case .tooLarge: "插件设置和内容合计超过 32 KiB。"
        case .conflict: "另一处已经更新，请重新修改。"
        case .closed: "此插件已停止运行。"
        }
    }
}

public struct PluginManifest: Equatable, Sendable {
    public let id, name, version: String
    public let width, height, minWidth, minHeight: Int
    public let defaults: PluginState

    static func validID(_ id: String) -> Bool {
        id.utf8.count <= 100 && id.range(of: #"^[a-z][a-z0-9]*(?:-[a-z0-9]+)*(?:\.[a-z][a-z0-9]*(?:-[a-z0-9]+)*){2,}\z"#, options: .regularExpression) != nil
    }
    static func validVersion(_ version: String) -> Bool {
        version.range(of: #"^(?:0|[1-9][0-9]{0,5})(?:\.(?:0|[1-9][0-9]{0,5})){2}\z"#, options: .regularExpression) != nil
    }
    static func validName(_ name: String) -> Bool {
        (1...40).contains(name.unicodeScalars.count) && name == name.stripped && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    /// JSONSerialization normalizes duplicate keys. Walk the already parsed document's lexical keys, including escapes.
    private static func uniqueKeys(_ data: Data) throws {
        let bytes = Array(data)
        var keys = [Set<String>]()
        var i = 0
        while i < bytes.count {
            switch bytes[i] {
            case 123: keys.append([])
            case 125: guard !keys.isEmpty else { throw PluginSaveError.invalid }; keys.removeLast()
            case 34:
                let start = i
                i += 1
                while i < bytes.count && bytes[i] != 34 {
                    i += bytes[i] == 92 ? 2 : 1
                }
                guard i < bytes.count else { throw PluginSaveError.invalid }
                var end = i + 1
                while end < bytes.count && [9, 10, 13, 32].contains(bytes[end]) { end += 1 }
                if end < bytes.count && bytes[end] == 58 {
                    let key = try JSONDecoder().decode(String.self, from: Data(bytes[start...i]))
                    guard !keys.isEmpty, keys[keys.count - 1].insert(key).inserted else {
                        throw LayerError("manifest.json 有重复字段「\(key.prefix(60))」。")
                    }
                }
            default: break
            }
            i += 1
        }
    }

    init(_ data: Data) throws {
        let invalid = LayerError("manifest.json 不符合 Layer 插件 v1 规范，请检查名称、版本、尺寸和默认值。")
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw invalid }
        try Self.uniqueKeys(data)
        func integer(_ value: Any?) -> Int? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                !["d", "f"].contains(String(cString: n.objCType)) else { return nil }
            return Int(exactly: n)
        }
        guard let permissions = json["permissions"] as? [Any], permissions.isEmpty,
            integer(json["apiVersion"]) == 1, integer(json["stateVersion"]) == 1
        else { throw LayerError("仅支持无外部权限的离线插件，接口和数据版本须为 1。") }
        guard json.count == 8, let id = json["id"] as? String, Self.validID(id),
            let name = json["name"] as? String, Self.validName(name),
            let version = json["version"] as? String, Self.validVersion(version),
            let size = json["size"] as? [String: Any], size.count == 4,
            let w = integer(size["width"]), let h = integer(size["height"]),
            let mw = integer(size["minWidth"]), let mh = integer(size["minHeight"]),
            (160...720).contains(w), (40...2000).contains(h), (160...w).contains(mw), (40...h).contains(mh),
            let values = json["defaults"] as? [String: Any], values.count == 2,
            let prefs = values["settings"], let content = values["data"]
        else { throw invalid }
        self.id = id
        self.name = name
        self.version = version
        width = w
        height = h
        minWidth = mw
        minHeight = mh
        defaults = try PluginState(settings: prefs, data: content)
    }
}

/// The exact bytes inspected and confirmed are also the bytes copied and run.
public struct PluginPackage: Sendable {
    public let manifest: PluginManifest
    public let html, css, script, digest: String
    let files: [String: Data]
    static let limits = ["manifest.json": 65536, "view.html": 131072, "style.css": 131072, "main.js": 524288]

    public init(directory: URL) throws {
        guard directory.pathExtension == "layerplugin" else { throw LayerError("请选择 .layerplugin 插件文件夹。") }
        try self.init(reading: directory)
    }

    static func checkDirectory(_ url: URL) throws {
        let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey])
        guard url.isFileURL, info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true else {
            throw LayerError("插件目录不能是替身或符号链接。")
        }
    }

    init(reading directory: URL) throws {
        try Self.checkDirectory(directory)
        var files = [String: Data]()
        for item in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let name = item.lastPathComponent
            let info = try item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, info.isAliasFile != true else {
                throw LayerError("插件中不能包含子目录、替身或符号链接。")
            }
            if name == ".DS_Store" { continue }
            guard let limit = Self.limits[name], let length = info.fileSize, (1...limit).contains(length) else {
                throw LayerError("插件包含多余、空白或过大的文件「\(name)」。")
            }
            let handle = try FileHandle(forReadingFrom: item)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: limit + 1), data.count == length,
                let text = String(data: data, encoding: .utf8), !text.stripped.isEmpty,
                !text.hasPrefix("\u{FEFF}"), !text.contains("\0")
            else { throw LayerError("请检查 \(name) 的 UTF-8 编码与文件内容。") }
            files[name] = data
        }
        guard let raw = files["manifest.json"], let view = files["view.html"], let style = files["style.css"],
            let js = files["main.js"] else { throw LayerError("插件需要 manifest.json、view.html、style.css 和 main.js。") }
        manifest = try PluginManifest(raw)
        html = String(decoding: view, as: UTF8.self)
        css = String(decoding: style, as: UTF8.self)
        script = String(decoding: js, as: UTF8.self)
        try PluginFragment().validate(view, text: html)
        guard css.range(of: #"(?i)@import\b|\b(?:url|image-set)\s*\("#, options: .regularExpression) == nil else {
            throw LayerError("style.css 不得引入外部样式和资源。")
        }
        try Self.validateModule(script)
        self.files = files
        digest = Media.checksum(Data([raw, view, style, js].map(Media.checksum).joined().utf8))
    }

    private static func validateModule(_ source: String) throws {
        let prohibited = #"\b(?:fetch|import|eval|WebSocket|XMLHttpRequest|Worker)\s*\(|\b(?:localStorage|sessionStorage|indexedDB|navigator\.clipboard|webkit\.messageHandlers)\b"#
        guard source.range(of: prohibited, options: .regularExpression) == nil else {
            throw LayerError("main.js 使用了 v1 不支持的外部能力。")
        }
        // Check the module body without evaluating it. The WebKit module loader checks the actual namespace again.
        let matcher = try NSRegularExpression(pattern: #"\bexport\s+(?=(?:async\s+)?function\s+|(?:const|let|var)\s+|\{)"#)
        var body = source
        var exports = [String]()
        for match in matcher.matches(in: source, range: NSRange(source.startIndex..., in: source)).reversed() {
            guard let range = Range(match.range, in: source) else { continue }
            let tail = source[range.upperBound...]
            if tail.first == "{", let close = tail.firstIndex(of: "}") {
                for field in tail[tail.index(after: tail.startIndex)..<close].split(separator: ",") {
                    if let name = field.split(whereSeparator: \.isWhitespace).last { exports.append(String(name)) }
                }
                body.replaceSubrange(range.lowerBound...close, with: ";")
            } else {
                let names = tail.split(maxSplits: 3, whereSeparator: \.isWhitespace)
                let index = names.first == "async" ? 2 : 1
                guard names.indices.contains(index) else { throw LayerError("main.js 导出声明不完整。") }
                exports.append(String(names[index].prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }))
                body.removeSubrange(range)
            }
        }
        guard exports.sorted() == ["mount", "unmount", "update"] else {
            throw LayerError("main.js 必须且只能导出 mount、update 和 unmount。")
        }
        let code = JSStringCreateWithUTF8CString("\"use strict\";\n" + body)
        let context = JSGlobalContextCreate(nil)
        defer { JSStringRelease(code); JSGlobalContextRelease(context) }
        guard JSCheckScriptSyntax(context, code, nil, 1, nil) else { throw LayerError("main.js 语法错误或包含外部依赖。") }
    }
}

private final class PluginFragment: NSObject, XMLParserDelegate {
    private let tags = Set("div section article header footer aside p span strong b em small h1 h2 h3 ol ul li pre code table thead tbody tr td th button label input output select option textarea progress meter canvas br hr".split(separator: " ").map(String.init))
    private let attrs = Set("class id role lang dir hidden for type value min max step required readonly disabled checked selected placeholder minlength maxlength rows inputmode autocomplete width height colspan rowspan scope".split(separator: " ").map(String.init))
    private let inputs = Set("text number search checkbox radio range color date time".split(separator: " ").map(String.init))
    private var ids = Set<String>(), targets = Set<String>()
    private var stack = [String]()
    private var failed = false
    func validate(_ data: Data, text: String) throws {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard !text.contains("<!"), !text.contains("<?"), parser.parse(), !failed, stack.isEmpty, targets.isSubset(of: ids)
        else { throw LayerError("view.html 需要单根闭合片段、唯一 ID 和受支持的控件属性。") }
    }
    func parser(_ parser: XMLParser, didStartElement tag: String, namespaceURI: String?, qualifiedName: String?,
                attributes a: [String: String]) {
        guard tags.contains(tag), !["input", "br", "hr"].contains(stack.last ?? ""),
            !stack.isEmpty || ["section", "article", "div"].contains(tag),
            a.keys.allSatisfy({ attrs.contains($0) || $0.range(of: #"^(?:aria|data)-[a-z][a-z0-9-]*$"#, options: .regularExpression) != nil }),
            tag != "input" || inputs.contains(a["type"] ?? "text"), tag != "button" || a["type"] == "button"
        else { failed = true; parser.abortParsing(); return }
        if let id = a["id"], id.range(of: #"^[A-Za-z][A-Za-z0-9_-]*$"#, options: .regularExpression) == nil || !ids.insert(id).inserted {
            failed = true
            parser.abortParsing()
        }
        if let target = a["for"] { targets.formUnion(target.split(whereSeparator: \.isWhitespace).map(String.init)) }
        stack.append(tag)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if ["input", "br", "hr"].contains(stack.last ?? "") { failed = true; parser.abortParsing() }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }
}
