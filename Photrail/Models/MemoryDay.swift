import Foundation
import CoreLocation

/// An "On this day" memory told as a day: when it started and ended, the route between the
/// photos, the moments of the day, and what made it stand out. Pure data, built by
/// `MemoryDayBuilder`; the photos themselves are loaded by the views.
struct MemoryDay {
    /// A stretch of the day: morning, afternoon, evening or night.
    struct Moment: Identifiable {
        enum Part: Int, CaseIterable, Sendable {
            case morning, afternoon, evening, night

            var title: LocalizedStringResource {
                switch self {
                case .morning:   return "Morning"
                case .afternoon: return "Afternoon"
                case .evening:   return "Evening"
                case .night:     return "Night"
                }
            }

            /// For the film, which stays English like every share card.
            var englishTitle: String {
                switch self {
                case .morning:   return "Morning"
                case .afternoon: return "Afternoon"
                case .evening:   return "Evening"
                case .night:     return "Night"
                }
            }

            var symbol: String {
                switch self {
                case .morning:   return "sunrise.fill"
                case .afternoon: return "sun.max.fill"
                case .evening:   return "sunset.fill"
                case .night:     return "moon.stars.fill"
                }
            }

            /// 05–12 morning, 12–17 afternoon, 17–22 evening, the rest night.
            static func of(hour: Int) -> Part {
                switch hour {
                case 5..<12:  return .morning
                case 12..<17: return .afternoon
                case 17..<22: return .evening
                default:      return .night
                }
            }
        }

        var id: Int { part.rawValue }
        let part: Part
        let start: Date
        let end: Date
        /// Oldest first.
        let photoIDs: [String]
        /// In the order they were first photographed.
        let cities: [String]
    }

    let memory: Memory
    /// The trip the day belonged to, if it's still a trip.
    let tripID: String?
    /// "Day 4 of 9": both nil when the day isn't part of a trip.
    let dayNumber: Int?
    let tripDays: Int?
    /// First and last photo of the day.
    let start: Date
    let end: Date
    /// The day's photos in time order, with points close together merged.
    let route: [CLLocationCoordinate2D]
    /// Straight lines between the route's points.
    let distanceKm: Double
    /// Cities in the order they were first photographed.
    let cities: [String]
    let moments: [Moment]
    /// From home to the day's first photo.
    let distanceFromHomeKm: Double?
    /// The first day the user ever took a photo in this country.
    let isFirstDayInCountry: Bool
    /// From Health, when Trip Insights is on.
    var steps: Int? = nil

    /// "Lisbon → Sintra", or just "Lisbon"; the country when no city resolved.
    var routeTitle: String {
        guard let first = cities.first else { return memory.country }
        guard cities.count > 1, let last = cities.last else { return first }
        return "\(first) → \(last)"
    }
}

enum MemoryDayBuilder {
    /// Points closer than this are one place, as on the day's postcard.
    static let mergeMeters = DayPostcardBuilder.mergeMeters

