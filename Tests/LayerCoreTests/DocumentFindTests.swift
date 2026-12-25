import XCTest

@testable import LayerCore

final class DocumentFindTests: XCTestCase {
    func testSearchStreamsPagesWithoutReadingPastAMatch() throws {
        let pages: [String?] = ["结束", nil, "🌊Ｆｉｌｍ 潮汐 film", "film 后记", "最后"]
        var visited = [Int]()
        func search(_ prior: DocumentFind.Match? = nil, backward: Bool = false) -> DocumentFind.Match? {
            DocumentFind.find("Film", pages: pages.count, startingAt: 1, after: prior, backward: backward) { index in
                visited.append(index)
                return pages[index]
            }
        }
        let first = try XCTUnwrap(search())
        XCTAssertEqual(visited, [1, 2])
        XCTAssertEqual(first.page, 2)
        XCTAssertEqual(first.range, NSRange(location: 2, length: 4))
        let next = try XCTUnwrap(search(first))
        XCTAssertEqual(next.range, NSRange(location: 10, length: 4))
        XCTAssertEqual(next.page, 2)
        let last = try XCTUnwrap(search(next))
        XCTAssertEqual(last.page, 3)
        XCTAssertEqual(search(last), first)
        XCTAssertEqual(search(first, backward: true), last)
        XCTAssertEqual(search(last, backward: true), next)
        XCTAssertEqual(search(next, backward: true), first)
    }

    func testCursorReplacementNoResultsAndSingleMatchWrap() throws {
        let hit = try XCTUnwrap(DocumentFind.find("场次", pages: 1, startingAt: 5) { _ in "今晚场次" })
        XCTAssertEqual(DocumentFind.find("场次", pages: 1, startingAt: 0, after: hit) { _ in "今晚场次" }, hit)
        let stale = DocumentFind.Match(page: 0, range: NSRange(location: NSNotFound, length: 2))
        XCTAssertEqual(DocumentFind.find("场次", pages: 1, startingAt: 0, after: stale) { _ in "今晚场次" }, hit)
        XCTAssertNil(
            DocumentFind.find("", pages: 4, startingAt: 1) { _ in
                XCTFail()
                return nil
            })
        XCTAssertNil(
            DocumentFind.find("场次", pages: 0, startingAt: 0) { _ in
                XCTFail()
                return nil
            })
        var pages = [Int]()
        XCTAssertNil(
            DocumentFind.find("没有", pages: 3, startingAt: 1, backward: true) { i in
                pages.append(i)
                return i == 2 ? nil : "短片"
            })
        XCTAssertEqual(pages, [1, 0, 2])
    }

    func testCancellingDocumentSearchStopsBeforeFurtherPageReads() {
        var visited = [Int]()
        XCTAssertThrowsError(
            try DocumentFind.find("下一场", pages: 1000, startingAt: 0) { page in
                visited.append(page)
                if page == 2 { throw CancellationError() }
                return "开场"
            })
        XCTAssertEqual(visited, [0, 1, 2])
    }
}
