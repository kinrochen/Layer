import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import LayerCore

/// Repeatable local workloads. End-to-end UI latency is measured separately in the app.
final class WorkloadTests: XCTestCase {
    private func timing(_ work: () throws -> Void) rethrows -> Double {
        let begin = DispatchTime.now().uptimeNanoseconds
        try work()
        return Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000
    }
    private func report(_ label: String, _ samples: [Double]) {
        let sorted = samples.sorted()
        let index = max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1)
        print(
            String(
                format: "LAYER_METRIC %@ n=%d p50=%.2f ms p95=%.2f ms max=%.2f ms",
                label, samples.count, sorted[sorted.count / 2], sorted[index], sorted.last ?? 0))
    }
    func testSearchAcrossFiveThousandAndSessionEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Library(paths: LibraryPaths(root: root))
        let recent = try db.createFolder("本周")
        let seq = Date()
        let text = String(repeating: "设计文档。旅途和城市。正文里的文字可以被检索。\n", count: 5)
        try db.change("测试样本", undoable: false) { records in
            for i in 0..<5000 {
                let target = i < 50 ? recent : Folder.inboxID
                var card = Card(
                    folderID: target, kind: .quote, title: "海报调整 No. \(i)",
                    body: text + (i % 13 == 0 ? "今晚场次 \(i)" : "巡回展览 \(i)"),
                    comment: i % 2 == 0 ? "新页 Film" : "备注", at: seq.addingTimeInterval(Double(-i)))
                card.rank = Int64(i + 1)
                records.cards[card.id] = card
            }
        }
        XCTAssertEqual(db.state.list(recent).count, 50)
        _ = db.index.find("场次", current: recent)
        var queryTimes = [Double](), editTimes = [Double](), openTimes = [Double]()
        let queries = ["场次 ＦＩＬＭ", "海报调整", "城市 正文", "今晚场次", "Not-present"]
        for i in 0..<50 {
            let q = queries[i % queries.count]
            var results: [SearchResult] = []
            queryTimes.append(timing { results = db.index.find(q, current: recent) })
            if i % 5 == 4 {
                XCTAssertTrue(results.isEmpty)
            } else {
                XCTAssertFalse(results.isEmpty)
                XCTAssertEqual(results[0].folderID, recent)
            }
            openTimes.append(
                timing {
                    let items = db.state.list(recent)
                    XCTAssertEqual(items.count, 50)
                    XCTAssertEqual(db.state.notes(recent).count, 0)
                })
            var batch = Preparation()
            batch.accepted = [StagedCard(card: Card(kind: .quote, title: "更新", body: "第 \(i) 次"))]
            editTimes.append(try timing { try db.insert(batch, into: Folder.inboxID) })
        }
        report("search.5000", queryTimes)
        report("open.50", openTimes)
        report("insert.text.5000", editTimes)
        XCTAssertEqual(db.state.cards.count, 5050)
        for _ in 0..<50 { try db.undo() }
        XCTAssertEqual(db.state.cards.count, 5000)
    }
    func testFiveMegabyteImageLatency() throws {
        // Heavy I/O is opt-in for a release validation run.
        guard ProcessInfo.processInfo.environment["LAYER_BENCHMARK"] == "yes" else {
            throw XCTSkip("Use LAYER_BENCHMARK=yes for the 50-image storage benchmark.")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Library(paths: LibraryPaths(root: root))
        let intake = Intake(paths: db.paths)
        let width = 1568, height = 1024
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt32.self)
        var n: UInt32 = 13
        for i in 0..<(width * height) {
            n = n &* 1664525 &+ 1013904223
            data[i] = n
        }
        let file = root.appendingPathComponent("fixture.png")
        var samples: [Double] = []
        var inputSize = 0
        for i in -1..<50 {
            try autoreleasepool {
                data[0] = UInt32(i + 1)
                let bytes = try Media.png(XCTUnwrap(ctx.makeImage()))
                inputSize = bytes.count
                try bytes.write(to: file)
                let elapsed = try timing {
                    let p = try intake.prepare([.file(file)])
                    XCTAssertTrue(p.failures.isEmpty)
                    let result = try db.insert(p, into: Folder.inboxID)
                    XCTAssertEqual(result.added.count, 1)
                }
                if i >= 0 { samples.append(elapsed) }
            }
        }
        print("LAYER_METRIC image.bytes \(inputSize)")
        report("intake.image", samples)
        XCTAssertTrue(inputSize > 4_000_000 && inputSize <= 5_000_000)
    }
}
