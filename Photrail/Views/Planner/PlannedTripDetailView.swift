import PhotosUI
import SwiftUI

/// The page of a planned trip: a cover with the countdown (or the day of the trip while it's
/// underway), its countries and dates, and how it's travelled with the flights on a map. "Edit"
/// opens the plan editor; transport and flights have their own sheets.
///
/// Looks the plan up by id, so edits show straight away, and closes itself if it's deleted.
struct PlannedTripDetailView: View {
    let planID: String

    @Environment(AppViewModel.self) private var appVM
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var showFlightsEditor = false
    @State private var showTransport = false
    /// Set by the transport sheet's "Add Flights": the flights editor opens once it has closed.
    @State private var flightsAfterTransport = false
    /// The country whose info page is open.
    @State private var infoStay: PlannedTrip.Stay?

    @State private var coverImage: UIImage?
    @State private var coverID: String?
    /// Picked with "Add a photo", until it's saved as the cover.
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var photoFailed = false
    /// How far the page has scrolled, for the cover's parallax and title fade.
    @State private var heroScroll = ScrollOffset()

    private var plan: PlannedTrip? { appVM.plannedTrips.first { $0.id == planID } }

    var body: some View {
        Group {
            if let plan {
                content(plan)
            } else {
                Color.clear
            }
        }
        .onChange(of: plan == nil) { _, gone in if gone { dismiss() } }
    }

