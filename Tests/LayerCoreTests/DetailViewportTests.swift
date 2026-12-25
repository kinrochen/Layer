import XCTest

@testable import LayerCore

final class DetailViewportTests: XCTestCase {
    let screen = CGSize(width: 900, height: 720)
    let fit = CGSize(width: 880, height: 660)
    func testZoomStaysUnderPointerAndFitIsReversible() {
        var view = DetailViewport()
        let original = view.frame(fit: fit, viewport: screen)
        let pivot = CGPoint(x: 272, y: 192)
        view.magnify(to: 2.25, around: pivot, fit: fit, viewport: screen)
        let rect = view.frame(fit: fit, viewport: screen)
        XCTAssertEqual((pivot.x - rect.minX) / rect.width, (pivot.x - original.minX) / original.width, accuracy: 0.0001)
        XCTAssertEqual((pivot.y - rect.minY) / rect.height, (pivot.y - original.minY) / original.height, accuracy: 0.0001)
        view.pan(by: .init(x: 30, y: 21), fit: fit, viewport: screen)
        let moved = view.frame(fit: fit, viewport: screen)
        XCTAssertEqual(moved.minX, rect.minX + 30, accuracy: 0.0001)
        XCTAssertEqual(moved.minY, rect.minY + 21, accuracy: 0.0001)
        view.magnify(to: 1, around: pivot, fit: fit, viewport: screen)
        XCTAssertEqual(view.frame(fit: fit, viewport: screen), original)
        XCTAssertEqual(view, DetailViewport())
    }
    func testPanStopsAtEdgesAndDoesNotLoseTinyAxis() {
        var view = DetailViewport()
        let strip = CGSize(width: 880, height: 55)
        view.magnify(to: 20, around: .zero, fit: strip, viewport: screen)
        XCTAssertEqual(view.zoom, 10)
        for direction: CGFloat in [-1, 1] {
            view.pan(by: .init(x: direction * 99_000, y: -direction * 25_000), fit: strip, viewport: screen)
            let rect = view.frame(fit: strip, viewport: screen)
            XCTAssertEqual(rect.midY, screen.height / 2, accuracy: 0.0001)
            if direction < 0 {
                XCTAssertEqual(rect.maxX, screen.width, accuracy: 0.0001)
            } else {
                XCTAssertEqual(rect.minX, 0, accuracy: 0.0001)
            }
        }
        let position = view
        view.magnify(to: .infinity, around: .zero, fit: strip, viewport: screen)
        view.pan(by: .init(x: CGFloat.nan, y: 1), fit: strip, viewport: screen)
        XCTAssertEqual(position, view)
        XCTAssertEqual(view.frame(fit: .zero, viewport: screen), .zero)
    }
    func testChangingInspectorDoesNotDrift() {
        var view = DetailViewport()
        let pointer = CGPoint(x: 295, y: 270)
        view.magnify(to: 2, around: pointer, fit: fit, viewport: screen)
        let original = view.frame(fit: fit, viewport: screen)
        let small = CGSize(width: 400, height: 700)
        let rect = view.frame(fit: .init(width: 380, height: 285), viewport: small)
        XCTAssertEqual(rect.midY, small.height / 2, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(rect.minX, 0)
        XCTAssertGreaterThanOrEqual(rect.maxX, small.width)
        XCTAssertEqual(view.frame(fit: fit, viewport: screen), original)
    }
}
