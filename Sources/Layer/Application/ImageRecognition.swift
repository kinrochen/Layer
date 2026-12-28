import AppKit
import LayerCore
import SwiftUI
import Vision

/// Serialize automatic and explicit recognition so a large image is decoded only
/// once at a time, including when a user interrupts the automatic queue.
private actor ImageReader {
    static let shared = ImageReader()

    func read(_ file: ImageFile, in paths: LibraryPaths, background: Bool = false) throws -> String {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let image = Media.thumbnail(paths.url(file), maxPixels: 3600) else { throw LayerError("图片副本暂不可用。") }
            try Task.checkCancellation()
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.preferBackgroundProcessing = background
            // UI screenshots often contain lines much smaller than 1/32 of the frame.
            request.minimumTextHeight = min(0.01, 8.0 / Float(image.height))
            let supported = Set(try request.supportedRecognitionLanguages())
            let languages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR", "fr-FR", "de-DE"].filter {
                supported.contains($0)
            }
            if !languages.isEmpty { request.recognitionLanguages = languages }
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            try Task.checkCancellation()
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
    }
}

/// Own progress separately so each completed image need not invalidate the
/// entire board or evict visual caches. The queue contains references only.
@MainActor
final class ImageTextIndexing: ObservableObject {
    @Published private(set) var progress: String?
    @Published private(set) var issue: String?
    private var job: Task<Void, Never>?
    private var revision: UInt?
    var running: Bool { job != nil }

    func cancel() {
        job?.cancel()
        job = nil
        revision = nil
        progress = nil
        issue = nil
    }

    func start(_ model: Workspace) {
        guard model.preferences.imageText == true, model.host?.suspended != true,
              model.recognitionJob == nil, job == nil, revision != model.library.imageRevision else { return }
        job = Task(priority: .utility) { [weak self, weak model] in
            guard let self, let model, !Task.isCancelled else { return }
            do {
                // Coalesce a burst of imports and let the opening UI paint first.
                try await Task.sleep(nanoseconds: 160_000_000)
                self.revision = model.library.imageRevision
                self.issue = nil
                try await self.scan(model)
            } catch {
                guard !Task.isCancelled else { return }
                self.issue = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            self.job = nil
            self.progress = nil
            // A new import may have arrived while a Vision request was in flight.
            if self.revision != model.library.imageRevision { self.start(model) }
        }
    }

    private struct Picture: Sendable {
        let file: ImageFile
        var ids: [UUID]
        var date: Date
    }

    nonisolated private static func pending(in state: LibraryState, known: ImageWords) async throws -> [Picture] {
        var pictures = [ImageFile: Picture]()
        for card in state.cards.values {
            try Task.checkCancellation()
            guard card.kind == .image, let image = card.image, card.deletedAt == nil,
                  state.folder(card.folderID) != nil, !known.processed(card) else { continue }
            pictures[image, default: Picture(file: image, ids: [], date: card.created)].ids.append(card.id)
            if card.created > (pictures[image]?.date ?? .distantPast) { pictures[image]?.date = card.created }
        }
        return pictures.values.sorted { $0.date > $1.date }
    }

    private func scan(_ model: Workspace) async throws {
        let source = model.library
        let pictures = try await Self.pending(in: source.state, known: source.imageWords)
        var batch = [UUID: String](), failures = 0
        var lastWrite = ContinuousClock.now
        for (offset, picture) in pictures.enumerated() {
            try Task.checkCancellation()
            progress = "正在识别图片文字  \(offset + 1) / \(pictures.count)"
            do {
                let text = try await ImageReader.shared.read(picture.file, in: source.paths, background: true)
                try Task.checkCancellation()
                for id in picture.ids where source.state.cards[id]?.image == picture.file {
                    batch[id] = text.stripped
                }
            } catch {
                try Task.checkCancellation()
                failures += 1
            }
            // Publish early for searches, then amortize persistence across a batch.
            let changed = revision != source.imageRevision
            if !batch.isEmpty && (offset == 0 || offset == pictures.count - 1 || changed ||
                batch.count >= 16 || ContinuousClock.now - lastWrite > .seconds(2)) {
                guard try await source.indexImageWords(batch) else {
                    revision = nil
                    return
                }
                try Task.checkCancellation()
                if model.pages.contains(.search), !model.search.word.stripped.isEmpty,
                   model.search.filter == .image || model.search.filter == .all {
                    model.query(refreshingImages: true)
                }
                batch.removeAll(keepingCapacity: true)
                lastWrite = .now
            }
            if changed { break }
        }
        if failures > 0 { issue = "\(failures) 张图片无法读取，可在图片菜单中重试。" }
    }
}

extension Workspace {
    func cancelRecognition() {
        guard recognitionJob != nil else { return }
        recognitionJob?.cancel()
        recognitionJob = nil
        recognitionID = nil
        recognition = nil
        imageIndexing.start(self)
    }

