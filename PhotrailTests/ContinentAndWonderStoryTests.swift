import XCTest
@testable import Photrail

/// What the pages of a continent and a wonder tell.
final class ContinentAndWonderStoryTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func photo(_ id: String, _ date: Date, _ code: String, city: String? = nil,
                       latitude: Double = 0, longitude: Double = 0) -> GeoPhoto {
        GeoPhoto(id: id, coordinate: .init(latitude: latitude, longitude: longitude), date: date,
                 country: code, countryCode: code, city: city)
    }

    private func country(_ code: String, last: Date, photos: [String]) -> CountryStat {
        CountryStat(id: code, name: code, flag: "", photoCount: photos.count, cities: [],
                    firstVisit: last, lastVisit: last, photoIDs: photos)
    }

    private func makeTrip(_ id: String, _ codes: [String], from start: Date, photos: [String]) -> Trip {
        Trip(id: id, countryCode: codes[0], country: codes[0], flag: "",
             countries: codes.map { .init(id: $0, name: $0, flag: "", photoCount: 1) },
             startDate: start, endDate: start, photoCount: photos.count, cities: [], stops: [],
             photoIDs: photos, coordinate: .init(latitude: 0, longitude: 0), highestAltitude: nil, wonders: [])
    }

    /// A square of `size` degrees.
    private func outline(_ code: String, latitude: Double, longitude: Double, size: Double = 4) -> OfflineCountryGeocoder.Outline {
        .init(code: code, continent: nil, rings: [[
            (latitude: latitude, longitude: longitude), (latitude: latitude + size, longitude: longitude),
            (latitude: latitude + size, longitude: longitude + size), (latitude: latitude, longitude: longitude + size),
        ]])
    }

    // MARK: - Continent

    func testCountriesAreLatestFirstWithHomeAtTheEnd() {
        let countries = [country("BE", last: date(2026, 12, 1), photos: ["b"]),
                         country("PT", last: date(2024, 4, 1), photos: ["p"]),
                         country("IT", last: date(2026, 6, 1), photos: ["i1", "i2"])]
        let photos = [photo("i1", date(2026, 5, 30), "IT"), photo("b", date(2026, 12, 1), "BE"),
                      photo("i2", date(2026, 6, 1), "IT"), photo("p", date(2024, 4, 1), "PT"),
                      photo("elsewhere", date(2025, 1, 1), "US")]
        let trips = [makeTrip("t", ["IT", "PT"], from: date(2026, 5, 30), photos: ["i1"]),
                     makeTrip("us", ["US"], from: date(2025, 1, 1), photos: ["elsewhere"])]
        let story = ContinentStoryBuilder.make(continent: .europe, countries: countries, trips: trips, photos: photos,
                                               outlines: [outline("IT", latitude: 42, longitude: 11)], homeCode: "BE")

        XCTAssertEqual(story.entries.map(\.id), ["IT", "PT", "BE"])
        XCTAssertEqual(story.entries.map(\.isHome), [false, false, true])
        XCTAssertEqual(story.entries[0].photoIDs, ["i2", "i1"])
        XCTAssertEqual(story.photoIDs, ["b", "i2", "i1", "p"])
        XCTAssertEqual(story.tripCount, 1)
        XCTAssertTrue(story.visits.isEmpty)
        XCTAssertTrue(story.famousPlaces.isEmpty)
        XCTAssertEqual(story.map?.visited.map(\.id), [0])
    }

    func testOneCountryIsToldPerTrip() {
        let peru = country("PE", last: date(2023, 10, 20), photos: ["a", "b"])
        let photos = [photo("b", date(2023, 10, 20), "PE"), photo("a", date(2023, 10, 5), "PE")]
        let trips = [makeTrip("t", ["PE"], from: date(2023, 10, 5), photos: ["a", "b"])]
        let story = ContinentStoryBuilder.make(continent: .southAmerica, countries: [peru], trips: trips, photos: photos,
                                               outlines: [], homeCode: nil)
        XCTAssertEqual(story.visits.map(\.photoIDs), [["a", "b"]])
    }

    func testUnvisitedContinentShowsFamousPlacesApartFromEachOther() {
        let story = ContinentStoryBuilder.make(continent: .europe, countries: [], trips: [], photos: [],
                                               outlines: [outline("IT", latitude: 42, longitude: 11)], homeCode: nil)
        XCTAssertEqual(story.famousPlaces.first?.id, "colosseum")
        XCTAssertLessThanOrEqual(story.famousPlaces.count, 6)
        let ids = Set(story.famousPlaces.map(\.id))
        XCTAssertFalse(ids.isSuperset(of: ["stonehenge", "big-ben"]))
        XCTAssertEqual(story.map?.pins.count, story.famousPlaces.count)
    }

    func testCountryInSeveralPiecesKeepsItsMainland() throws {
        let australia = country("AU", last: date(2025, 1, 1), photos: ["a"])
        let story = ContinentStoryBuilder.make(continent: .oceania, countries: [australia], trips: [],
                                               photos: [photo("a", date(2025, 1, 1), "AU")],
                                               outlines: [outline("AU", latitude: -30, longitude: 135, size: 10),
                                                          outline("AU", latitude: -12, longitude: 123, size: 0.1)],
                                               homeCode: nil)
        let part = try XCTUnwrap(story.map?.visited.first)
        let inland = try XCTUnwrap(ContinentFrame(.oceania).point(latitude: -25, longitude: 140))
        XCTAssertEqual(story.map?.visited.count, 1)
        XCTAssertTrue(part.path.contains(inland))
        XCTAssertEqual(part.center.x, inland.x, accuracy: 1)
    }

    func testMapPutsNorthUpAndLeavesOutTheFarSideOfTheWorld() throws {
        let frame = ContinentFrame(.europe)
        let brussels = try XCTUnwrap(frame.point(latitude: 50.85, longitude: 4.35))
        let rome = try XCTUnwrap(frame.point(latitude: 41.9, longitude: 12.5))
        XCTAssertTrue(frame.rect.contains(brussels))
        XCTAssertLessThan(brussels.y, rome.y)
        XCTAssertLessThan(brussels.x, rome.x)
        XCTAssertNil(frame.point(latitude: -40, longitude: 175))
    }

    // MARK: - Wonder

    private func stat(_ photos: [GeoPhoto]) -> WonderStat {
        let wonder = Wonder(id: "w", name: "W", countryCode: "IT", emoji: "", category: .landmark,
                            latitude: 41.89, longitude: 12.49, radiusMeters: 500)
        return WonderStat(wonder: wonder, photoCount: photos.count, photoIDs: photos.map(\.id))
    }

    func testVisitsArePerTripAndPerDayOutsideTrips() {
        let photos = [photo("a", date(2017, 10, 4), "IT", city: "Rome"), photo("b", date(2017, 10, 5), "IT", city: "Rome"),
                      photo("c", date(2026, 6, 13, 9), "IT", city: "Rome"), photo("d", date(2026, 6, 13, 18), "IT", city: "Ostia")]
        let trip = makeTrip("t", ["IT"], from: date(2017, 10, 3), photos: ["a", "b", "x"])
        let story = WonderStoryBuilder.make(stat: stat(photos), trips: [trip],
                                            photos: photos + [photo("x", date(2017, 10, 3), "IT")], calendar: calendar)

        XCTAssertEqual(story.visits.map(\.photoIDs), [["c", "d"], ["a", "b"]])
        XCTAssertNil(story.visits[0].trip)
        XCTAssertEqual(story.visits[1].trip?.id, "t")
        XCTAssertEqual(story.city, "Rome")
    }

    func testPhotosTakenCloseTogetherShareADot() {
        let photos = [photo("a", date(2026, 6, 13, 9), "IT", latitude: 41.8900, longitude: 12.4900),
                      photo("b", date(2026, 6, 13, 10), "IT", latitude: 41.89001, longitude: 12.49001),
                      photo("c", date(2026, 6, 13, 11), "IT", latitude: 41.8930, longitude: 12.4940)]
        let story = WonderStoryBuilder.make(stat: stat(photos), trips: [], photos: photos, calendar: calendar)
        XCTAssertEqual(story.spots.map(\.photoIDs), [["a", "b"], ["c"]])
    }
}
