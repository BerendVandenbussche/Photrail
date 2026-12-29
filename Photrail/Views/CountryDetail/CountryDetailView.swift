import SwiftUI

/// A country as something to look back on: a big cover saying when you were there, the regions
/// you saw on a map with their places, each trip with its photos, and the wonders.
///
/// Photo counts, cities and dates are not listed by themselves; they're where they mean
/// something: on the region, on the trip, on the button to all photos.
struct CountryDetailView: View {
    private let initialCountry: CountryStat
    private let initialTrips: [Trip]
    private let wonders: [WonderStat]

    @Environment(\.dismiss) private var dismiss
    @Environment(AppViewModel.self) private var appVM

    @State private var story: CountryStory?
    @State private var selectedRegion: Int?
    @State private var cover: UIImage?
    /// Which photo `cover` is, so a better pick cross-fades in instead of popping.
    @State private var coverID: String?
    @State private var showAllTrips = false
    @State private var showTripEditor = false
    @State private var showHideConfirm = false
    @State private var heroScroll = ScrollOffset()
    private static let tripPreviewCount = 4
    /// Up to this many regions, "5 of 11 regions" says more than a percentage; "8 of 110"
    /// would only be discouraging.
    private static let countableRegions = 30

    init(country: CountryStat, trips: [Trip] = [], wonders: [WonderStat] = []) {
        initialCountry = country
        initialTrips = trips
        self.wonders = wonders
    }

    /// The country as it is now: filling in a hand-added trip from this page changes it.
    private var country: CountryStat {
        appVM.stats.countries.first { $0.id == initialCountry.id } ?? initialCountry
    }

    private var trips: [Trip] {
        let current = appVM.stats.trips.filter { $0.countryCodes.contains(initialCountry.id) }
        return current.isEmpty ? initialTrips : current
    }

    private var isHomeCountry: Bool { country.id == appVM.homeCountryCode }
    private var hasPhotos: Bool { !country.photoIDs.isEmpty }
    /// Added by hand without dates: nothing is known about the visit.
    private var isUndated: Bool { country.firstVisit == .distantPast }
    private var heroHeight: CGFloat { hasPhotos ? 440 : 300 }

    /// Wonders & landmarks the user has photographed in this country.
    private var seenWonders: [WonderStat] {
        SeenWondersSection.seen(wonders) { $0 == country.id }
    }

