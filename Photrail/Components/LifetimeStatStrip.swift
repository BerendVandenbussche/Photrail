import SwiftUI

/// Your countries, cities, continents and trips in one card, on Today and in Me. Each figure
/// opens the Places list it counts; cities have none, so they open Countries.
struct LifetimeStatStrip: View {
    @Environment(AppViewModel.self) private var appVM

    var body: some View {
        let stats = appVM.stats
        HStack(spacing: 0) {
            item(stats.countryCount, "Countries", key: "countries", segment: .countries)
            item(stats.cityCount, "Cities", key: "cities", segment: .countries)
            item(stats.visitedContinentCount, "Continents", key: "continents", segment: .continents)
            item(stats.trips.count, "Trips", key: "trips", segment: .trips)
        }
        .padding(.vertical, 14)
        .card()
        .padding(.horizontal, 20)
    }

    private func item(_ value: Int, _ label: LocalizedStringKey, key: String,
                      segment: PlacesSegment) -> some View {
        Button { appVM.openPlaces(segment) } label: {
            VStack(spacing: 3) {
                // Rolls up from zero the first time it's shown.
                CountUpText(value: value, key: "dashboard.\(key)")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
