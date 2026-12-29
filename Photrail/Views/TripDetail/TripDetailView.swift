import SwiftUI
import Photos
import CoreLocation

/// A trip as something to look back on: a big cover saying when it was, your note, the route on
/// a map with how you travelled, the photos per place or per day, the wonders, and how active
/// you were. The map and the photo rows share their numbers, so together they're the itinerary.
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
    @State private var coverID: String?
    /// The photos per place or per day.
    @State private var story: TripStory?
    @State private var showAllChapters = false
    @State private var showManualEditor = false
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
    /// Cached Health insights for this trip, for the share card's theme.
    @State private var insights: TripInsights?
    /// Vision-picked photo per wonder, so the row shows the monument rather than whatever was
    /// shot last inside its radius. Resolved once per wonder and cached in `WonderCoverStore`.
    @State private var wonderCovers: [String: String] = [:]
    /// How far the page has scrolled, for the hero's parallax and title fade.
    @State private var heroScroll = ScrollOffset()

    /// The trip with any just-edited custom name applied, so a rename shows immediately
    /// in this view (header, title, share preview) without waiting for the recompute.
    private var displayTrip: Trip {
        var t = trip
        t.customName = customName
        return t
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                hero

                if !note.isEmpty { noteQuote }

                whereSection

                if let suggestion = appVM.placeSuggestion(for: trip) {
                    PlaceSuggestionCard(suggestion: suggestion, onAccept: { dismissPage() })
                        .padding(.horizontal, 20)
                }

                if let story, !story.chapters.isEmpty { chaptersSection(story) }

                if !trip.photoIDs.isEmpty { allPhotosButton }

                if !trip.wonders.isEmpty { wondersSection }

                TripInsightsSection(trip: trip, excitement: $excitement)

                if note.isEmpty { addNoteButton }
            }
            .padding(.bottom, 30)
        }
        .trackScrollOffset(heroScroll)
        .ignoresSafeArea(edges: .top)
        .background(Color(.systemGroupedBackground))
        // For the back button of pages opened from here; the cover already shows the name.
        .navigationTitle(displayTrip.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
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
            TransportPickerSheet(chosen: appVM.chosenTransport(for: trip),
                                 flightCount: appVM.flights(for: trip).count,
                                 onSelect: { appVM.setTransport($0, for: trip) },
                                 onEditFlights: { flightsAfterTransport = true })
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
        .sheet(isPresented: $showManualEditor, onDismiss: {
            // Deleted in the editor: there is nothing left to show.
            if appVM.manualTrip(for: trip) == nil { dismissPage() }
        }) {
            ManualTripEditorView(existing: appVM.manualTrip(for: trip))
        }
        // The editor can change the name too.
        .onChange(of: trip.customName) { _, name in customName = name }
        .task(id: storyKey) { await loadStory() }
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

    // MARK: - Hero

    private var hero: some View {
        StoryHero(cover: coverImage, coverID: coverID, height: trip.photoIDs.isEmpty ? 300 : 440,
                  placeholder: trip.flagsLine, scroll: heroScroll) {
            if isLive {
                LiveTripPill(day: daysSoFar)
            } else {
                StoryPill(text: trip.isManual ? String(localized: "Added by you") : StoryPill.ago(trip.endDate))
            }

            // Tapping the name renames the trip (with a subtle pencil affordance).
            Button { showRenameEditor = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(displayTrip.displayName)
                        .font(.system(size: 36, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.55)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
                    Image(systemName: "pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Rename trip"))

            Text(verbatim: "\(trip.flagsLine)  \(whenText)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)

            // Next to each other, or below each other when the texts are too long for that.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { heroButtons }
                VStack(alignment: .leading, spacing: 8) { heroButtons }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var heroButtons: some View {
        if trip.photoIDs.isEmpty {
            if appVM.manualTrip(for: trip) != nil {
                Button { showManualEditor = true } label: {
                    heroLabel(Text("Edit trip"), symbol: "pencil", prominent: true)
                }
                .buttonStyle(.pressable)
            }
        } else {
            // While you're still there, today's postcard comes first; the film is under Share.
            if !isLive {
                Button { showSharePreview = true } label: { TripFilmButton(status: filmStatus) }
                    .buttonStyle(.pressable)
            }
            // A postcard per day, starting on the last one.
            Button {
                postcardRequest = AppViewModel.PostcardRequest(day: trip.endDate, tripID: trip.id)
            } label: {
                heroLabel(isLive && Calendar.current.isDateInToday(trip.endDate) ? Text("Today's postcard")
                                                                                 : Text("Postcards"),
                          symbol: "envelope.fill", prominent: isLive)
            }
            .buttonStyle(.pressable)
        }
    }

    private func heroLabel(_ text: Text, symbol: String, prominent: Bool) -> some View {
        Label { text } icon: { Image(systemName: symbol) }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(prominent ? .black : .white)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background {
                if prominent {
                    Capsule().fill(.white)
                } else {
                    Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                }
            }
            .contentShape(Capsule())
    }

    /// Which day of the trip it is today.
    private var daysSoFar: Int {
        let calendar = Calendar.current
        return (calendar.dateComponents([.day], from: calendar.startOfDay(for: trip.startDate),
                                        to: calendar.startOfDay(for: Date())).day ?? 0) + 1
    }

    /// "Jun 12 – Jun 20, 2026 · 9 days", or since when for a trip in progress.
    private var whenText: String {
        if isLive {
            let start = trip.startDate.formatted(.dateTime.day().month(.wide))
            return String(localized: "Since \(start) · \(L.days(daysSoFar)) so far")
        }
        return "\(trip.dateRangeText) · \(trip.durationText)"
    }

    // MARK: - Note

    private var noteQuote: some View {
        Button { showNoteEditor = true } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: "“\(note)”")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Text("Your note")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .accessibilityHint(Text("Edit note"))
    }

    private var addNoteButton: some View {
        Button { showNoteEditor = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.and.pencil").foregroundStyle(.tint)
                Text("Add a note").font(.headline)
                Spacer(minLength: 0)
            }
            .padding(AppCard.padding)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }

    // MARK: - Where you went

    /// The route with how it was travelled below it. Flights found in the photos are offered
    /// first, unless the user said the trip went another way.
    private var whereSection: some View {
        let flights = appVM.flights(for: trip)
        let hint = flights.isEmpty && appVM.wantsFlightHint(for: trip) ? flightHint : nil
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: "Where you went")
                if !whereText.isEmpty {
                    Text(whereText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 0) {
                routeMap(flights)
                if hint == nil {
                    TransportRow(modes: appVM.transport(for: trip), flights: flights) {
                        showTransport = true
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            if let hint { hintCard(hint) }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private func routeMap(_ flights: [PlannedTrip.Flight]) -> some View {
        if !trip.stops.isEmpty {
            // Flights are drawn too, but the map frames the stops only: long flight arcs would
            // zoom it out until the route was lost.
            TripMapView(stops: trip.stops, flights: flights, multiCountry: trip.isMultiCountry)
                .frame(height: 320)
        } else if !flights.isEmpty {
            // No stops to show (a trip entered by hand): the flights are the map.
            FlightRouteMap(flights: flights)
                .frame(height: 240)
        } else if trip.coordinate.latitude != 0 || trip.coordinate.longitude != 0 {
            LocationMiniMap(latitude: trip.coordinate.latitude,
                            longitude: trip.coordinate.longitude,
                            glyph: trip.flag, spanMeters: 400_000)
        }
    }

    /// "4 places, about 250 km · Highest point 2,962 m". Only what says something: one place
    /// has no distance, and a low highest point isn't worth a mention.
    private var whereText: String {
        var parts: [String] = []
        let places = Set(trip.stops.map(\.name)).count
        if places > 1 {
            if isLive {
                parts.append(String(localized: "\(L.places(places)) so far"))
            } else if trip.routeDistanceKm >= 10 {
                let distance = Int(trip.routeDistanceKm.rounded()).formatted()
                parts.append(String(localized: "\(L.places(places)), about \(distance) km"))
            } else {
                parts.append(L.places(places))
            }
        }
        if let peak = trip.highestAltitudeText, (trip.highestAltitude ?? 0) >= 1000 {
            parts.append(String(localized: "Highest point \(peak)"))
        }
        return parts.joined(separator: " · ")
    }

    private func hintCard(_ hint: FlightHint) -> some View {
        FlightHintCard(
            hint: hint,
            homeChoices: homeAirportChoices,
            onPickHome: { self.flightHint = hint.replacingHomeAirport(with: $0) },
            onShowDetails: { showFlightHintDetail = true },
            onAdd: { addHintFlights(hint) },
            onEdit: {
                editorStartFlights = hint.flights
                showFlightsEditor = true
            },
            onDismiss: {
                appVM.dismissFlightHint(for: trip)
                Haptics.soft()
                withAnimation(Motion.smooth) { self.flightHint = nil }
            })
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

    // MARK: - Photos per place or day

    private static let chapterPreviewCount = 8

    private func chaptersSection(_ story: TripStory) -> some View {
        let shown = showAllChapters ? story.chapters : Array(story.chapters.prefix(Self.chapterPreviewCount))
        let count = story.chapters.count
        return LazyVStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: story.grouping == .places ? "Place by place" : "Day by day")
                if isLive {
                    Text("Newest first. New photos appear here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)

            ForEach(shown) { chapter in
                VStack(alignment: .leading, spacing: 9) {
                    if chapter.photoIDs.isEmpty {
                        chapterTitleRow(chapter)
                    } else {
                        NavigationLink {
                            PhotosPage(title: title(of: chapter), photoIDs: chapter.photoIDs,
                                       excitementByPhotoID: excitement)
                        } label: {
                            chapterTitleRow(chapter)
                        }
                        .buttonStyle(.plain)
                        PhotoStrip(photoIDs: chapter.photoIDs, excitementByPhotoID: excitement)
                    }
                }
            }

            if count > Self.chapterPreviewCount {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showAllChapters.toggle() }
                } label: {
                    Group {
                        if showAllChapters {
                            Text("Show less")
                        } else if story.grouping == .places {
                            Text("Show all \(count) places")
                        } else {
                            Text("Show all \(count) days")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func chapterTitleRow(_ chapter: TripStory.Chapter) -> some View {
        HStack(spacing: 12) {
            if let number = chapter.number {
                Text(verbatim: "\(number)")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(StoryColor.pin))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title(of: chapter)).font(.headline).lineLimit(1)
                if let subtitle = subtitle(of: chapter) {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if !chapter.photoIDs.isEmpty {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
    }

    /// The place, or the day: "Friday, April 12", "Today" on a trip in progress.
    private func title(of chapter: TripStory.Chapter) -> String {
        if let stop = chapter.stop { return trip.isMultiCountry ? "\(stop.flag) \(stop.name)" : stop.name }
        guard let day = chapter.start else { return "" }
        if Calendar.current.isDateInToday(day) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(day) { return String(localized: "Yesterday") }
        let text = day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return text.prefix(1).localizedUppercase + text.dropFirst()
    }

    /// "Jun 12 – 15 · 118 photos" for a place, "Lisbon, Sintra · 48 photos" for a day.
    private func subtitle(of chapter: TripStory.Chapter) -> String? {
        guard !chapter.photoIDs.isEmpty else { return nil }
        let photos = L.photos(chapter.photoIDs.count)
        if chapter.stop != nil, let start = chapter.start, let end = chapter.end {
            let dates = Calendar.current.isDate(start, inSameDayAs: end)
                ? start.formatted(.dateTime.month(.abbreviated).day())
                : (start..<end).formatted(.interval.month(.abbreviated).day())
            return "\(dates) · \(photos)"
        }
        guard !chapter.cities.isEmpty else { return photos }
        return "\(chapter.cities.prefix(3).joined(separator: ", ")) · \(photos)"
    }

    private var allPhotosButton: some View {
        NavigationLink {
            PhotosPage(title: displayTrip.displayName, photoIDs: trip.photoIDs, excitementByPhotoID: excitement)
        } label: {
            Text(trip.photoIDs.count == 1 ? String(localized: "See the photo")
                                          : String(localized: "See all \(L.photos(trip.photoIDs.count))"))
                .font(.headline)
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, 20)
    }

    // MARK: - Wonders

    /// The full wonder stat (for the detail page) matching a trip's lightweight hit.
    private func wonderStat(for id: String) -> WonderStat? {
        appVM.stats.wonders.first { $0.wonder.id == id }
    }

    private var wondersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Wonders you saw")
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(trip.wonders) { wonder in
                        Button {
                            if appVM.hasLifetime { selectedWonder = wonderStat(for: wonder.id) }
                            else { showPaywall = true }
                        } label: {
                            WonderPhotoCard(name: wonder.name, emoji: wonder.emoji,
                                       photoID: wonderCovers[wonder.id] ?? wonder.photoID,
                                       detail: story?.wonderDates[wonder.id]?
                                           .formatted(.dateTime.day().month(.wide)),
                                       isLocked: !appVM.hasLifetime)
                        }
                        .buttonStyle(.pressable)
                        .disabled(appVM.hasLifetime && wonderStat(for: wonder.id) == nil)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
    }

    // MARK: - Loading

    /// Changes whenever the photos have to be grouped again.
    private var storyKey: String {
        "\(trip.id)-\(trip.photoIDs.count)-\(trip.stops.map(\.id).joined(separator: ","))-\(isLive)"
    }

    private func loadStory() async {
        let loaded = await appVM.tripStory(for: trip)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.35)) { story = loaded }
    }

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
        guard let image = await MemoryPhotoLoader.image(id, size: CGSize(width: 1200, height: 1400)) else { return }
        coverImage = image
        coverID = id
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
