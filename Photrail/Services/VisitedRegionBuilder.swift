import Foundation
import CoreLocation
import MapKit

/// Turns the places you've been photographed at into the parts of a country you've seen, so
/// the map can shade territory instead of stacking one circle per city.
///
/// Every place fills the area it lies in (`OfflineRegions`): one of the country's own regions,
/// or a part of it when the region is very large. Visited parts of the same region are joined
/// into one shape; the borders between regions stay visible.
enum VisitedRegionBuilder {

    typealias Vertex = OfflineRegions.Vertex
    typealias Area = OfflineRegions.Area

    /// A closed outline ready to draw, with the holes in it (a city that is its own region).
    struct Shape: Sendable {
        let outer: [CLLocationCoordinate2D]
        let holes: [[CLLocationCoordinate2D]]

        var mapPolygon: MKPolygon {
            MKPolygon(coordinates: outer, count: outer.count,
                      interiorPolygons: holes.map { MKPolygon(coordinates: $0, count: $0.count) })
        }
    }

    /// The visited part of one region: a mainland plus the islands off it are still one region.
    struct Region: Identifiable, Sendable {
        /// Country and region number: stable across rebuilds, so SwiftUI keeps its identity.
        let id: String
        /// The region's number within its country, as in `OfflineRegions`.
        let number: Int
        /// The country this region belongs to. Its colour comes from `CountryPalette`, so all
        /// regions of a country share one.
        let countryCode: String
        let shapes: [Shape]
        /// Which of the places it was built from lie in it, as indices into them.
        let placeIndices: [Int]
        /// Where to put the country's flag. Only on the largest region of each group of nearby
        /// ones, so neighbouring provinces don't each get a flag; nil on the others.
        var labelCoordinate: CLLocationCoordinate2D?
    }

    /// A visited place, tagged with the country it belongs to.
    struct Place: Sendable {
        let coordinate: CLLocationCoordinate2D
        let countryCode: String
    }

    /// How much of one country was seen.
    struct Coverage: Sendable {
        let regions: [Region]
        /// The visited areas' part of the country's land, 0…1.
        ///
        /// This is *the* coverage number: the Places grid's bar and the country page's readout
        /// both come from here, so they cannot drift apart.
        let share: Double
        /// Regions with at least one visited place, and how many the country has.
        let visitedRegionCount: Int
        let regionCount: Int
    }

    // MARK: - Building

    /// The visited regions of every country in `places`. `areas` holds each country's areas
    /// (`OfflineRegions.areas(for:)`); countries missing there are left out.
    static func regions(from places: [Place], areas: [String: [Area]]) -> [Region] {
        Dictionary(grouping: places, by: \.countryCode)
            .sorted { $0.key < $1.key }
            .flatMap { code, places in
                coverage(of: code, coordinates: places.map(\.coordinate), areas: areas[code] ?? [])?.regions ?? []
            }
    }

    /// What `coordinates` cover of one country, or nil when its areas are unknown.
    static func coverage(of code: String, coordinates: [CLLocationCoordinate2D],
                         areas: [Area]) -> Coverage? {
        let total = areas.reduce(0) { $0 + areaKm2(of: $1.rings) }
        guard total > 0 else { return nil }

        let boxes = areas.map { Box($0.rings) }
        let located = coordinates.map { areaIndex(at: $0, areas: areas, boxes: boxes) }
        let visited = Set(located.compactMap { $0 })
        var placesByRegion: [Int: [Int]] = [:]
        for (place, area) in located.enumerated() {
            if let area { placesByRegion[areas[area].region, default: []].append(place) }
        }
        let byRegion = Dictionary(grouping: visited.sorted().map { areas[$0] }, by: \.region)

        var built: [(region: Region, label: Label)] = byRegion.sorted { $0.key < $1.key }.compactMap { number, parts -> (region: Region, label: Label)? in
            let rings = joined(parts)
            guard let label = makeLabel(for: rings) else { return nil }
            return (Region(id: "\(code)-\(number)", number: number, countryCode: code, shapes: shapes(from: rings),
                           placeIndices: placesByRegion[number] ?? []), label)
        }
        for index in labelledIndices(built.map(\.label)) {
            built[index].region.labelCoordinate = built[index].label.coordinate
        }
        let seen = visited.reduce(0) { $0 + areaKm2(of: areas[$1].rings) }
        return Coverage(regions: built.map(\.region), share: min(1, seen / total),
                        visitedRegionCount: byRegion.count, regionCount: Set(areas.map(\.region)).count)
    }