    func recognize(_ cards: [Card]) {
        let pictures = cards.filter { $0.image != nil && $0.deletedAt == nil }
        guard !pictures.isEmpty, !enteringSheet, recognitionJob == nil else { return }
        if preferences.imageText != true {
            guard
                host?.confirm(
                    "启用本机图片文字检索？",
                    detail: "优先识别选中的 \(pictures.count) 张图片，再自动识别库中已有和新加入的图片。文字只保存在本机，不随备份导出，可在设置里关闭和清除。",
                    action: "启用并识别") == true, surface != .hidden
            else { return }
            preferences.imageText = true
        }
        imageIndexing.cancel()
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
                    let text = try await ImageReader.shared.read(image, in: source)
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
            defer { self.imageIndexing.start(self) }
            if output.isEmpty {
                self.inform(problem.map { "图片识别失败。\($0)" } ?? "没有读到清晰的文字", error: errors > 0)
                return
            }
            do {
                try self.library.setImageWords(output)
                self.revision &+= 1
                if self.pages.contains(.search) { self.query(refreshingImages: true) }
                let message =
                    output.count < pictures.count ? "已识别 \(output.count) 张，其余未读到文字" : "已识别 \(output.count) 张图片，按 ⌘F 可查找"
                self.inform(message)
            } catch { self.warn(error) }
        }
    }
    func setImageText(_ value: Bool) {
        preferences.imageText = value
    }
    func clearImageText() {
        guard
            host?.confirm(
                "清除本机图片识别内容？", detail: "将关闭图片文字检索，清除当前库中 \(library.imageWords.count) 张图片的文字索引。原图会保留，重新开启后会再次识别。", action: "关闭并清除")
                == true
        else { return }
        setImageText(false)
        do {
            try library.clearImageWords()
            revision &+= 1
            statusInfo = "图片文字已清除"
        } catch { host?.showProblem(error) }
    }
}

struct RecognitionSettings: View {
    @ObservedObject var model: Workspace
    @ObservedObject private var indexing: ImageTextIndexing
    init(model: Workspace) {
        self.model = model
        self.indexing = model.imageIndexing
    }
    var body: some View {
        SettingSwitch(
            "图片文字检索", isOn: Binding(get: { model.preferences.imageText == true }, set: { model.setImageText($0) }))
        Text("开启后自动识别已有和新加入的图片，可直接搜索图中文字。识别结果只保存在本机，不随备份导出。")
            .lineSpacing(3).layerText(12, .regular, Ink.secondary).fixedSize(horizontal: false, vertical: true)
        if let issue = indexing.issue {
            Text(issue).layerText(12, .medium, Ink.warning)
        }
        if indexing.progress != nil || model.library.imageWords.count > 0 {
            HStack {
                Text(indexing.progress ?? "当前库已扫描 \(model.library.imageWords.count) 张").layerText(13, .medium)
                Spacer()
                Pill("清除识别内容…", style: .quiet, height: 30) { model.clearImageText() }
            }
        }
    }
}
