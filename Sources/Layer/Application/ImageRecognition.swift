import AppKit
import LayerCore
import SwiftUI
import Vision

enum SelectedRecognition {
    static func read(_ file: ImageFile, in paths: LibraryPaths) throws -> String {
        try autoreleasepool {
            guard let image = Media.thumbnail(paths.url(file), maxPixels: 3600) else { throw LayerError("图片副本暂不可用。") }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            let supported = Set(try request.supportedRecognitionLanguages())
            let languages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR", "fr-FR", "de-DE"].filter {
                supported.contains($0)
            }
            if !languages.isEmpty { request.recognitionLanguages = languages }
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
    }
}

extension Workspace {
    func cancelRecognition() {
        recognitionJob?.cancel()
        recognitionJob = nil
        recognitionID = nil
        recognition = nil
    }

    func recognize(_ cards: [Card]) {
        let pictures = cards.filter { $0.image != nil && $0.deletedAt == nil }
        guard !pictures.isEmpty, !enteringSheet, recognitionJob == nil else { return }
        if preferences.imageText != true {
            guard
                host?.confirm(
                    "启用本机图片文字检索？",
                    detail: "只识别这次选中的 \(pictures.count) 张图片。识别内容保存在当前资料库，不随备份导出。可在设置里关闭和清除。",
                    action: "启用并识别") == true, surface != .hidden
            else { return }
            preferences.imageText = true
        }
        let token = UUID()
        let source = paths
        recognitionID = token
        recognition = "正在识别图片…"
        recognitionJob = Task { [weak self] in
            var output = [UUID: String](), errors = 0
            var problem: String?
            for (n, item) in pictures.enumerated() {
                guard !Task.isCancelled, self?.recognitionID == token, let image = item.image else { return }
                self?.recognition = "识别图片文字  \(n+1) / \(pictures.count)"
                do {
                    let text = try await Task.detached(priority: .userInitiated) {
                        try SelectedRecognition.read(image, in: source)
                    }.value
                    guard !Task.isCancelled, self?.recognitionID == token else { return }
                    if !text.stripped.isEmpty && self?.state.cards[item.id]?.image?.hash == image.hash {
                        output[item.id] = text
                    }
                } catch {
                    errors += 1
                    problem = error.localizedDescription
                }
            }
            guard let self, !Task.isCancelled, self.recognitionID == token, self.preferences.imageText == true,
                self.paths == source
            else { return }
            self.recognition = nil
            self.recognitionJob = nil
            self.recognitionID = nil
            if output.isEmpty {
                self.inform(problem.map { "图片识别失败。\($0)" } ?? "没有读到清晰的文字", error: errors > 0)
                return
            }
            do {
                try self.library.setImageWords(output)
                self.revision &+= 1
                if self.page == .search { self.query() }
                let message =
                    output.count < pictures.count ? "已识别 \(output.count) 张，其余未读到文字" : "已识别 \(output.count) 张图片，按 ⌘F 可查找"
                self.inform(message)
            } catch { self.warn(error) }
        }
    }
    func setImageText(_ value: Bool) {
        if !value { cancelRecognition() }
        preferences.imageText = value
        if page == .search { query() }
        revision &+= 1
    }
    func clearImageText() {
        guard
            host?.confirm(
                "清除本机图片识别内容？", detail: "将清除当前库中 \(library.imageWords.count) 张图片的文字索引。保留原图，之后可以重新识别。", action: "清除文字")
                == true
        else { return }
        cancelRecognition()
        do {
            try library.clearImageWords()
            if page == .search { query() }
            revision &+= 1
            statusInfo = "图片文字已清除"
        } catch { host?.showProblem(error) }
    }
}

struct RecognitionSettings: View {
    @ObservedObject var model: Workspace
    var body: some View {
        SettingSwitch(
            "图片文字检索", isOn: Binding(get: { model.preferences.imageText == true }, set: { model.setImageText($0) }))
        Text("在图片菜单点「识别图中文字」后即可在本机搜索，识别结果不随备份导出。")
            .lineSpacing(3).layerText(12, .regular, Ink.secondary).fixedSize(horizontal: false, vertical: true)
        if model.library.imageWords.count > 0 {
            HStack {
                Text("当前库已识别 \(model.library.imageWords.count) 张").layerText(13, .medium)
                Spacer()
                Pill("清除识别内容…", style: .quiet, height: 30) { model.clearImageText() }
            }
        }
    }
}