    /// The outlines of all of a country's regions, to draw the visited ones on.
    static func outlines(of areas: [Area]) -> [Shape] {
        Dictionary(grouping: areas, by: \.region)
            .sorted { $0.key < $1.key }
            .flatMap { shapes(from: joined($0.value)) }
    }

    // MARK: - Finding the area of a place

    private struct Box {
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity

        init(_ rings: [[Vertex]]) {
            for vertex in rings.joined() {
                minX = min(minX, Double(vertex.x)); maxX = max(maxX, Double(vertex.x))
                minY = min(minY, Double(vertex.y)); maxY = max(maxY, Double(vertex.y))
            }
        }

        func contains(_ x: Double, _ y: Double) -> Bool {
            x >= minX && x <= maxX && y >= minY && y <= maxY
        }
    }

    /// The area a place lies in. Borders are simplified, so a place on a coast can fall just
    /// outside all of them; it then belongs to the nearest.
    private static func areaIndex(at coordinate: CLLocationCoordinate2D, areas: [Area], boxes: [Box]) -> Int? {
        let x = coordinate.longitude * unitsPerDegree, y = coordinate.latitude * unitsPerDegree
        if let inside = areas.indices.first(where: { boxes[$0].contains(x, y) && contains(areas[$0].rings, x, y) }) {
            return inside
        }
        let lonScale = cos(coordinate.latitude * .pi / 180)
        var best: (index: Int, distance: Double)?
        for (index, area) in areas.enumerated() {
            for ring in area.rings {
                let distance = squaredDistance(fromX: x, y: y, to: ring, lonScale: lonScale)
                if distance < best?.distance ?? .infinity { best = (index, distance) }
            }
        }
        return best?.index
    }

    /// Even-odd ray casting across all rings, so a point in a hole is outside.
    private static func contains(_ rings: [[Vertex]], _ x: Double, _ y: Double) -> Bool {
        var inside = false
        for ring in rings {
            guard var previous = ring.last else { continue }
            for vertex in ring {
                let y1 = Double(previous.y), y2 = Double(vertex.y)
                if (y1 > y) != (y2 > y) {
                    let x1 = Double(previous.x), x2 = Double(vertex.x)
                    if x < (x2 - x1) * (y - y1) / (y2 - y1) + x1 { inside.toggle() }
                }
                previous = vertex
            }
        }
        return inside
    }

    private static func squaredDistance(fromX x: Double, y: Double, to ring: [Vertex], lonScale: Double) -> Double {
        guard let last = ring.last else { return .infinity }
        var best = Double.infinity
        var ax = (Double(last.x) - x) * lonScale, ay = Double(last.y) - y
        for vertex in ring {
            let bx = (Double(vertex.x) - x) * lonScale, by = Double(vertex.y) - y
            let dx = bx - ax, dy = by - ay
            let length = dx * dx + dy * dy
            let t = length > 0 ? max(0, min(1, -(ax * dx + ay * dy) / length)) : 0
            let px = ax + t * dx, py = ay + t * dy
            best = min(best, px * px + py * py)
            ax = bx
            ay = by
        }
        return best
    }

    // MARK: - Joining areas

    private struct Edge: Hashable {
        let from, to: Vertex
    }

    /// The rings around several areas of one region. Neighbours share their border point for
    /// point in opposite directions, so those edges cancel out and what's left is the outline.
    static func joined(_ areas: [Area]) -> [[Vertex]] {
        guard areas.count > 1 else { return areas.first?.rings ?? [] }
        var edges: [Edge: Int] = [:]
        for ring in areas.lazy.flatMap(\.rings) {
            guard var previous = ring.last else { continue }
            for vertex in ring {
                let opposite = Edge(from: vertex, to: previous)
                if let count = edges[opposite] {
                    edges[opposite] = count > 1 ? count - 1 : nil
                } else {
                    edges[Edge(from: previous, to: vertex), default: 0] += 1
                }
                previous = vertex
            }
        }

        var next: [Vertex: [Vertex]] = [:]
        for (edge, count) in edges {
            next[edge.from, default: []].append(contentsOf: repeatElement(edge.to, count: count))
        }
        var rings: [[Vertex]] = []
        for start in Array(next.keys) {
            while next[start]?.isEmpty == false {
                var path = [start]
                var position = [start: 0]
                var here = start
                while let to = next[here]?.popLast() {
                    here = to
                    if let first = position[to] {
                        // A ring closes: take it off the path and go on from where it closed.
                        let ring = Array(path[first...])
                        if ring.count >= 3 { rings.append(ring) }
                        for vertex in ring.dropFirst() { position[vertex] = nil }
                        path.removeSubrange((first + 1)...)
                    } else {
                        position[to] = path.count
                        path.append(to)
                    }
                }
            }
        }
        return rings
    }

