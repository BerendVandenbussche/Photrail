import Foundation

/// How the user travelled on a trip. Several can apply (car and ferry). Plane is also
/// implied by any flights on the trip, which keep living in `TripFlightStore`.
enum TripTransport: String, CaseIterable, Identifiable, Sendable {
    case car, train, bus, boat, plane

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .car:   return "Car"
        case .train: return "Train"
        case .bus:   return "Bus"
        case .boat:  return "Boat"
        case .plane: return "Plane"
        }
    }

    var symbol: String {
        switch self {
        case .car:   return "car.fill"
        case .train: return "tram.fill"
        case .bus:   return "bus.fill"
        case .boat:  return "ferry.fill"
        case .plane: return "airplane"
        }
    }

    /// What the user picked, plus plane when there are flights, in `allCases` order.
    static func modes(chosen: [TripTransport], hasFlights: Bool) -> [TripTransport] {
        allCases.filter { chosen.contains($0) || ($0 == .plane && hasFlights) }
    }

    /// "Car and boat": the names in the app's language, joined, only the first capitalised.
    static func listText(_ modes: [TripTransport], locale: Locale = .current) -> String {
        let names = modes.enumerated().map { index, mode in
            let name = String(localized: mode.title)
            return index == 0 ? name : name.lowercased(with: locale)
        }
        return ListFormatter.localizedString(byJoining: names)
    }
}

/// The transport chosen per trip, keyed by trip id like `TripNoteStore`. Registered in
/// `TripUserData`, so it follows a trip whose id changes.
enum TripTransportStore {
    static let key = "tripTransport"

    static func transport(for tripID: String) -> [TripTransport] {
        let raw = (UserDefaults.standard.dictionary(forKey: key) as? [String: [String]])?[tripID] ?? []
        return raw.compactMap(TripTransport.init(rawValue:))
    }

    /// Stored in `TripTransport.allCases` order; an empty set removes the entry.
    static func setTransport(_ modes: Set<TripTransport>, for tripID: String) {
        var dict = (UserDefaults.standard.dictionary(forKey: key) as? [String: [String]]) ?? [:]
        let ordered = TripTransport.allCases.filter(modes.contains).map(\.rawValue)
        dict[tripID] = ordered.isEmpty ? nil : ordered
        UserDefaults.standard.set(dict, forKey: key)
    }
}
