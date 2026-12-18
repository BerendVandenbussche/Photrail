import Foundation
import CoreLocation

/// A place besides home where photos are everyday life, not travel: where the user lived
/// (an internship, studies, a previous home), works or studies, or family they visit often.
/// Photos there end a trip just like photos at home; the countries still count as visited.
struct HomePlace: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case lived, work, family

        var id: String { rawValue }

        var title: LocalizedStringResource {
            switch self {
            case .lived: "Lived here"
            case .work: "Work or study"
            case .family: "Family or friends"
            }
        }

        var systemImage: String {
            switch self {
            case .lived: "house.lodge.fill"
            case .work: "briefcase.fill"
            case .family: "figure.2.and.child.holdinghands"
            }
        }
    }

    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var kind: Kind
    var radiusKm: Double = HomePlace.defaultRadiusKm
    /// The first and last day the place applies, inclusive. Nil on both: always.
    var from: Date?
    var until: Date?

    static let defaultRadiusKm: Double = 30

    var coordinate: GeoPhoto.Coordinate { .init(latitude: latitude, longitude: longitude) }
}

extension Array where Element == HomePlace {
    /// Stable across launches (unlike `hashValue`), for cache signatures.
    var signature: String {
        map { place in
            ["\(place.id.uuidString.prefix(8))", place.kind.rawValue,
             "\(place.latitude)", "\(place.longitude)", "\(place.radiusKm)",
             "\(place.from?.timeIntervalSince1970 ?? 0)", "\(place.until?.timeIntervalSince1970 ?? 0)"]
                .joined(separator: ":")
        }
        .joined(separator: ",")
    }
}

/// The user's extra places, persisted as JSON in UserDefaults.
enum HomePlaceStore {
    private static let key = "homePlaces"

    static func load() -> [HomePlace] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([HomePlace].self, from: data)) ?? []
    }

    static func save(_ places: [HomePlace]) {
        if places.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(places) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Home and the user's places, as trip detection sees them: circles that apply on a date.
struct HomeAreas: Sendable {
    struct Area: Sendable {
        let latitude: Double
        let longitude: Double
        let radiusKm: Double
        /// Start of the first day, and start of the day after the last. Nil: open-ended.
        let from: Date?
        let until: Date?
        /// False for home itself: only the extra places.
        let isPlace: Bool

        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

        func applies(at date: Date) -> Bool {
            if let from, date < from { return false }
            if let until, date >= until { return false }
            return true
        }

        func contains(_ coordinate: GeoPhoto.Coordinate) -> Bool {
            coordinate.clLocation.distance(from: location) <= radiusKm * 1000
        }
    }

    let areas: [Area]

    init(home: GeoPhoto.Coordinate?, homeRadiusKm: Double = 50,
         places: [HomePlace] = [], calendar: Calendar = .current) {
        var areas: [Area] = []
        if let home {
            areas.append(Area(latitude: home.latitude, longitude: home.longitude,
                              radiusKm: homeRadiusKm, from: nil, until: nil, isPlace: false))
        }
        for place in places {
            let from = place.from.map { calendar.startOfDay(for: $0) }
            let until = place.until.flatMap {
                calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0))
            }
            areas.append(Area(latitude: place.latitude, longitude: place.longitude,
                              radiusKm: place.radiusKm, from: from, until: until, isPlace: true))
        }
        self.areas = areas
    }

    var isEmpty: Bool { areas.isEmpty }

    /// Whether the photo was taken at home or at one of the places, on a day that place applies.
    func contains(_ photo: GeoPhoto) -> Bool {
        contains(photo.coordinate, at: photo.date)
    }

    func contains(_ coordinate: GeoPhoto.Coordinate, at date: Date) -> Bool {
        areas.contains { $0.applies(at: date) && $0.contains(coordinate) }
    }

    /// Only the extra places — for code that already handles home itself.
    func placesContain(_ photo: GeoPhoto) -> Bool {
        areas.contains { $0.isPlace && $0.applies(at: photo.date) && $0.contains(photo.coordinate) }
    }

    /// Home and the places that apply on `date`.
    func locations(at date: Date) -> [CLLocation] {
        areas.filter { $0.applies(at: date) }.map(\.location)
    }

    /// Distance in km from the photo to the nearest area that applies on its date.
    func distanceKm(from photo: GeoPhoto) -> Double? {
        let here = photo.coordinate.clLocation
        return locations(at: photo.date).map { here.distance(from: $0) / 1000 }.min()
    }
}
