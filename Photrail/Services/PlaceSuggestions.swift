import Foundation
import CoreLocation

/// A place Photrail thinks the user may not see as travel, offered once for them to confirm.
struct PlaceSuggestion: Identifiable, Equatable, Sendable {
    /// Stable across launches, so "It's a trip" is remembered.
    let id: String
    let kind: HomePlace.Kind
    let name: String
    let latitude: Double
    let longitude: Double
    /// The trips that made the case, newest first.
    let tripIDs: [String]
    /// The period, for a place the user lived (the long trip's dates).
    let from: Date?
    let until: Date?
    /// Short visits counted, for family or friends.
    let visitCount: Int
    /// The first of those visits.
    let since: Date

    var place: HomePlace {
        HomePlace(name: name, latitude: latitude, longitude: longitude, kind: kind,
                  from: from, until: until)
    }
}

/// Finds places in the user's trips that look like everyday life rather than travel:
///  - **lived there**: one long trip spent almost entirely around one spot (an internship,
///    a semester abroad, a previous home);
///  - **family or friends**: the same spot coming back as short trips, again and again, for
///    months.
/// A holiday home (a few longer stays a year) matches neither, on purpose: those are trips.
/// Only suggestions: nothing changes until the user accepts one.
struct PlaceSuggestionEngine: Sendable {
    /// One spot: photos within this distance of the trip's main stop.
    static let spotRadiusKm: Double = 25
    static let livedMinDays: Double = 28
    /// Share of a long trip's photos around its main spot.
    static let livedMinShare: Double = 0.7
    static let visitMaxDays: Double = 3
    static let visitMinShare: Double = 0.8
    static let familyMinVisits = 6
    static let familyMinSpanDays: Double = 120
    /// At least one visit every this many days on average.
    static let familyMaxAverageGapDays: Double = 45

    func suggestions(trips: [Trip], places: [HomePlace], dismissed: Set<String>) -> [PlaceSuggestion] {
        let spots = trips.filter { !$0.isManual }.compactMap(mainSpot)
        // Not where the user already has a place (outside its period, say): they've decided.
        let placeLocations = places.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        let fresh = spots.filter { spot in
            !placeLocations.contains { $0.distance(from: spot.location) / 1000 <= Self.spotRadiusKm }
        }

        var result: [PlaceSuggestion] = []

        // Lived there: one long trip, one spot.
        for spot in fresh where spot.days >= Self.livedMinDays && spot.share >= Self.livedMinShare {
            result.append(PlaceSuggestion(
                id: "lived-\(spot.trip.id)", kind: .lived, name: spot.name,
                latitude: spot.location.coordinate.latitude, longitude: spot.location.coordinate.longitude,
                tripIDs: [spot.trip.id], from: spot.trip.startDate, until: spot.trip.endDate,
                visitCount: 1, since: spot.trip.startDate))
        }

        // Family or friends: short visits to one spot, often, for months. Grouped around the
        // most visited spots first, so a group is named after where they actually go.
        let visits = fresh.filter { $0.days <= Self.visitMaxDays && $0.share >= Self.visitMinShare }
        func isNear(_ a: Spot, _ b: Spot) -> Bool {
            a.location.distance(from: b.location) / 1000 <= Self.spotRadiusKm
        }
        let neighbourCounts = visits.map { spot in visits.filter { isNear($0, spot) }.count }
        var taken = Set<String>()
        for index in visits.indices.sorted(by: { neighbourCounts[$0] > neighbourCounts[$1] }) {
            let anchor = visits[index]
            guard !taken.contains(anchor.trip.id) else { continue }
            let group = visits.filter { !taken.contains($0.trip.id) && isNear($0, anchor) }
            taken.formUnion(group.map(\.trip.id))
            let dates = group.map(\.trip.startDate).sorted()
            guard group.count >= Self.familyMinVisits, let first = dates.first, let last = dates.last else { continue }
            let spanDays = last.timeIntervalSince(first) / 86_400
            guard spanDays >= Self.familyMinSpanDays,
                  spanDays / Double(group.count - 1) <= Self.familyMaxAverageGapDays else { continue }
            // Rounded to ~10 km, so the id survives a new visit shifting the anchor slightly.
            let lat = anchor.location.coordinate.latitude, lon = anchor.location.coordinate.longitude
            let id = String(format: "family-%.1f,%.1f", lat, lon)
            result.append(PlaceSuggestion(
                id: id, kind: .family, name: anchor.name, latitude: lat, longitude: lon,
                tripIDs: group.sorted { $0.trip.startDate > $1.trip.startDate }.map(\.trip.id),
                from: nil, until: nil, visitCount: group.count, since: first))
        }

        return result
            .filter { !dismissed.contains($0.id) }
            .sorted { ($0.tripIDs.count, $0.since) > ($1.tripIDs.count, $1.since) }
    }

    // MARK: - Spots

    private struct Spot {
        let trip: Trip
        let name: String
        let location: CLLocation
        /// Share of the trip's photos within `spotRadiusKm` of its main stop.
        let share: Double
        let days: Double
    }

    /// The trip's most photographed stop, and how much of the trip happened around it.
    private func mainSpot(_ trip: Trip) -> Spot? {
        guard let main = trip.stops.max(by: { $0.photoCount < $1.photoCount }) else { return nil }
        let center = CLLocation(latitude: main.latitude, longitude: main.longitude)
        let total = trip.stops.reduce(0) { $0 + $1.photoCount }
        guard total > 0 else { return nil }
        let near = trip.stops
            .filter { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: center) / 1000
                        <= Self.spotRadiusKm }
            .reduce(0) { $0 + $1.photoCount }
        return Spot(trip: trip, name: main.name, location: center,
                    share: Double(near) / Double(total),
                    days: trip.endDate.timeIntervalSince(trip.startDate) / 86_400)
    }
}
