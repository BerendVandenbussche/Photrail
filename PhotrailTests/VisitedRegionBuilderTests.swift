import XCTest
import CoreLocation
@testable import Photrail

/// Which areas visited places fill, how areas of one region are joined, and the share and
/// region counts that follow from it.
final class VisitedRegionBuilderTests: XCTestCase {

    private typealias Area = OfflineRegions.Area

    /// A square of one degree with its lower left corner at (`lon`, `lat`).
    private func square(_ region: Int, lon: Int32, lat: Int32) -> Area {
        let x = lon * 1000, y = lat * 1000
        return Area(region: region, rings: [[.init(x: x, y: y), .init(x: x + 1000, y: y),
                                             .init(x: x + 1000, y: y + 1000), .init(x: x, y: y + 1000)]])
    }

    private func at(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    /// Region 1 in two parts, region 2 in one, side by side on the equator.
    private var country: [Area] { [square(1, lon: 0, lat: 0), square(1, lon: 1, lat: 0), square(2, lon: 2, lat: 0)] }

    func testLineIsReadAsRunningDifferences() throws {
        let area = try XCTUnwrap(OfflineRegions.parse("BE\t3\t1000 2000 10 0 0 10|5 5 1 0 0 1"))
        XCTAssertEqual(area.region, 3)
        XCTAssertEqual(area.rings.count, 2)
        XCTAssertEqual(area.rings[0], [.init(x: 1000, y: 2000), .init(x: 1010, y: 2000), .init(x: 1010, y: 2010)])
        XCTAssertNil(OfflineRegions.parse("BE\t3"))
    }

    func testAPlaceFillsOnlyItsPartOfALargeRegion() throws {
        let coverage = try XCTUnwrap(VisitedRegionBuilder.coverage(of: "XX", coordinates: [at(0.5, 0.5), at(0.6, 0.4)],
                                                                   areas: country))
        XCTAssertEqual(coverage.regions.map(\.id), ["XX-1"])
        XCTAssertEqual(coverage.share, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(coverage.visitedRegionCount, 1)
        XCTAssertEqual(coverage.regionCount, 2)
    }

    func testPartsOfOneRegionJoinButRegionsStayApart() throws {
        let coverage = try XCTUnwrap(VisitedRegionBuilder.coverage(
            of: "XX", coordinates: [at(0.5, 0.5), at(0.5, 1.5), at(0.5, 2.5)], areas: country))
        XCTAssertEqual(coverage.share, 1, accuracy: 0.001)
        XCTAssertEqual(coverage.regions.map(\.shapes.count), [1, 1])
        // The border between the two parts is gone: six corners are left of eight.
        XCTAssertEqual(coverage.regions[0].shapes[0].outer.count, 6)
        // Neighbours share one flag.
        XCTAssertEqual(coverage.regions.compactMap(\.labelCoordinate).count, 1)
    }

    func testAPlaceJustOffTheCoastCountsForTheNearestArea() throws {
        let coverage = try XCTUnwrap(VisitedRegionBuilder.coverage(of: "XX", coordinates: [at(-0.05, 2.5)], areas: country))
        XCTAssertEqual(coverage.regions.map(\.id), ["XX-2"])
    }

    func testARegionInsideAnotherIsAHoleInIt() throws {
        let hole: [OfflineRegions.Vertex] = [.init(x: 400, y: 400), .init(x: 400, y: 600),
                                             .init(x: 600, y: 600), .init(x: 600, y: 400)]
        let around = Area(region: 1, rings: square(1, lon: 0, lat: 0).rings + [hole])
        let city = Area(region: 2, rings: [hole.reversed()])
        let inCity = try XCTUnwrap(VisitedRegionBuilder.coverage(of: "XX", coordinates: [at(0.5, 0.5)], areas: [around, city]))
        XCTAssertEqual(inCity.regions.map(\.id), ["XX-2"])
        XCTAssertEqual(inCity.share, 0.04, accuracy: 0.001)
        let outside = try XCTUnwrap(VisitedRegionBuilder.coverage(of: "XX", coordinates: [at(0.1, 0.1)], areas: [around, city]))
        XCTAssertEqual(outside.regions[0].shapes[0].holes.count, 1)
    }

    func testUnknownCountryHasNoCoverage() {
        XCTAssertNil(VisitedRegionBuilder.coverage(of: "XX", coordinates: [at(0, 0)], areas: []))
    }

    /// The bundled file itself: Bruges and Ghent are two of Belgium's eleven regions.
    func testBundledRegionsOfBelgium() async throws {
        let areas = await OfflineRegions().areas(for: ["BE"])["BE"] ?? []
        let coverage = try XCTUnwrap(VisitedRegionBuilder.coverage(
            of: "BE", coordinates: [at(51.209, 3.225), at(51.054, 3.717)], areas: areas))
        XCTAssertEqual(coverage.visitedRegionCount, 2)
        XCTAssertEqual(coverage.regionCount, 11)
        XCTAssertEqual(coverage.share, 0.204, accuracy: 0.01)
    }
}
