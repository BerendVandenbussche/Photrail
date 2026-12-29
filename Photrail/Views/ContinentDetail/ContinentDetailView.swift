import SwiftUI

/// A continent as something to look back on: a big cover, the countries you visited on a map,
/// each country with its photos, and the wonders. A continent you haven't been to shows famous
/// places to see there instead.
struct ContinentDetailView: View {
    private let initialStat: ContinentStat

    @Environment(\.dismiss) private var dismiss
    @Environment(AppViewModel.self) private var appVM

    @State private var story: ContinentStory?
    /// Index in the story's entries.
    @State private var selection: Int?
    @State private var cover: UIImage?
    @State private var coverID: String?
    @State private var showAll = false
    @State private var selectedCountry: CountryStat?
    @State private var showTripEditor = false
    @State private var heroScroll = ScrollOffset()
    private static let previewCount = 4

    init(stat: ContinentStat) { initialStat = stat }

    /// The continent as it is now: adding a past trip from this page changes it.
    private var stat: ContinentStat {
        appVM.stats.continents.first { $0.id == initialStat.id } ?? initialStat
    }

    private var countries: [CountryStat] { stat.countries }
    private var trips: [Trip] {
        let codes = Set(countries.map(\.id))
        return appVM.stats.trips.filter { !codes.isDisjoint(with: $0.countryCodes) }
    }
    private var hasPhotos: Bool { stat.photoCount > 0 }
    private var seenWonders: [WonderStat] {
        SeenWondersSection.seen(appVM.stats.wonders) { ContinentMapper.continent(for: $0) == stat.continent }
    }

