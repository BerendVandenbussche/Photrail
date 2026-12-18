import XCTest
@testable import Photrail

/// Places that look like everyday life — lived there, family or friends — and the holiday
/// home that must stay a trip. Trips come from `TripDetector`, as in the app.
final class PlaceSuggestionEngineTests: XCTestCase {

    private let engine = PlaceSuggestionEngine()
    private let home = GeoPhoto.Coordinate(latitude: 50.85, longitude: 4.35)   // Brussels

    private let lyon   = (lat: 45.76, lon: 4.84, code: "FR", name: "France", city: "Lyon")
    private let durbuy = (lat: 50.35, lon: 5.46, code: "BE", name: "Belgium", city: "Durbuy")
    private let malaga = (lat: 36.72, lon: -4.42, code: "ES", name: "Spain", city: "Málaga")

    private func photo(_ loc: (lat: Double, lon: Double, code: String, name: String, city: String),
                       day: Int, hour: Int = 12) -> GeoPhoto {
        GeoPhoto(id: "\(loc.city)-\(day)-\(hour)",
                 coordinate: .init(latitude: loc.lat, longitude: loc.lon),
                 date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400 + TimeInterval(hour) * 3_600),
                 country: loc.name, countryCode: loc.code, city: loc.city, isGeocoded: true)
    }

    private func trips(_ photos: [GeoPhoto], places: [HomePlace] = []) -> [Trip] {
        TripDetector().detect(from: photos, homeCoordinate: home, homeCountryCode: "BE", places: places)
    }

    func testLongStayInOnePlaceSuggestsLivedThere() {
        // An internship: two months in Lyon, a photo every few days.
        let photos = stride(from: 0, through: 60, by: 3).map { photo(lyon, day: $0) }
        let suggestions = engine.suggestions(trips: trips(photos), places: [], dismissed: [])
        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions.first?.kind, .lived)
        XCTAssertEqual(suggestions.first?.name, "Lyon")
        XCTAssertNotNil(suggestions.first?.from)
    }

    func testRegularShortVisitsSuggestFamily() {
        // A weekend in Durbuy every three weeks, for most of a year.
        let photos = stride(from: 0, through: 21 * 11, by: 21).flatMap {
            [photo(durbuy, day: $0, hour: 10), photo(durbuy, day: $0 + 1, hour: 10)]
        }
        let suggestions = engine.suggestions(trips: trips(photos), places: [], dismissed: [])
        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions.first?.kind, .family)
        XCTAssertEqual(suggestions.first?.visitCount, 12)
    }

    func testHolidayHomeIsNotSuggested() {
        // A week in Málaga, four times a year: those are trips.
        let photos = [0, 90, 180, 270, 365, 455].flatMap { start in
            (0...7).map { photo(malaga, day: start + $0) }
        }
        XCTAssertTrue(engine.suggestions(trips: trips(photos), places: [], dismissed: []).isEmpty)
    }

    func testDismissedSuggestionStaysGone() {
        let photos = stride(from: 0, through: 60, by: 3).map { photo(lyon, day: $0) }
        let found = trips(photos)
        let id = try! XCTUnwrap(engine.suggestions(trips: found, places: [], dismissed: []).first?.id)
        XCTAssertTrue(engine.suggestions(trips: found, places: [], dismissed: [id]).isEmpty)
    }

    func testNoSuggestionWhereThereIsAlreadyAPlace() {
        // Lyon is a place, but only for an earlier period: the user has decided about Lyon.
        let earlier = HomePlace(name: "Lyon", latitude: lyon.lat, longitude: lyon.lon, kind: .lived,
                                from: Date(timeIntervalSince1970: -400 * 86_400),
                                until: Date(timeIntervalSince1970: -200 * 86_400))
        let photos = stride(from: 0, through: 60, by: 3).map { photo(lyon, day: $0) }
        let suggestions = engine.suggestions(trips: trips(photos, places: [earlier]),
                                             places: [earlier], dismissed: [])
        XCTAssertTrue(suggestions.isEmpty)
    }
}
