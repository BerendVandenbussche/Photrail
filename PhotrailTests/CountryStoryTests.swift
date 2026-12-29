import XCTest
import CoreLocation
@testable import Photrail

/// What a country's page tells: photos and places per region, days per trip, trip titles, and
/// which region a tap on the map means.
final class CountryStoryTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func day(_ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: 12))! }

    private func square(_ region: Int, lon: Int32) -> OfflineRegions.Area {
        let x = lon * 1000
        return .init(region: region, rings: [[.init(x: x, y: 0), .init(x: x + 1000, y: 0),
                                              .init(x: x + 1000, y: 1000), .init(x: x, y: 1000)]])
    }

    private func photo(_ id: String, _ city: String, lon: Double, day: Int) -> GeoPhoto {
        GeoPhoto(id: id, coordinate: .init(latitude: 0.5, longitude: lon), date: self.day(day),
                 country: "Test", countryCode: "XX", city: city)
    }

    private func city(_ name: String, lon: Double, photos: Int) -> CityStat {
        CityStat(id: "\(name),XX", name: name, country: "Test", countryCode: "XX", photoCount: photos,
                 firstVisit: day(1), lastVisit: day(9), representativeCoordinate: .init(latitude: 0.5, longitude: lon))
    }

    private func country(_ cities: [CityStat], photoIDs: [String]) -> CountryStat {
        CountryStat(id: "XX", name: "Test", flag: "🏳️", photoCount: photoIDs.count, cities: cities,
                    firstVisit: day(1), lastVisit: day(9), photoIDs: photoIDs)
    }

    private func trip(photoIDs: [String], codes: [String] = ["XX"], name: String? = nil) -> Trip {
        Trip(id: "trip", countryCode: "XX", country: "Test", flag: "🏳️",
             countries: codes.map { .init(id: $0, name: $0, flag: "🏳️", photoCount: 1) },
             startDate: day(1), endDate: day(9), photoCount: photoIDs.count, cities: [],
             stops: [.init(id: "Small,XX", name: "Small", countryCode: "XX", flag: "", latitude: 0.5, longitude: 0.5,
                           firstVisit: day(1), photoCount: 1),
                     .init(id: "Big,XX", name: "Big", countryCode: "XX", flag: "", latitude: 0.5, longitude: 1.5,
                           firstVisit: day(2), photoCount: 5),
                     .init(id: "Abroad,YY", name: "Abroad", countryCode: "YY", flag: "", latitude: 0.5, longitude: 5,
                           firstVisit: day(3), photoCount: 9)],
             photoIDs: photoIDs, coordinate: .init(latitude: 0.5, longitude: 0.5), highestAltitude: nil,
             wonders: [], customName: name)
    }

    func testPhotosAndPlacesAreGroupedByRegion() throws {
        let photos = [photo("a", "Small", lon: 0.5, day: 2), photo("b", "Big", lon: 1.5, day: 3),
                      photo("c", "Big", lon: 1.5, day: 4), photo("d", "Near", lon: 1.6, day: 5)]
        let story = CountryStoryBuilder.make(
            country: country([city("Big", lon: 1.5, photos: 2), city("Small", lon: 0.5, photos: 1),
                              city("Near", lon: 1.6, photos: 1)], photoIDs: photos.map(\.id)),
            trips: [trip(photoIDs: photos.map(\.id))], photos: photos,
            areas: [square(1, lon: 0), square(2, lon: 1), square(3, lon: 2)],
            regionNames: [2: "East"], calendar: calendar)

        XCTAssertEqual(story.places.map(\.id), [2, 1], "Most photographed first")
        XCTAssertEqual(story.places[0].name, "East")
        XCTAssertEqual(story.places[0].cities, ["Big", "Near"])
        XCTAssertEqual(story.places[0].photoIDs, ["d", "c", "b"])
        XCTAssertEqual(story.places[1].name, "Small", "A region without a name is called after its main place")
        XCTAssertEqual(story.photoIDs, ["d", "c", "b", "a"])
        XCTAssertEqual(story.visits[0].photoIDs, ["a", "b", "c", "d"])
        XCTAssertEqual(story.days, 9)
    }

    func testOnlyDaysInThisCountryCountOnALongerTrip() {
        let photos = [photo("a", "Big", lon: 1.5, day: 3), photo("b", "Big", lon: 1.5, day: 5)]
        let story = CountryStoryBuilder.make(
            country: country([city("Big", lon: 1.5, photos: 2)], photoIDs: ["a", "b"]),
            trips: [trip(photoIDs: ["a", "b", "elsewhere"], codes: ["XX", "YY"])], photos: photos,
            areas: [square(2, lon: 1)], regionNames: [:], calendar: calendar)
        XCTAssertEqual(story.days, 3)
        XCTAssertEqual(story.visits[0].photoIDs, ["a", "b"])
    }

    func testPlacesAddedByHandFillTheMap() {
        let story = CountryStoryBuilder.make(
            country: country([city("Small", lon: 0.5, photos: 0)], photoIDs: []), trips: [], photos: [],
            areas: [square(1, lon: 0), square(2, lon: 1)], regionNames: [1: "West"], calendar: calendar)
        XCTAssertEqual(story.places.map(\.name), ["West"])
        XCTAssertNotNil(story.map)
    }

    func testTripIsCalledAfterItsMainPlacesHere() {
        let here = country([], photoIDs: [])
        let title = CountryStoryBuilder.title(of: trip(photoIDs: []), in: here)
        XCTAssertTrue(title.hasPrefix("Big"))
        XCTAssertTrue(title.contains("Small"))
        XCTAssertFalse(title.contains("Abroad"))
        XCTAssertEqual(CountryStoryBuilder.title(of: trip(photoIDs: [], name: "Honeymoon"), in: here), "Honeymoon")
    }

    func testSampleKeepsFirstAndLast() {
        let ids = (1...100).map(String.init)
        let sample = PhotoStrip.sample(ids, limit: 12)
        XCTAssertEqual(sample.count, 12)
        XCTAssertEqual(sample.first, "1")
        XCTAssertEqual(sample.last, "100")
        XCTAssertEqual(PhotoStrip.sample(["a"], limit: 12), ["a"])
    }

    func testTapSelectsAVisitedRegionAndFarPartsGetTheirOwnFrame() throws {
        // Two regions side by side, and an island far away.
        let areas = [square(1, lon: 0), square(2, lon: 1), square(3, lon: 60)]
        let coverage = try XCTUnwrap(VisitedRegionBuilder.coverage(
            of: "XX", coordinates: [.init(latitude: 0.5, longitude: 0.5), .init(latitude: 0.5, longitude: 60.5)],
            areas: areas))
        let map = try XCTUnwrap(CountryMapDrawing(outlines: VisitedRegionBuilder.outlines(of: areas),
                                                  visited: coverage.regions))
        let size = CGSize(width: 432, height: 232)

        let mainland = map.transform(showing: 1, in: size)
        XCTAssertEqual(map.region(at: CGPoint(x: 116, y: 116), transform: mainland), 1)
        XCTAssertNil(map.region(at: CGPoint(x: 350, y: 116), transform: mainland), "Region 2 wasn't visited")

        let island = map.transform(showing: 3, in: size)
        XCTAssertEqual(map.region(at: CGPoint(x: 216, y: 116), transform: island), 3)
    }

    func testNamesAreBundledForTheRegions() async {
        let areas = await OfflineRegions().areas(for: ["BE"])["BE"] ?? []
        let names = await OfflineRegions().names(for: "BE")
        XCTAssertEqual(Set(areas.map(\.region)), Set(names.keys))
    }
}
