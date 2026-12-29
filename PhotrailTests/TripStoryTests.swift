import XCTest
@testable import Photrail

/// How a trip's photos are divided over its page: per place, or per day around one place.
final class TripStoryTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour))!
    }

    private func photo(_ id: String, _ city: String, _ day: Int, _ hour: Int = 12) -> GeoPhoto {
        GeoPhoto(id: id, coordinate: .init(latitude: 0, longitude: 0), date: date(day, hour),
                 country: "Test", countryCode: "XX", city: city)
    }

    private func stop(_ name: String, lon: Double, photos: [String]) -> Trip.TripStop {
        .init(id: "\(name),XX", name: name, countryCode: "XX", flag: "", latitude: 0, longitude: lon,
              firstVisit: date(1), photoCount: photos.count, photoIDs: photos)
    }

    private func makeTrip(_ stops: [Trip.TripStop], wonders: [Trip.WonderHit] = []) -> Trip {
        Trip(id: "trip", countryCode: "XX", country: "Test", flag: "",
             countries: [.init(id: "XX", name: "Test", flag: "", photoCount: 1)],
             startDate: date(1), endDate: date(9), photoCount: 0, cities: stops.map(\.name), stops: stops,
             photoIDs: stops.flatMap(\.photoIDs), coordinate: .init(latitude: 0, longitude: 0),
             highestAltitude: nil, wonders: wonders)
    }

    func testPlacesFarApartEachGetTheirOwnRow() {
        let wonder = Trip.WonderHit(id: "w", name: "W", emoji: "", isOfficial: true, photoID: "c", photoIDs: ["c", "b"])
        let trip = makeTrip([stop("Rome", lon: 0, photos: ["a", "b"]), stop("Naples", lon: 2, photos: ["c"])], wonders: [wonder])
        let photos = [photo("c", "Naples", 5), photo("b", "Rome", 3), photo("a", "Rome", 1), photo("other", "Paris", 2)]
        let story = TripStoryBuilder.make(trip: trip, photos: photos, isLive: false, calendar: calendar)

        XCTAssertEqual(story.grouping, .places)
        XCTAssertEqual(story.chapters.map(\.number), [1, 2])
        XCTAssertEqual(story.chapters.map(\.photoIDs), [["a", "b"], ["c"]])
        XCTAssertEqual(story.chapters[0].start, date(1))
        XCTAssertEqual(story.chapters[0].end, date(3))
        XCTAssertEqual(story.wonderDates["w"], date(3))
    }

    func testAroundOnePlaceTheRowsAreDays() {
        // 0.2° is about 22 km: an outing from the same base.
        let trip = makeTrip([stop("Lisbon", lon: 0, photos: ["a", "b", "d"]), stop("Sintra", lon: 0.2, photos: ["c"])])
        let photos = [photo("d", "Lisbon", 2, 20), photo("c", "Sintra", 2, 10), photo("b", "Lisbon", 2, 9),
                      photo("a", "Lisbon", 1)]
        let story = TripStoryBuilder.make(trip: trip, photos: photos, isLive: false, calendar: calendar)

        XCTAssertEqual(story.grouping, .days)
        XCTAssertEqual(story.chapters.map(\.photoIDs), [["a"], ["b", "c", "d"]])
        XCTAssertEqual(story.chapters[1].cities, ["Lisbon", "Sintra"])
        XCTAssertNil(story.chapters[0].number)
    }

    func testOneDayTripKeepsItsPlaces() {
        let trip = makeTrip([stop("Bruges", lon: 0, photos: ["a"]), stop("Damme", lon: 0.1, photos: ["b"])])
        let story = TripStoryBuilder.make(trip: trip, photos: [photo("a", "Bruges", 1, 9), photo("b", "Damme", 1, 15)],
                                          isLive: false, calendar: calendar)
        XCTAssertEqual(story.grouping, .places)
    }

    func testTripInProgressShowsTheNewestDayFirst() {
        let trip = makeTrip([stop("Rome", lon: 0, photos: ["a"]), stop("Naples", lon: 2, photos: ["b"])])
        let story = TripStoryBuilder.make(trip: trip, photos: [photo("a", "Rome", 1), photo("b", "Naples", 2)],
                                          isLive: true, calendar: calendar)
        XCTAssertEqual(story.grouping, .days)
        XCTAssertEqual(story.chapters.map(\.photoIDs), [["b"], ["a"]])
    }

    func testPlacesAddedByHandHaveNoDates() {
        let story = TripStoryBuilder.make(trip: makeTrip([stop("Reykjavík", lon: 0, photos: [])]), photos: [],
                                          isLive: false, calendar: calendar)
        XCTAssertEqual(story.grouping, .places)
        XCTAssertEqual(story.chapters.map(\.cities), [["Reykjavík"]])
        XCTAssertNil(story.chapters[0].start)
    }
}
