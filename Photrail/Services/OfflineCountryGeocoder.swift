import Foundation

/// Resolves coordinates to ISO country codes entirely on-device, using a bundled
/// GeoJSON of country borders. No network, no rate limit, no third-party TOS.
///
/// Expects a `countries.geojson` resource (Natural Earth admin-0, with ISO_A2/ISO_A2_EH
/// and NAME properties). If the file is missing it returns nil for everything, and the
/// caller can fall back to online geocoding.
actor OfflineCountryGeocoder {

    struct Match: Sendable {
        let code: String
        let fallbackName: String
    }

    private struct CountryShape {
        let code: String
        let name: String
        let continent: Continent?
        let minLat, maxLat, minLon, maxLon: Double
        // multipolygon → polygons → rings → (lat, lon) points
        let polygons: [[[(Double, Double)]]]
    }

    /// A country's borders in less detail, for a map of a whole continent.
    struct Outline: Sendable {
        /// Nil for land without a country code of its own, such as Somaliland.
        let code: String?
        let continent: Continent?
        let rings: [[(latitude: Double, longitude: Double)]]
    }

    private var shapes: [CountryShape] = []
    private var landWithoutCode: [(continent: Continent?, rings: [[(Double, Double)]])] = []
    private var loaded = false

    /// Resolve a batch in a single actor hop (far cheaper than one call per photo).
    /// Returns `(photoID, Match?)` aligned to the input.
    func resolve(_ items: [(id: String, latitude: Double, longitude: Double)]) -> [(String, Match?)] {
        loadIfNeeded()
        return items.map { ($0.id, match(latitude: $0.latitude, longitude: $0.longitude)) }
    }

    /// A representative point inside a country's main landmass — good enough to place a
    /// map pin for a manually-added country. Nil if unknown.
    ///
    /// Uses the centroid of the country's *largest* polygon rather than the whole-country
    /// bounding-box center: countries with far-flung territories or that cross the
    /// antimeridian (USA + Aleutians, Russia, France + overseas) have a bounding box
    /// spanning most of the globe, whose center falls in the ocean — for the USA, off
    /// the coast of France.
    func representativeCoordinate(for code: String) -> (latitude: Double, longitude: Double)? {
        loadIfNeeded()
        guard let shape = shapes.first(where: { $0.code == code.uppercased() }) else { return nil }
        // Largest polygon by outer-ring area = the main landmass (contiguous USA, etc.).
        guard let largest = shape.polygons.max(by: { Self.ringArea($0.first) < Self.ringArea($1.first) }),
              let outer = largest.first, outer.count >= 3 else {
            return ((shape.minLat + shape.maxLat) / 2, (shape.minLon + shape.maxLon) / 2)
        }
        return Self.centroid(of: outer)
    }

    /// Representative coordinates for many countries in a single actor hop. Codes the bundled
    /// borders don't cover are absent from the result rather than nil-valued.
    func representativeCoordinates(for codes: [String]) -> [String: (latitude: Double, longitude: Double)] {
        loadIfNeeded()
        var result: [String: (latitude: Double, longitude: Double)] = [:]
        for code in codes {
            if let point = representativeCoordinate(for: code) { result[code.uppercased()] = point }
        }
        return result
    }

    /// Absolute area of a ring via the shoelace formula (degrees²; only used to compare
    /// polygons of the same country, so a planar approximation is fine).
    private static func ringArea(_ ring: [(Double, Double)]?) -> Double {
        guard let ring, ring.count >= 3 else { return 0 }
        var sum = 0.0
        var j = ring.count - 1
        for i in 0..<ring.count {
            let (yi, xi) = ring[i]
            let (yj, xj) = ring[j]
            sum += (xj * yi) - (xi * yj)
            j = i
        }
        return abs(sum) / 2
    }

    /// Area-weighted centroid of a polygon's outer ring — lands inside convex-ish shapes
    /// (e.g. central USA), unlike a vertex average which coastlines can skew.
    private static func centroid(of ring: [(Double, Double)]) -> (latitude: Double, longitude: Double) {
        var area = 0.0, cx = 0.0, cy = 0.0
        var j = ring.count - 1
        for i in 0..<ring.count {
            let (yi, xi) = ring[i]   // (lat, lon)
            let (yj, xj) = ring[j]
            let cross = (xj * yi) - (xi * yj)
            area += cross
            cx += (xi + xj) * cross
            cy += (yi + yj) * cross
            j = i
        }
        area /= 2
        guard abs(area) > 1e-9 else {
            // Degenerate ring: fall back to the vertex average.
            let lat = ring.map(\.0).reduce(0, +) / Double(ring.count)
            let lon = ring.map(\.1).reduce(0, +) / Double(ring.count)
            return (lat, lon)
        }
        return (latitude: cy / (6 * area), longitude: cx / (6 * area))
    }

    /// The outer border ring of each landmass of a country, as (lat, lon) points — the
    /// mainland plus every island. Used to clip "visited area" overlays to real coastlines
    /// and borders. Holes are omitted: they matter for point-in-polygon tests, not for
    /// drawing a filled region.
    func borderRings(for code: String) -> [[(latitude: Double, longitude: Double)]] {
        loadIfNeeded()
        guard let shape = shapes.first(where: { $0.code == code.uppercased() }) else { return [] }
        return shape.polygons.compactMap { polygon in
            guard let outer = polygon.first, outer.count >= 3 else { return nil }
            return outer.map { (latitude: $0.0, longitude: $0.1) }
        }
    }

    /// All land, thinned to about 5 km between points: finer than a phone shows of a continent.
    func outlines() -> [Outline] {
        loadIfNeeded()
        func thinned(_ rings: [[(Double, Double)]]) -> [[(latitude: Double, longitude: Double)]] {
            rings.map { ring in
                var result: [(latitude: Double, longitude: Double)] = []
                for (lat, lon) in ring {
                    if let last = result.last, abs(last.latitude - lat) < 0.05, abs(last.longitude - lon) < 0.05 { continue }
                    result.append((lat, lon))
                }
                // Monaco or a tiny island keeps all its points, or nothing would be left of it.
                return result.count > 2 ? result : ring.map { (latitude: $0.0, longitude: $0.1) }
            }
        }
        return shapes.map { Outline(code: $0.code, continent: $0.continent, rings: thinned($0.polygons.compactMap { $0.first })) }
            + landWithoutCode.map { Outline(code: nil, continent: $0.continent, rings: thinned($0.rings)) }
    }

    /// The bounding box of a country's borders — used to gauge how much of a country's
    /// extent your photos span ("geographic spread"). Nil if the code is unknown.
    func bounds(for code: String) -> GeoBounds? {
        loadIfNeeded()
        guard let shape = shapes.first(where: { $0.code == code.uppercased() }) else { return nil }
        return GeoBounds(minLat: shape.minLat, maxLat: shape.maxLat,
                         minLon: shape.minLon, maxLon: shape.maxLon)
    }

    func match(latitude: Double, longitude: Double) -> Match? {
        loadIfNeeded()
        for shape in shapes {
            if latitude < shape.minLat || latitude > shape.maxLat
                || longitude < shape.minLon || longitude > shape.maxLon { continue }
            for polygon in shape.polygons where Self.contains(polygon, lat: latitude, lon: longitude) {
                return Match(code: shape.code, fallbackName: shape.name)
            }
        }
        return nil
    }

    /// Even-odd ray casting across every ring of a polygon — this naturally excludes
    /// holes (e.g. Vatican inside Italy), since a point in a hole crosses two rings.
    private static func contains(_ rings: [[(Double, Double)]], lat: Double, lon: Double) -> Bool {
        var inside = false
        for ring in rings {
            var j = ring.count - 1
            for i in 0..<ring.count {
                let (yi, xi) = ring[i]
                let (yj, xj) = ring[j]
                if (yi > lat) != (yj > lat),
                   lon < (xj - xi) * (lat - yi) / (yj - yi) + xi {
                    inside.toggle()
                }
                j = i
            }
        }
        return inside
    }

    // MARK: - Loading

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true

        guard let url = Bundle.main.url(forResource: "countries", withExtension: "geojson"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = json["features"] as? [[String: Any]] else {
            return
        }

        for feature in features {
            guard let props = feature["properties"] as? [String: Any],
                  let geometry = feature["geometry"] as? [String: Any],
                  let type = geometry["type"] as? String else { continue }

            let rawCode = (props["ISO_A2_EH"] as? String)
                ?? (props["ISO_A2"] as? String)
                ?? (props["iso_a2"] as? String) ?? ""
            let code = rawCode.uppercased()
            let name = (props["NAME"] as? String) ?? (props["ADMIN"] as? String) ?? code

            var polygons: [[[(Double, Double)]]] = []
            if type == "Polygon", let coords = geometry["coordinates"] as? [[[Double]]] {
                polygons = [rings(from: coords)]
            } else if type == "MultiPolygon", let coords = geometry["coordinates"] as? [[[[Double]]]] {
                polygons = coords.map { rings(from: $0) }
            }
            guard !polygons.isEmpty else { continue }
            let continent = (props["CONTINENT"] as? String).flatMap { Continent(rawValue: $0) }
            guard code.count == 2, code != "-9" else {
                landWithoutCode.append((continent: continent, rings: polygons.compactMap { $0.first }))
                continue
            }

            var minLat = Double.greatestFiniteMagnitude, maxLat = -Double.greatestFiniteMagnitude
            var minLon = Double.greatestFiniteMagnitude, maxLon = -Double.greatestFiniteMagnitude
            for polygon in polygons {
                for ring in polygon {
                    for (lat, lon) in ring {
                        minLat = min(minLat, lat); maxLat = max(maxLat, lat)
                        minLon = min(minLon, lon); maxLon = max(maxLon, lon)
                    }
                }
            }

            shapes.append(CountryShape(code: code, name: name, continent: continent,
                                       minLat: minLat, maxLat: maxLat,
                                       minLon: minLon, maxLon: maxLon,
                                       polygons: polygons))
        }
    }

    /// Convert GeoJSON rings ([lon, lat] pairs) to (lat, lon) tuples.
    private func rings(from coords: [[[Double]]]) -> [[(Double, Double)]] {
        coords.map { ring in
            ring.compactMap { point in
                point.count >= 2 ? (point[1], point[0]) : nil
            }
        }
    }
}
