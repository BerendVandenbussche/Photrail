import SwiftUI
import Photos
import CoreLocation

/// Detail for a single trip: a hero photo, key stats, a map of the cities visited
/// (joined in visit order), the itinerary, wonders seen, and the trip's photos.
struct TripDetailView: View {
    /// The trip as it was when the page opened. Read through `trip`, which follows the
    /// latest scan, so a trip in progress grows while it's on screen.
    private let opened: Trip

    init(trip: Trip) { self.opened = trip }

    private var trip: Trip { appVM.latest(opened) }
    /// The most photographed stop, which "This wasn't a trip" turns into a place.
    private var mainPlaceName: String {
        trip.stops.max { $0.photoCount < $1.photoCount }?.name ?? trip.displayName
    }
    private var isLive: Bool { appVM.isLive(trip) }

    @Environment(AppViewModel.self) private var appVM
    @Environment(\.dismiss) private var dismissPage
    @State private var coverImage: UIImage?
    @State private var showNotATrip = false
    @State private var showReport = false
    @State private var showSharePreview = false
    @State private var postcardRequest: AppViewModel.PostcardRequest?
    @State private var note: String = ""
    @State private var showNoteEditor = false
    @State private var selectedWonder: WonderStat?
    @State private var showPaywall = false
    @State private var customName: String?
    @State private var showRenameEditor = false
    @State private var showFlightsEditor = false
    @State private var showTransport = false
    /// Set by the transport sheet's "Add Flights": the flights editor opens once it has closed.
    @State private var flightsAfterTransport = false
    /// How the trip was probably flown, while it has no flights (see `FlightReconstructor`).
    @State private var flightHint: FlightHint?
    /// The best guess even without evidence, offered in the editor's add menu only.
    @State private var routeGuess: [PlannedTrip.Flight]?
    /// The hint's flights, when the editor was opened from it to adjust them before saving.
    @State private var editorStartFlights: [PlannedTrip.Flight]?
    /// The hint's flights one by one on a map.
    @State private var showFlightHintDetail = false
    /// Edit was tapped in the hint's sheet: open the editor once that sheet is gone.
    @State private var editAfterHintDetail = false
    /// Badge on the film button. Re-read when the share sheet closes: sharing may have used
    /// the free film.
    @State private var filmStatus: FreeFilmAllowance.Status = .unlimited
    /// Per-photo heart-rate "vibe", filled by the insights section, used to badge the grid.
    @State private var excitement: [String: ExcitementSample] = [:]
    /// Cached Health insights for this trip — drives the activity "vibe" pill and the
    /// share card's theme so the two always agree.
    @State private var insights: TripInsights?
    /// Vision-picked photo per wonder, so the row shows the monument rather than whatever was
    /// shot last inside its radius. Resolved once per wonder and cached in `WonderCoverStore`.
    @State private var wonderCovers: [String: String] = [:]
    /// How far the page has scrolled, for the hero's parallax and title fade.
    @State private var heroScroll = ScrollOffset()

    /// The trip's "vibe" pill: the workout-derived activity when there's a strong signal,
    /// otherwise the location-inferred type.
    private var tripType: TripType {
        TripShareTheme.decide(trip: trip, insights: insights).tripTypeOverride ?? trip.tripType
    }

    /// The trip with any just-edited custom name applied, so a rename shows immediately
    /// in this view (header, title, share preview) without waiting for the recompute.
    private var displayTrip: Trip {
        var t = trip
        t.customName = customName
        return t
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                header

                tripTypeBadge

                statsSection

                notesSection

                if !trip.stops.isEmpty {
                    // Flights from the plan are drawn too, but the map frames the stops only:
                    // long flight arcs would zoom it out until the itinerary was lost.
                    TripMapView(stops: trip.stops, flights: appVM.flights(for: trip),
                                multiCountry: trip.isMultiCountry)
                        .frame(height: 320)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.horizontal, 20)
                } else if !appVM.flights(for: trip).isEmpty {
                    // No stops to show (a trip entered by hand): the flights are the map.
                    FlightRouteMap(flights: appVM.flights(for: trip))
                        .frame(height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.horizontal, 20)
                } else if trip.coordinate.latitude != 0 || trip.coordinate.longitude != 0 {
                    LocationMiniMap(latitude: trip.coordinate.latitude,
                                    longitude: trip.coordinate.longitude,
                                    glyph: trip.flag, spanMeters: 400_000)
                        .padding(.horizontal, 20)
                }

