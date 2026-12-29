import SwiftUI

/// The lists the Places tab can show. Top-level (and stored on `AppViewModel`) so that
/// "See all" buttons elsewhere can open Places on the matching list.
enum PlacesSegment: String, CaseIterable, Identifiable, Sendable {
    case trips = "Trips"
    case continents = "Continents"
    case countries = "Countries"
    case wonders = "Wonders"
    var id: String { rawValue }
}

/// The Places tab — a browsable catalog of everywhere you've been:
/// countries, trips, continents and wonders, plus an activity overview.
struct PlacesView: View {
    @Environment(AppViewModel.self) private var appVM

    @State private var selectedCountry: CountryStat?
    @State private var selectedContinent: ContinentStat?
    @State private var selectedWonder: WonderStat?
    @State private var showTripEditor = false
    @State private var showLocationGuide = false
    @State private var editingTrip: ManualTrip?
    /// The photo that shows each seen wonder best, by wonder.
    @State private var wonderCovers: [String: String] = [:]
    @State private var scrollOffset = ScrollOffset()
    /// The scroll view's identity. A new one starts at the top.
    @State private var scrollViewID = 0
    /// Trip rows and country cards zoom open into their page. Ids can't clash: trips are
    /// `trip-…`/`manual:…`, countries two-letter codes.
    @Namespace private var tripZoom

    private var stats: TravelStats { appVM.stats }
    private var segment: PlacesSegment { appVM.placesSegment }

