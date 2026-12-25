import XCTest

@testable import LayerCore

final class GeometryTests: XCTestCase {
    func testB06SeamsDockAndExposure() throws {
        let m = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let adjacent = m.offsetBy(dx: 1920, dy: 0)
        XCTAssertNil(EdgeSlot.resolve(screen: m, visible: m, neighbors: [adjacent], side: .right, position: 0.5))
        XCTAssertNil(EdgeSlot.resolve(screen: adjacent, visible: adjacent, neighbors: [m], side: .left, position: 0.5))
        XCTAssertNil(
            EdgeSlot.resolve(screen: m, visible: m.insetBy(dx: 46, dy: 0), neighbors: [], side: .right, position: 0.5))
        let partial = adjacent.offsetBy(dx: 0, dy: 410)
        let found = try XCTUnwrap(
            EdgeSlot.resolve(screen: m, visible: m, neighbors: [partial], side: .right, position: 0.4))
        XCTAssertEqual(found.hover.width, 4)
        XCTAssertEqual(found.hover.height, 144)
        XCTAssertEqual(found.drop.height, 176)
        XCTAssertLessThanOrEqual(found.drop.maxY, 410)
        XCTAssertGreaterThanOrEqual(found.drop.minY, 96)
        XCTAssertNil(
            EdgeSlot.resolve(
                screen: m, visible: m, neighbors: [adjacent.offsetBy(dx: 0, dy: 245)], side: .right, position: 0.5))
        let small = CGRect(x: -970, y: -290, width: 970, height: 580)
        let rect = EdgeSlot.tray(visible: small, side: .left, at: 10, width: 490, height: 690)
        XCTAssertEqual(rect.width, 440)
        XCTAssertEqual(rect.height, 556)
        XCTAssertTrue(small.contains(rect))
        XCTAssertEqual(rect.minX - small.minX, 12)
    }
    func testFourEdgesRespectVisibleBoundsAndTrayAnchors() throws {
        let screen = CGRect(x: -1920, y: -280, width: 1920, height: 1080)
        let visible = CGRect(x: -1920, y: -206, width: 1920, height: 974)
        for side in EdgeSide.allCases {
            let slots = try [0.0, 0.25, 0.5, 0.75, 1.0].map { position in
                try XCTUnwrap(
                    EdgeSlot.resolve(
                        screen: screen, visible: visible, neighbors: [screen], side: side, position: position))
            }
            XCTAssertEqual(Set(slots.map(\.coordinate)).count, 5)
            XCTAssertEqual(slots[2].coordinate, side.isHorizontal ? screen.midX : screen.midY)
            XCTAssertEqual(slots[0].coordinate < slots[4].coordinate, side.isHorizontal)
            for slot in slots {
                XCTAssertEqual(
                    slot.tab.size, side.isHorizontal ? CGSize(width: 88, height: 32) : CGSize(width: 32, height: 88))
                XCTAssertTrue(slot.tab.contains(slot.trigger))
                for region in [slot.drop, slot.hover, slot.trigger, slot.tab, slot.target] {
                    XCTAssertTrue(visible.contains(region), "\(side) \(region)")
                }
                let tray = EdgeSlot.tray(visible: visible, side: side, at: slot.coordinate, width: 360, height: 610)
                XCTAssertTrue(visible.insetBy(dx: 12, dy: 12).contains(tray))
                switch side {
                case .top:
                    XCTAssertEqual(slot.drop.maxY, visible.maxY)
                    XCTAssertEqual(tray.maxY, visible.maxY - 12)
                case .bottom:
                    XCTAssertEqual(slot.drop.minY, visible.minY)
                    XCTAssertEqual(tray.minY, visible.minY + 12)
                case .left:
                    XCTAssertEqual(slot.drop.minX, screen.minX)
                    XCTAssertEqual(tray.minX, visible.minX + 12)
                case .right:
                    XCTAssertEqual(slot.drop.maxX, screen.maxX)
                    XCTAssertEqual(tray.maxX, visible.maxX - 12)
                }
            }
        }
    }
    func testStackedDisplaysExcludeMenuBarDockAndPartialSeams() throws {
        let screen = CGRect(x: -600, y: 280, width: 1360, height: 810)
        let visible = screen.insetBy(dx: 0, dy: 40)
        for side in [EdgeSide.top, .bottom] {
            let adjacent = screen.offsetBy(dx: 0, dy: screen.height * side.normal.y)
            XCTAssertNil(
                EdgeSlot.resolve(screen: screen, visible: visible, neighbors: [adjacent], side: side, position: 0.4))
            for fraction in [0.0, 0.33, 0.8, 1.0] {
                let neighbor = adjacent.offsetBy(dx: 540, dy: 0)
                let slot = try XCTUnwrap(
                    EdgeSlot.resolve(
                        screen: screen, visible: visible, neighbors: [neighbor], side: side, position: fraction))
                XCTAssertLessThanOrEqual(slot.drop.maxX, neighbor.minX)
                XCTAssertGreaterThanOrEqual(slot.drop.minX, screen.minX + 96)
            }
            XCTAssertNil(
                EdgeSlot.resolve(
                    screen: screen, visible: visible, neighbors: [adjacent.offsetBy(dx: 230, dy: 0)], side: side,
                    position: 0))
        }
    }
    func testPositionEditorProjectionRoundTripAndClamping() {
        let screen = CGRect(x: 5, y: 5, width: 154, height: 92)
        for side in EdgeSide.allCases {
            for value in [0.0, 0.18, 0.5, 0.92, 1.0] {
                let placement = EdgePlacement(side: side, position: value)
                let point = placement.point(in: screen, inset: 19)
                for oldSide in EdgeSide.allCases {
                    let result = EdgePlacement(side: oldSide, position: 0.5).moving(to: point, in: screen, inset: 19)
                    XCTAssertEqual(result.side, side)
                    XCTAssertEqual(result.position, value, accuracy: 0.0001)
                }
            }
        }
        let start = EdgePlacement(side: .right, position: 0.5)
        XCTAssertEqual(
            start.moving(to: CGPoint(x: -30, y: 90), in: screen, inset: 19), EdgePlacement(side: .left, position: 1))
        XCTAssertEqual(
            start.moving(to: CGPoint(x: 6, y: -20), in: screen, inset: 19), EdgePlacement(side: .top, position: 0))
        XCTAssertEqual(start.moving(to: .zero, in: .zero, inset: 19), start)
        XCTAssertEqual(EdgePlacement(side: .right, position: .nan).position, 0.5)
        XCTAssertEqual(EdgePlacement(side: .left, position: 5).position, 1)
        XCTAssertEqual(EdgePlacement(side: .top, position: -10).position, 0)
    }
    func testLegacyPositionKeepsPhysicalCenterAndFractionalAnchorKeepsTrayWidth() throws {
        let screen = CGRect(x: -825, y: 90, width: 1366, height: 890)
        let visible = CGRect(x: -825, y: 210, width: 1366, height: 736)
        for side in [EdgeSide.left, .right] {
            for fraction in [0.0, 0.23, 0.5, 0.72, 1.0] {
                let upgraded = EdgeSlot.upgradedPosition(fraction, screen: screen, visible: visible)
                let slot = try XCTUnwrap(
                    EdgeSlot.resolve(
                        screen: screen, visible: visible, neighbors: [], side: side, position: upgraded))
                let oldCenter = min(screen.maxY - 184, max(visible.minY + 88, screen.maxY - screen.height * fraction))
                XCTAssertEqual(slot.center.y, oldCenter, accuracy: 0.5)
            }
        }
        for side in EdgeSide.allCases {
            let tray = EdgeSlot.tray(visible: visible, side: side, at: 50.87, width: 360, height: 415)
            XCTAssertEqual(tray.width, 360)
            XCTAssertEqual(tray.height, 415)
        }
    }
    func testDirectHandlePressThresholdOffsetAndRoundTrip() throws {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let rect = CGRect(x: 0, y: 64, width: 1920, height: 986)
        let start = try XCTUnwrap(
            EdgeSlot.resolve(
                screen: screen, visible: rect, neighbors: [], side: .right, position: 0.5))
        let down = CGPoint(x: 1917, y: start.center.y + 23)
        var drag = EdgeHandleDrag(start: down, slot: start, displays: [(screen, rect)])
        drag.update(at: CGPoint(x: down.x - 1, y: down.y + 2))
        XCTAssertFalse(drag.moved)
        XCTAssertNil(drag.destination)
        drag.update(at: CGPoint(x: 1890, y: 782))
        XCTAssertTrue(drag.moved)
        XCTAssertEqual(drag.destination?.slot.center, CGPoint(x: 1920, y: 759))
        drag.update(at: down)
        XCTAssertTrue(drag.moved)
        XCTAssertEqual(drag.destination?.slot, start)
        for (p, side) in [
            (CGPoint(x: 1873, y: 675), EdgeSide.right), (CGPoint(x: 35, y: 250), .left),
            (CGPoint(x: 509, y: 1055), .top), (CGPoint(x: 1226, y: 40), .bottom),
            (CGPoint(x: 932, y: 588), .top), (CGPoint(x: 980, y: 524), .bottom)
        ] {
            drag.update(at: p)
            let result = try XCTUnwrap(drag.destination)
            XCTAssertEqual(result.slot.side, side)
            XCTAssertEqual(result.placement.side, side)
            XCTAssertTrue(rect.contains(result.slot.handle))
            XCTAssertEqual(
                EdgeSlot.resolve(
                    screen: screen, visible: rect, neighbors: [], side: side, position: result.placement.position),
                result.slot)
        }
    }