    private func content(_ plan: PlannedTrip) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                hero(plan)
                countriesSection(plan)
                travelSection(plan)
                if plan.isUnderway(), let trip = plan.matchingTrip(in: appVM.stats.trips) {
                    NavigationLink { TripDetailView(trip: trip) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "photo.on.rectangle.angled").foregroundStyle(.tint)
                            Text("See your photos").foregroundStyle(.primary)
                            Spacer()
                            Text("\(trip.photoCount) photos").font(.subheadline).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(AppCard.padding)
                        .card()
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 30)
        }
        .trackScrollOffset(heroScroll)
        .ignoresSafeArea(edges: .top)
        .pageBackground()
        // For the back button of pages opened from here; the cover already shows the name.
        .navigationTitle(plan.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { showEditor = true }
            }
        }
        .task(id: appVM.cover(for: plan)) { await loadCover(plan) }
        .task(id: pickedPhoto) { await savePickedPhoto() }
        .alert("That photo couldn't be loaded", isPresented: $photoFailed) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showEditor) { PlannedTripEditorView(existing: plan) }
        .sheet(item: $infoStay) { stay in
            if let tips = countryTips(stay) {
                CountryInfoView(tips: tips)
                    .presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $showTransport, onDismiss: {
            if flightsAfterTransport {
                flightsAfterTransport = false
                showFlightsEditor = true
            }
        }) {
            TransportPickerSheet(chosen: plan.transport ?? [],
                                 flightCount: plan.flights.count,
                                 isPlanned: true,
                                 onSelect: { appVM.setTransport($0, forPlan: planID) },
                                 onEditFlights: { flightsAfterTransport = true })
        }
        .sheet(isPresented: $showFlightsEditor) {
            FlightsEditorSheet(flights: plan.flights,
                               segments: FlightSuggestions.segments(for: plan)) { flights in
                var updated = plan
                updated.flights = flights
                appVM.savePlannedTrip(updated)
            }
        }
    }

    // MARK: - Cover

    private func hero(_ plan: PlannedTrip) -> some View {
        let cover = appVM.cover(for: plan)
        return StoryHero(cover: coverImage, coverID: coverID, height: cover == nil ? 300 : 440,
                         placeholder: plan.flags, scroll: heroScroll) {
            if plan.isUnderway() {
                LiveTripPill()
            } else {
                // A plan stays for a few days after it ended.
                StoryPill(text: plan.isOver() ? StoryPill.ago(plan.endDate) : plan.countdownText())
            }

            Text(verbatim: plan.displayName)
                .font(.system(size: 36, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.55)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 3)

            Text(verbatim: "\(plan.flags)  \(whenText(plan))")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)

            // Somewhere new: no photo of theirs to borrow. Changing one is under Edit.
            if cover == nil {
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    Label("Add a photo", systemImage: "photo.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .background(Capsule().fill(.white.opacity(0.18)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .disabled(pickedPhoto != nil)
                .padding(.top, 4)
            }
        }
    }

    /// Shows the plan's cover. A country that never had one picked gets it here, as on its page.
    private func loadCover(_ plan: PlannedTrip) async {
        guard let cover = appVM.cover(for: plan) else {
            coverImage = nil
            coverID = nil
            return
        }
        await show(cover)
        guard case .asset = cover, !Task.isCancelled,
              let country = CountryCoverStore.borrowed(for: plan, from: appVM.stats.countries),
              let best = await CountryCoverStore.pickIfNeeded(for: country) else { return }
        await show(.asset(best))
    }

    private func show(_ cover: TripCover) async {
        guard let image = await cover.image(size: CGSize(width: 1200, height: 1400)), !Task.isCancelled else { return }
        coverImage = image
        coverID = "\(cover)"
    }

    private func savePickedPhoto() async {
        guard let pickedPhoto else { return }
        let data = try? await pickedPhoto.loadTransferable(type: Data.self)
        var saved = false
        if let data, let jpeg = await PlannedTripCoverStore.prepare(data) {
            saved = appVM.setAddedCover(jpeg, planID: planID)
        }
        guard !Task.isCancelled else { return }
        if saved { Haptics.success() } else { photoFailed = true }
        self.pickedPhoto = nil
    }

    /// "19 – 26 Jan 2027, 8 days", or "Day 3 of 14 · Brazil" while underway.
    private func whenText(_ plan: PlannedTrip) -> String {
        plan.isUnderway() ? dayText(plan) : "\(plan.dateRangeText), \(L.days(plan.length()))"
    }

    private func dayText(_ plan: PlannedTrip) -> String {
        guard let day = plan.dayNumber() else { return plan.dateRangeText }
        var text = String(localized: "Day \(day) of \(plan.length())")
        if plan.countryCodes.count > 1, let stay = plan.stay(on: Date()) {
            text += " · \(stay.localizedCountry)"
        }
        return text
    }

    // MARK: - Countries

    private func countriesSection(_ plan: PlannedTrip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Where you're going")
                .padding(.horizontal, 20)
            VStack(spacing: 0) {
                ForEach(plan.stays) { stay in
                    HStack(spacing: 12) {
                        Text(stay.flag).font(.system(size: 28))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stay.localizedCountry).font(.subheadline.weight(.semibold))
                            Text(Self.range(stay.startDate, stay.endDate))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(L.days(stay.length())).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if CountryInfoDirectory.info(for: stay.countryCode) != nil {
                            Button { infoStay = stay } label: {
                                Image(systemName: "info.circle").font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("About \(stay.localizedCountry)"))
                        }
                    }
                    .padding(.vertical, 10)
                    if stay.id != plan.stays.last?.id { Divider().padding(.leading, 44) }
                }
            }
            .padding(.horizontal, AppCard.padding)
            .card()
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Country info

    /// The tips for one country of the plan, for the dates the user is there.
    private func countryTips(_ stay: PlannedTrip.Stay) -> CountryTips? {
        CountryTips.make(destination: stay.countryCode, home: appVM.homeCountryCode,
                         on: stay.startDate, homeZone: homeZone)
    }

    /// The time at home: the home country's zone nearest the home location, else the device's.
    private var homeZone: TimeZone {
        guard let code = appVM.homeCountryCode else { return .current }
        if let home = appVM.homeCoordinate,
           let zone = TripTimeZone.zone(countryCode: code, latitude: home.latitude, longitude: home.longitude) {
            return zone
        }
        return TripTimeZone.zones(countryCode: code).first ?? .current
    }

    // MARK: - Getting there and back

    /// How the trip is travelled in one card: the map of the flights, the transport row they are
    /// first added from, and the flights one by one.
    private func travelSection(_ plan: PlannedTrip) -> some View {
        let flights = plan.sortedFlights
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Getting there and back",
                          action: flights.isEmpty ? nil : { showFlightsEditor = true },
                          actionLabel: "Edit")
            VStack(alignment: .leading, spacing: 0) {
                if !flights.isEmpty {
                    FlightRouteMap(flights: flights).frame(height: 220)
                }
                TransportRow(modes: plan.transportModes, flights: flights, isPlanned: true) {
                    showTransport = true
                }
                ForEach(flights) { flight in
                    Divider().padding(.leading, AppCard.padding)
                    FlightLegLabel(flight: flight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, AppCard.padding)
                        .padding(.vertical, 10)
                }
            }
            .background(AppCard.fill)
            .clipShape(RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous))
        }
        .padding(.horizontal, 20)
    }

    private static func range(_ start: Date, _ end: Date) -> String {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: start, to: end)
    }
}
