import XCTest
@testable import Photrail

/// An "On this day" memory told as a day: its moments, route, place in the trip and what made
/// it stand out.
final class MemoryDayBuilderTests: XCTestCase {

    private let home = GeoPhoto.Coordinate(latitude: 50.85, longitude: 4.35)   // Brussels
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2023, month: 6, day: day, hour: hour, minute: minute))!
    }

    private func photo(_ id: String, _ lat: Double, _ lon: Double, city: String, at date: Date,
                       code: String = "PT") -> GeoPhoto {
        GeoPhoto(id: id, coordinate: .init(latitude: lat, longitude: lon), date: date,
                 country: "Portugal", countryCode: code, city: city, isGeocoded: true)
    }

    /// A day in Lisbon and Sintra: breakfast in town, Sintra in the afternoon, dinner back.
    private var dayPhotos: [GeoPhoto] {
        [photo("a", 38.7110, -9.1390, city: "Lisbon", at: date(14, 9, 10)),
         photo("b", 38.7111, -9.1391, city: "Lisbon", at: date(14, 10, 30)),   // same square
         photo("c", 38.7880, -9.3900, city: "Sintra", at: date(14, 14, 5)),
         photo("d", 38.7900, -9.3910, city: "Sintra", at: date(14, 15, 40)),
         photo("e", 38.7130, -9.1400, city: "Lisbon", at: date(14, 20, 15))]
    }

    private func memory(_ photos: [GeoPhoto]) -> Memory {
        Memory(id: "2023-PT", year: 2023, yearsAgo: 3, date: date(14, 0), country: "Portugal",
               countryCode: "PT", flag: "🇵🇹", city: "Lisbon", photoIDs: photos.map(\.id))
    }

    /// The trip's first three days, in and around Lisbon.
    private var earlierDays: [GeoPhoto] {
        [photo("t1", 38.71, -9.14, city: "Lisbon", at: date(11, 12)),
         photo("t2", 38.69, -9.21, city: "Belém", at: date(12, 12)),
         photo("t3", 38.70, -9.42, city: "Cascais", at: date(13, 12))]
    }

    private func build(extra: [GeoPhoto] = [], withTrip: Bool = true) throws -> MemoryDay {
        let photos = dayPhotos
        let all = photos + extra
        let trip = withTrip
            ? try XCTUnwrap(TripDetector().detect(from: earlierDays + all,
                                                  homeCoordinate: home, homeCountryCode: "BE").first)
            : nil
        return MemoryDayBuilder.make(memory: memory(photos), photos: all, allPhotos: all,
                                     trip: trip, home: home, calendar: calendar)
    }

    func testMomentsFollowTheDay() throws {
        let day = try build()
        XCTAssertEqual(day.moments.map(\.part), [.morning, .afternoon, .evening])
        XCTAssertEqual(day.moments[0].photoIDs, ["a", "b"])
        XCTAssertEqual(day.moments[1].cities, ["Sintra"])
        XCTAssertEqual(day.start, date(14, 9, 10))
        XCTAssertEqual(day.end, date(14, 20, 15))
    }

    func testRouteMergesPhotosTakenInOnePlace() throws {
        let day = try build()
        // "a" and "b" are a few metres apart: one point.
        XCTAssertEqual(day.route.count, 4)
        XCTAssertEqual(day.cities, ["Lisbon", "Sintra"])
        XCTAssertEqual(day.routeTitle, "Lisbon → Sintra")
        XCTAssertGreaterThan(day.distanceKm, 40)
    }

    func testDayOfTheTrip() throws {
        let day = try build()
        XCTAssertEqual(day.dayNumber, 4)
        XCTAssertEqual(day.tripDays, 4)
        XCTAssertNotNil(day.tripID)
        XCTAssertEqual(try XCTUnwrap(day.distanceFromHomeKm), 1_720, accuracy: 40)
    }

    func testWithoutTripThereIsNoDayNumber() throws {
        let day = try build(withTrip: false)
        XCTAssertNil(day.dayNumber)
        XCTAssertNil(day.tripDays)
    }

    func testFirstDayInCountry() throws {
        XCTAssertTrue(try build(withTrip: false).isFirstDayInCountry)
        let earlier = photo("old", 41.15, -8.61, city: "Porto", at: date(2, 12))
        XCTAssertFalse(try build(extra: [earlier], withTrip: false).isFirstDayInCountry)
    }

    func testPartsOfTheDay() {
        XCTAssertEqual(MemoryDay.Moment.Part.of(hour: 4), .night)
        XCTAssertEqual(MemoryDay.Moment.Part.of(hour: 5), .morning)
        XCTAssertEqual(MemoryDay.Moment.Part.of(hour: 12), .afternoon)
        XCTAssertEqual(MemoryDay.Moment.Part.of(hour: 17), .evening)
        XCTAssertEqual(MemoryDay.Moment.Part.of(hour: 22), .night)
    }
}
