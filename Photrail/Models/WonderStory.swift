import Foundation
import CoreLocation

/// A wonder you saw, for its page: each time you were there, and where you took the photos.
struct WonderStory: Sendable {
    /// One trip to the wonder, or one day when it wasn't on a trip.
    struct Visit: Identifiable, Sendable {
        let id: String
        let trip: Trip?
        let start: Date
        let end: Date
        /// Oldest first.
        let photoIDs: [String]
    }

    /// Photos taken close together, as one dot on the map.
    struct Spot: Identifiable, Sendable {
        var id: String { photoIDs[0] }
        let latitude: Double
        let longitude: Double
        /// Oldest first; never empty.
        let photoIDs: [String]
    }

    /// Newest first.
    let visits: [Visit]
    let spots: [Spot]
    /// Where most of the photos were taken.
    let city: String?
    let countryCode: String
}

enum WonderStoryBuilder {
    /// Photos closer together than one part in this many of the map's width share a dot.
    private static let gridSize = 24.0
    /// The map never shows less than this many degrees of latitude (about 300 m).
    static let minimumSpan = 0.0027

    /// `photos` may hold more than the wonder's own.
    static func make(stat: WonderStat, trips: [Trip], photos: [GeoPhoto], calendar: Calendar = .current) -> WonderStory {
        let ids = Set(stat.photoIDs)
        let taken = photos.filter { ids.contains($0.id) }.sorted { $0.date < $1.date }

        var tripOfPhoto: [String: Trip] = [:]
        for trip in trips {
            for id in trip.photoIDs where ids.contains(id) { tripOfPhoto[id] = trip }
        }
        let groups = Dictionary(grouping: taken) { photo in
            tripOfPhoto[photo.id]?.id ?? "day-\(Int(calendar.startOfDay(for: photo.date).timeIntervalSince1970))"
        }
        let visits = groups.compactMap { id, photos -> WonderStory.Visit? in
            guard let first = photos.first, let last = photos.last else { return nil }
            return WonderStory.Visit(id: id, trip: tripOfPhoto[first.id], start: first.date, end: last.date,
                                     photoIDs: photos.map(\.id))
        }
        .sorted { $0.start > $1.start }

        return WonderStory(visits: visits, spots: spots(of: taken),
                           city: mostCommon(taken.compactMap(\.city)),
                           countryCode: mostCommon(taken.compactMap(\.countryCode)) ?? stat.wonder.countryCode)
    }

    private static func spots(of photos: [GeoPhoto]) -> [WonderStory.Spot] {
        let latitudes = photos.map(\.coordinate.latitude), longitudes = photos.map(\.coordinate.longitude)
        guard let south = latitudes.min(), let north = latitudes.max(),
              let west = longitudes.min(), let east = longitudes.max() else { return [] }
        let narrowing = max(cos((south + north) / 2 * .pi / 180), 0.1)
        let cell = max(north - south, (east - west) * narrowing, minimumSpan) / gridSize
        let cells = Dictionary(grouping: photos) { photo in
            [Int((photo.coordinate.latitude - south) / cell), Int((photo.coordinate.longitude - west) * narrowing / cell)]
        }
        return cells.values
            .map { group in
                let count = Double(group.count)
                return WonderStory.Spot(latitude: group.map(\.coordinate.latitude).reduce(0, +) / count,
                                        longitude: group.map(\.coordinate.longitude).reduce(0, +) / count,
                                        photoIDs: group.map(\.id))
            }
            .sorted { $0.id < $1.id }
    }

    private static func mostCommon(_ values: [String]) -> String? {
        Dictionary(grouping: values, by: { $0 })
            .max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?
            .key
    }
}
