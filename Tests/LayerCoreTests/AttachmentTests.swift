import Foundation
import XCTest

@testable import LayerCore

final class AttachmentTests: XCTestCase {
    private func file(_ name: String, _ size: PixelSize? = nil, rect: CGRect? = nil) -> Card {
        var source = Original(name: name, size: 5603)
        source.pixels = size
        var card = Card(kind: .file, title: name, original: source)
        if let rect { card.placement = Placement(rect, z: 0) }
        return card
    }

    func testPhotoAndPageUpgradeWithoutMovingOtherItems() throws {
        let webp = file(
            "image.webp", .init(width: 720, height: 1280),
            rect: CGRect(x: 400, y: 150, width: 560, height: 84))
        let html = file("PRD-Layer.html", rect: CGRect(x: 260, y: 373, width: 302, height: 84))
        let cards = [webp, html]
        let display = BoardLayout.presenting(cards)
        let picture = try XCTUnwrap(display[0].placement?.rect)
        let page = try XCTUnwrap(display[1].placement?.rect)
        XCTAssertEqual(picture.minY, 150)
        XCTAssertEqual(picture.midX, 680, accuracy: 1)
        XCTAssertGreaterThan(picture.height, 355)
        XCTAssertEqual((picture.width - 12) / (picture.height - 52), 0.5625, accuracy: 0.005)
        XCTAssertFalse(picture.intersects(page))
        XCTAssertGreaterThan(page.height, 227)
        XCTAssertEqual(page.minX, 260)
        XCTAssertEqual(page.minY, 373)
        XCTAssertEqual(cards[0].placement?.height, 84)
        XCTAssertEqual(cards[1].placement?.height, 84)
        XCTAssertEqual(BoardLayout.presenting(display), display)
        let tight = file("second.pdf", rect: CGRect(x: 275, y: 481, width: 225, height: 194))
        let constrained = BoardLayout.presenting([html, tight])
        XCTAssertEqual(constrained, [html, tight])
        let spread = BoardLayout.initial(cards, size: CGSize(width: 1350, height: 820))
        XCTAssertLessThan(try XCTUnwrap(spread[webp.id]?.width), 260)
        XCTAssertGreaterThan(try XCTUnwrap(spread[html.id]?.height), 220)
        let moved = file("image.webp", webp.original?.pixels, rect: CGRect(x: 42, y: 28, width: 450, height: 725))
        XCTAssertEqual(BoardLayout.presenting([moved]), [moved])
    }

    func testReadingCardOmitsMarkupScriptsAndNavigation() throws {
        let source = """
            <!doctype html><html><head>
            <title>产品文档</title>
            <style>.b {display:none}</style></head><body><nav><h1>目录</h1></nav>
            <script>var a = 3 < 4; let s = '<h1>BAD</h1>'</script>
            <main><section><h1>Layer</h1><h2>屏幕边缘的私人空间</h2>
            <p>记录<b>想法</b>，&amp; 找回&#x660E;天。😺</p>
            <img src="https://example.com/remote.png">
            <img data-src="file:///tmp/no.png" alt="3>2" SRC='data:image/png;base64,VGhpcyBpcyBhIHRlc3Q='>
            </section></main>
            """
        let card = WebPageExcerpt(source: source)
        XCTAssertEqual(card.title, "Layer")
        XCTAssertEqual(card.subtitle, "屏幕边缘的私人空间")
        XCTAssertEqual(card.summary, "记录想法，& 找回明天。😺")
        XCTAssertEqual(card.inlineImage, Data("This is a test".utf8))
        let fallback = WebPageExcerpt(
            source: """
                <TITLE>Hello &lt;world&gt;</TITLE><meta name=description content="A &amp; B">
                <IMG SRC="https://example.com/page.png"><script>console.log(12)</script>
                """)
        XCTAssertEqual(fallback.title, "Hello <world>")
        XCTAssertEqual(fallback.summary, "A & B")
        XCTAssertNil(fallback.inlineImage)
        let missing = WebPageExcerpt(source: "<html><script>document.write('<p>Hello</p>')")
        XCTAssertEqual(missing.summary, "")
        XCTAssertNil(missing.inlineImage)
        XCTAssertTrue(file("PRD.XHTML").isHTMLDocument)
        XCTAssertFalse(file("page.js").isHTMLDocument)
    }