    /// Outer rings with the holes that lie in them.
    private static func shapes(from rings: [[Vertex]]) -> [Shape] {
        let outers = rings.filter { signedAreaKm2($0) > 0 }
        var holes = Array(repeating: [[Vertex]](), count: outers.count)
        for hole in rings where signedAreaKm2(hole) < 0 {
            // By most of its points, as a hole can touch the outline.
            let owner = outers.indices.first { index in
                let inside = hole.filter { contains([outers[index]], Double($0.x), Double($0.y)) }.count
                return inside * 2 > hole.count
            }
            if let owner { holes[owner].append(hole) }
        }
        return zip(outers, holes).map { outer, holes in
            Shape(outer: outer.map(coordinate), holes: holes.map { $0.map(coordinate) })
        }
    }

    // MARK: - Labels

    private struct Label {
        let coordinate: CLLocationCoordinate2D
        let areaKm2: Double
        /// Size of the largest shape in degrees.
        let extent: Double
    }

    /// Below this many degrees a shape is a sliver that a flag would cover entirely.
    private static let minLabelExtent = 0.15
    /// Regions with their middles closer than this share one flag.
    private static let labelGroupKm = 250.0

    /// In the middle of the largest shape, so an island doesn't get the flag.
    private static func makeLabel(for rings: [[Vertex]]) -> Label? {
        guard let main = rings.max(by: { signedAreaKm2($0) < signedAreaKm2($1) }), let origin = main.first else { return nil }
        // Relative to the first point, which keeps the numbers small.
        var area = 0.0, x = 0.0, y = 0.0
        var previous = main[main.count - 1]
        for vertex in main {
            let ax = Double(previous.x - origin.x), ay = Double(previous.y - origin.y)
            let bx = Double(vertex.x - origin.x), by = Double(vertex.y - origin.y)
            let cross = ax * by - bx * ay
            area += cross
            x += (ax + bx) * cross
            y += (ay + by) * cross
            previous = vertex
        }
        guard area > 0 else { return nil }
        let box = Box([main])
        return Label(coordinate: CLLocationCoordinate2D(
                        latitude: (Double(origin.y) + y / (3 * area)) / unitsPerDegree,
                        longitude: (Double(origin.x) + x / (3 * area)) / unitsPerDegree),
                     areaKm2: signedAreaKm2(main),
                     extent: max(box.maxX - box.minX, box.maxY - box.minY) / unitsPerDegree)
    }

    /// The largest of each group of nearby regions.
    private static func labelledIndices(_ labels: [Label]) -> [Int] {
        var remaining = Set(labels.indices)
        var result: [Int] = []
        while let seed = remaining.min() {
            remaining.remove(seed)
            var group = [seed]
            var next = 0
            while next < group.count {
                let near = remaining.filter {
                    distanceKm(labels[$0].coordinate, labels[group[next]].coordinate) <= labelGroupKm
                }
                remaining.subtract(near)
                group += near
                next += 1
            }
            if let largest = group.max(by: { (labels[$0].areaKm2, $0) < (labels[$1].areaKm2, $1) }),
               labels[largest].extent >= minLabelExtent {
                result.append(largest)
            }
        }
        return result
    }

    // MARK: - Geometry helpers

    private static let unitsPerDegree = 1000.0

    private static func coordinate(_ vertex: Vertex) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: Double(vertex.y) / unitsPerDegree,
                               longitude: Double(vertex.x) / unitsPerDegree)
    }

    /// The area inside a set of rings: holes run the other way, so they count as negative.
    static func areaKm2(of rings: [[Vertex]]) -> Double {
        rings.reduce(0) { $0 + signedAreaKm2($1) }
    }

    /// Shoelace formula with longitude scaled by cos(latitude): accurate enough to compare
    /// areas within one country. Positive for counter-clockwise rings.
    private static func signedAreaKm2(_ ring: [Vertex]) -> Double {
        guard ring.count >= 3 else { return 0 }
        let meanLat = ring.reduce(0) { $0 + Double($1.y) } / Double(ring.count) / unitsPerDegree
        var sum = 0.0
        var previous = ring[ring.count - 1]
        for vertex in ring {
            sum += Double(previous.x) * Double(vertex.y) - Double(vertex.x) * Double(previous.y)
            previous = vertex
        }
        return sum / 2 * (110.574 / unitsPerDegree) * (111.320 / unitsPerDegree) * cos(meanLat * .pi / 180)
    }

    private static func distanceKm(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000
    }
}