    func testHandleSnapsToNearestReachablePointAcrossNegativeScreensAndSeams() throws {
        let left = CGRect(x: -1600, y: 0, width: 1600, height: 1000)
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let screens = [left, main]
        let mainWork = CGRect(x: 0, y: 0, width: 1376, height: 870)
        let start = try XCTUnwrap(
            EdgeSlot.resolve(
                screen: left, visible: left, neighbors: screens, side: .left, position: 0.5))
        var drag = EdgeHandleDrag(start: start.center, slot: start, displays: [(left, left), (main, mainWork)])
        drag.update(at: CGPoint(x: -5, y: 340))
        XCTAssertEqual(drag.destination?.slot.side, .bottom, "A shared seam cannot be a destination")
        XCTAssertEqual(drag.destination?.slot.frame, left)
        drag.update(at: CGPoint(x: 10, y: 700))
        XCTAssertEqual(drag.destination?.slot.side, .top)
        XCTAssertEqual(drag.destination?.slot.frame, main)
        drag.update(at: CGPoint(x: 1435, y: 720))
        XCTAssertEqual(drag.destination?.slot.side, .top, "The side Dock must win")
        drag.update(at: CGPoint(x: -1514, y: 376))
        XCTAssertEqual(drag.destination?.slot.side, .left)
        XCTAssertEqual(drag.destination?.slot.center.y, 376)
        var missing = EdgeHandleDrag(start: start.center, slot: start, displays: [])
        missing.update(at: .zero)
        XCTAssertTrue(missing.moved)
        XCTAssertNil(missing.destination)
    }