    func testLocalArticleDoesNotExposeMarkupAndKeepsTableRows() throws {
        let source = """
            <!doctype html><html><head><title>原始标题</title><style>junk</style></head>
            <body><aside>侧栏</aside><nav>导航</nav><main><h1>雾岭旅行</h1>
            <h2>周日</h2><p>沿着<strong>湖边</strong>走 &amp; 看日出。</p>
            <script>var s = '<h1>BAD</h1>'</script>
            <img src="https://example.com/a.jpg"><img src="data:image/jpeg;base64,SGVsbG8=">
            <ul><li>湖畔</li><li>山顶</li></ul><table><tr><th>时间</th><th>地点</th></tr>
            <tr><td>09:30</td><td>车站</td></tr></table><footer>页脚</footer></main></body></html>
            """
        let article = WebReading(source: source)
        XCTAssertEqual(article.lines.map(\.text), ["雾岭旅行", "周日", "沿着湖边走 & 看日出。", "", "湖畔", "山顶", "时间 · 地点", "09:30 · 车站"])
        XCTAssertEqual(article.lines.map(\.style), [.heading, .section, .text, .cover, .bullet, .bullet, .row, .row])
        XCTAssertEqual(article.inlineImage, Data("Hello".utf8))
        XCTAssertFalse(article.clipped)
        let noTitle = WebReading(source: "<html><head><title>短篇</title></head><body><p>海边</p></body></html>")
        XCTAssertEqual(noTitle.lines.map(\.text), ["短篇", "海边"])
        let limited = WebReading(source: "<h1>值</h1><p>" + String(repeating: "x", count: 205_000))
        XCTAssertTrue(limited.clipped)
        XCTAssertLessThanOrEqual(limited.lines.last?.text.count ?? .max, 196_608)
    }

    func testLargeLegacyBoardNoOverlapAcrossNegativeAndPositiveCoordinates() throws {
        let cards = (0..<1800).map { n in
            let x = Double(n % 45 - 22) * 366
            let y = Double(n / 45 - 20) * 206
            return file("资料-\(n).html", rect: CGRect(x: x, y: y, width: 341, height: 84))
        }
        let display = BoardLayout.presenting(cards)
        for i in display.indices {
            let after = try XCTUnwrap(display[i].placement?.rect)
            let before = try XCTUnwrap(cards[i].placement?.rect)
            XCTAssertEqual(after.origin, before.origin)
            XCTAssertGreaterThan(after.height, before.height)
            if i + 45 < display.count {
                let next = try XCTUnwrap(display[i + 45].placement?.rect)
                XCTAssertEqual(next.minY - after.maxY, 12)
            }
        }
    }

    func testNewAndLegacyImageMetadata() throws {
        let old = Data(#"{"name":"image.webp","size":489}"#.utf8)
        var source = try JSONDecoder().decode(Original.self, from: old)
        XCTAssertNil(source.pixels)
        source.pixels = PixelSize(width: 972, height: 1642)
        XCTAssertEqual(try JSONDecoder().decode(Original.self, from: JSONEncoder().encode(source)), source)
        XCTAssertFalse(PixelSize(width: 1, height: 0).isValid)
        let c = file("asset.tiff", .init(width: 1300, height: 2770))
        for w in stride(from: 160.0, through: 720, by: 10.0) {
            let h = BoardLayout.height(for: c, width: w)
            XCTAssertTrue((170...882).contains(h))
        }
    }

    func testTrayAnchorStaysReachableWhenContentsOrScreenChange() {
        let screen = CGRect(x: -1728, y: 40, width: 1728, height: 1050)
        let panel = CGRect(x: -1220, y: 551, width: 360, height: 400)
        let anchor = TrayPosition(frame: panel, visible: screen)
        XCTAssertEqual(panel, anchor.frame(visible: screen, size: panel.size))
        let taller = anchor.frame(visible: screen, size: CGSize(width: 412, height: 740))
        XCTAssertEqual(panel.midX, taller.midX)
        XCTAssertEqual(panel.maxY, taller.maxY)
        let smaller = CGRect(x: 35, y: -205, width: 1220, height: 568)
        XCTAssertTrue(smaller.contains(anchor.frame(visible: smaller, size: taller.size)))
        let missing = TrayPosition(frame: panel.offsetBy(dx: 2380, dy: -1162), visible: screen)
        XCTAssertTrue(screen.contains(missing.frame(visible: screen, size: panel.size)))
        XCTAssertEqual(TrayPosition.display(for: .init(x: 80, y: 90), panel: panel, screens: [screen, smaller]), 1)
        XCTAssertEqual(TrayPosition.display(for: .init(x: 33, y: 503), panel: panel, screens: [screen, smaller]), 0)
        XCTAssertNil(TrayPosition.display(for: .zero, panel: panel, screens: []))
    }
}
