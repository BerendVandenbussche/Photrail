import SwiftUI
import CoreLocation

/// A continent told as a story, for its page: a map with the countries you visited, and each
/// of them with its photos. For a continent you haven't been to: famous places to see there.
struct ContinentStory: Sendable {
    struct Entry: Identifiable, Sendable {
        var id: String { country.id }
        let country: CountryStat
        let isHome: Bool
        /// Newest first.
        let trips: [Trip]
        /// Newest first.
        let photoIDs: [String]
    }

    /// The visited parts are numbered by their place in `entries`.
    let map: CountryMapDrawing?
    /// Latest visit first; the home country, where every day is a visit, comes last.
    let entries: [Entry]
    /// The trips, newest first, when there is just one country: its photos per trip then say
    /// more than one row for the whole country.
    let visits: [CountryStory.Visit]
    /// Trips that came through the continent.
    let tripCount: Int
    /// Every photo on the continent, newest first.
    let photoIDs: [String]
    /// Only for a continent without visits. In the order of the numbers on the map.
    let famousPlaces: [Wonder]
}

enum ContinentStoryBuilder {
    private static let maxFamousPlaces = 6

    static func make(continent: Continent, countries: [CountryStat], trips: [Trip], photos: [GeoPhoto],
                     outlines: [OfflineCountryGeocoder.Outline], homeCode: String?,
                     wonders: [Wonder] = WonderCatalog.all) -> ContinentStory {
        var countryOfPhoto: [String: String] = [:]
        for country in countries {
            for id in country.photoIDs { countryOfPhoto[id] = country.id }
        }
        let photos = photos.filter { countryOfPhoto[$0.id] != nil }.sorted { $0.date > $1.date }
        let photosByCountry = Dictionary(grouping: photos) { countryOfPhoto[$0.id] ?? "" }

        let entries = countries
            .sorted {
                let first = $0.id == homeCode, second = $1.id == homeCode
                if first != second { return second }
                return ($0.lastVisit, $1.id) > ($1.lastVisit, $0.id)
            }
            .map { country in
                ContinentStory.Entry(country: country, isHome: country.id == homeCode,
                                     trips: trips.filter { $0.countryCodes.contains(country.id) }
                                                 .sorted { $0.startDate > $1.startDate },
                                     photoIDs: (photosByCountry[country.id] ?? []).map(\.id))
            }

        var visits: [CountryStory.Visit] = []
        if entries.count == 1, let entry = entries.first {
            visits = entry.trips.map { trip in
                let ids = Set(trip.photoIDs)
                return CountryStory.Visit(trip: trip, title: CountryStoryBuilder.title(of: trip, in: entry.country),
                                          photoIDs: entry.photoIDs.filter { ids.contains($0) }.reversed())
            }
        }

        let codes = Set(countries.map(\.id))
        let frame = ContinentFrame(continent)
        let places = entries.isEmpty ? famousPlaces(on: continent, frame: frame, from: wonders) : []
        return ContinentStory(map: map(of: continent, frame: frame, visited: entries.map(\.id),
                                       outlines: outlines, places: places),
                              entries: entries, visits: visits,
                              tripCount: trips.filter { !codes.isDisjoint(with: $0.countryCodes) }.count,
                              photoIDs: photos.map(\.id), famousPlaces: places)
    }

    /// The World Wonders first, then other landmarks, leaving out those whose numbers would
    /// cover each other on the map, such as Stonehenge and Big Ben.
    private static func famousPlaces(on continent: Continent, frame: ContinentFrame, from wonders: [Wonder]) -> [Wonder] {
        let here = wonders.filter { ContinentMapper.continent(for: $0.countryCode) == continent }
        let ordered = here.filter { $0.category == .sevenWonders } + here.filter { $0.category != .sevenWonders }
        let apart = frame.rect.width * 0.08
        var chosen: [(wonder: Wonder, point: CGPoint)] = []
        for wonder in ordered where chosen.count < maxFamousPlaces {
            guard let point = frame.point(latitude: wonder.latitude, longitude: wonder.longitude),
                  chosen.allSatisfy({ hypot($0.point.x - point.x, $0.point.y - point.y) >= apart }) else { continue }
            chosen.append((wonder, point))
        }
        return chosen.map { $0.wonder }
    }

