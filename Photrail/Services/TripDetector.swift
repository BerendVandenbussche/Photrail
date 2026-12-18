import Foundation
import CoreLocation

/// Groups photos into trips. A trip is a continuous journey away from home that may
/// span several countries. Walking photos in time order, a trip ends when:
///  - a photo is taken back at home or at one of the user's places (you're home), or
///  - the next photo is unlikely to belong to the same journey. Rather than a flat
///    time cutoff, each candidate is scored by a *same‑trip probability* (see
///    `sameTripProbability`) that weighs the distance, the time gap, whether the two
///    places share a continent, and whether home sits between them (a natural round
///    trip). A low score starts a new trip — so a Prague weekend and a Canada holiday
///    a few days apart no longer merge, while a European road trip still stays whole.
///
/// Trips abroad and trips within the home country are found in two passes:
///  - abroad: anywhere in the home country ends the trip, so flying home and out again
///    is two trips even when the home-country photo is far from the home town;
///  - at home: only home and the places end a trip, and a trip must be worth one — a
///    night away, or a day out far enough (`isWorthATrip`) — or every outing would count.
/// A domestic trip that runs straight into one abroad (Ardennes, then Luxembourg the next
/// day) is joined into one.
struct TripDetector: Sendable {

    /// A domestic day out counts as a trip from this far from home (or the nearest place).
    static let dayTripMinKm: Double = 75
    /// Photos a domestic day out needs to count as a trip.
    static let dayTripMinPhotos = 3
    /// Close to home, a gap this long without photos most likely means you went home.
    static let nearHomeKm: Double = 300
    static let nearHomeMaxGapDays: Double = 2