                flightsRow

                if let suggestion = appVM.placeSuggestion(for: trip) {
                    PlaceSuggestionCard(suggestion: suggestion, onAccept: { dismissPage() })
                        .padding(.horizontal, 20)
                }

                if !trip.stops.isEmpty { stopsSection }

                if !trip.wonders.isEmpty { wondersSection }

                // Health-powered insights come after the trip's own itinerary — the trip
                // itself leads, activity context follows.
                TripInsightsSection(trip: trip, excitement: $excitement)

                PhotoGridSection(photoIDs: trip.photoIDs, limit: 90,
                                 excitementByPhotoID: excitement)
            }
            .padding(.bottom, 8)
        }
        .trackScrollOffset(heroScroll)
        .navigationTitle(displayTrip.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSharePreview = true } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(Text("Share"))
            }
            if !trip.isManual {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showNotATrip = true } label: {
                            Label("This Wasn't a Trip", systemImage: "house.lodge")
                        }
                        Button { showReport = true } label: {
                            Label("Report a Problem", systemImage: "exclamationmark.bubble")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel(Text("More"))
                }
            }
        }
        // Lived, worked or visits family there: the place stops being a trip, so the page
        // has nothing left to show once it's saved.
        .confirmationDialog("What is \(mainPlaceName) to you?",
                            isPresented: $showNotATrip, titleVisibility: .visible) {
            ForEach(HomePlace.Kind.allCases) { kind in
                Button(String(localized: kind.title)) {
                    appVM.markAsPlace(trip, kind: kind)
                    Haptics.success()
                    dismissPage()
                }
            }
        } message: {
            Text("Photos there won't count as a trip. You can change this under Home & Places.")
        }
        .sheet(isPresented: $showReport) { ReportTripProblemView(trip: trip) }
        // Its own sheet: this page is itself a root sheet when opened from a notification.
        .sheet(item: $postcardRequest) { PostcardView(request: $0) }
        .sheet(isPresented: $showSharePreview, onDismiss: refreshFilmStatus) {
            TripSharePreview(trip: displayTrip, cover: coverImage, insights: insights)
        }
        .sheet(isPresented: $showNoteEditor) {
            TripNoteEditor(text: note) { saved in
                note = saved
                TripNoteStore.setNote(saved, for: trip.id)
            }
        }
        .sheet(isPresented: $showRenameEditor) {
            TripNameEditor(name: customName ?? "", defaultName: trip.englishDisplayName) { saved in
                let trimmed = saved.trimmingCharacters(in: .whitespacesAndNewlines)
                customName = trimmed.isEmpty ? nil : trimmed
                appVM.renameTrip(trimmed, tripID: trip.id)
            }
        }
        .sheet(item: $selectedWonder) { WonderDetailView(stat: $0) }
        .sheet(isPresented: $showFlightHintDetail, onDismiss: {
            // One sheet at a time: the editor opens only once the hint's sheet has closed.
            if editAfterHintDetail {
                editAfterHintDetail = false
                showFlightsEditor = true
            }
        }) {
            if let flightHint {
                FlightHintDetailSheet(
                    hint: flightHint,
                    homeChoices: homeAirportChoices,
                    onPickHome: { self.flightHint = flightHint.replacingHomeAirport(with: $0) },
                    onAdd: { addHintFlights(flightHint) },
                    onEdit: {
                        editorStartFlights = flightHint.flights
                        editAfterHintDetail = true
                        showFlightHintDetail = false
                    })
            }
        }
        .sheet(isPresented: $showTransport, onDismiss: {
            if flightsAfterTransport {
                flightsAfterTransport = false
                showFlightsEditor = true
            }
        }) {
            TransportPickerSheet(trip: trip) { flightsAfterTransport = true }
        }
        .sheet(isPresented: $showFlightsEditor, onDismiss: { editorStartFlights = nil }) {
            FlightsEditorSheet(flights: editorStartFlights ?? appVM.flights(for: trip),
                               segments: FlightSuggestions.segments(for: trip),
                               suggestedRoute: routeGuess) { flights in
                appVM.setFlights(flights, for: trip)
                if !flights.isEmpty {
                    Haptics.success()
                    flightHint = nil
                }
            }
        }
        // Again when the flights change: removing them all may bring the hint back.
        .task(id: "\(trip.id)-\(appVM.flights(for: trip).count)") {
            let guess = await appVM.flightGuess(for: trip)
            flightHint = guess.hint
            routeGuess = guess.prefill?.flights
        }
        .sheet(isPresented: $showPaywall) { LifetimePaywallView() }
        .task { await loadCover() }
        // Re-run when the trip gains photos or the app comes back to the foreground: a trip
        // in progress keeps collecting workouts that weren't in Health the last time we read it.
        .task(id: insightsRefreshKey) { await loadInsights() }
        .task { await loadWonderCovers() }
        .onAppear {
            note = TripNoteStore.note(for: trip.id)
            customName = trip.customName
            refreshFilmStatus()
            // "Make a film of my last trip" in What's new lands here with the film open.
            if appVM.openFilmForTripID == trip.id {
                appVM.openFilmForTripID = nil
                showSharePreview = true
            }
        }
        .onChange(of: appVM.hasLifetime) { _, _ in refreshFilmStatus() }
    }

    private func refreshFilmStatus() {
        filmStatus = FreeFilmAllowance.status(tripID: trip.id, hasLifetime: appVM.hasLifetime)
    }

    private var tripTypeBadge: some View {
        HStack(spacing: 6) {
            Text(tripType.emoji)
            Text(tripType.title).font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
        .padding(.horizontal, 20)
    }

    // MARK: - Notes

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Notes").padding(.horizontal, 20)

            Button { showNoteEditor = true } label: {
                if note.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.pencil").foregroundStyle(.tint)
                        Text("Add a note").foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(AppCard.padding)
                    .card()
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        Text(appVM.profileEmoji)
                            .font(.system(size: 24))
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.accentColor.opacity(0.15)))
                        Text(note)
                            .font(.subheadline).foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(AppCard.padding)
                    .card()
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Header (hero cover)

    private static let heroHeight: CGFloat = 280

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack(alignment: .bottomLeading) {
                // Placeholder that stays put while the cover loads, so the photo can
                // simply cross-fade in over it instead of swapping layouts.
                LinearGradient(colors: [Color(red: 0.20, green: 0.18, blue: 0.45),
                                        Color(red: 0.33, green: 0.20, blue: 0.52)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if coverImage == nil {
                    Text(trip.isMultiCountry ? trip.flagsLine : trip.flag)
                        .font(.system(size: trip.isMultiCountry ? 52 : 84))
                        .opacity(0.35)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if let coverImage {
                    Image(uiImage: coverImage)
                        .resizable().scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 280)
                        .clipped()
                        .transition(.opacity)
                }

                LinearGradient(colors: [.clear, .black.opacity(0.7)],
                               startPoint: .center, endPoint: .bottom)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.heroHeight)
            .clipped()
            // Scrolls away slower than the page; stretches into the gap when pulled down.
            .parallaxHero(heroScroll, height: Self.heroHeight)

            VStack(alignment: .leading, spacing: 4) {
                if isLive { LiveTripPill().padding(.bottom, 4) }
                Text(trip.dateRangeText.uppercased())
                    .font(.system(size: 12, weight: .bold)).tracking(1.2)
                    .foregroundStyle(.white.opacity(0.85))
                // Tapping the name renames the trip (with a subtle pencil affordance).
                Button { showRenameEditor = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(trip.isMultiCountry ? "\(trip.flagsLine)  \(displayTrip.displayName)" : "\(trip.flag) \(displayTrip.displayName)")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(2).minimumScaleFactor(0.6)
                            .multilineTextAlignment(.leading)
                        Image(systemName: "pencil")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .buttonStyle(.plain)

                if !trip.photoIDs.isEmpty {
                    HStack(spacing: 8) {
                        Button { showSharePreview = true } label: {
                            TripFilmButton(status: filmStatus)
                        }
                        .buttonStyle(.pressable)

                        // A postcard per day, starting on the last one.
                        Button {
                            postcardRequest = AppViewModel.PostcardRequest(day: trip.endDate, tripID: trip.id)
                        } label: {
                            Label("Postcards", systemImage: "envelope.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .environment(\.colorScheme, .dark)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.pressable)
                    }
                    .padding(.top, 8)
                }
            }
            .padding(20)
            .scrollFade(heroScroll, distance: 220)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.heroHeight)
        // Clipped at the sides and bottom only, so the stretch can spill upward.
        .mask(Rectangle().padding(.top, -1000))
        .animation(.easeInOut(duration: 0.45), value: coverImage != nil)
    }

    // MARK: - Stats

    private var statItems: [(icon: String, value: String, label: String)] {
        var items: [(String, String, String)] = []
        if trip.routeDistanceKm >= 1 {
            items.append(("arrow.triangle.swap", "\(Int(trip.routeDistanceKm).formatted()) km", "Traveled"))
        }
        items.append(("calendar", trip.durationText, "Duration"))
        if trip.isMultiCountry {
            items.append(("globe.europe.africa", "\(trip.countries.count)", "Countries"))
        }
        items.append(("building.2", "\(trip.cities.count)", trip.cities.count == 1 ? "City" : "Cities"))
        items.append(("photo.stack", "\(trip.photoCount)", "Photos"))
        if let peak = trip.highestAltitudeText, (trip.highestAltitude ?? 0) >= 1000 {
            items.append(("mountain.2", peak, "Highest"))
        }
        return items
    }

    private var statsSection: some View {
        FlowLayout(spacing: 10, rowSpacing: 10) {
            ForEach(statItems, id: \.label) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.value).font(.subheadline.weight(.bold))
                        Text(LocalizedStringKey(item.label)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .card(cornerRadius: AppCard.chipRadius)
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Itinerary

    /// Flights are drawn on the itinerary map above; this row adds or edits them. Without
    /// flights, a guess from the photos at airports takes its place when there is one.
    @ViewBuilder
    private var flightsRow: some View {
        // Flights found in the photos are offered first, unless the user said the trip
        // went another way.
        if let flightHint, appVM.flights(for: trip).isEmpty, appVM.wantsFlightHint(for: trip) {
            FlightHintCard(
                hint: flightHint,
                homeChoices: homeAirportChoices,
                onPickHome: { self.flightHint = flightHint.replacingHomeAirport(with: $0) },
                onShowDetails: { showFlightHintDetail = true },
                onAdd: { addHintFlights(flightHint) },
                onEdit: {
                    editorStartFlights = flightHint.flights
                    showFlightsEditor = true
                },
                onDismiss: {
                    appVM.dismissFlightHint(for: trip)
                    Haptics.soft()
                    withAnimation(Motion.smooth) { self.flightHint = nil }
                })
            .padding(.horizontal, 20)
        } else {
            transportRow
        }
    }

    /// Airports near home to pick from when the hint's home airport is only a guess.
    private var homeAirportChoices: [AirportDirectory.Airport] {
        appVM.homeCoordinate.map {
            HomeAirports.candidates(home: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude),
                                    homeCountryCode: appVM.homeCountryCode)
        } ?? []
    }

    private func addHintFlights(_ hint: FlightHint) {
        appVM.setFlights(hint.flights, for: trip)
        Haptics.success()
        withAnimation(Motion.smooth) { flightHint = nil }
    }

    /// How the trip was travelled, and its flights when it has any.
    private var transportRow: some View {
        let flights = appVM.flights(for: trip)
        let modes = appVM.transport(for: trip)
        return Button { showTransport = true } label: {
            HStack(spacing: 12) {
                Image(systemName: modes.first?.symbol ?? "car.fill")
                    .foregroundStyle(.tint)
                    .frame(width: 24)
                if modes.isEmpty {
                    Text("How did you travel?").foregroundStyle(.primary)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        if modes == [.plane] && !flights.isEmpty {
                            Text("\(flights.count) flights").foregroundStyle(.primary)
                        } else {
                            Text(TripTransport.listText(modes)).foregroundStyle(.primary)
                        }
                        if !flights.isEmpty {
                            Text(verbatim: AppViewModel.routeCodes(flights).joined(separator: " → "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer()
                Image(systemName: modes.isEmpty ? "plus.circle.fill" : "chevron.right")
                    .font(modes.isEmpty ? .body : .caption)
                    .foregroundStyle(modes.isEmpty ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .padding(AppCard.padding)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }

    private var stopsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Itinerary")
                .padding(.horizontal, 20)

            ForEach(Array(trip.stops.enumerated()), id: \.element.id) { index, stop in
                if stop.photoIDs.isEmpty {
                    stopRow(index: index, stop: stop)
                        .padding(.horizontal, 20)
                } else {
                    NavigationLink {
                        StopPhotosView(stop: stop)
                    } label: {
                        stopRow(index: index, stop: stop, showsChevron: true)
                            .padding(.horizontal, 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if stop.id != trip.stops.last?.id {
                    Divider().padding(.leading, 64)
                }
            }
        }
    }

    @ViewBuilder
    private func stopRow(index: Int, stop: Trip.TripStop, showsChevron: Bool = false) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.15)).frame(width: 30, height: 30)
                Text("\(index + 1)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.isMultiCountry ? "\(stop.flag) \(stop.name)" : stop.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(dateLabel(stop.firstVisit))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(stop.photoCount)")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Image(systemName: "photo.stack").font(.caption).foregroundStyle(.tertiary)
            if showsChevron {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Wonders

    /// The full wonder stat (for the detail page) matching a trip's lightweight hit.
    private func wonderStat(for id: String) -> WonderStat? {
        appVM.stats.wonders.first { $0.wonder.id == id }
    }

    private var wondersSectionTitle: LocalizedStringKey {
        let hasWonder = trip.wonders.contains { $0.isOfficial }
        let hasLandmark = trip.wonders.contains { !$0.isOfficial }
        if hasWonder && hasLandmark { return "Wonders & Landmarks Seen" }
        if hasWonder {
            let count = trip.wonders.filter(\.isOfficial).count
            return count == 1 ? "Wonder Seen" : "Wonders Seen"
        }
        let count = trip.wonders.filter { !$0.isOfficial }.count
        return count == 1 ? "Landmark Seen" : "Landmarks Seen"
    }

    private var wondersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: wondersSectionTitle)
                .padding(.horizontal, 20)

            ForEach(trip.wonders) { wonder in
                Button {
                    if appVM.hasLifetime { selectedWonder = wonderStat(for: wonder.id) }
                    else { showPaywall = true }
                } label: {
                    HStack(spacing: 14) {
                        if let id = wonderCovers[wonder.id] ?? wonder.photoID {
                            PhotoThumbnail(assetID: id, size: 48, cornerRadius: 10)
                        } else {
                            Text(wonder.emoji)
                                .font(.system(size: 30))
                                .frame(width: 48, height: 48)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(wonder.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(wonder.isOfficial ? "New 7 Wonder" : "Landmark")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: appVM.hasLifetime ? "chevron.right" : "lock.fill")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(appVM.hasLifetime && wonderStat(for: wonder.id) == nil)
                if wonder.id != trip.wonders.last?.id {
                    Divider().padding(.leading, 76)
                }
            }
        }
    }

    // MARK: - Cover + Share

    private func loadCover() async {
        // Reuse the remembered cover if we've curated this trip before — instant, no Vision pass.
        let id: String?
        if let cached = TripCoverStore.coverID(for: trip.id) {
            id = cached
        } else {
            let best = await PhotoCurator().bestPhotos(candidateIDs: trip.photoIDs, category: nil, limit: 1)
            id = best.first ?? trip.photoIDs.first
            if let chosen = id { TripCoverStore.setCoverID(chosen, for: trip.id) }
        }
        guard let id else { return }
        coverImage = await loadImage(id: id, target: CGSize(width: 1080, height: 1080))
    }

    /// Picks a real photo of each wonder on this trip. Runs one wonder at a time rather than in
    /// a group: the rows fill in as they resolve, and a trip with several wonders doesn't put
    /// several Vision passes on the device at once while the rest of the view is still loading.
    private func loadWonderCovers() async {
        for wonder in trip.wonders {
            let candidates = wonder.photoIDs.isEmpty
                ? [wonder.photoID].compactMap { $0 }
                : wonder.photoIDs
            if let id = await WonderCover.resolve(wonderID: wonder.id, candidates: candidates) {
                wonderCovers[wonder.id] = id
            }
        }
    }

    private var insightsRefreshKey: String {
        "\(AppViewModel.insightsSignature(for: trip))-\(appVM.foregroundRevision)"
    }

    /// Resolve the activity vibe/theme source: cached insights first, then a compute when
    /// enabled (which hands the cache straight back unless it may be out of date).
    private func loadInsights() async {
        if let cached = appVM.cachedInsights(for: trip) { insights = cached }
        guard appVM.insightsEnabled else { return }
        insights = await appVM.computeInsights(for: trip)
    }

    private func loadImage(id: String, target: CGSize) async -> UIImage? {
        await withCheckedContinuation { continuation in
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
            else { continuation.resume(returning: nil); return }
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            options.resizeMode = .exact
            var resumed = false
            PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFill, options: options
            ) { img, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !degraded, !resumed else { return }
                resumed = true
                continuation.resume(returning: img)
            }
        }
    }

    private func dateLabel(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MMM d, yyyy"
        return fmt.string(from: date)
    }
}

// MARK: - Stop photos

/// The photos taken at one itinerary stop, reusing the shared photo grid.
private struct StopPhotosView: View {
    let stop: Trip.TripStop

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                PhotoGridSection(title: "Photos", photoIDs: stop.photoIDs, limit: 300)
            }
            .padding(.bottom, 8)
        }
        .navigationTitle(stop.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Share preview

/// Shows a live preview of the trip film before sharing it — and the still card as the
/// alternative, which is literally the film's last frame.
private struct TripSharePreview: View {
    let trip: Trip
    let cover: UIImage?
    /// Cached Health insights, if any — lets the card pick an activity theme (ski, hike…).
    let insights: TripInsights?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppViewModel.self) private var appVM
    /// Resolved insights: the cached value, refined once computed on appear.
    @State private var resolved: TripInsights?

    @State private var assets = TripFilmAssets.empty
    @State private var filmLoaded = false
    @State private var loopStart = Date()
    @State private var exporting = false
    @State private var exportProgress: Double = 0
    @State private var videoError: String?
    @State private var showPaywall = false
    /// Bumped when the free film is claimed, so the button and caption re-read it.
    @State private var filmClaimRevision = 0

    /// The shot list, which depends on what actually loaded — a trip whose maps all timed out
    /// still has a film, it just falls back to the vector treatment.
    private var film: TripFilm? {
        guard filmLoaded else { return nil }
        return TripFilm(trip: trip, assets: assets)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                canvas
                actions
            }
            .navigationTitle("Share Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }.disabled(exporting)
                }
            }
            .task { await prepare() }
            .overlay { if exporting { exportOverlay } }
            .interactiveDismissDisabled(exporting)
            .alert("Couldn't create the video", isPresented: videoErrorBinding) {
                Button("OK", role: .cancel) { videoError = nil }
            } message: {
                Text(videoError ?? "")
            }
            .sheet(isPresented: $showPaywall) { LifetimePaywallView() }
        }
    }

    /// The preview plays the very film it exports — `TripFilmView` is a pure function of
    /// progress, so what loops here and what lands in the `.mp4` are identical by construction.
    /// Until the photos and maps arrive it shows the still card, which is the same size and the
    /// same last frame, so nothing jumps when the film takes over.
    private var canvas: some View {
        SharePreviewCanvas(size: TripShareCardView.canvasSize) {
            ZStack {
                if let film {
                    TimelineView(.animation) { timeline in
                        TripFilmView(trip: trip, assets: assets, insights: resolved,
                                     film: film, progress: loopProgress(at: timeline.date, film: film))
                    }
                } else {
                    TripShareCardView(trip: trip, cover: cover, insights: resolved)
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("Preparing film…")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 26)
                    }
                }
            }
        }
        .onAppear { loopStart = Date() }
    }

    /// Restarts from the top after a beat on the end card, so the last numbers are readable
    /// before it loops.
    private func loopProgress(at date: Date, film: TripFilm) -> Double {
        let cycle = film.duration + 1.0
        let elapsed = date.timeIntervalSince(loopStart).truncatingRemainder(dividingBy: cycle)
        return min(elapsed / film.duration, 1)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    guard canExportFilm else { showPaywall = true; return }
                    Task { await exportFilm() }
                } label: {
                    Label("Share film", systemImage: canExportFilm ? "square.and.arrow.up" : "lock.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity).padding(.vertical, 15)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(.white)
                }
                // Only gated on the film being ready for people who can actually export it —
                // otherwise the button that opens the paywall would sit disabled behind a spinner.
                .disabled(exporting || (canExportFilm && film == nil))

                // The still card: secondary, so it sits beside the film rather than under it.
                Button { share() } label: {
                    Image(systemName: "photo")
                        .font(.headline)
                        .frame(width: 54, height: 54)
                        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(.tint)
                }
                .disabled(exporting)
                .accessibilityLabel(Text("Share image"))
            }

            if let caption = filmCaption {
                Text(caption)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    /// Lifetime, or the free film is still unused, or it went to this trip.
    private var canExportFilm: Bool {
        _ = filmClaimRevision
        return FreeFilmAllowance.canExport(tripID: trip.id, hasLifetime: appVM.hasLifetime)
    }

    /// For free users: what the film button will cost them.
    private var filmCaption: LocalizedStringKey? {
        _ = filmClaimRevision
        switch FreeFilmAllowance.status(tripID: trip.id, hasLifetime: appVM.hasLifetime) {
        case .unlimited:      return nil
        case .freeLeft:       return "Your first film is free"
        case .thisTripIsFree: return "Your free film"
        case .locked:         return "Unlimited films with Lifetime"
        }
    }

    // MARK: - Loading and export

    private func prepare() async {
        resolved = insights
        // Fill the theme in even if the (lazy) insights section hasn't loaded yet.
        if resolved == nil, appVM.insightsEnabled {
            resolved = await appVM.computeInsights(for: trip)
        }
        guard !filmLoaded else { return }
        assets = await TripFilmAssets.load(for: trip, insights: resolved)
        loopStart = Date()
        filmLoaded = true
    }

    private func exportFilm() async {
        guard let film else { return }
        exporting = true
        exportProgress = 0
        defer { exporting = false }

        do {
            let url = try ShareVideoFile.makeURL(named: "Photrail — \(trip.englishDisplayName)")
            let output = try await ShareVideoRenderer.export(
                config: ShareVideoRenderer.Config(duration: film.duration),
                outputURL: url,
                onProgress: { exportProgress = $0 }
            ) { progress in
                TripFilmView(trip: trip, assets: assets, insights: resolved,
                             film: film, progress: progress)
            }
            // Rendered: this trip now has the free film (no-op for Lifetime or a re-share).
            if !appVM.hasLifetime {
                FreeFilmAllowance.claim(tripID: trip.id)
                filmClaimRevision += 1
            }
            // Cleaned up only once the sheet is done: Instagram and TikTok read the file
            // lazily, and deleting it earlier ships them a 0-byte video.
            SharePresenter.present([output]) {
                ShareVideoFile.remove(output)
            }
        } catch is CancellationError {
            // Nothing to report — the user backed out.
        } catch {
            videoError = error.localizedDescription
        }
    }

    private var exportOverlay: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView(value: exportProgress)
                    .progressViewStyle(.linear)
                    .frame(width: 180)
                Text("Creating video…")
                    .font(.subheadline.weight(.semibold))
                // The film takes long enough that a bar alone reads as a hang.
                Text(exportProgress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private var videoErrorBinding: Binding<Bool> {
        Binding(get: { videoError != nil }, set: { if !$0 { videoError = nil } })
    }

    private func share() {
        if let image = ShareCardRenderer.render(
            TripShareCardView(trip: trip, cover: cover, insights: resolved),
            baseSize: TripShareCardView.canvasSize,
            opaque: true
        ) {
            SharePresenter.present([image])
        }
    }
}

// MARK: - Name editor

private struct TripNameEditor: View {
    @State var name: String
    /// The auto-generated name (country list), shown as the placeholder + reset target.
    let defaultName: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(defaultName, text: $name)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { onSave(name); dismiss() }
                } footer: {
                    Text("Give this trip your own name, like \u{201C}Summer in Italy\u{201D}. Leave it empty to use the default (\(defaultName)).")
                }

                if !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        Button(role: .destructive) {
                            name = ""
                            onSave("")
                            dismiss()
                        } label: {
                            Label("Reset to default name", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
            }
            .navigationTitle("Trip Name")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { onSave(name); dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Note editor

private struct TripNoteEditor: View {
    @State var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .padding(12)
                if text.isEmpty {
                    Text("Write a note about this trip…")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 17).padding(.vertical, 20)
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { onSave(text); dismiss() } }
            }
        }
    }
}
