import Foundation
import CoreLocation
import UIKit

/// A problem report for one trip, sent by the user through their own mail app.
///
/// The body is plain text the user reads before sending. It holds enough to see why the
/// detector made the trip the way it did, and nothing that pins down where someone lives:
/// no photos or photo IDs, no coordinates, no exact dates (days are counted from the
/// trip's first day), and distances rounded to 10 km. Always English: it's read by the
/// developer, not the user.
enum TripReport {
    static let recipient = "photrail-support@berenvandenbussche.be"

    enum Problem: String, CaseIterable, Identifiable {
        case wrongDates, shouldBeSplit, shouldBeJoined, wrongStops, notATrip, other
        var id: String { rawValue }

        var title: LocalizedStringResource {
            switch self {
            case .wrongDates:     return "The dates are wrong"
            case .shouldBeSplit:  return "These are several trips"
            case .shouldBeJoined: return "It's part of a longer trip"
            case .wrongStops:     return "Wrong places or countries"
            case .notATrip:       return "This isn't a trip"
            case .other:          return "Something else"
            }
        }

        /// The English label used in the email.
        var englishTitle: String {
            switch self {
            case .wrongDates:     return "The dates are wrong"
            case .shouldBeSplit:  return "These are several trips"
            case .shouldBeJoined: return "It's part of a longer trip"
            case .wrongStops:     return "Wrong places or countries"
            case .notATrip:       return "This isn't a trip"
            case .other:          return "Something else"
            }
        }
    }

    /// Days before and after the trip that are summarised too, for trips that start or
    /// end too early or late.
    static let contextDays = 2

    static func subject(for problem: Problem) -> String {
        "Photrail trip report: \(problem.englishTitle)"
    }

    /// - Parameters:
    ///   - photos: every stored photo; only the trip's and those just around it are used.
    static func body(trip: Trip,
                     problem: Problem,
                     details: String,
                     photos: [GeoPhoto],
                     home: GeoPhoto.Coordinate?,
                     homeCountryCode: String?,
                     places: [HomePlace],
                     calendar: Calendar = .current,
                     appVersion: String = TripReport.appVersion,
                     system: String = "iOS") -> String {
        let areas = HomeAreas(home: home, places: places, calendar: calendar)
        let tripIDs = Set(trip.photoIDs)
        let firstDay = calendar.startOfDay(for: trip.startDate)
        func day(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: firstDay, to: calendar.startOfDay(for: date)).day ?? 0
        }
        let lastDay = day(trip.endDate)

        let tripPhotos = photos.filter { tripIDs.contains($0.id) }.sorted { $0.date < $1.date }
        let around = photos.filter { photo in
            guard !tripIDs.contains(photo.id) else { return false }
            let d = day(photo.date)
            return (d >= -contextDays && d < 0) || (d > lastDay && d <= lastDay + contextDays)
        }

        var lines: [String] = []
        lines.append("What's wrong: \(problem.englishTitle)")
        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append(trimmed.isEmpty ? "(no description)" : trimmed)
        lines.append("")
        lines.append("--- Trip data ---")
        lines.append("No photos, exact locations or dates. Day 1 is the trip's first day; distances are rounded to 10 km.")
        lines.append("")
        lines.append("App: \(appVersion) · \(system)")
        let kind = trip.isManual ? "added by hand"
            : (trip.countryCodes == homeCountryCode.map { [$0] } ? "own country" : "abroad")
        lines.append("Trip: \(kind)")
        lines.append("Month: \(monthText(trip.startDate, calendar: calendar))")
        lines.append("Length: \(lastDay + 1) days · \(trip.photoCount) photos")
        lines.append("Countries: \(trip.countryCodes.joined(separator: ", "))")
        lines.append("Home: \(home == nil ? "not set" : "set (50 km)")")
        lines.append("Places: \(placesText(places))")

        if !trip.stops.isEmpty {
            lines.append("")
            lines.append("Stops:")
            for stop in trip.stops {
                let location = GeoPhoto.Coordinate(latitude: stop.latitude, longitude: stop.longitude)
                let distance = areas.distanceKm(from: GeoPhoto(id: "", coordinate: location, date: stop.firstVisit))
                lines.append("  day \(day(stop.firstVisit) + 1) · \(stop.name), \(stop.countryCode) · \(km(distance)) · \(stop.photoCount) photos")
            }
        }

        lines.append("")
        lines.append("Per day (photos · farthest from home or a place · at home or a place):")
        let byDay = Dictionary(grouping: tripPhotos + around) { day($0.date) }
        for d in (-contextDays)...(lastDay + contextDays) {
            let label = d < 0 || d > lastDay ? "  day \(d + 1) (outside trip)" : "  day \(d + 1)"
            guard let dayPhotos = byDay[d], !dayPhotos.isEmpty else {
                lines.append("\(label): no photos")
                continue
            }
            let farthest = dayPhotos.compactMap { areas.distanceKm(from: $0) }.max()
            let atHome = dayPhotos.filter { areas.contains($0) }.count
            let countries = Set(dayPhotos.compactMap(\.countryCode)).sorted().joined(separator: ", ")
            lines.append("\(label): \(dayPhotos.count) · \(km(farthest)) · \(atHome) · \(countries.isEmpty ? "?" : countries)")
        }

        let gaps = zip(tripPhotos, tripPhotos.dropFirst()).map { $1.date.timeIntervalSince($0.date) / 3600 }
        if let longest = gaps.max() {
            lines.append("")
            lines.append("Longest gap between photos: \(Int(longest.rounded())) h")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    @MainActor static var currentSystem: String {
        "iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)"
    }

    private static func km(_ value: Double?) -> String {
        guard let value else { return "? km" }
        return "\(Int((value / 10).rounded()) * 10) km"
    }

    private static func monthText(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.month, .year], from: date)
        return String(format: "%02d/%04d", parts.month ?? 0, parts.year ?? 0)
    }

    private static func placesText(_ places: [HomePlace]) -> String {
        guard !places.isEmpty else { return "none" }
        let kinds = places.map { place in
            place.from != nil || place.until != nil ? "\(place.kind.rawValue) (for a period)" : place.kind.rawValue
        }
        return "\(places.count) (\(kinds.joined(separator: ", ")))"
    }
}