    /// - Parameters:
    ///   - maxGapDays: the reference gap for scoring; larger gaps steadily lower the
    ///     same‑trip probability.
    ///   - hardMaxGapDays: an absolute cap — beyond this two photos never merge, even
    ///     within one country (so two separate visits months apart don't become one trip).
    ///   - directTravelDays: a move within this many days is treated as active travel and
    ///     always continues the trip, however far (a direct long‑haul flight leg counts).
    ///   - sameTripThreshold: the minimum probability [0,1] to keep the same trip.
    ///   - homeCountryCode: the country trips within the home country are found in.
    ///   - homeCoordinate / homeRadiusKm: a photo within this radius of home ends the trip.
    ///   - places: the user's other places (lived, work, family); a photo there, on a day the
    ///     place applies, ends the trip like home does.
    func detect(from photos: [GeoPhoto],
                maxGapDays: Int = 7,
                hardMaxGapDays: Int = 30,
                directTravelDays: Double = 1.5,
                sameTripThreshold: Double = 0.5,
                homeCoordinate: GeoPhoto.Coordinate? = nil,
                homeCountryCode: String? = nil,
                homeRadiusKm: Double = 50,
                places: [HomePlace] = []) -> [Trip] {
        let sorted = photos
            .filter { $0.isGeocoded && $0.countryCode != nil }
            .sorted { $0.date < $1.date }
        guard !sorted.isEmpty else { return [] }

        // Drop GPS "spikes": a photo thousands of km from BOTH its neighbours while those
        // neighbours are close to each other can't be a real move — it's a screenshot, a
        // saved/received image, or a photo whose location defaulted to home. Left in, such
        // a point splits one continuous trip in two (or merges two), so it's excluded from
        // trip grouping. Real trip boundaries are one‑way jumps (prev near A, next near B,
        // A far from B) and are NOT flagged.
        func isSpike(_ prev: GeoPhoto, _ mid: GeoPhoto, _ next: GeoPhoto) -> Bool {
            let toPrev = mid.coordinate.clLocation.distance(from: prev.coordinate.clLocation) / 1000
            let toNext = mid.coordinate.clLocation.distance(from: next.coordinate.clLocation) / 1000
            let prevNext = prev.coordinate.clLocation.distance(from: next.coordinate.clLocation) / 1000
            return toPrev > 1000 && toNext > 1000 && prevNext < 500
        }
        var relevant: [GeoPhoto] = []
        for (i, photo) in sorted.enumerated() {
            // Photos taken at an international hub are transit, not a destination — dropping
            // them keeps a layover country (e.g. a Frankfurt stopover) out of the trip.
            if AirportCatalog.isAtAirport(photo.coordinate) { continue }
            if i > 0, i < sorted.count - 1, isSpike(sorted[i - 1], photo, sorted[i + 1]) {
                continue
            }
            relevant.append(photo)
        }

        let areas = HomeAreas(home: homeCoordinate, homeRadiusKm: homeRadiusKm, places: places)

        // Abroad: anywhere in the home country counts as home — a journey abroad ends when
        // you're back in your own country, even in a different city than your home town
        // (e.g. flying Prague → Belgium → Canada).
        var groups = journeys(in: relevant, areas: areas, domestic: false,
                              isHome: { photo in
                                  if let homeCountryCode, photo.countryCode == homeCountryCode { return true }
                                  return areas.contains(photo)
                              },
                              maxGapDays: maxGapDays, hardMaxGapDays: hardMaxGapDays,
                              directTravelDays: directTravelDays, sameTripThreshold: sameTripThreshold)
            .map { (photos: $0, domestic: false) }

        // At home: only with a home to measure from — without one, every outing would count.
        if let homeCountryCode, !areas.isEmpty {
            let domesticPhotos = relevant.filter { $0.countryCode == homeCountryCode }
            let domestic = journeys(in: domesticPhotos, areas: areas, domestic: true,
                                    isHome: areas.contains,
                                    maxGapDays: maxGapDays, hardMaxGapDays: hardMaxGapDays,
                                    directTravelDays: directTravelDays, sameTripThreshold: sameTripThreshold)
                .filter { isWorthATrip($0, areas: areas) }
            groups += domestic.map { (photos: $0, domestic: true) }
            groups.sort { $0.photos[0].date < $1.photos[0].date }

            // Join a domestic trip and a trip abroad that follow each other directly, with no
            // photo at home or a place in between: one road trip across the border.
            let homeDates = relevant.filter(areas.contains).map(\.date)
            var joined: [(photos: [GeoPhoto], domestic: Bool)] = []
            for group in groups {
                if let last = joined.last, last.domestic != group.domestic,
                   let lastEnd = last.photos.last?.date, let nextStart = group.photos.first?.date,
                   nextStart.timeIntervalSince(lastEnd) / 86_400 <= directTravelDays,
                   !Self.hasDate(in: homeDates, after: lastEnd, before: nextStart) {
                    joined[joined.count - 1] = (photos: (last.photos + group.photos).sorted { $0.date < $1.date },
                                                domestic: false)
                } else {
                    joined.append(group)
                }
            }
            groups = joined
        }

        // Ids are derived from the start day, which is very nearly unique but not quite —
        // see `makeTrip`. Built in time order so the first trip of a day keeps the bare id.
        var usedTripIDs: Set<String> = []
        return groups
            .sorted { $0.photos[0].date < $1.photos[0].date }
            .map { makeTrip($0.photos, usedIDs: &usedTripIDs) }
            .sorted { $0.startDate > $1.startDate }
    }

    /// Whether sorted `dates` hold one strictly between the two, by binary search.
    private static func hasDate(in dates: [Date], after start: Date, before end: Date) -> Bool {
        var low = 0, high = dates.count
        while low < high {
            let mid = (low + high) / 2
            if dates[mid] <= start { low = mid + 1 } else { high = mid }
        }
        return low < dates.count && dates[low] < end
    }

