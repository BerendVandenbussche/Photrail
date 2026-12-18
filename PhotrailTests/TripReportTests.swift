import XCTest
@testable import Photrail

/// The "Report a Problem" email: useful for finding why a trip came out wrong, without
/// coordinates, photo IDs or exact dates.
final class TripReportTests: XCTestCase {

    private let home = GeoPhoto.Coordinate(latitude: 50.85, longitude: 4.35)   // Brussels
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func photo(_ id: String, lat: Double, lon: Double, code: String, city: String,
                       day: Int, hour: Int = 12) -> GeoPhoto {
        GeoPhoto(id: id,
                 coordinate: .init(latitude: lat, longitude: lon),
                 date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400 + TimeInterval(hour) * 3_600),
                 country: code, countryCode: code, city: city, isGeocoded: true)
    }

    private func lyon(_ day: Int, hour: Int = 12) -> GeoPhoto {
        photo("lyon-\(day)-\(hour)", lat: 45.7640, lon: 4.8357, code: "FR", city: "Lyon", day: day, hour: hour)
    }

    private func brussels(_ day: Int) -> GeoPhoto {
        photo("bxl-\(day)", lat: 50.8467, lon: 4.3525, code: "BE", city: "Brussels", day: day)
    }

    private func report(details: String = "Ended a day later") throws -> String {
        let photos = [brussels(99), lyon(100, hour: 10), lyon(100, hour: 18), lyon(101), lyon(102), brussels(103)]
        let trips = TripDetector().detect(from: photos, homeCoordinate: home, homeCountryCode: "BE")
        let trip = try XCTUnwrap(trips.first)
        return TripReport.body(trip: trip, problem: .wrongDates, details: details, photos: photos,
                               home: home, homeCountryCode: "BE", places: [], calendar: calendar,
                               appVersion: "5.14.0 (36)", system: "iOS 18")
    }

    func testReportDescribesTheTrip() throws {
        let body = try report()
        XCTAssertTrue(body.contains("What's wrong: The dates are wrong"))
        XCTAssertTrue(body.contains("Ended a day later"))
        XCTAssertTrue(body.contains("Trip: abroad"))
        XCTAssertTrue(body.contains("Length: 3 days · 4 photos"))
        XCTAssertTrue(body.contains("Lyon, FR"))
        XCTAssertTrue(body.contains("  day 1: 2 ·"))
        // The home photos just around the trip show up as outside it.
        XCTAssertTrue(body.contains("  day 0 (outside trip): 1 · 0 km · 1 · BE"))
        XCTAssertTrue(body.contains("  day 4 (outside trip): 1 · 0 km · 1 · BE"))
    }

    func testReportHoldsNoCoordinatesIDsOrDates() throws {
        let body = try report()
        for secret in ["45.76", "4.83", "50.84", "50.85", "4.35", "lyon-", "bxl-", "11/04", "1970-04"] {
            XCTAssertFalse(body.contains(secret), "report contains \(secret)")
        }
        XCTAssertTrue(body.contains("Month: 04/1970"))
    }

    func testEmptyDescription() throws {
        XCTAssertTrue(try report(details: "  ").contains("(no description)"))
    }
}
