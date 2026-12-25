import XCTest

@testable import LayerCore

final class MonthReviewTests: XCTestCase {
    func testEverySavedItemAppearsOnceInCalendarDayOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var library = LibraryState()
        let folder = Folder(name: "潮汐影展")
        library.folders[folder.id] = folder
        let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 18)))
        for seconds in [-1, -60, 0, 1, 2, 3] {
            let card = Card(
                folderID: folder.id, kind: .quote, title: "日期", at: midnight.addingTimeInterval(Double(seconds)))
            library.cards[card.id] = card
        }
        let entry = Entry(folderID: folder.id, body: "续记", at: midnight.addingTimeInterval(5))
        library.entries[entry.id] = entry
        let shelf = try XCTUnwrap(library.timeline(library.overview(), byYear: false, calendar: calendar).first)
        let month = MonthReview(shelf, calendar: calendar)
        XCTAssertEqual(month.days.map { $0.items.count }, [5, 2])
        XCTAssertEqual(month.ordered, month.days.flatMap(\.items))
        XCTAssertEqual(Set(month.ordered).count, 7)
        XCTAssertEqual(month.ordered.first, entry.id)
        let ids = month.ordered
        XCTAssertEqual(month.move(from: ids[2], horizontal: 0, vertical: 1, columns: 3), ids[4])
        XCTAssertEqual(month.move(from: ids[4], horizontal: 0, vertical: 1, columns: 3), ids[6])
        XCTAssertEqual(month.move(from: ids[5], horizontal: 0, vertical: -1, columns: 3), ids[3])
        XCTAssertEqual(month.move(from: ids[5], horizontal: -1, vertical: 0, columns: 3), ids[4])
        XCTAssertEqual(month.move(from: ids[0], horizontal: 0, vertical: -1, columns: 0), ids[0])
        XCTAssertEqual(month.move(from: ids[6], horizontal: 0, vertical: 1, columns: 3), ids[6])
    }
}

extension MonthReviewTests {
    func testOneImportCanHaveFiveThousandItemsWithTheSameTimestamp() throws {
        let date = Date(timeIntervalSince1970: 1_720_778_800)
        let folder = Folder(name: "索引")
        var state = LibraryState()
        state.folders[folder.id] = folder
        for index in 0..<5_000 {
            var item = Card(folderID: folder.id, kind: .quote, title: "放映素材", body: "本地资料 \(index)", at: date)
            item.rank = Int64(index)
            state.cards[item.id] = item
        }
        let rooms = state.overview()
        let year = try XCTUnwrap(state.timeline(rooms, byYear: true).first)
        let month = try XCTUnwrap(state.timeline(rooms, byYear: false).first)
        let review = MonthReview(month)
        XCTAssertEqual(review.days.count, 1)
        XCTAssertEqual(review.days.first?.items, year.orderedIDs)
        XCTAssertEqual(review.ordered.count, 5_000)
        XCTAssertEqual(state.cards[review.ordered[0]]?.rank, 4_999)
        XCTAssertEqual(state.cards[review.ordered[4_999]]?.rank, 0)
    }

    func testHalfOpenIntervalsAcrossMidnightNewYearAndDST() throws {
        let zones = ["Asia/Shanghai", "America/Los_Angeles", "Pacific/Chatham", "UTC"]
        for zone in zones {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let dates = try [(1, 1), (3, 8), (3, 9), (4, 1), (11, 1), (11, 2)].flatMap { month, day in
                let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
                return [-1, 0, 1, 1800, 86400, -1].map { midnight.addingTimeInterval(TimeInterval($0)) }
            }
            for component in [Calendar.Component.day, .month, .year] {
                var buckets = CalendarBuckets(component, calendar: calendar)
                for date in dates + dates.reversed() {
                    XCTAssertEqual(buckets.start(for: date), calendar.dateInterval(of: component, for: date)?.start, zone)
                }
            }

            var state = LibraryState()
            let folder = Folder(name: "新年")
            state.folders[folder.id] = folder
            let dec = Card(folderID: folder.id, kind: .quote, title: "年末", at: dates[0])
            let jan = Card(folderID: folder.id, kind: .quote, title: "年初", at: dates[1])
            for item in [dec, jan] { state.cards[item.id] = item }
            for mode in [false, true] {
                let groups = state.timeline(state.overview(), byYear: mode, calendar: calendar)
                XCTAssertEqual(groups.map(\.orderedIDs), [[jan.id], [dec.id]], zone)
            }
        }
    }
}