    private static func map(of continent: Continent, frame: ContinentFrame, visited: [String],
                            outlines: [OfflineCountryGeocoder.Outline], places: [Wonder]) -> CountryMapDrawing? {
        var land = Path(), surroundings = Path()
        var visitedPaths: [String: (path: Path, main: CGRect)] = [:]
        for outline in outlines {
            var path = Path()
            var main = CGRect.zero
            for ring in outline.rings {
                // What lies on the other side of the world can't be drawn, and is out of view.
                let points = ring.compactMap { frame.point(latitude: $0.latitude, longitude: $0.longitude) }
                guard points.count == ring.count, points.count > 2 else { continue }
                var shape = Path()
                shape.addLines(points)
                shape.closeSubpath()
                let box = shape.boundingRect
                if box.width * box.height >= main.width * main.height { main = box }
                path.addPath(shape)
            }
            guard !path.isEmpty else { continue }
            if let code = outline.code, visited.contains(code) {
                // Some countries come in several pieces, such as Australia and its outer islands.
                if let other = visitedPaths[code] {
                    path.addPath(other.path)
                    if other.main.width * other.main.height > main.width * main.height { main = other.main }
                }
                visitedPaths[code] = (path, main)
            } else if (outline.code.flatMap(ContinentMapper.continent(for:)) ?? outline.continent) == continent {
                land.addPath(path)
            } else {
                surroundings.addPath(path)
            }
        }
        guard !land.isEmpty || !visitedPaths.isEmpty else { return nil }

        // Room for what lies outside the usual view, such as Samoa or Easter Island.
        var view = frame.rect
        for shape in visitedPaths.values where !view.intersects(shape.main) { view = view.union(shape.main) }
        let pins = places.compactMap { frame.point(latitude: $0.latitude, longitude: $0.longitude) }
        for pin in pins { view = view.union(CGRect(origin: pin, size: .zero)) }

        let parts = visited.enumerated()
            .compactMap { index, code in
                visitedPaths[code].map {
                    (part: CountryMapDrawing.Part(id: index, path: $0.path,
                                                  center: CGPoint(x: $0.main.midX, y: $0.main.midY)),
                     size: $0.main.width * $0.main.height)
                }
            }
            // Large ones first, so that a country inside another one is drawn on top of it.
            .sorted { $0.size > $1.size }
            .map { $0.part }
        return CountryMapDrawing(land: land, surroundings: surroundings, visited: parts, frame: view, pins: pins)
    }
}

/// A flat map around the middle of a continent that keeps sizes true (Lambert azimuthal
/// equal-area), and the part of it to show.
struct ContinentFrame: Sendable {
    private let latitude: Double
    private let longitude: Double
    let rect: CGRect

    init(_ continent: Continent) {
        let center: (Double, Double)
        /// Latitude and longitude of places that should just be in view.
        let edges: [(Double, Double)]
        switch continent {
        case .europe:
            center = (52, 12)
            edges = [(67.5, -19), (62, 36), (35.5, -10), (35.5, 29), (69, 12)]
        case .asia:
            center = (30, 88)
            edges = [(30, 28), (38, 151), (-9, 95), (62, 95)]
        case .africa:
            center = (2, 18)
            edges = [(15, -18), (12, 52), (37.5, 10), (-35, 20)]
        case .northAmerica:
            center = (40, -95)
            edges = [(60, -165), (50, -55), (72, -95), (7, -80)]
        case .southAmerica:
            center = (-20, -60)
            edges = [(-5, -82), (-7, -34), (-56, -70), (13, -72)]
        case .oceania:
            center = (-22, 150)
            edges = [(-25, 113), (-38, 178.5), (-44, 145), (-47, 168), (0, 141), (-17, 180)]
        case .antarctica:
            center = (-90, 0)
            edges = [(-62, 0), (-62, 90), (-62, 180), (-62, -90)]
        }
        latitude = center.0 * .pi / 180
        longitude = center.1 * .pi / 180
        let points = edges.compactMap { Self.project($0.0, $0.1, latitude: center.0 * .pi / 180,
                                                     longitude: center.1 * .pi / 180) }
        let xs = points.map(\.x), ys = points.map(\.y)
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        rect = CGRect(x: minX, y: minY, width: (xs.max() ?? 1) - minX, height: (ys.max() ?? 1) - minY)
    }

    /// Nil for the far side of the world.
    func point(latitude: Double, longitude: Double) -> CGPoint? {
        Self.project(latitude, longitude, latitude: self.latitude, longitude: self.longitude)
    }

    private static func project(_ lat: Double, _ lon: Double, latitude: Double, longitude: Double) -> CGPoint? {
        let phi = lat * .pi / 180
        let delta = lon * .pi / 180 - longitude
        let distance = sin(latitude) * sin(phi) + cos(latitude) * cos(phi) * cos(delta)
        guard distance > -0.2 else { return nil }
        // Degrees rather than radians, like the country maps.
        let scale = (2 / (1 + distance)).squareRoot() * 180 / .pi
        return CGPoint(x: scale * cos(phi) * sin(delta),
                       y: -scale * (cos(latitude) * sin(phi) - sin(latitude) * cos(phi) * cos(delta)))
    }
}