    func testHandleProjectionHonorsPartialSeamsCornersAndOppositeEdges() throws {
        let screen = CGRect(x: 20, y: -90, width: 1512, height: 982)
        let other = screen.offsetBy(dx: 1512, dy: 542)
        let neighbors = [screen, other]
        let start = try XCTUnwrap(
            EdgeSlot.resolve(
                screen: screen, visible: screen, neighbors: neighbors, side: .top, position: 0.5))
        var drag = EdgeHandleDrag(start: start.center, slot: start, displays: [(screen, screen), (other, other)])
        drag.update(at: CGPoint(x: screen.maxX - 2, y: other.minY + 42))
        let cut = try XCTUnwrap(drag.destination)
        XCTAssertEqual(cut.slot.side, .right)
        XCTAssertEqual(cut.slot.drop.maxY, other.minY)
        XCTAssertEqual(
            EdgeSlot.resolve(
                screen: screen, visible: screen, neighbors: neighbors, side: cut.placement.side,
                position: cut.placement.position), cut.slot)
        for x in stride(from: screen.minX + 1, to: screen.maxX, by: 63) {
            for y in stride(from: screen.minY + 1, to: screen.maxY, by: 47) {
                let point = CGPoint(x: x, y: y)
                drag.update(at: point)
                let result = try XCTUnwrap(drag.destination)
                XCTAssertEqual(result.slot.frame, screen)
                XCTAssertTrue(screen.contains(result.slot.handle))
                XCTAssertTrue(screen.contains(result.slot.drop))
                XCTAssertTrue(screen.contains(result.slot.target))
                XCTAssertEqual(
                    EdgeSlot.resolve(
                        screen: screen, visible: screen, neighbors: neighbors, side: result.placement.side,
                        position: result.placement.position), result.slot)
                for side in EdgeSide.allCases {
                    for position in [0.0, 0.25, 0.5, 0.75, 1.0] {
                        if let comparison = EdgeSlot.resolve(
                            screen: screen, visible: screen, neighbors: neighbors,
                            side: side, position: position)
                        {
                            let actual = hypot(point.x - result.slot.center.x, point.y - result.slot.center.y)
                            let alternative = hypot(point.x - comparison.center.x, point.y - comparison.center.y)
                            XCTAssertLessThanOrEqual(actual, alternative + 0.51)
                        }
                    }
                }
            }
        }
    }
    func testZoomPivotAndSnaps() {
        let world = CGPoint(x: -123, y: 899)
        let camera = Camera(x: -25, y: 44, zoom: 1.25)
        let pivot = camera.project(world)
        let zoomed = camera.scaled(1.3, around: pivot)
        XCTAssertEqual(zoomed.unproject(pivot).x, world.x, accuracy: 0.001)
        XCTAssertEqual(zoomed.unproject(pivot).y, world.y, accuracy: 0.001)
        XCTAssertEqual(zoomed.scaled(10, around: pivot).zoom, 2)
        XCTAssertEqual(zoomed.scaled(0.01, around: pivot).zoom, 0.5)
        let target = CGRect(x: 206, y: 207, width: 200, height: 200)
        let snap = BoardLayout.snap(CGRect(x: 0, y: 0, width: 200, height: 200), others: [target], zoom: 1)
        XCTAssertEqual(snap.offset.x, 6)
        XCTAssertNil(snap.y)
        let cards = [
            Placement(x: -1600, y: 100, width: 200, height: 120, z: 1),
            Placement(x: 4000, y: -2100, width: 220, height: 100, z: 2)
        ]
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 480)
        let fit = BoardLayout.fit(cards, in: bounds.size)
        XCTAssertLessThan(fit.zoom, 0.5)
        XCTAssertTrue(cards.allSatisfy { bounds.contains(fit.project($0.rect)) })
    }
    func testNarrowWindowAndNoOverlap() {
        let cards = (0..<8).map { Card(kind: .note, title: String($0), body: "想法") }
        let positions = BoardLayout.initial(cards, size: CGSize(width: 720, height: 600))
        XCTAssertEqual(Set(positions.values.map(\.x)).count, 1)
        let extra = Card(kind: .quote, title: "摘录", body: "一行文字")
        let append = BoardLayout.adding(
            [extra], among: Array(positions.values), viewport: CGRect(x: 0, y: 0, width: 720, height: 600))
        XCTAssertTrue(positions.values.allSatisfy { !$0.rect.intersects(append[extra.id]!.rect) })
    }
}