    var body: some View {
        NavigationStack {
            Group {
                if stats.totalGeotaggedPhotos == 0 && appVM.manualTrips.isEmpty && appVM.plannedTrips.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing here yet", systemImage: "globe.europe.africa")
                    } description: {
                        // Once the scan is done and the library isn't empty, "as your photos
                        // are scanned" is a promise that will never be kept — the photos were
                        // scanned and carried no coordinates. Say that instead.
                        if appVM.libraryImageCount > 0 && !appVM.scanProgress.isActive {
                            Text("None of your photos carry a location, so there are no places to show. You can still add a trip you took by hand.")
                        } else {
                            Text("Your places will appear as your photos are scanned — or add a trip you took by hand.")
                        }
                    } actions: {
                        Button("Add a trip") { addTrip() }
                        if appVM.libraryImageCount > 0 && !appVM.scanProgress.isActive {
                            Button("Why is this empty?") { showLocationGuide = true }
                                .buttonStyle(.borderless)
                        }
                    }
                } else {
                    content
                }
            }
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { appVM.planTrip() } label: {
                            Label("Plan a trip", systemImage: "calendar.badge.plus")
                        }
                        Button { addTrip() } label: {
                            Label("Add a past trip", systemImage: "hand.draw")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("Add a trip"))
                }
            }
            .sheet(isPresented: $showTripEditor) {
                ManualTripEditorView(existing: editingTrip)
            }
            .sheet(isPresented: $showLocationGuide) { LocationDataGuideView() }
            .sheet(item: $selectedCountry) { country in
                CountryDetailView(country: country,
                                  trips: stats.trips.filter { $0.countryCodes.contains(country.id) },
                                  wonders: stats.wonders)
                    .zoomTransition(sourceID: country.id, in: tripZoom)
            }
            .sheet(item: $selectedContinent) { ContinentDetailView(stat: $0) }
            .sheet(item: $selectedWonder) { WonderDetailView(stat: $0) }
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                WorldExploredHero(percentage: stats.worldPercentage,
                                  countryCount: stats.countryCount)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 20)

                Section {
                    // One view, however many parts a list has.
                    VStack(alignment: .leading, spacing: 24) { segmentBody }
                        .id(segment)
                        .padding(.vertical, 20)
                } header: {
                    @Bindable var appVM = appVM
                    Picker("", selection: $appVM.placesSegment) {
                        ForEach(PlacesSegment.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.bar)
                }

                if !stats.timelineEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Activity")
                            .padding(.horizontal, 20)
                        TimelineSection(entries: stats.timelineEntries)
                            .padding(.horizontal, 20)
                    }
                    .padding(.top, 4)
                }

                Spacer(minLength: 50)
            }
        }
        .trackScrollOffset(scrollOffset)
        .id(scrollViewID)
        // The lists differ a lot in length, and a scroll view keeps its position when its content
        // gets shorter, which left a short list out of sight above an empty screen. So once
        // scrolled, another list gets a new scroll view. `scrollTo` wasn't reliable here: the
        // stack is lazy, so what it should scroll to may not be loaded.
        .onChange(of: segment) {
            guard scrollOffset.y > 0 else { return }
            scrollOffset.y = 0
            scrollViewID += 1
        }
        .sensoryFeedback(.selection, trigger: segment)
        .pageBackground()
    }

    @ViewBuilder
    private var segmentBody: some View {
        switch segment {
        case .countries:  countriesList
        case .trips:      tripsList
        case .continents: continentsList
        case .wonders:
            if appVM.hasLifetime {
                wondersList
            } else {
                LockedFeaturePrompt(icon: "star.circle.fill",
                                    title: "World Wonders",
                                    message: "Track the New 7 Wonders and famous landmarks with Lifetime.")
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            }
        }
    }

    // MARK: - Countries

    private var countriesList: some View {
        let countries = stats.countries.sorted { $0.photoCount > $1.photoCount }
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(countries) { country in
                let manual = appVM.isManualCountry(country.id)
                Button { selectedCountry = country } label: {
                    PhotoGridCard(title: country.localizedName, emoji: country.flag,
                                  photoID: CountryCoverStore.knownID(for: country, trips: trips(in: [country.id])),
                                  detail: manual ? String(localized: "Added manually")
                                      : "\(L.photos(country.photoCount)) · \(L.trips(country.tripCount))",
                                  progress: manual ? nil : appVM.coverage(for: country))
                        .zoomSource(id: country.id, in: tripZoom)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, 20)
    }

    private func trips(in codes: Set<String>) -> [Trip] {
        stats.trips.filter { !codes.isDisjoint(with: $0.countryCodes) }
    }

    // MARK: - Manual trip helpers

    private func addTrip() {
        editingTrip = nil
        showTripEditor = true
    }

    private func editTrip(_ trip: Trip) {
        editingTrip = appVM.manualTrip(for: trip)
        showTripEditor = true
    }

    // MARK: - Trips (grouped by year, newest first)

    private var tripsByYear: [(year: Int, trips: [Trip])] {
        let grouped = Dictionary(grouping: stats.trips) {
            Calendar.current.component(.year, from: $0.startDate)
        }
        return grouped.keys.sorted(by: >).map { year in
            (year, grouped[year]!.sorted { $0.startDate > $1.startDate })
        }
    }

    @ViewBuilder
    private var tripsList: some View {
        let upcoming = appVM.upcomingTrips
        if !upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Upcoming").padding(.horizontal, 20)
                VStack(spacing: 0) {
                    ForEach(upcoming) { plan in
                        NavigationLink { PlannedTripDetailView(planID: plan.id) } label: { PlannedTripRow(plan: plan) }
                            .buttonStyle(.pressable)
                            .contextMenu {
                                Button(role: .destructive) { appVM.removePlannedTrip(id: plan.id) } label: {
                                    Label("Delete plan", systemImage: "trash")
                                }
                            }
                        if plan.id != upcoming.last?.id { TripListRow.divider }
                    }
                }
                .card()
                .padding(.horizontal, 20)
            }
        }
        if tripsByYear.isEmpty {
            ContentUnavailableView("No trips yet", systemImage: "suitcase")
                .padding(.vertical, 8)
        } else {
            LazyVStack(alignment: .leading, spacing: 24) {
                ForEach(tripsByYear, id: \.year) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: String(group.year))
                            .font(.title3.weight(.bold))
                            .padding(.horizontal, 20)
                        VStack(spacing: 0) {
                            ForEach(group.trips) { trip in
                                tripLink(trip)
                                if trip.id != group.trips.last?.id { TripListRow.divider }
                            }
                        }
                        .card()
                        .padding(.horizontal, 20)
                    }
                }
            }
        }
    }

    private func tripLink(_ trip: Trip) -> some View {
        NavigationLink {
            TripDetailView(trip: trip).zoomTransition(sourceID: trip.id, in: tripZoom)
        } label: {
            TripListRow(trip: trip).zoomSource(id: trip.id, in: tripZoom)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            if trip.isManual {
                Button { editTrip(trip) } label: {
                    Label("Edit trip", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    if let id = trip.manualTripID { appVM.removeManualTrip(id: id) }
                } label: {
                    Label("Delete trip", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Continents

    private var continentsList: some View {
        let items = stats.continents.sorted { $0.photoCount > $1.photoCount }
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(items) { stat in
                let total = ContinentMapper.totalCountries(in: stat.continent)
                Button { selectedContinent = stat } label: {
                    PhotoGridCard(title: stat.continent.displayName, emoji: stat.continent.emoji,
                                  photoID: continentPhotoID(stat),
                                  detail: String(localized: "\(stat.countryCount) of \(total) countries"),
                                  progress: total > 0 ? Double(stat.countryCount) / Double(total) : 0,
                                  isDimmed: !stat.visited)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, 20)
    }

    /// The photo at the top of the continent's page.
    private func continentPhotoID(_ stat: ContinentStat) -> String? {
        CountryCoverStore.leading(of: stat.countries, home: appVM.homeCountryCode).flatMap {
            CountryCoverStore.knownID(for: $0, trips: trips(in: Set(stat.countries.map(\.id))))
        }
    }

    // MARK: - Wonders (seen first)

    /// Seen-first ordering within a category.
    private func sortedWonders(_ category: WonderCategory) -> [WonderStat] {
        stats.wonders
            .filter { $0.wonder.category == category }
            .sorted { ($0.seen ? 0 : 1, $0.wonder.name) < ($1.seen ? 0 : 1, $1.wonder.name) }
    }

    private var wondersList: some View {
        let sevenWonders = sortedWonders(.sevenWonders)
        let landmarks = sortedWonders(.landmark)
        let sevenSeen = sevenWonders.filter(\.seen).count
        let sevenTotal = sevenWonders.count
        return VStack(spacing: 24) {
            WonderHunterHero(seen: sevenSeen, total: sevenTotal,
                             percentage: sevenTotal == 0 ? 0 : Int((Double(sevenSeen) / Double(sevenTotal) * 100).rounded()))

            wonderGrid(title: "World Wonders", items: sevenWonders)
            wonderGrid(title: "Landmarks", items: landmarks)
        }
        .padding(.horizontal, 20)
        .task(id: stats.wonders.filter(\.seen).map(\.id)) {
            // One wonder at a time, so several don't have Vision look at photos at once.
            for stat in sevenWonders + landmarks where stat.seen && !Task.isCancelled {
                if let id = await WonderCover.resolve(wonderID: stat.wonder.id, candidates: stat.photoIDs) {
                    wonderCovers[stat.id] = id
                }
            }
        }
    }

    /// The seen ones as picture cards, the others by name.
    @ViewBuilder
    private func wonderGrid(title: LocalizedStringKey, items: [WonderStat]) -> some View {
        let seen = items.filter(\.seen)
        let unseen = items.filter { !$0.seen }
        if !items.isEmpty {
            let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: title)
                if !seen.isEmpty {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(seen) { stat in
                            Button { selectedWonder = stat } label: {
                                WonderPhotoCard(name: stat.wonder.name, emoji: stat.wonder.emoji,
                                                photoID: wonderCovers[stat.id], detail: seenText(stat),
                                                isLocked: false, width: nil)
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                }
                if !unseen.isEmpty {
                    Text("Still to see")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    FlowLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(unseen) { stat in
                            Text(verbatim: stat.wonder.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(AppCard.fill, in: Capsule())
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func seenText(_ stat: WonderStat) -> String {
        guard let date = stat.firstSeen ?? stat.lastSeen else { return String(localized: "Seen") }
        let year = String(Calendar.current.component(.year, from: date))
        return String(localized: "Seen in \(year)")
    }
}

// MARK: - Hero

/// The dark gradient hero at the top of Places: "X% of the world explored".
private struct WorldExploredHero: View {
    let percentage: Double
    let countryCount: Int

    private var fraction: CGFloat {
        CGFloat(min(1, max(0, Double(countryCount) / Double(CountryStat.totalCountriesInWorld))))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    RevealedProgress(value: percentage) { shown in
                        Text(String(format: "%.1f", shown))
                            .contentTransition(.numericText(value: shown))
                    }
                        .font(.system(size: 44, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("%")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                Text("of the world explored")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }

            RevealedProgress(value: Double(fraction)) { shown in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(
                            LinearGradient(colors: [Color(red: 0.55, green: 0.45, blue: 1.0),
                                                    Color(red: 0.4, green: 0.3, blue: 0.95)],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                        .frame(width: max(8, geo.size.width * shown))
                    }
                }
            }
            .frame(height: 8)

            Text("\(countryCount) of \(CountryStat.totalCountriesInWorld) countries")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(20)
        .background(
            LinearGradient(colors: [Color(red: 0.16, green: 0.13, blue: 0.34),
                                    Color(red: 0.35, green: 0.24, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous)
        )
    }
}

/// The wonders progress hero: a circular ring, a rank title and overall percentage.
private struct WonderHunterHero: View {
    let seen: Int
    let total: Int
    let percentage: Int

    private var fraction: CGFloat { total > 0 ? CGFloat(min(1, Double(seen) / Double(total))) : 0 }

    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 6)
                RevealedProgress(value: Double(fraction)) { shown in
                    Circle()
                        .trim(from: 0, to: shown)
                        .stroke(
                            LinearGradient(colors: [Color(red: 0.6, green: 0.5, blue: 1.0),
                                                    Color(red: 0.75, green: 0.7, blue: 1.0)],
                                           startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) {
                    Text("\(seen)")
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("of \(total)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: 80, height: 80)

            VStack(alignment: .leading, spacing: 3) {
                Text("New 7 Wonders + more")
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.7))
                Text(rank)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("\(percentage)% of the world's icons visited")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(
            LinearGradient(colors: [Color(red: 0.16, green: 0.13, blue: 0.34),
                                    Color(red: 0.35, green: 0.24, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous)
        )
    }

    /// A playful rank based on how many icons you've visited.
    private var rank: LocalizedStringKey {
        switch percentage {
        case 0:       return "Just Getting Started"
        case 1..<25:  return "Wanderer"
        case 25..<50: return "Wonder Hunter"
        case 50..<75: return "Globe Collector"
        case 75..<100: return "Wonder Master"
        default:      return "Legend"
        }
    }
}

#Preview {
    PlacesView().environment(AppViewModel.preview)
}
