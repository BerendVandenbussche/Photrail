import Foundation
import CoreLocation

/// A country told as a story, for its page: the regions you saw with their places and photos,
/// and each trip with the photos taken here.
struct CountryStory: Sendable {
    /// A visited region with what was photographed there.
    struct Place: Identifiable, Sendable {
        /// The region's number within the country.
        let id: Int
        let name: String
        /// Most photographed first.
        let cities: [String]
        /// Newest first. Empty for places entered by hand.
        let photoIDs: [String]
        let lastVisit: Date?
    }

    /// One trip, as far as it took place in this country.
    struct Visit: Identifiable, Sendable {
        var id: String { trip.id }
        let trip: Trip
        let title: String
        /// The photos taken in this country, oldest first.
        let photoIDs: [String]
    }

    /// The regions that were seen and how much of the country that is; nil when unknown.
    let coverage: VisitedRegionBuilder.Coverage?
    /// The map to draw them on; nil when there is nothing to show.
    let map: CountryMapDrawing?
    /// Most photographed first.
    let places: [Place]
    /// Newest first.
    let visits: [Visit]
    /// Days spent in the country on those trips.
    let days: Int
    /// Every photo in the country, newest first.
    let photoIDs: [String]
}

enum CountryStoryBuilder {

    static func make(country: CountryStat, trips: [Trip], photos: [GeoPhoto], areas: [OfflineRegions.Area],
                     regionNames: [Int: String], calendar: Calendar = .current) -> CountryStory {
        let photos = photos.sorted { $0.date > $1.date }
        // Places entered by hand only count when there are no photos, as for the percentage.
        let photographed = country.cities.filter { $0.photoCount > 0 }
        let cities = photographed.isEmpty ? country.cities : photographed
        let coverage = cities.isEmpty ? nil : VisitedRegionBuilder.coverage(
            of: country.id,
            coordinates: cities.map { CLLocationCoordinate2D(latitude: $0.representativeCoordinate.latitude,
                                                             longitude: $0.representativeCoordinate.longitude) },
            areas: areas)

        let photosByCity = Dictionary(grouping: photos.filter { $0.city != nil }, by: { $0.city ?? "" })
        let places = (coverage?.regions ?? []).map { region -> CountryStory.Place in
            let here = region.placeIndices.map { cities[$0] }.sorted { $0.photoCount > $1.photoCount }
            let taken = here.flatMap { photosByCity[$0.name] ?? [] }.sorted { $0.date > $1.date }
            return CountryStory.Place(id: region.number,
                                      name: regionNames[region.number] ?? here.first?.name ?? country.localizedName,
                                      cities: here.map(\.name), photoIDs: taken.map(\.id),
                                      lastVisit: taken.first?.date)
        }
        .sorted { ($0.photoIDs.count, $1.name) > ($1.photoIDs.count, $0.name) }

        var days = 0
        let visits = trips.sorted { $0.startDate > $1.startDate }.map { trip -> CountryStory.Visit in
            let ids = Set(trip.photoIDs)
            let taken = Array(photos.filter { ids.contains($0.id) }.reversed())
            // On a trip through several countries, only the days with photos here count.
            if trip.isMultiCountry, let first = taken.first, let last = taken.last {
                days += dayCount(from: first.date, to: last.date, calendar: calendar)
            } else {
                days += dayCount(from: trip.startDate, to: trip.endDate, calendar: calendar)
            }
            return CountryStory.Visit(trip: trip, title: title(of: trip, in: country), photoIDs: taken.map(\.id))
        }

        return CountryStory(coverage: coverage,
                            map: coverage.flatMap { CountryMapDrawing(outlines: VisitedRegionBuilder.outlines(of: areas),
                                                                      visited: $0.regions) },
                            places: places, visits: visits, days: days, photoIDs: photos.map(\.id))
    }

    /// The user's name for the trip, else the places it went to: on the page of Italy, trips
    /// that are all called "Italy" would say nothing.
    static func title(of trip: Trip, in country: CountryStat) -> String {
        if trip.hasCustomName { return trip.displayName }
        let cities = trip.stops
            .filter { $0.countryCode == country.id }
            .sorted { $0.photoCount > $1.photoCount }
            .map(\.name)
        var seen = Set<String>()
        let names = cities.filter { seen.insert($0).inserted }.prefix(2)
        return names.isEmpty ? trip.displayName : ListFormatter.localizedString(byJoining: Array(names))
    }

    private static func dayCount(from start: Date, to end: Date, calendar: Calendar) -> Int {
        (calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                 to: calendar.startOfDay(for: end)).day ?? 0) + 1
    }
}

/// The photo at the top of a country's page. Picked by Vision once, then remembered.
enum CountryCoverStore {
    private static let key = "countryCoverPhotoIDs"

    private static var all: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    /// The remembered photo, if it still belongs to the country.
    static func coverID(for country: CountryStat) -> String? {
        all[country.id].flatMap { country.photoIDs.contains($0) ? $0 : nil }
    }

    /// The remembered photo, else the cover of one of its `trips`, else its first photo. Instant,
    /// for lists and until `pickIfNeeded(for:)` has looked at the photos.
    static func knownID(for country: CountryStat, trips: [Trip]) -> String? {
        coverID(for: country)
            ?? trips.lazy.compactMap { TripCoverStore.coverID(for: $0.id) }.first { country.photoIDs.contains($0) }
            ?? country.photoIDs.first
    }

    /// The country whose photo stands for several: the one with the most photos, preferably one
    /// you travelled to rather than home.
    static func leading(of countries: [CountryStat], home: String?) -> CountryStat? {
        countries.filter { !$0.photoIDs.isEmpty }.max {
            ($0.id == home ? 0 : 1, $0.photoCount) < ($1.id == home ? 0 : 1, $1.photoCount)
        }
    }

    /// The country whose photo a plan borrows: the first on its route that has any.
    static func borrowed(for plan: PlannedTrip, from countries: [CountryStat]) -> CountryStat? {
        plan.countryCodes.lazy.compactMap { code in
            countries.first { $0.id.uppercased() == code.uppercased() && !$0.photoIDs.isEmpty }
        }.first
    }

    /// Picks the cover if there is none yet. Returns the new pick.
    static func pickIfNeeded(for country: CountryStat) async -> String? {
        guard coverID(for: country) == nil, !country.photoIDs.isEmpty else { return nil }
        let candidates = PhotoStrip.sample(country.photoIDs, limit: MemoryFilmAssets.maxCandidates)
        guard let best = await PhotoCurator().bestPhotos(candidateIDs: candidates, category: nil, limit: 1).first
        else { return nil }
        var covers = all
        covers[country.id] = best
        UserDefaults.standard.set(covers, forKey: key)
        return best
    }
}