    /// Walks photos in time order and cuts them into journeys: at home, or where the next
    /// photo is unlikely to be the same journey.
    private func journeys(in photos: [GeoPhoto], areas: HomeAreas, domestic: Bool,
                          isHome: (GeoPhoto) -> Bool,
                          maxGapDays: Int, hardMaxGapDays: Int,
                          directTravelDays: Double, sameTripThreshold: Double) -> [[GeoPhoto]] {
        var groups: [[GeoPhoto]] = []
        var current: [GeoPhoto] = []
        for photo in photos {
            // Back home → the current journey is over.
            if isHome(photo) {
                if !current.isEmpty { groups.append(current); current = [] }
                continue
            }
            guard let last = current.last else { current = [photo]; continue }

            let gapDays = photo.date.timeIntervalSince(last.date) / 86_400
            var sameTrip = gapDays <= Double(hardMaxGapDays) &&
                sameTripProbability(from: last, to: photo, gapDays: gapDays,
                                    homes: areas.locations(at: photo.date), maxGapDays: maxGapDays,
                                    directTravelDays: directTravelDays) >= sameTripThreshold
            // Close to home, days without a photo most likely mean you went home in between:
            // two weekends in the Ardennes aren't one trip because nothing at home was shot.
            if sameTrip, domestic, gapDays > Self.nearHomeMaxGapDays,
               let a = areas.distanceKm(from: last), let b = areas.distanceKm(from: photo),
               a < Self.nearHomeKm, b < Self.nearHomeKm {
                sameTrip = false
            }
            if sameTrip {
                current.append(photo)                  // still the same journey
            } else {
                groups.append(current); current = [photo]   // new journey
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// A trip within the home country: a night away, or a day out far enough from home with
    /// a few photos. Keeps a dinner in the next town or a stop on the motorway out.
    func isWorthATrip(_ photos: [GeoPhoto], areas: HomeAreas, calendar: Calendar = .current) -> Bool {
        guard let first = photos.first, let last = photos.last else { return false }
        let days = Set(photos.map { calendar.startOfDay(for: $0.date) })
        if days.count >= 2, last.date.timeIntervalSince(first.date) >= 8 * 3600 { return true }
        guard photos.count >= Self.dayTripMinPhotos else { return false }
        let furthest = photos.compactMap { areas.distanceKm(from: $0) }.max() ?? 0
        return furthest >= Self.dayTripMinKm
    }

    /// Probability [0,1] that `next` belongs to the same trip as `last`, given the gap
    /// between them. Higher means "keep the journey going". Purely heuristic.
    ///
    /// The intuition: two photos are the same trip when it's physically natural to have
    /// travelled straight from one to the other without breaking the journey. A short gap
    /// means you were actively travelling (any distance is fine). Beyond that, nearby,
    /// same‑continent places score high; far, cross‑continent jumps score low — and if
    /// *home* sits roughly on the line between them, a trip home in the gap is likely, so
    /// they're probably two separate trips.
    func sameTripProbability(from last: GeoPhoto, to next: GeoPhoto,
                             gapDays: Double,
                             home: CLLocation?,
                             maxGapDays: Int = 7,
                             directTravelDays: Double = 1.5) -> Double {
        sameTripProbability(from: last, to: next, gapDays: gapDays, homes: home.map { [$0] } ?? [],
                            maxGapDays: maxGapDays, directTravelDays: directTravelDays)
    }

    /// As above, with home and every place that applies: any of them between the two
    /// photos makes a stop there likely.
    func sameTripProbability(from last: GeoPhoto, to next: GeoPhoto,
                             gapDays: Double,
                             homes: [CLLocation],
                             maxGapDays: Int = 7,
                             directTravelDays: Double = 1.5) -> Double {
        let distanceKm = last.coordinate.clLocation.distance(from: next.coordinate.clLocation) / 1000

        // Round‑trip through home. If home sits roughly *between* the two places, going
        // home in the gap barely lengthens the path — a strong hint you broke the journey
        // (Prague → home → Canada). This is checked *before* the "direct travel" and
        // "same country" shortcuts on purpose: a quick hop that passes through home
        // (e.g. flew home overnight, then flew out again the next day) is two trips, not
        // one, even though it happened fast. Only applies when a home location is known.
        for home in homes {
            let lastFromHome = last.coordinate.clLocation.distance(from: home) / 1000
            let nextFromHome = next.coordinate.clLocation.distance(from: home) / 1000
            if lastFromHome > 100, nextFromHome > 100, distanceKm > 1,
               lastFromHome + nextFromHome <= distanceKm * 1.35 {
                return 0.2   // below threshold → a new trip
            }
        }

        // Actively travelling: a same‑/next‑day move is one continuous journey, however far.
        if gapDays <= directTravelDays { return 1 }

        // A short physical hop is the same journey even across a border — border towns
        // (Sault Ste. Marie), day trips over the line, or a photo that simply geocoded a
        // few hundred metres onto the wrong side. Without this a lone foreign‑labelled
        // photo in the middle of a trip can start a spurious new one. The round‑trip‑
        // through‑home case is already ruled out above, so a nearby place is safe to keep.
        if distanceKm < 300 { return 0.9 }

        // A longer stay within the *same* country is still one trip.
        if last.countryCode == next.countryCode { return 0.9 }

        // Country changed after a multi‑day gap — judge how plausible one journey is.

        // Nearer hops are far likelier to be the same trip.
        let distanceScore: Double
        switch distanceKm {
        case ..<800:   distanceScore = 0.85
        case ..<1500:  distanceScore = 0.65
        case ..<3000:  distanceScore = 0.40
        case ..<6000:  distanceScore = 0.18
        default:       distanceScore = 0.06
        }

        // Same continent keeps the journey plausible; crossing continents rarely does.
        let sameContinent: Bool = {
            guard let a = last.countryCode.flatMap(ContinentMapper.continent(for:)),
                  let b = next.countryCode.flatMap(ContinentMapper.continent(for:)) else { return false }
            return a == b
        }()
        let continentFactor = sameContinent ? 1.0 : 0.45

        // The longer the gap, the more time there was to break the journey (e.g. go home).
        let gapFactor = max(0.4, 1 - 0.5 * min(1, gapDays / Double(maxGapDays)))

        // (The round‑trip‑through‑home case is handled up front, before the shortcuts.)
        return distanceScore * continentFactor * gapFactor
    }

    /// One continuous stay in a city, in the order it happened.
    private struct CityVisit {
        /// "city,countryCode" — city names repeat across borders.
        let key: String
        var photos: [GeoPhoto]
    }

    /// Split a trip's photos into stays, in chronological order.
    ///
    /// A photo continues the current stay when it's in the same city. When it's in a city
    /// visited earlier, it re-joins that stay only if the break was short — a day trip out
    /// and back to the same hotel is one stop, not three. A longer absence (drove to Ottawa
    /// for two days, then returned) is genuinely a second visit and gets its own stop.
    ///
    /// - Parameter revisitGap: how long you can be away before returning counts as a new stay.
    private func cityVisits(_ photos: [GeoPhoto],
                            revisitGap: TimeInterval = 24 * 3600) -> [CityVisit] {
        var visits: [CityVisit] = []
        for photo in photos.sorted(by: { $0.date < $1.date }) {
            guard let city = photo.city, let code = photo.countryCode else { continue }
            let key = "\(city),\(code)"
            if visits.last?.key == key {
                visits[visits.count - 1].photos.append(photo)
            } else if let index = visits.lastIndex(where: { $0.key == key }),
                      let lastSeen = visits[index].photos.last?.date,
                      photo.date.timeIntervalSince(lastSeen) <= revisitGap {
                visits[index].photos.append(photo)   // brief excursion — same stay
            } else {
                visits.append(CityVisit(key: key, photos: [photo]))
            }
        }
        return visits
    }

    private func makeTrip(_ photos: [GeoPhoto], usedIDs: inout Set<String>) -> Trip {
        let first = photos.first!

        // Countries on the trip, ordered by first appearance; primary = most photographed.
        var countryPhotos: [String: [GeoPhoto]] = [:]
        var countryOrder: [String] = []
        for photo in photos {
            guard let code = photo.countryCode else { continue }
            if countryPhotos[code] == nil { countryOrder.append(code) }
            countryPhotos[code, default: []].append(photo)
        }
        let countries: [Trip.TripCountry] = countryOrder.map { code in
            let ps = countryPhotos[code]!
            return Trip.TripCountry(id: code,
                                    name: ps.first?.country ?? code,
                                    flag: ps.first?.flagEmoji ?? "🌍",
                                    photoCount: ps.count)
        }
        let primary = countries.max { $0.photoCount < $1.photoCount } ?? countries.first!

        // Cities → located stops, segmented by *when* you were there rather than by name
        // alone. Grouping every photo of a city into one stop silently folded a return
        // visit into the first one: an Ontario trip that starts and ends in Toronto showed
        // a single Toronto stop, numbered first (its `firstVisit` is day one), holding the
        // final days' photos. Walking the trip in time order instead gives one stop per
        // stay, so the numbering and each stop's grid match the itinerary.
        let visits = cityVisits(photos)

        // The city list stays name-unique and most-photographed first — it labels the trip,
        // it isn't the itinerary.
        var photosPerCity: [String: Int] = [:]
        var cityName: [String: String] = [:]
        for visit in visits {
            photosPerCity[visit.key, default: 0] += visit.photos.count
            cityName[visit.key] = visit.photos.first?.city ?? visit.key
        }
        let cities = photosPerCity.sorted { $0.value > $1.value }.compactMap { cityName[$0.key] }

        // A city visited twice needs two distinct stop ids for the itinerary's list identity.
        var seen: [String: Int] = [:]
        let stops = visits.map { visit -> Trip.TripStop in
            let cityPhotos = visit.photos
            let count = Double(cityPhotos.count)
            let clat = cityPhotos.map(\.coordinate.latitude).reduce(0, +) / count
            let clon = cityPhotos.map(\.coordinate.longitude).reduce(0, +) / count
            let firstVisit = cityPhotos.map(\.date).min() ?? first.date
            let sample = cityPhotos.first!
            let occurrence = (seen[visit.key] ?? 0) + 1
            seen[visit.key] = occurrence
            return Trip.TripStop(id: occurrence == 1 ? visit.key : "\(visit.key)#\(occurrence)",
                                 name: sample.city ?? visit.key,
                                 countryCode: sample.countryCode ?? "",
                                 flag: sample.flagEmoji,
                                 latitude: clat, longitude: clon,
                                 firstVisit: firstVisit, photoCount: cityPhotos.count,
                                 photoIDs: cityPhotos.sorted { $0.date < $1.date }.map(\.id))
        }

        // Centroid
        let lat = photos.map(\.coordinate.latitude).reduce(0, +) / Double(photos.count)
        let lon = photos.map(\.coordinate.longitude).reduce(0, +) / Double(photos.count)

        let start = photos.map(\.date).min() ?? first.date
        let end = photos.map(\.date).max() ?? first.date

        // Stable id keyed on the start *day*: unlike a country+timestamp key it doesn't
        // drift when photo counts change or the primary country flips, so per-trip data
        // (notes, cover, name) stays attached.
        //
        // The start day is *nearly* unique, not quite. A journey ends the moment a photo is
        // taken back home, so cross a border in the morning, come home, and go out again
        // that evening and two trips share a start day. A duplicate id put the same trip in
        // a SwiftUI list twice and made every trip-keyed store ambiguous, so collisions get
        // a suffix — the same convention the stop ids below use for a city visited twice.
        // The first trip of the day keeps the bare id, so nothing already saved detaches.
        let d = Calendar.current.dateComponents([.year, .month, .day], from: start)
        let baseID = String(format: "trip-%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
        var id = baseID
        if !usedIDs.insert(id).inserted {
            var occurrence = 2
            while !usedIDs.insert("\(baseID)#\(occurrence)").inserted { occurrence += 1 }
            id = "\(baseID)#\(occurrence)"
        }

        // Ground altitude only: a photo out of the plane window isn't the trip's highest point.
        let highestAltitude = photos.compactMap(\.groundAltitude).max()

        let wonders = WonderDetector().detect(photos: photos)
            .filter { $0.photoCount > 0 }
            .map { Trip.WonderHit(id: $0.wonder.id, name: $0.wonder.name,
                                  emoji: $0.wonder.emoji,
                                  isOfficial: $0.wonder.category == .sevenWonders,
                                  photoID: $0.representativePhotoID,
                                  // Capped: the film only ever classifies a handful, and a
                                  // sprawling site like the Great Wall can match hundreds.
                                  photoIDs: Array($0.photoIDs.prefix(20))) }

        return Trip(
            id: id,
            countryCode: primary.code,
            country: primary.name,
            flag: primary.flag,
            countries: countries,
            startDate: start,
            endDate: end,
            photoCount: photos.count,
            cities: cities,
            stops: stops,
            photoIDs: photos.map(\.id),
            coordinate: .init(latitude: lat, longitude: lon),
            highestAltitude: highestAltitude,
            wonders: wonders,
            customName: TripNameStore.name(for: id)
        )
    }
}
