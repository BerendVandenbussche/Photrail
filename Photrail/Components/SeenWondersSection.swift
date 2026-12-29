import SwiftUI

/// "Wonders you saw" on a country's or continent's page: picture cards that open the wonder.
/// The pages behind them are part of Lifetime.
struct SeenWondersSection: View {
    let wonders: [WonderStat]

    @Environment(AppViewModel.self) private var appVM
    /// The photo that shows each wonder best, by wonder.
    @State private var covers: [String: String] = [:]
    @State private var selected: WonderStat?
    @State private var showPaywall = false

    /// The ones that were photographed in one of the countries, World Wonders first.
    static func seen(_ wonders: [WonderStat], in isIncluded: (String) -> Bool) -> [WonderStat] {
        wonders
            .filter { $0.seen && $0.wonder.countryCodes.contains(where: isIncluded) }
            .sorted { ($0.wonder.category == .sevenWonders ? 0 : 1, $0.wonder.name)
                    < ($1.wonder.category == .sevenWonders ? 0 : 1, $1.wonder.name) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Wonders you saw")
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(wonders) { stat in
                        Button {
                            if appVM.hasLifetime { selected = stat } else { showPaywall = true }
                        } label: {
                            WonderPhotoCard(name: stat.wonder.name, emoji: stat.wonder.emoji,
                                            photoID: covers[stat.id],
                                            detail: stat.lastSeen?.formatted(.dateTime.month(.wide).year()),
                                            isLocked: !appVM.hasLifetime)
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
        .sheet(item: $selected) { WonderDetailView(stat: $0) }
        .sheet(isPresented: $showPaywall) { LifetimePaywallView() }
        .task {
            // One wonder at a time, so several don't have Vision look at photos at once.
            for stat in wonders {
                if let id = await WonderCover.resolve(wonderID: stat.wonder.id, candidates: stat.photoIDs) {
                    covers[stat.id] = id
                }
            }
        }
    }
}