    /// - Parameters:
    ///   - photos: the memory's photos (others are ignored).
    ///   - allPhotos: the whole library, only for "first day in this country".
    static func make(memory: Memory,
                     photos: [GeoPhoto],
                     allPhotos: [GeoPhoto],
                     trip: Trip?,
                     home: GeoPhoto.Coordinate?,
                     calendar: Calendar = .current) -> MemoryDay {
        let ids = Set(memory.photoIDs)
        let dayPhotos = photos.filter { ids.contains($0.id) }.sorted { $0.date < $1.date }
        let start = dayPhotos.first?.date ?? memory.date
        let end = dayPhotos.last?.date ?? memory.date

        var route: [CLLocationCoordinate2D] = []
        var distance = 0.0
        for photo in dayPhotos {
            let here = photo.coordinate.clLocation
            if let last = route.last {
                let hop = CLLocation(latitude: last.latitude, longitude: last.longitude).distance(from: here)
                guard hop >= mergeMeters else { continue }
                distance += hop
            }
            route.append(here.coordinate)
        }

        var seen = Set<String>()
        let cities = dayPhotos.compactMap(\.city).filter { seen.insert($0).inserted }

        let grouped = Dictionary(grouping: dayPhotos) {
            MemoryDay.Moment.Part.of(hour: calendar.component(.hour, from: $0.date))
        }
        let moments = MemoryDay.Moment.Part.allCases.compactMap { part -> MemoryDay.Moment? in
            // Night photos after midnight belong at the end of the day, not before breakfast.
            guard let photos = grouped[part], !photos.isEmpty else { return nil }
            var seen = Set<String>()
            return MemoryDay.Moment(part: part,
                                    start: photos.first!.date,
                                    end: photos.last!.date,
                                    photoIDs: photos.map(\.id),
                                    cities: photos.compactMap(\.city).filter { seen.insert($0).inserted })
        }

        var dayNumber: Int?
        var tripDays: Int?
        if let trip {
            let first = calendar.startOfDay(for: trip.startDate)
            dayNumber = (calendar.dateComponents([.day], from: first,
                                                 to: calendar.startOfDay(for: memory.date)).day ?? 0) + 1
            tripDays = (calendar.dateComponents([.day], from: first,
                                                to: calendar.startOfDay(for: trip.endDate)).day ?? 0) + 1
            if let n = dayNumber, let total = tripDays, !(1...total).contains(n) {
                dayNumber = nil; tripDays = nil
            }
        }

        let fromHome = home.flatMap { home in
            dayPhotos.first.map { $0.coordinate.clLocation.distance(from: home.clLocation) / 1000 }
        }

        let dayStart = calendar.startOfDay(for: memory.date)
        let firstEver = allPhotos
            .filter { $0.countryCode == memory.countryCode }
            .map(\.date)
            .min()
        let isFirstDay = firstEver.map { calendar.isDate($0, inSameDayAs: dayStart) } ?? false

        return MemoryDay(memory: memory,
                         tripID: trip?.id,
                         dayNumber: dayNumber,
                         tripDays: tripDays,
                         start: start,
                         end: end,
                         route: route,
                         distanceKm: distance / 1000,
                         cities: cities,
                         moments: moments,
                         distanceFromHomeKm: fromHome,
                         isFirstDayInCountry: isFirstDay)
    }
}

/// The cover of an "On this day" memory: the day's best photo, picked once by Vision and
/// kept, so the Dashboard card, the day page and the film open on the same picture.
/// Keyed by memory id ("year-country"); a pick that's no longer among the memory's photos
/// (deleted, excluded) is ignored.
enum MemoryCoverStore {
    static let key = "memoryCovers"

    private static var all: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func hasPick(for memory: Memory) -> Bool {
        all[memory.id].map(memory.photoIDs.contains) ?? false
    }

    /// The picked photo, else the memory's first.
    static func coverID(for memory: Memory) -> String? {
        if let id = all[memory.id], memory.photoIDs.contains(id) { return id }
        return memory.coverPhotoID
    }

    static func setPick(_ id: String, for memory: Memory) {
        var dict = all
        dict[memory.id] = id
        UserDefaults.standard.set(dict, forKey: key)
    }

    /// Picks the cover with Vision if it hasn't been picked yet. Returns the new pick.
    @discardableResult
    static func pickIfNeeded(for memory: Memory) async -> String? {
        guard !hasPick(for: memory) else { return nil }
        let ids = memory.photoIDs
        let limit = MemoryFilmAssets.maxCandidates
        let candidates = ids.count > limit
            ? (0..<limit).map { ids[Int(Double($0) * Double(ids.count - 1) / Double(limit - 1))] }
            : ids
        guard let best = await PhotoCurator().bestPhotos(candidateIDs: candidates, category: nil, limit: 1).first
        else { return nil }
        setPick(best, for: memory)
        return best
    }
}