    /// Changes whenever the story has to be told again.
    private var storyKey: String {
        countries.map { "\($0.id)\($0.photoCount)" }.joined(separator: ",")
            + trips.map { $0.id + $0.displayName }.joined(separator: ",")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    hero
                    if let story {
                        if stat.visited {
                            if let map = story.map { mapSection(story, map: map) }
                            if story.visits.isEmpty {
                                countriesSection(story)
                            } else {
                                tripsSection(story.visits)
                            }
                        } else {
                            if !story.famousPlaces.isEmpty { famousPlacesSection(story) }
                            addPastTripCard
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 20)
                    }
                    if !seenWonders.isEmpty { SeenWondersSection(wonders: seenWonders) }
                }
                .padding(.bottom, 30)
            }
            .trackScrollOffset(heroScroll)
            .ignoresSafeArea(edges: .top)
            .background(Color(.systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .task(id: storyKey) { await loadStory() }
            .task { await loadCover() }
            .sheet(item: $selectedCountry) { country in
                CountryDetailView(country: country,
                                  trips: appVM.stats.trips.filter { $0.countryCodes.contains(country.id) },
                                  wonders: appVM.stats.wonders)
            }
            .sheet(isPresented: $showTripEditor) { ManualTripEditorView() }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        StoryHero(cover: cover, coverID: coverID, height: hasPhotos ? 440 : 300,
                  placeholder: stat.continent.emoji, scroll: heroScroll) {
            StoryPill(text: whenText)

            Text(stat.continent.displayName)
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.55)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 3)

            Text(summaryText)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))

            if hasPhotos {
                NavigationLink {
                    PhotosPage(title: stat.continent.displayName,
                               photoIDs: story?.photoIDs ?? countries.flatMap(\.photoIDs))
                } label: {
                    AllPhotosPill(count: stat.photoCount)
                }
                .buttonStyle(.pressable)
                .padding(.top, 4)
            } else if !stat.visited {
                Button { planTrip() } label: {
                    Text("Plan a trip")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .background(.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .padding(.top, 4)
            }
        }
    }

    /// Countries with a known visit; those added by hand may have no dates.
    private var dated: [CountryStat] { countries.filter { $0.firstVisit != .distantPast } }

    private var whenText: String {
        guard stat.visited else { return String(localized: "Not been here yet") }
        if countries.contains(where: { $0.id == appVM.homeCountryCode }) { return String(localized: "Home") }
        guard let last = dated.map(\.lastVisit).max() else { return String(localized: "Added by you") }
        let ago = StoryPill.ago(last)
        return trips.count == 1 ? String(localized: "Visited \(ago)") : String(localized: "Last here \(ago)")
    }

    /// "9 countries and 16 trips since 2009", or for one country "Peru, October 2023".
    private var summaryText: String {
        guard stat.visited else { return String(localized: "Your next continent?") }
        let since = dated.map(\.firstVisit).min()
        if countries.count == 1 {
            let name = "\(countries[0].flag) \(countries[0].localizedName)"
            guard let since, !trips.isEmpty else { return name }
            if trips.count == 1 {
                let month = trips[0].startDate.formatted(.dateTime.month(.wide).year())
                return "\(name), \(month)"
            }
            return String(localized: "\(name), \(L.trips(trips.count)) since \(since.formatted(.dateTime.year()))")
        }
        guard let since, !trips.isEmpty else { return L.countries(countries.count) }
        return String(localized: "\(L.countries(countries.count)) and \(L.trips(trips.count)) since \(since.formatted(.dateTime.year()))")
    }

    // MARK: - Map

    private func mapSection(_ story: ContinentStory, map: CountryMapDrawing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: "Where you've been")
                if story.entries.count > 1 {
                    Text("\(L.countries(story.entries.count)). Tap one to explore.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 0) {
                CountryRegionMap(drawing: map, selection: $selection, label: "Map of the countries you visited")
                if let selection, story.entries.indices.contains(selection) {
                    let entry = story.entries[selection]
                    Button { selectedCountry = entry.country } label: {
                        StoryRowTitle(title: entry.country.localizedName, subtitle: subtitle(of: entry))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Countries or trips

    private func countriesSection(_ story: ContinentStory) -> some View {
        let shown = showAll ? story.entries : Array(story.entries.prefix(Self.previewCount))
        return LazyVStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: "Country by country")
                if story.entries.count > 1 {
                    Text("Latest first.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)

            ForEach(shown) { entry in
                VStack(alignment: .leading, spacing: 9) {
                    Button { selectedCountry = entry.country } label: {
                        StoryRowTitle(flag: entry.country.flag, title: entry.country.localizedName,
                                      subtitle: subtitle(of: entry))
                            .padding(.horizontal, 20)
                    }
                    .buttonStyle(.plain)
                    if !entry.photoIDs.isEmpty { PhotoStrip(photoIDs: entry.photoIDs) }
                }
            }

            if story.entries.count > Self.previewCount {
                showAllButton(showAll ? Text("Show less") : Text("Show all \(story.entries.count) countries"))
            }
        }
    }

    private func tripsSection(_ visits: [CountryStory.Visit]) -> some View {
        let shown = showAll ? visits : Array(visits.prefix(Self.previewCount))
        return LazyVStack(alignment: .leading, spacing: 20) {
            SectionHeader(title: visits.count == 1 ? "Your trip" : "Your \(visits.count) trips")
                .padding(.horizontal, 20)

            ForEach(shown) { visit in
                VStack(alignment: .leading, spacing: 9) {
                    NavigationLink { TripDetailView(trip: visit.trip) } label: {
                        StoryRowTitle(title: visit.title,
                                      subtitle: "\(visit.trip.dateRangeText) · \(visit.trip.durationText)")
                            .padding(.horizontal, 20)
                    }
                    .buttonStyle(.plain)
                    if !visit.photoIDs.isEmpty { PhotoStrip(photoIDs: visit.photoIDs) }
                }
            }

            if visits.count > Self.previewCount {
                showAllButton(showAll ? Text("Show less") : Text("Show all \(visits.count) trips"))
            }
        }
    }

    private func showAllButton(_ label: Text) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { showAll.toggle() }
        } label: {
            label
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
        }
        .padding(.horizontal, 20)
    }

    /// "3 trips · last in June 2026", "1 trip · April 2024", "Home · 2 trips close to home".
    private func subtitle(of entry: ContinentStory.Entry) -> String {
        let count = entry.trips.count
        if entry.isHome {
            let home = String(localized: "Home")
            return count == 0 ? home : "\(home) · \(String(localized: "\(L.trips(count)) close to home"))"
        }
        if entry.country.firstVisit == .distantPast { return String(localized: "Added by you") }
        let latest = entry.trips.first?.startDate ?? entry.country.lastVisit
        let month = latest.formatted(.dateTime.month(.wide).year())
        switch count {
        case 0:  return month
        case 1:  return "\(L.trips(1)) · \(month)"
        default: return String(localized: "\(L.trips(count)) · last in \(month)")
        }
    }

    // MARK: - Not visited yet

    private func famousPlacesSection(_ story: ContinentStory) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: story.famousPlaces.count == 1
                              ? "A famous place in \(stat.continent.displayName)"
                              : "Famous places in \(stat.continent.displayName)")
                Text("Take a photo there and it joins your wonders.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let map = story.map {
                CountryRegionMap(drawing: map, selection: .constant(nil), label: "Map of famous places")
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }

            ForEach(Array(story.famousPlaces.enumerated()), id: \.element.id) { index, wonder in
                HStack(spacing: 12) {
                    Text(verbatim: "\(index + 1)")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(StoryColor.pin))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(wonder.name).font(.headline)
                        Text(CountryCatalog.name(for: wonder.countryCode))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 20)
    }

    private var addPastTripCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Been here before?").font(.headline)
                Text("Add a trip from before you took photos, and it counts here too.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { showTripEditor = true } label: {
                Text("Add a past trip")
                    .font(.headline)
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
        }
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    /// The planner opens from the tabs, so this page has to be gone first.
    private func planTrip() {
        let model = appVM
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            model.planTrip()
        }
    }

    // MARK: - Loading

    private func loadStory() async {
        let loaded = await appVM.continentStory(for: stat, trips: trips)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.35)) {
            story = loaded
            selection = loaded.entries.isEmpty ? nil : 0
        }
    }

    /// The cover of the country with the most photos, preferably one you travelled to. A
    /// country without a remembered cover gets one here, as on its own page.
    private func loadCover() async {
        guard let country = CountryCoverStore.leading(of: countries, home: appVM.homeCountryCode) else { return }
        let firstID = CountryCoverStore.knownID(for: country, trips: trips)
        await setCover(firstID)
        if let best = await CountryCoverStore.pickIfNeeded(for: country), best != firstID {
            await setCover(best)
        }
    }

    private func setCover(_ id: String?) async {
        guard let image = await MemoryPhotoLoader.image(id, size: CGSize(width: 1200, height: 1400)) else { return }
        cover = image
        coverID = id
    }
}

#Preview {
    ContinentDetailView(
        stat: ContinentStat(continent: .europe, countries: TravelStats.mock.countries, photoCount: 482)
    )
    .environment(AppViewModel.preview)
}
