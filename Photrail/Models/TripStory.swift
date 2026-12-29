import Foundation
import CoreLocation

/// A trip's photos in chapters, for its page: one per place, or one per day when the trip
/// stayed around one place.
struct TripStory: Sendable {
    enum Grouping: Sendable { case places, days }

    struct Chapter: Identifiable, Sendable {
        let id: String
        /// The place's number on the map; nil for a day.
        let number: Int?
        /// The place; nil for a day.
        let stop: Trip.TripStop?
        /// First and last photo. Nil for places without photos, whose dates aren't known.
        let start: Date?
        let end: Date?
        /// The cities of a day, most photographed first.
        let cities: [String]
        /// Oldest first.
        let photoIDs: [String]
    }

    let grouping: Grouping
    /// In travel order; for a trip in progress newest first.
    let chapters: [Chapter]
    /// When each wonder was first photographed on this trip.
    let wonderDates: [String: Date]
}

enum TripStoryBuilder {
    /// Places this close to the main one are outings from the same base, such as Sintra from
    /// Lisbon. Days then say more than a row for every time you went back and forth.
    private static let areaRadius: CLLocationDistance = 40_000

    /// `photos` may hold more than the trip's own.
    static func make(trip: Trip, photos: [GeoPhoto], isLive: Bool, calendar: Calendar = .current) -> TripStory {
        let ids = Set(trip.photoIDs)
        let taken = photos.filter { ids.contains($0.id) }.sorted { $0.date < $1.date }
        let dates = Dictionary(taken.map { ($0.id, $0.date) }, uniquingKeysWith: { first, _ in first })
        let days = Dictionary(grouping: taken) { calendar.startOfDay(for: $0.date) }

        var wonderDates: [String: Date] = [:]
        for wonder in trip.wonders {
            wonderDates[wonder.id] = wonder.photoIDs.compactMap { dates[$0] }.min()
        }

        let byDay = !taken.isEmpty
            && (isLive || trip.stops.isEmpty || (days.count > 1 && isOneArea(trip.stops)))
        guard byDay else {
            let chapters = trip.stops.enumerated().map { index, stop -> TripStory.Chapter in
                let times = stop.photoIDs.compactMap { dates[$0] }
                let first = times.min() ?? (stop.photoIDs.isEmpty ? nil : stop.firstVisit)
                return TripStory.Chapter(id: stop.id, number: index + 1, stop: stop, start: first,
                                         end: times.max() ?? first, cities: [stop.name], photoIDs: stop.photoIDs)
            }
            return TripStory(grouping: .places, chapters: chapters, wonderDates: wonderDates)
        }

        let chapters = days.keys.sorted().map { day -> TripStory.Chapter in
            let photos = days[day] ?? []
            let counts = Dictionary(grouping: photos.compactMap(\.city), by: { $0 }).mapValues(\.count)
            let cities = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
            return TripStory.Chapter(id: "day-\(Int(day.timeIntervalSince1970))", number: nil, stop: nil,
                                     start: photos.first?.date, end: photos.last?.date,
                                     cities: cities, photoIDs: photos.map(\.id))
        }
        return TripStory(grouping: .days, chapters: isLive ? chapters.reversed() : chapters,
                         wonderDates: wonderDates)
    }

    private static func isOneArea(_ stops: [Trip.TripStop]) -> Bool {
        guard let main = stops.max(by: { $0.photoCount < $1.photoCount }) else { return true }
        let center = CLLocation(latitude: main.latitude, longitude: main.longitude)
        return stops.allSatisfy {
            center.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) <= areaRadius
        }
    }
}