    /// Changes whenever the story has to be told again.
    private var storyKey: String {
        "\(country.id)-\(country.photoCount)-\(country.cities.count)-\(trips.map { $0.id + $0.displayName }.joined(separator: ","))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    hero
                    if isUndated && !hasPhotos { addDetailsCard }
                    if let story {
                        if let map = story.map, !story.places.isEmpty { mapSection(story, map: map) }
                        if !story.visits.isEmpty {
                            tripsSection(story)
                        } else if !story.photoIDs.isEmpty {
                            photosSection(story)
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
            .toolbar { toolbar }
            .toolbarBackground(.hidden, for: .navigationBar)
            .task(id: storyKey) { await loadStory() }
            .task { await loadCover() }
            .confirmationDialog("Exclude photos from \(country.localizedName)?",
                                isPresented: $showHideConfirm, titleVisibility: .visible) {
                Button("Exclude \(country.photoCount) Photos", role: .destructive) {
                    appVM.excludePhotos(ids: country.photoIDs)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("These photos won't count toward any of your stats, trips or memories — useful for photos you didn't take yourself. If you take your own photos here later, the country reappears on its own. You can restore them anytime from your profile.")
            }
            .sheet(isPresented: $showTripEditor) {
                ManualTripEditorView(existing: appVM.manualTrips.first {
                    $0.countryCodes.contains(country.id) && !$0.isDated
                })
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if hasPhotos {
                Menu {
                    Button(role: .destructive) {
                        showHideConfirm = true
                    } label: {
                        Label("Exclude these photos", systemImage: "eye.slash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More options")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { dismiss() }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        StoryHero(cover: cover, coverID: coverID, height: heroHeight, placeholder: country.flag, scroll: heroScroll) {
            StoryPill(text: whenText)

            Text(verbatim: "\(country.flag) \(country.localizedName)")
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.55)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 3)

            Text(summaryText)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .contentTransition(.opacity)

            if hasPhotos {
                NavigationLink {
                    PhotosPage(title: country.localizedName, photoIDs: story?.photoIDs ?? country.photoIDs)
                } label: {
                    AllPhotosPill(count: country.photoCount)
                }
                .buttonStyle(.pressable)
                .padding(.top, 4)
            }
        }
    }

    /// "Last here 6 months ago", "Visited 2 years ago", or what else the country is to you.
    private var whenText: String {
        if isHomeCountry { return String(localized: "Home") }
        if isUndated { return String(localized: "Added by you") }
        let ago = StoryPill.ago(country.lastVisit)
        return trips.count == 1 ? String(localized: "Visited \(ago)") : String(localized: "Last here \(ago)")
    }

    /// The country in one line: "3 trips and 24 days since May 2016".
    private var summaryText: String {
        if isUndated { return String(localized: "No photos from here yet") }
        // One trip can have photos from passing through earlier; then the trip's month counts.
        let first = trips.count == 1 ? trips[0].startDate : country.firstVisit
        let since = first.formatted(.dateTime.month(.wide).year())
        if trips.isEmpty { return String(localized: "Photos since \(since)") }
        if isHomeCountry { return String(localized: "\(L.trips(trips.count)) close to home") }
        guard let story else { return L.trips(trips.count) }
        return trips.count == 1
            ? String(localized: "\(L.days(story.days)) in \(since)")
            : String(localized: "\(L.trips(trips.count)) and \(L.days(story.days)) since \(since)")
    }

    // MARK: - Added by hand

    private var addDetailsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("When were you here?").font(.headline)
                Text("Add the dates and places you remember, and this page fills in: the map and your trip.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { showTripEditor = true } label: {
                Text("Add trip details")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    // MARK: - Map

    private func mapSection(_ story: CountryStory, map: CountryMapDrawing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: "Where you've been")
                Text(coverageText(story))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)

            VStack(spacing: 0) {
                CountryRegionMap(drawing: map, selection: $selectedRegion)
                if let place = story.places.first(where: { $0.id == selectedRegion }) {
                    placeRow(place)
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 20)

            if story.places.count > 1 { regionButtons(story.places) }
        }
    }

    private func coverageText(_ story: CountryStory) -> String {
        guard let coverage = story.coverage else { return "" }
        var parts: [String] = []
        if coverage.regionCount > 1 {
            let count = coverage.visitedRegionCount
            parts.append(coverage.regionCount <= Self.countableRegions
                ? String(localized: "\(count) of \(coverage.regionCount) regions.")
                : String(localized: "\(L.regions(count)), \(percentText(coverage.share)) of \(country.localizedName)."))
        }
        if story.places.count > 1 { parts.append(String(localized: "Tap to explore.")) }
        return parts.joined(separator: " ")
    }

    /// Shows "<1%" rather than a rounded-down 0% for a country you've genuinely visited.
    private func percentText(_ share: Double) -> String {
        let percent = share * 100
        return percent < 1 ? "<1%" : "\(Int(percent.rounded()))%"
    }

    /// The selected region: its name, its places, and its photos.
    private func placeRow(_ place: CountryStory.Place) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).font(.headline).lineLimit(1)
                Text(placeSubtitle(place))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !place.photoIDs.isEmpty {
                NavigationLink {
                    PhotosPage(title: place.name, photoIDs: place.photoIDs)
                } label: {
                    Text(L.photos(place.photoIDs.count))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func placeSubtitle(_ place: CountryStory.Place) -> String {
        let cities = place.cities.prefix(3).joined(separator: ", ")
        // The date only helps when there was more than one trip to tell apart.
        guard trips.count > 1, let date = place.lastVisit else { return cities }
        return "\(cities) · \(date.formatted(.dateTime.month(.abbreviated).year()))"
    }

    private func regionButtons(_ places: [CountryStory.Place]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(places) { place in
                        let isSelected = place.id == selectedRegion
                        Button {
                            Haptics.selection()
                            selectedRegion = place.id
                        } label: {
                            Text(place.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isSelected ? Color(.systemBackground) : Color.primary)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(Capsule().fill(isSelected ? Color.primary
                                                                      : Color(.secondarySystemGroupedBackground)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .id(place.id)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
            .onChange(of: selectedRegion) { _, region in
                guard let region else { return }
                withAnimation(Motion.smooth) { proxy.scrollTo(region, anchor: .center) }
            }
        }
    }

    // MARK: - Trips

    private func tripsSection(_ story: CountryStory) -> some View {
        let shown = showAllTrips ? story.visits : Array(story.visits.prefix(Self.tripPreviewCount))
        return VStack(alignment: .leading, spacing: 18) {
            SectionHeader(title: tripsTitle(story.visits.count))
                .padding(.horizontal, 20)
            ForEach(shown) { visit in
                VStack(alignment: .leading, spacing: 9) {
                    NavigationLink { TripDetailView(trip: visit.trip) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(visit.title).font(.headline).lineLimit(1)
                                Text(visitSubtitle(visit.trip))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .padding(.horizontal, 20)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if !visit.photoIDs.isEmpty { PhotoStrip(photoIDs: visit.photoIDs) }
                }
            }
            if story.visits.count > Self.tripPreviewCount {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showAllTrips.toggle() }
                } label: {
                    Text(showAllTrips ? "Show less" : "Show all \(story.visits.count) trips")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func tripsTitle(_ count: Int) -> LocalizedStringKey {
        if isHomeCountry { return "Trips close to home" }
        return count == 1 ? "Your trip" : "Your \(count) trips"
    }

    private func visitSubtitle(_ trip: Trip) -> String {
        let when = "\(trip.dateRangeText) · \(trip.durationText)"
        return trip.isMultiCountry ? "\(when) · \(trip.flagsLine)" : when
    }

    /// For a country with photos but no trip, such as home or a stop along the way.
    private func photosSection(_ story: CountryStory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Photos")
                .padding(.horizontal, 20)
            PhotoStrip(photoIDs: story.photoIDs)
        }
    }

    // MARK: - Loading

    private func loadStory() async {
        let loaded = await appVM.countryStory(for: country, trips: trips)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.35)) {
            story = loaded
            if !loaded.places.contains(where: { $0.id == selectedRegion }) {
                selectedRegion = loaded.places.first?.id
            }
        }
    }

    /// The remembered cover, else that of a trip here, else the first photo. The first time,
    /// Vision then picks the country's best photo, which cross-fades in.
    private func loadCover() async {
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
    CountryDetailView(country: .mock)
        .environment(AppViewModel.preview)
}
