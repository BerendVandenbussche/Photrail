import XCTest
@testable import Photrail

/// The Year in Travel is only out around year-end.
final class YearRecapSeasonTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Brussels")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testOutFromMidDecemberToMidJanuary() {
        XCTAssertNil(YearRecapSeason.year(on: date(2026, 12, 14, 23), calendar: calendar))
        XCTAssertEqual(YearRecapSeason.year(on: date(2026, 12, 15, 0), calendar: calendar), 2026)
        XCTAssertEqual(YearRecapSeason.year(on: date(2026, 12, 31, 23), calendar: calendar), 2026)
        XCTAssertEqual(YearRecapSeason.year(on: date(2027, 1, 1, 0), calendar: calendar), 2026)
        XCTAssertEqual(YearRecapSeason.year(on: date(2027, 1, 15, 23), calendar: calendar), 2026)
        XCTAssertNil(YearRecapSeason.year(on: date(2027, 1, 16, 0), calendar: calendar))
        XCTAssertNil(YearRecapSeason.year(on: date(2027, 7, 1), calendar: calendar))
    }

    func testLatestYearIsNeverOneStillGoingOn() {
        XCTAssertEqual(YearRecapSeason.latestYear(on: date(2026, 12, 14), calendar: calendar), 2025)
        XCTAssertEqual(YearRecapSeason.latestYear(on: date(2026, 12, 15), calendar: calendar), 2026)
        XCTAssertEqual(YearRecapSeason.latestYear(on: date(2027, 1, 5), calendar: calendar), 2026)
        XCTAssertEqual(YearRecapSeason.latestYear(on: date(2027, 6, 1), calendar: calendar), 2026)
    }

    func testNotificationIsPlannedAheadForTheEveningItComesOut() {
        XCTAssertEqual(YearRecapSeason.yearToNotify(on: date(2027, 3, 1), calendar: calendar), 2027)
        XCTAssertEqual(YearRecapSeason.yearToNotify(on: date(2027, 1, 5), calendar: calendar), 2026)
        XCTAssertEqual(YearRecapSeason.notificationDate(for: 2027, calendar: calendar), date(2027, 12, 15, 19))
    }
}
