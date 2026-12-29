import Foundation
import Photos
import SwiftUI
import SwiftData
import WidgetKit
import CoreLocation

@MainActor
@Observable
final class AppViewModel {

    // MARK: - Navigation state

    enum NavState {
        case onboarding
        case mapReveal
        case dashboard
        case permissionDenied
    }

    // MARK: - Background scan progress (drives the in-dashboard banner)

    enum ScanProgress: Equatable {
        case idle
        case scanning(progress: Double, found: Int)
        case resolvingCountries(progress: Double, total: Int)
        case geocoding(progress: Double, total: Int)
        case complete
        case failed(String)

        var isActive: Bool {
            switch self {
            case .idle, .complete: return false
            default: return true
            }
        }
    }

    enum AppTab: Hashable { case today, map, places, me }

    var navState: NavState = .onboarding
    var scanProgress: ScanProgress = .idle
    var stats: TravelStats = .empty {
        didSet {
            refreshCountryCoverage()
            checkAchievements()
            refreshPlaceSuggestions()
        }
    }

    /// Secret milestone achievements the user has unlocked (IDs from `AchievementCatalog`).
    private(set) var unlockedAchievementIDs: Set<String> = []
    /// Newly-earned achievements awaiting their one-time unlock toast (FIFO).
    var achievementQueue: [Achievement] = []
    /// "On this day" memories for today — photos from this calendar day in past years.
    var memories: [Memory] = []

    /// Every image in the photo library, geotagged or not, as counted by the last scan.
    /// Only used to tell "you have no photos" apart from "none of your photos carry a
    /// location" — two empty states that look identical but need opposite advice.
    private(set) var libraryImageCount: Int = 0

    /// Whether the user dismissed the "most of your photos have no location" notice.
    /// Dismissed for good — the guide stays reachable from the Me tab.
    var untaggedPhotoNoticeDismissed: Bool = false {
        didSet { UserDefaults.standard.set(untaggedPhotoNoticeDismissed, forKey: "untaggedPhotoNoticeDismissed") }
    }

#if DEBUG
    /// Debug-only override that forces the untagged-photos notice on whatever the real ratio
    /// is, so the card can be checked on a device whose library is perfectly geotagged.
    /// Toggled by long-pressing "Why are photos missing?" in the Me tab, and cleared by
    /// dismissing the card. Inside `#if DEBUG`, so it cannot reach a Release build.
    var forceUntaggedPhotoNotice: Bool = false {
        didSet { UserDefaults.standard.set(forceUntaggedPhotoNotice, forKey: "forceUntaggedPhotoNotice") }
    }
#endif

    /// Photos in the library that Photrail could not place. Approximate on purpose: it also
    /// counts photos the user excluded by hand and any still waiting to be geocoded, which is
    /// why the notice below only looks at it once the scan is finished.
    var untaggedPhotoCount: Int {
        max(0, libraryImageCount - stats.totalGeotaggedPhotos)
    }

    /// Warn when Photrail can only see a small corner of a large library.
    ///
    /// The reported symptom is "one trip detected in thousands of photos", and from inside the
    /// app that is indistinguishable from someone who simply travels rarely. Only the ratio
    /// tells them apart, so it is worth saying out loud.
    ///
    /// Both halves of the test matter. The absolute floor keeps it away from small libraries,
    /// where a bad ratio means almost nothing. The ratio keeps it away from the ordinary case
    /// of a travelling user whose library is mostly home photos — the untagged count alone is
    /// large for nearly everyone, so on its own it would fire constantly and teach people to
    /// ignore it.
    ///
    /// Deliberately not phrased as a misconfiguration anywhere it surfaces: a huge untagged
    /// count is just as easily a library full of saved messaging-app images and screenshots,
    /// which arrive stripped no matter what the camera is set to.
    var shouldWarnAboutUntaggedPhotos: Bool {
#if DEBUG
        if forceUntaggedPhotoNotice { return true }
#endif
        guard !untaggedPhotoNoticeDismissed,
              !scanProgress.isActive,
              libraryImageCount > 0,
              stats.totalGeotaggedPhotos > 0,       // zero is the empty state's job, not this one
              untaggedPhotoCount >= 1_000           // not worth saying in a small library
        else { return false }
        return Double(stats.totalGeotaggedPhotos) / Double(libraryImageCount) < 0.25
    }

    /// The pair of numbers the notice prints.
    var untaggedNoticeCounts: (placed: Int, untagged: Int) {
#if DEBUG
        // A forced run on a well-geotagged library has nothing untagged, and a card reading
        // "the other 0" tests nothing. Stand in a realistic pair so the wrapping is honest.
        if forceUntaggedPhotoNotice && untaggedPhotoCount == 0 { return (312, 14_206) }
#endif
        return (stats.totalGeotaggedPhotos, untaggedPhotoCount)
    }

    // MARK: - Live trip

    /// Bumped each time the app returns to the foreground. Views showing data that can still
    /// change underneath them (a trip in progress, its workouts) key their reloads on it.
    private(set) var foregroundRevision = 0

    /// The trip the user is on right now. At least one of the two is set.
    struct LiveTrip {
        /// The plan whose dates include today, when the user planned this trip.
        let plan: PlannedTrip?
        /// The photo trip, once photos from it exist.
        let trip: Trip?
    }

    /// A plan whose dates include today wins: the user said where they'd be. Without one,
    /// fall back to the photos (see `photoDetectedCurrentTrip`).
    var liveTrip: LiveTrip? {
        if let plan = plannedTripUnderway {
            return LiveTrip(plan: plan, trip: plan.matchingTrip(in: stats.trips))
        }
        return photoDetectedCurrentTrip.map { LiveTrip(plan: nil, trip: $0) }
    }

    /// The trip the user seems to be on right now: the latest photo trip, last photographed
    /// today or yesterday, with nothing photographed since. Home photos never join a trip, so
    /// a newer photo than the trip's last one means the user is back (or between trips).
    /// Manual trips are left out — they have no photos to say where the user is.
    private var photoDetectedCurrentTrip: Trip? {
        let calendar = Calendar.current
        guard let trip = stats.trips.filter({ !$0.isManual }).max(by: { $0.endDate < $1.endDate }),
              calendar.isDateInToday(trip.endDate) || calendar.isDateInYesterday(trip.endDate)
        else { return nil }
        if let latest = stats.latestPhotoDate, latest > trip.endDate { return nil }
        return trip
    }

    /// Whether `trip` is the one the user is on right now.
    func isLive(_ trip: Trip) -> Bool { liveTrip?.trip?.id == trip.id }

    // MARK: - Planned trips

    /// Trips the user planned ahead. Never part of the visited stats.
    var plannedTrips: [PlannedTrip] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(plannedTrips) {
                UserDefaults.standard.set(data, forKey: "plannedTrips")
            }
            publishCountdownWidget()
        }
    }

    /// "BRU → LIM → GRU → BRU": each airport once per visit, a new start where flights don't
    /// connect (an overland stretch in between).
    static func routeCodes(_ flights: [PlannedTrip.Flight]) -> [String] {
        var codes: [String] = []
        for flight in flights {
            if codes.last != flight.from { codes.append(flight.from) }
            codes.append(flight.to)
        }
        return codes
    }

    /// Hand the countdown widget the plan underway, else the next one.
    private func publishCountdownWidget() {
        let plan = plannedTripUnderway ?? upcomingTrips.first
        let countdown = plan.map { plan in
            WidgetCountdown(name: plan.displayName, flag: plan.flags,
                            startDate: plan.startDate, endDate: plan.endDate,
                            route: Self.routeCodes(plan.sortedFlights))
        }
        guard countdown != WidgetCountdownStore.load() else { return }
        WidgetCountdownStore.save(countdown)
        WidgetCenter.shared.reloadTimelines(ofKind: "PhotrailCountdownWidget")
    }

    /// Asks `MainTabView` to show the plan editor; `existing == nil` creates a new plan.
    struct PlanEditorRequest: Identifiable {
        let id = UUID()
        let existing: PlannedTrip?
        /// Pre-selected destination for a new plan (from the "Where next?" suggestion).
        var countryCode: String? = nil
    }
    var planEditor: PlanEditorRequest?

    func planTrip(to countryCode: String? = nil) {
        planEditor = PlanEditorRequest(existing: nil, countryCode: countryCode)
    }
    func editPlannedTrip(_ plan: PlannedTrip) { planEditor = PlanEditorRequest(existing: plan) }

    /// A plan's page shown as a sheet, for places with no navigation stack of their own to push
    /// onto (a tapped reminder, a plan just created).
    struct PlanPageRequest: Identifiable { let id: String }
    var presentedPlan: PlanPageRequest?
    func showPlannedTrip(id: String) { presentedPlan = PlanPageRequest(id: id) }

    /// Set by the editor when it creates a plan; `MainTabView` opens that plan's page once the
    /// editor sheet is gone.
    var planToShowAfterEditor: String?

    /// Plans that haven't started yet, soonest first.
    var upcomingTrips: [PlannedTrip] {
        plannedTrips.filter { !$0.hasStarted() }.sorted { $0.startDate < $1.startDate }
    }

    /// The plan whose dates include today (the earliest-started one if several overlap).
    var plannedTripUnderway: PlannedTrip? {
        plannedTrips.filter { $0.isUnderway() }.min { $0.startDate < $1.startDate }
    }

    /// The next plan, when it starts soon enough to count down to on the Today tab.
    var nextTripCountdown: PlannedTrip? {
        guard let next = upcomingTrips.first, next.daysUntilStart() <= 60 else { return nil }
        return next
    }

    func savePlannedTrip(_ plan: PlannedTrip) {
        if let index = plannedTrips.firstIndex(where: { $0.id == plan.id }) {
            plannedTrips[index] = plan
        } else {
            plannedTrips.append(plan)
        }
        let enabled = travelNudgesEnabled
        Task { await NotificationService.schedulePlannedTrip(plan, enabled: enabled) }
        Task { await refreshHomeAirports() }
    }

    func removePlannedTrip(id: String) {
        plannedTrips.removeAll { $0.id == id }
        PlannedTripCoverStore.remove(for: id)
        Task { await NotificationService.cancelPlannedTrip(id: id) }
    }

    /// Bumped when a plan's added picture changes, so views showing it refresh
    /// (`PlannedTripCoverStore` itself isn't observable).
    private var planCoverRevision = 0

    /// The picture the user added to the plan, else the cover of the first country on its route
    /// they have photos of. Nil for a trip to somewhere new.
    func cover(for plan: PlannedTrip) -> TripCover? {
        let revision = planCoverRevision
        if PlannedTripCoverStore.hasCover(for: plan.id) { return .added(planID: plan.id, revision: revision) }
        guard let country = CountryCoverStore.borrowed(for: plan, from: stats.countries) else { return nil }
        let trips = stats.trips.filter { $0.countryCodes.contains(country.id) }
        return CountryCoverStore.knownID(for: country, trips: trips).map(TripCover.asset)
    }

    /// Whether the plan has a picture the user added.
    func hasAddedCover(planID: String) -> Bool {
        _ = planCoverRevision
        return PlannedTripCoverStore.hasCover(for: planID)
    }

    /// Sets the plan's picture (made by `PlannedTripCoverStore.prepare`), or removes it when nil.
    /// Returns whether that worked.
    @discardableResult
    func setAddedCover(_ jpeg: Data?, planID: String) -> Bool {
        defer { planCoverRevision &+= 1 }
        guard let jpeg else {
            PlannedTripCoverStore.remove(for: planID)
            return true
        }
        do {
            try PlannedTripCoverStore.save(jpeg, for: planID)
            return true
        } catch {
            return false
        }
    }

    /// Re-issue every plan's reminders: on launch (so they survive an app update) and when
    /// the nudges switch changes.
    private func reschedulePlannedTripReminders() async {
        for plan in plannedTrips {
            await NotificationService.schedulePlannedTrip(plan, enabled: travelNudgesEnabled)
        }
    }

    /// Give each plan's name to its photo trip, and retire plans that are over.
    ///
    /// The name moves as soon as a matching photo trip exists, so the trip page reads the same
    /// as the live card. It never overwrites a name the user gave the photo trip. A finished
    /// plan is dropped once its photo trip is found, or three days after it ended without one.
    /// Its "welcome back" reminder is left scheduled either way.
    private func reconcilePlannedTrips() async {
        let calendar = Calendar.current
        let now = Date()
        var renamed = false
        var retired: Set<String> = []
        for plan in plannedTrips where plan.hasStarted(now: now) {
            let match = plan.matchingTrip(in: stats.trips)
            if let match, let name = plan.name, !name.isEmpty, TripNameStore.name(for: match.id) == nil {
                TripNameStore.setName(name, for: match.id)
                renamed = true
            }
            guard plan.isOver(now: now) else { continue }
            // The plan is about to go; its transport and flights stay with the photo trip.
            if let match, let transport = plan.transport {
                TripTransportStore.setTransport(Set(transport), for: match.id)
                transportRevision &+= 1
            }
            if let match, !plan.flights.isEmpty { TripFlightStore.setFlights(plan.flights, for: match.id) }
            let staleSince = calendar.date(byAdding: .day, value: 3, to: plan.endDate) ?? plan.endDate
            if match != nil || calendar.startOfDay(for: now) > staleSince { retired.insert(plan.id) }
        }
        if !retired.isEmpty {
            plannedTrips.removeAll { retired.contains($0.id) }
            retired.forEach(PlannedTripCoverStore.remove(for:))
        }
        if renamed { await refreshStatsWithManual() }
    }

    /// Bumped when a past trip's flights change, so views reading `flights(for:)` refresh
    /// (`TripFlightStore` itself isn't observable).
    private(set) var flightsRevision = 0

    /// The plan a photo trip came from, while the plan still exists.
    private func plan(for trip: Trip) -> PlannedTrip? {
        guard !trip.isManual else { return nil }
        return plannedTrips.first { $0.hasStarted() && $0.matchingTrip(in: stats.trips)?.id == trip.id }
    }

    /// The flights on a past trip, in travel order: from its plan while that still exists (so
    /// edits to the plan show straight away), else the ones saved with the trip. They are drawn
    /// on the itinerary map but never change the trip's stops.
    func flights(for trip: Trip) -> [PlannedTrip.Flight] {
        _ = flightsRevision
        if let plan = plan(for: trip) { return plan.sortedFlights }
        return PlannedTrip.sorted(TripFlightStore.flights(for: trip.id))
    }

    /// Save a past trip's flights: onto its plan while that exists, else with the trip.
    func setFlights(_ flights: [PlannedTrip.Flight], for trip: Trip) {
        if var plan = plan(for: trip) {
            plan.flights = flights
            savePlannedTrip(plan)
        } else {
            TripFlightStore.setFlights(flights, for: trip.id)
            flightsRevision &+= 1
            Task { await refreshHomeAirports() }
        }
    }

    // MARK: - On this day

    /// The trip an "On this day" memory belongs to: the one sharing the most photos with it.
    func trip(for memory: Memory) -> Trip? {
        let ids = Set(memory.photoIDs)
        return stats.trips
            .map { (trip: $0, overlap: $0.photoIDs.reduce(0) { ids.contains($1) ? $0 + 1 : $0 }) }
            .filter { $0.overlap > 0 }
            .max { $0.overlap < $1.overlap }?
            .trip
    }

    /// The memory told as a day, for its page and its film.
    func memoryDay(for memory: Memory) async -> MemoryDay {
        let all = (try? await store.allPhotos()) ?? []
        var day = MemoryDayBuilder.make(memory: memory, photos: all, allPhotos: all,
                                        trip: trip(for: memory), home: homeCoordinate)
        if insightsEnabled, HealthKitService.isAvailable {
            let start = Calendar.current.startOfDay(for: memory.date)
            if let end = Calendar.current.date(byAdding: .day, value: 1, to: start),
               let steps = await healthKit.steps(start: start, end: end), steps > 0 {
                day.steps = steps
            }
        }
        return day
    }

    /// Bumped when a trip's transport changes, so views reading `transport(for:)` refresh.
    private var transportRevision = 0

    /// What the user picked for the trip, without what the flights imply: from its plan while
    /// that still exists, like `flights(for:)`, else what was saved with the trip.
    func chosenTransport(for trip: Trip) -> [TripTransport] {
        _ = transportRevision
        if let chosen = plan(for: trip)?.transport { return chosen }
        return TripTransportStore.transport(for: trip.id)
    }

    /// How the trip was travelled: what the user picked, plus plane when it has flights.
    func transport(for trip: Trip) -> [TripTransport] {
        TripTransport.modes(chosen: chosenTransport(for: trip), hasFlights: !flights(for: trip).isEmpty)
    }

    /// Save how a trip was travelled: onto its plan while that exists, else with the trip.
    func setTransport(_ modes: Set<TripTransport>, for trip: Trip) {
        if let plan = plan(for: trip) {
            setTransport(modes, forPlan: plan.id)
        } else {
            TripTransportStore.setTransport(modes, for: trip.id)
            transportRevision &+= 1
        }
    }

    /// Save how a planned trip will be travelled. Its reminders don't depend on this, so they
    /// aren't scheduled again.
    func setTransport(_ modes: Set<TripTransport>, forPlan id: String) {
        guard let index = plannedTrips.firstIndex(where: { $0.id == id }) else { return }
        plannedTrips[index].transport = TripTransport.allCases.filter(modes.contains)
    }

    /// Whether to offer flights found in the photos: not once the user said the trip went
    /// another way (by car only, say).
    func wantsFlightHint(for trip: Trip) -> Bool {
        let chosen = chosenTransport(for: trip)
        return chosen.isEmpty || chosen.contains(.plane)
    }

    // MARK: - Home airports & flight hints

    /// The airports you fly from, most used first (`HomeAirports.rank`): learned from photos
    /// at airports near home and the flights you entered. Empty without any history.
    private(set) var homeAirportRanking: [String] = []
    private var homeAirportsComputed = false

    /// The airport to fill in for flights from and to home: the one you use most, else the
    /// one nearest home.
    var suggestedHomeAirport: String? {
        if let first = homeAirportRanking.first { return first }
        guard let home = homeCoordinate else { return nil }
        return AirportDirectory.nearest(to: CLLocationCoordinate2D(latitude: home.latitude,
                                                                   longitude: home.longitude))?.iata
    }

    /// Re-learns the home airports, off the main thread. After a scan and whenever flights
    /// are saved, so a choice in the editor teaches the ranking.
    func refreshHomeAirports() async {
        guard let home = homeCoordinate else {
            homeAirportRanking = []
            homeAirportsComputed = true
            return
        }
        let photos = (try? await store.allPhotos()) ?? []
        let flights = plannedTrips.flatMap(\.flights) + TripFlightStore.allFlights()
        let coordinate = CLLocationCoordinate2D(latitude: home.latitude, longitude: home.longitude)
        let country = homeCountryCode
        homeAirportRanking = await Task.detached(priority: .utility) {
            HomeAirports.rank(photos: photos, flights: flights, home: coordinate, homeCountryCode: country)
        }.value
        homeAirportsComputed = true
    }

    /// How a trip without flights was probably flown:
    /// - `hint`: shown unasked on the trip page, only with a photo taken at an airport and
    ///   while not dismissed;
    /// - `prefill`: the best guess even without such a photo, offered only when the user adds
    ///   flights themselves.
    func flightGuess(for trip: Trip) async -> (hint: FlightHint?, prefill: FlightHint?) {
        guard !trip.isManual, flights(for: trip).isEmpty else { return (nil, nil) }
        if !homeAirportsComputed { await refreshHomeAirports() }
        let window = FlightReconstructor.window(for: trip)
        let photos = ((try? await store.allPhotos()) ?? []).filter { window.contains($0.date) }
        let home = homeCoordinate.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        func make(requireEvidence: Bool) -> FlightHint? {
            FlightReconstructor.make(trip: trip, photos: photos, homeAirports: homeAirportRanking,
                                     home: home, homeCountryCode: homeCountryCode,
                                     requireEvidence: requireEvidence)
        }
        let hint = TripFlightHintStore.isDismissed(trip.id) ? nil : make(requireEvidence: true)
        return (hint, make(requireEvidence: false))
    }

    func dismissFlightHint(for trip: Trip) {
        TripFlightHintStore.dismiss(trip.id)
    }

    /// The freshest version of a trip, by id. A view opened on a trip holds a copy; this lets
    /// it follow the trip as a rescan adds the day's photos. Falls back to the copy when the
    /// id is gone (a rescan split or merged the trip).
    func latest(_ trip: Trip) -> Trip {
        stats.trips.first { $0.id == trip.id } ?? trip
    }

    /// Dismissing the card. Permanent for a real notice; for a forced one it only ends the
    /// test, so trying the dismiss button can't silence the genuine warning afterwards.
    func dismissUntaggedPhotoNotice() {
#if DEBUG
        if forceUntaggedPhotoNotice { forceUntaggedPhotoNotice = false; return }
#endif
        untaggedPhotoNoticeDismissed = true
    }

    /// How much of each visited country you've actually covered, 0…1, keyed by ISO code.
    /// Built off the main actor after a scan — see `refreshCountryCoverage()`.
    private(set) var countryCoverage: [String: Double] = [:]
    /// Guards against rebuilding coverage for a set of countries that hasn't changed.
    private var coverageSignature: String = ""

    /// A recap opened from a notification or an App Intent (Siri / Shortcuts). Drives a root sheet.
    var presentedRecap: RecapModel?
    /// The Lifetime sheet, for someone who opened the recap that way without having Lifetime.
    var presentedRecapPaywall = false

    /// A trip opened from Spotlight / Siri. Drives a root sheet, like `presentedRecap`.
    var presentedTrip: Trip?

    /// Set when the achievement banner is tapped. Drives a root sheet, like `presentedRecap`.
    var presentedAchievements = false

    // MARK: - What's new

    /// The "New in Photrail" announcement to show. Drives a root sheet in `MainTabView`.
    var presentedWhatsNew: WhatsNewAnnouncement?
    /// A trip page opening with this id opens its film straight away (What's new → "Make a
    /// film of my last trip").
    var openFilmForTripID: String?
    /// Onboarding finished in this launch: hold What's new until the next one, so a new user
    /// isn't handed it right after the map reveal.
    private var onboardedThisLaunch = false

    /// Holds the id of the last announcement shown (see `WhatsNew.current`).
    private static let whatsNewKey = "whatsNewSeen"

    /// The most recent finished trip with photos: the one worth a film.
    var latestFilmableTrip: Trip? {
        stats.trips
            .filter { !$0.photoIDs.isEmpty && !$0.isManual && !isLive($0) }
            .max { $0.endDate < $1.endDate }
    }

    /// Show `WhatsNew.current` if it hasn't been shown, and only when nothing else is in the way.
    func checkWhatsNew() {
        let lastSeen = UserDefaults.standard.string(forKey: Self.whatsNewKey)
        guard let announcement = WhatsNew.current(lastSeen: lastSeen),
              lastSeen != announcement.id,
              presentedWhatsNew == nil,
              !onboardedThisLaunch,
              navState == .dashboard,
              !scanProgress.isActive,
              !stats.trips.isEmpty,
              presentedTrip == nil, presentedPlan == nil, planEditor == nil,
              presentedRecap == nil, !presentedAchievements, presentedComparison == nil,
              presentedPostcard == nil, !presentedRecapPaywall
        else { return }
        presentedWhatsNew = announcement
    }

    /// Called by the sheet once it's actually on screen. Marked here rather than when it's
    /// requested, so a sheet that couldn't present (another one was up) is tried again later.
    func markWhatsNewSeen(_ announcement: WhatsNewAnnouncement) {
        UserDefaults.standard.set(announcement.id, forKey: Self.whatsNewKey)
    }

    /// Whether an announcement's button has something to act on; hidden otherwise.
    func canPerform(_ kind: WhatsNewAnnouncement.Action.Kind) -> Bool {
        switch kind {
        case .filmOfLatestTrip: return latestFilmableTrip != nil
        }
    }

    func perform(_ kind: WhatsNewAnnouncement.Action.Kind) {
        switch kind {
        case .filmOfLatestTrip: openFilmOfLatestTrip()
        }
    }

    /// What's new → "Make a film of my last trip".
    func openFilmOfLatestTrip() {
        guard let trip = latestFilmableTrip else { return }
        openFilmForTripID = trip.id
        presentedTrip = trip
    }

    /// "Explorer rarity" 0–100 — how off-the-beaten-path your photos are (distance to
    /// the nearest town), computed alongside the personality profile. 0 = not enough data.
    var explorerRarity: Int = 0

    /// Trips the user entered by hand (photos deleted / never on device). Their countries
    /// and places feed the stats, and dated ones surface as trips. Persisted.
    var manualTrips: [ManualTrip] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(manualTrips) {
                UserDefaults.standard.set(data, forKey: "manualTrips")
            }
        }
    }

    /// Individual photos the user has excluded from evaluation — dropped from every stat.
    /// Persisted, fully reversible. Per-photo (not per-country) so a place resurfaces on
    /// its own once the user takes their own photos there. See `ExcludedPhotosStore`.
    private(set) var excludedPhotoIDs: Set<String> = []

    /// In-app purchase entitlement manager for "Photrail Lifetime".
    let storeService = StoreService()

    /// Whether the user has unlocked Lifetime (via purchase or grandfathering). Free users
    /// keep the full map, trips, stats and "On This Day"; this gates the delight layer.
    var hasLifetime: Bool { storeService.hasLifetime }

    /// Localized price for paywall CTAs (from StoreKit, e.g. "€2,99").
    var lifetimePrice: String { storeService.displayPrice }

    /// Buy Lifetime. Returns true on success. Republishes widget stats on change.
    @discardableResult
    func purchaseLifetime() async -> Bool {
        let ok = await storeService.purchase()
        if ok { publishWidgetStats() }
        return ok
    }

    /// Restore a previous purchase (App Review requirement).
    func restorePurchases() async {
        await storeService.restore()
        publishWidgetStats()
    }

    /// Selected bottom-tab; mutable so other views (e.g. the "set home" CTA) can switch tabs.
    var selectedTab: AppTab = .today

    /// Which segment the Places tab shows. Lives here rather than in `PlacesView` so a
    /// "See all" elsewhere in the app can land on the right list instead of whatever the
    /// user last had open.
    var placesSegment: PlacesSegment = .trips

    /// Switch to the Places tab, showing a specific list.
    func openPlaces(_ segment: PlacesSegment) {
        placesSegment = segment
        selectedTab = .places
    }

    /// Master switch for the (optional) HealthKit Insights module. Off by default —
    /// the user opts in contextually from a trip. Enabling it triggers the Health
    /// permission sheet via `enableInsights()`.
    var insightsEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(insightsEnabled, forKey: "insightsEnabled")
            // Turning it off strips Health influence from the personality. Turning it on
            // recomputes via `enableInsights()` once permission has been resolved.
            if !insightsEnabled { Task { await recomputePersonality() } }
        }
    }

    /// Whether the user dismissed the contextual "Enable Insights" card. Once dismissed,
    /// the opt-in prompt no longer appears on any trip (they can still enable Insights from
    /// the Me tab). Reset to `false` if they ever enable it.
    var insightsPromptDismissed: Bool = false {
        didSet { UserDefaults.standard.set(insightsPromptDismissed, forKey: "insightsPromptDismissed") }
    }

    /// Master switch for all travel nudges (new-country, trip-ready, year recap). Default on.
    var travelNudgesEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(travelNudgesEnabled, forKey: "travelNudgesEnabled")
            if travelNudgesEnabled {
                Task { await NotificationService.requestAuthorization() }
            } else {
                Task { await cancelPlannedYearRecap() }
            }
            // Planned-trip reminders follow the same switch.
            Task { await reschedulePlannedTripReminders() }
        }
    }

    // MARK: - Compare with a friend

    /// A friend's compare link that was opened; `MainTabView` shows it.
    var presentedComparison: ComparePayload?

    /// Show a friend's comparison. Whatever root sheet is up gives way — the user just opened
    /// this link on purpose — and the comparison follows once it's gone: one view can't swap
    /// sheets within a single update.
    func showComparison(_ payload: ComparePayload) {
        presentAfterClosingSheets { $0.presentedComparison = payload }
    }

    /// Open a day's postcard (a tapped notification), the same way as `showComparison`.
    func showPostcard(_ request: PostcardRequest) {
        presentAfterClosingSheets { $0.presentedPostcard = request }
    }

    /// Open the latest recap from a notification or Siri. Part of Lifetime, like the cards on
    /// Today and in the Me tab, so without it the Lifetime sheet opens instead.
    func openLatestRecap() async {
        // Right after a reinstall the purchase isn't remembered yet, so ask StoreKit first.
        if !hasLifetime { await storeService.refreshEntitlements() }
        guard hasLifetime else {
            presentAfterClosingSheets { $0.presentedRecapPaywall = true }
            return
        }
        let recap = await makeYearRecap(year: latestRecapYear)
        presentAfterClosingSheets { $0.presentedRecap = recap }
    }

    /// Runs `present` straight away, or — when a root sheet is up — closes it first and runs
    /// `present` once it's gone: one view can't swap sheets within a single update.
    private func presentAfterClosingSheets(_ present: @escaping (AppViewModel) -> Void) {
        let sheetOpen = presentedTrip != nil || presentedPlan != nil || planEditor != nil
            || presentedRecap != nil || presentedAchievements || presentedWhatsNew != nil
            || presentedComparison != nil || presentedPostcard != nil || presentedRecapPaywall
        guard sheetOpen else { present(self); return }
        presentedTrip = nil; presentedPlan = nil; planEditor = nil
        presentedRecap = nil; presentedAchievements = false; presentedWhatsNew = nil
        presentedComparison = nil; presentedPostcard = nil; presentedRecapPaywall = false
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if let self { present(self) }
        }
    }

    /// The link behind your compare QR code: your countries, emoji and optional name.
    func compareURL(name: String?) -> URL {
        CompareLink.url(for: ComparePayload(name: name, emoji: profileEmoji,
                                            countryCodes: Set(stats.countries.map(\.id))))
    }

    // MARK: - Daily postcard

    /// A day to open as a postcard. `tripID` pins the trip (from a trip page); without it, the
    /// trip is found from the day (a notification, Today).
    struct PostcardRequest: Identifiable {
        let id = UUID()
        let day: Date
        var tripID: String? = nil
    }
    var presentedPostcard: PostcardRequest?

    /// Opt-out: on by default. Off removes tonight's notification and stops the background check.
    var dailyPostcardEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(dailyPostcardEnabled, forKey: "dailyPostcardEnabled")
            if dailyPostcardEnabled {
                Task { await checkTodaysPostcard() }
            } else {
                NotificationService.cancelAllPostcards()
                BackgroundTaskService.cancelPostcardCheck()
            }
        }
    }

    /// The trip's own calendar: its days run in the trip's local time zone (`TripTimeZone`),
    /// not the iPhone's current one, so a postcard looks the same during the trip and later
    /// at home. The device's calendar without a trip.
    func postcardCalendar(for trip: Trip?) -> Calendar {
        guard let trip else { return .current }
        return TripTimeZone.calendar(countryCode: trip.countryCode,
                                     latitude: trip.coordinate.latitude,
                                     longitude: trip.coordinate.longitude)
    }

    /// The plan whose dates include `day` (a day of `calendar`). Plans' dates are calendar
    /// dates entered in the device's calendar, so they're compared as dates, not instants.
    func postcardPlan(for day: Date, calendar: Calendar = .current) -> PlannedTrip? {
        let today = DayPostcardBuilder.dayOrdinal(day, in: calendar)
        return plannedTrips.first {
            (DayPostcardBuilder.dayOrdinal($0.startDate, in: .current)
                ... DayPostcardBuilder.dayOrdinal($0.endDate, in: .current)).contains(today)
        }
    }

    /// The photo trip a postcard of `day` comes from.
    func postcardTrip(for day: Date, tripID: String? = nil) -> Trip? {
        if let tripID { return stats.trips.first { $0.id == tripID } }
        if let plan = postcardPlan(for: day), let trip = plan.matchingTrip(in: stats.trips) { return trip }
        return stats.trips.first { trip in
            guard !trip.isManual else { return false }
            let calendar = postcardCalendar(for: trip)
            let today = DayPostcardBuilder.dayOrdinal(day, in: calendar)
            return (DayPostcardBuilder.dayOrdinal(trip.startDate, in: calendar)
                ... DayPostcardBuilder.dayOrdinal(trip.endDate, in: calendar)).contains(today)
        }
    }

    /// What the postcard screen needs up front: the trip's calendar, every day of the trip
    /// (to browse with ‹ ›; just the one day without a trip) and the day to open on.
    struct PostcardContext {
        let tripID: String?
        let calendar: Calendar
        let days: [Date]
        let firstDay: Date
    }

    func postcardContext(for request: PostcardRequest) -> PostcardContext {
        let trip = postcardTrip(for: request.day, tripID: request.tripID)
        let calendar = postcardCalendar(for: trip)
        let day = calendar.startOfDay(for: request.day)
        guard let trip else {
            return PostcardContext(tripID: request.tripID, calendar: calendar, days: [day], firstDay: day)
        }
        var days: [Date] = []
        var current = calendar.startOfDay(for: trip.startDate)
        let last = max(calendar.startOfDay(for: trip.endDate), day)
        while current <= last, days.count < 120 {
            days.append(current)
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
        return PostcardContext(tripID: trip.id, calendar: calendar, days: days, firstDay: day)
    }

    /// The postcard of `day`, or nil when nothing was photographed on that day of the trip.
    func makePostcard(day: Date, tripID: String? = nil) async -> DayPostcard? {
        guard let trip = postcardTrip(for: day, tripID: tripID) else { return nil }
        let calendar = postcardCalendar(for: trip)
        let ids = Set(trip.photoIDs)
        let photos = ((try? await store.allPhotos()) ?? []).filter { ids.contains($0.id) }
        return DayPostcardBuilder.make(day: day, tripStart: trip.startDate,
                                       plan: postcardPlan(for: day, calendar: calendar),
                                       photos: photos, calendar: calendar)
    }

    /// The day number a postcard of `day` would carry, for the empty state.
    func postcardDayNumber(day: Date, tripID: String? = nil) -> Int {
        let trip = postcardTrip(for: day, tripID: tripID)
        let calendar = postcardCalendar(for: trip)
        let today = DayPostcardBuilder.dayOrdinal(day, in: calendar)
        if let plan = postcardPlan(for: day, calendar: calendar) {
            return today - DayPostcardBuilder.dayOrdinal(plan.startDate, in: .current) + 1
        }
        guard let trip else { return 1 }
        return max(1, today - DayPostcardBuilder.dayOrdinal(trip.startDate, in: calendar) + 1)
    }

    /// Whether today's postcard is worth offering on Today: on a trip, with photos from today.
    var hasPostcardToday: Bool {
        guard let trip = liveTrip?.trip else { return false }
        return Calendar.current.isDateInToday(trip.endDate)
    }

    /// Schedules tonight's postcard notification — only when there are photos from today away
    /// from home, so a day without photos never gets one (iOS can't cancel a local
    /// notification at the moment it fires). Runs on app open, after a scan, and from the
    /// background refresh, which it keeps scheduled while a trip is on or about to start.
    func checkTodaysPostcard() async {
        guard dailyPostcardEnabled else { return }
        let now = Date()
        let travelling = plannedTripUnderway != nil || liveTrip != nil
            || upcomingTrips.first.map { $0.daysUntilStart(now: now) <= 1 } == true
        if travelling { BackgroundTaskService.schedulePostcardCheck() }

        let home = homeLatitude.flatMap { lat in homeLongitude.map { CLLocation(latitude: lat, longitude: $0) } }
        let today = PostcardCheck.photosToday(home: home, now: now)
        guard today.count > 0 else { return }

        let flag: String, place: String, dayNumber: Int?
        if let plan = plannedTripUnderway {
            let stay = plan.stay(on: now)
            flag = stay?.flag ?? plan.flag
            place = stay?.localizedCountry ?? plan.displayName
            dayNumber = plan.dayNumber(now: now)
        } else if let trip = liveTrip?.trip {
            flag = trip.flag
            place = trip.localizedCountry
            dayNumber = postcardDayNumber(day: now, tripID: trip.id)
        } else if let lat = today.latitude, let lon = today.longitude,
                  let home = homeCountryCode,
                  !HomeAreas(home: nil, places: homePlaces)
                      .contains(.init(latitude: lat, longitude: lon), at: now),
                  let match = await offlineGeocoder.match(latitude: lat, longitude: lon),
                  match.code != home {
            // No plan and no trip in the stats yet (a background launch, or the first day):
            // photos abroad are enough — but not at a place the user lives or works.
            flag = CountryCatalog.flag(for: match.code)
            place = CountryCatalog.name(for: match.code)
            dayNumber = nil
        } else {
            return   // photos, but not on a trip
        }
        await NotificationService.schedulePostcard(day: now, dayNumber: dayNumber,
                                                   flag: flag, place: place, now: now)
    }

    /// For testing from Profile: tonight's notification, right now, whatever the day held.
    func sendTestPostcard() async {
        let flag = liveTrip?.trip?.flag ?? plannedTripUnderway?.flag ?? "🇵🇹"
        let place = liveTrip?.trip?.localizedCountry ?? plannedTripUnderway?.displayName
            ?? CountryCatalog.name(for: "PT")
        await NotificationService.requestProvisionalAuthorization()
        await NotificationService.schedulePostcard(day: Date(), dayNumber: 3, flag: flag,
                                                   place: place, now: Date(), immediately: true)
    }

    // MARK: - Game Center

    /// Opt-in: off until the user turns it on in Profile. Turning it on signs in (Apple's
    /// sheet, if needed) and reports right away; a sign-in that fails or is cancelled turns it
    /// back off. Turning it off stops reporting — Apple keeps what was already sent.
    var gameCenterEnabled: Bool = false {
        didSet {
            // Restoring the saved value at launch isn't the user turning it on: no sheet then.
            let wasSaved = UserDefaults.standard.bool(forKey: "gameCenterEnabled")
            UserDefaults.standard.set(gameCenterEnabled, forKey: "gameCenterEnabled")
            if gameCenterEnabled && !oldValue && !wasSaved {
                Task { await connectGameCenter(interactive: true) }
            }
            if !gameCenterEnabled {
                friendRankings = [:]
                friendRankingsLoadedAt = nil
            }
        }
    }

    /// Signs in and reports. `interactive` only when the user just flipped the toggle; on
    /// launch and after a scan it's silent.
    func connectGameCenter(interactive: Bool) async {
        guard gameCenterEnabled else { return }
        let signedIn = await GameCenterService.authenticate(interactive: interactive)
        gameCenterSignedIn = signedIn
        guard signedIn else {
            if interactive { gameCenterEnabled = false }
            return
        }
        await reportToGameCenter(force: interactive)
        await refreshFriendRankings(force: true)
    }

    /// Whether the player is signed in to Game Center: nil until the first sign-in attempt
    /// since launch has answered, so screens can wait instead of flashing "not signed in".
    /// False when Game Center is on in Photrail but this iPhone isn't signed in (or the
    /// sign-in was cancelled) — the friends leaderboards can't load then.
    private(set) var gameCenterSignedIn: Bool?

    /// "Try again" on the Friends screen: asks Game Center once more, showing Apple's sheet
    /// if it still can. Unlike turning the toggle on, a failure leaves the toggle on.
    func retryGameCenterSignIn() async {
        guard gameCenterEnabled else { return }
        gameCenterSignedIn = nil
        let signedIn = await GameCenterService.authenticate(interactive: true)
        gameCenterSignedIn = signedIn
        guard signedIn else { return }
        await reportToGameCenter(force: true)
        await refreshFriendRankings(force: true)
    }

    /// The player and their friends per leaderboard, best first (`GameCenterService.friendsRanking`).
    /// Empty until loaded, and while Game Center is off or signed out.
    private(set) var friendRankings: [GameCenterService.Board: [GameCenterService.FriendEntry]] = [:]
    private var friendRankingsLoadedAt: Date?

    /// Whether `friendRankings` has been loaded at least once since Game Center was turned on.
    var friendRankingsLoaded: Bool { friendRankingsLoadedAt != nil }

    /// Reloads the friends leaderboards. Without `force`, at most every five minutes: the
    /// Dashboard asks every time it appears.
    func refreshFriendRankings(force: Bool = false) async {
        guard gameCenterEnabled else { return }
        guard GameCenterService.isAuthenticated else {
            // Signed out since (in Settings): say so instead of waiting forever. Before the
            // first answer, leave it to `connectGameCenter`.
            if gameCenterSignedIn == true { gameCenterSignedIn = false }
            return
        }
        gameCenterSignedIn = true
        if !force, let loaded = friendRankingsLoadedAt, Date().timeIntervalSince(loaded) < 300 { return }
        var result: [GameCenterService.Board: [GameCenterService.FriendEntry]] = [:]
        for board in GameCenterService.Board.allCases {
            if let entries = try? await GameCenterService.friendsRanking(board) {
                result[board] = entries
            } else if let previous = friendRankings[board] {
                // Offline or a hiccup: keep what was shown rather than blank it.
                result[board] = previous
            }
        }
        friendRankings = result
        friendRankingsLoadedAt = Date()
    }

    /// Sends achievements and leaderboard numbers, but only when they changed since the last
    /// report — this runs after every scan and on every return to the app.
    private func reportToGameCenter(force: Bool = false) async {
        // Never before the dashboard: until the first scan the stats are all zero.
        guard gameCenterEnabled, GameCenterService.isAuthenticated,
              navState == .dashboard, !stats.countries.isEmpty else { return }
        let distance = Int(Self.totalDistanceKm(trips: stats.trips, home: homeCoordinate).rounded())
        // Trips already ignore plane photos (`GeoPhoto.groundAltitude`).
        let altitude = Int((stats.trips.compactMap(\.highestAltitude).max() ?? 0).rounded())
        let snapshot = [unlockedAchievementIDs.sorted().joined(separator: ","),
                        "\(stats.countryCount)", "\(stats.cityCount)", "\(distance)", "\(altitude)"]
            .joined(separator: "|")
        let key = "lastGameCenterReport"
        guard force || UserDefaults.standard.string(forKey: key) != snapshot else { return }
        await GameCenterService.report(achievementIDs: unlockedAchievementIDs)
        await GameCenterService.submit(countries: stats.countryCount, cities: stats.cityCount,
                                       distanceKm: distance, altitudeMeters: altitude)
        UserDefaults.standard.set(snapshot, forKey: key)
    }

    /// Emoji the user picked as their profile avatar.
    var profileEmoji: String {
        didSet { UserDefaults.standard.set(profileEmoji, forKey: "profileEmoji") }
    }

    // MARK: - Map layers
    //
    // Pure display toggles for the Map tab: which layers to draw. Countries is free and on
    // by default; wonders and visited-areas are Lifetime-gated (the UI blocks turning them
    // on without Lifetime, and `WorldMapView` never receives them for free users).

    var mapShowCountries: Bool = true {
        didSet { UserDefaults.standard.set(mapShowCountries, forKey: "mapShowCountries") }
    }
    var mapShowWonders: Bool = false {
        didSet { UserDefaults.standard.set(mapShowWonders, forKey: "mapShowWonders") }
    }
    var mapShowVisitedAreas: Bool = false {
        didSet { UserDefaults.standard.set(mapShowVisitedAreas, forKey: "mapShowVisitedAreas") }
    }

    /// Travel personality profile derived from photo locations (cached).
    var personalityProfile: TravelPersonalityProfile?
    private let personalityCacheKey = "travelPersonalityProfile"

    /// The user's home country (ISO code), set in Settings. Used for "furthest from home".
    var homeCountryCode: String? {
        didSet {
            UserDefaults.standard.set(homeCountryCode, forKey: "homeCountryCode")
            Task { await recomputePersonality() }
        }
    }

    /// Display name for the configured home (e.g. "Paris, France"), chosen via Maps search.
    var homeName: String? {
        didSet { UserDefaults.standard.set(homeName, forKey: "homeName") }
    }

    /// Precise home coordinate, resolved from an Apple Maps search result.
    private var homeLatitude: Double? {
        didSet { UserDefaults.standard.set(homeLatitude, forKey: "homeLatitude") }
    }
    private var homeLongitude: Double? {
        didSet { UserDefaults.standard.set(homeLongitude, forKey: "homeLongitude") }
    }

    struct FurthestTrip { let trip: Trip; let distanceKm: Double }
    struct MostActiveTrip {
        let trip: Trip
        let activity: TripActivityRecord

        /// The two signals that carried this trip, biggest first — "182,431 steps · 14 workouts".
        /// Showing the blend's inputs rather than its score, because a score out of nothing means
        /// nothing to the reader, while the numbers behind it are recognisable from the Health app.
        var summary: String {
            let parts: [(points: Double, text: String)] = [
                (Double(activity.steps) / 2_000, String(localized: "\(activity.steps.formatted()) steps")),
                (Double(activity.flights) / 3, String(localized: "\(activity.flights.formatted()) floors")),
                (Double(activity.kcal) / 75, String(localized: "\(activity.kcal.formatted()) kcal")),
                (Double(activity.workoutMinutes) / 6, String(localized: "\(activity.workoutCount) workouts")),
            ]
            return parts
                .filter { $0.points > 0 }
                .sorted { $0.points > $1.points }
                .prefix(2)
                .map(\.text)
                .joined(separator: " · ")
        }
    }
    struct MostClimbedTrip { let trip: Trip; let floors: Int }

    /// The cached verdicts from the last Health sweep. Each holds only a trip id — see
    /// `TripSuperlativeRecord` — and is resolved into a `Trip` by the accessor below it.
    private var mostActiveRecord: TripActivityRecord?
    private var mostClimbedRecord: TripSuperlativeRecord?

    /// The cached "where next?" shortlist and whichever entry is currently on the card.
    private var suggestionState: StoredTripSuggestion?
    /// The in-flight pitch generation, so cycling to another destination can cancel the one
    /// being written for the destination the user just moved off.
    private var pitchTask: Task<Void, Never>?

    /// The destination to suggest next, or nil when there isn't enough travel to reason from.
    ///
    /// Lifetime-gated at the view layer rather than here, so the locked card can still show
    /// what is behind the paywall.
    var tripSuggestion: TripSuggestion? {
        guard let state = suggestionState, let entry = state.current else { return nil }
        return TripSuggestion(destination: entry.candidate,
                              match: entry.match,
                              pitch: state.pitch,
                              generatedByModel: state.generatedByModel,
                              hasAlternatives: state.shortlist.count > 1)
    }

    /// Set the user's home from an Apple Maps search result.
    func setHome(name: String, latitude: Double, longitude: Double, countryCode: String?) {
        homeName = name
        homeLatitude = latitude
        homeLongitude = longitude
        homeCountryCode = countryCode   // triggers recomputePersonality()
        Task { await refreshAfterHomeChange() }
    }

    /// Clear the configured home.
    func clearHome() {
        homeName = nil
        homeLatitude = nil
        homeLongitude = nil
        homeCountryCode = nil            // triggers recomputePersonality()
        Task { await refreshAfterHomeChange() }
    }

    // MARK: - Places

    /// The user's other places — where they lived, work or study, or family they visit often.
    /// Photos there aren't trips, just like at home; the countries still count.
    var homePlaces: [HomePlace] = HomePlaceStore.load() {
        didSet {
            guard homePlaces != oldValue else { return }
            HomePlaceStore.save(homePlaces)
            refreshPlaceSuggestions()
            Task {
                await refreshAfterHomeChange()
                await recomputePersonality()
            }
        }
    }

    /// Adds a place, or replaces the one with the same id.
    func savePlace(_ place: HomePlace) {
        if let index = homePlaces.firstIndex(where: { $0.id == place.id }) {
            homePlaces[index] = place
        } else {
            homePlaces.append(place)
        }
    }

    func deletePlace(id: HomePlace.ID) {
        homePlaces.removeAll { $0.id == id }
    }

    /// "This wasn't a trip": turns the trip into a place, at its most photographed stop and,
    /// for where the user lived or worked, for the trip's dates.
    func markAsPlace(_ trip: Trip, kind: HomePlace.Kind) {
        let stop = trip.stops.max { $0.photoCount < $1.photoCount }
        let name = stop?.name ?? trip.cities.first ?? trip.country
        let coordinate = stop.map { GeoPhoto.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
            ?? trip.coordinate
        let dated = kind != .family
        savePlace(HomePlace(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude,
                            kind: kind,
                            from: dated ? trip.startDate : nil,
                            until: dated ? trip.endDate : nil))
    }

    /// The email body for "Report a Problem" on a trip: see `TripReport`.
    func tripReportBody(for trip: Trip, problem: TripReport.Problem, details: String) async -> String {
        let photos = (try? await store.allPhotos()) ?? []
        return TripReport.body(trip: trip, problem: problem, details: details, photos: photos,
                               home: homeCoordinate, homeCountryCode: homeCountryCode,
                               places: homePlaces, system: TripReport.currentSystem)
    }

    /// Places Photrail thinks aren't travel (lived there, family or friends), for the user to
    /// confirm. Best first; the Dashboard shows the first, a trip page the one it belongs to.
    private(set) var placeSuggestions: [PlaceSuggestion] = []

    /// Suggestions answered with "It's a trip", by id.
    private var dismissedPlaceSuggestions: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "dismissedPlaceSuggestions") ?? []) {
        didSet {
            UserDefaults.standard.set(Array(dismissedPlaceSuggestions), forKey: "dismissedPlaceSuggestions")
            refreshPlaceSuggestions()
        }
    }

    private func refreshPlaceSuggestions() {
        let updated = PlaceSuggestionEngine().suggestions(trips: stats.trips, places: homePlaces,
                                                          dismissed: dismissedPlaceSuggestions)
        if updated != placeSuggestions { placeSuggestions = updated }
    }

    /// The suggestion a trip is part of, for its page.
    func placeSuggestion(for trip: Trip) -> PlaceSuggestion? {
        placeSuggestions.first { $0.tripIDs.contains(trip.id) }
    }

    func acceptPlaceSuggestion(_ suggestion: PlaceSuggestion) {
        savePlace(suggestion.place)
    }

    /// "It's a trip": never suggested again.
    func dismissPlaceSuggestion(_ suggestion: PlaceSuggestion) {
        dismissedPlaceSuggestions.insert(suggestion.id)
    }

    /// Trips and memories depend on home and the places: rebuild both.
    private func refreshAfterHomeChange() async {
        await refreshStatsWithManual()
        if let stored = try? await store.allPhotos() {
            memories = MemoriesEngine().memories(from: stored, homeCoordinate: homeCoordinate,
                                                 homeCountryCode: homeCountryCode,
                                                 places: homePlaces,
                                                 excludedPhotoIDs: excludedPhotoIDs)
        }
    }

    /// Display name for the configured home.
    var homeDisplayName: String? { homeName }

    /// Coordinate used as the origin for distance calculations — the precise home
    /// location if set, otherwise the home country's representative coordinate.
    var homeCoordinate: GeoPhoto.Coordinate? {
        if let lat = homeLatitude, let lon = homeLongitude {
            return GeoPhoto.Coordinate(latitude: lat, longitude: lon)
        }
        if let code = homeCountryCode, let country = stats.countries.first(where: { $0.id == code }) {
            return country.representativeCoordinate
        }
        return nil
    }

    /// Rebuild each country's coverage share: the areas with visited places, as a fraction of
    /// its land area.
    ///
    /// This is the same pipeline the country page draws — deliberately, because the two used
    /// to disagree. The grid used to divide bounding boxes, which reads as "the spread of your
    /// photos" and gave Belgium 80% while its own detail page said 100% off the real shapes.
    /// One formula now feeds both.
    private func refreshCountryCoverage() {
        let countries = stats.countries.filter { !$0.visitedPlaces.isEmpty }
        // Cheap enough to run per scan, but not per `stats` assignment — the same country set
        // with the same cities has the same answer.
        let signature = countries.map { "\($0.id):\($0.cities.count)" }.joined(separator: ",")
        guard signature != coverageSignature else { return }
        coverageSignature = signature
        guard !countries.isEmpty else {
            countryCoverage = [:]
            return
        }

        // Same reasoning as `flightsByTrip` below: country ids come from a code-keyed map and
        // should never repeat, but this runs from `stats.didSet` on every launch, so it must
        // not be the thing that trips.
        let placesByCountry = Dictionary(countries.map { ($0.id, $0.visitedPlaces) },
                                         uniquingKeysWith: +)
        Task { [weak self] in
            guard let self else { return }
            let areas = await regionAreas(for: Array(placesByCountry.keys))
            let shares = await Task.detached(priority: .utility) {
                var result: [String: Double] = [:]
                for (code, places) in placesByCountry {
                    result[code] = VisitedRegionBuilder.coverage(of: code, coordinates: places.map(\.coordinate),
                                                                 areas: areas[code] ?? [])?.share
                }
                return result
            }.value
            countryCoverage = shares
        }
    }

    /// The regions (or parts of them) of each country, for the "visited areas" overlay and the
    /// coverage share. Only the requested codes are read.
    func regionAreas(for codes: [String]) async -> [String: [OfflineRegions.Area]] {
        await offlineRegions.areas(for: codes)
    }

    /// What the country page tells: where in the country you were and what you did there.
    func countryStory(for country: CountryStat, trips: [Trip]) async -> CountryStory {
        let ids = Set(country.photoIDs)
        let photos = ((try? await store.allPhotos()) ?? []).filter { ids.contains($0.id) }
        let areas = await offlineRegions.areas(for: [country.id])[country.id] ?? []
        let names = await offlineRegions.names(for: country.id)
        return await Task.detached(priority: .userInitiated) {
            CountryStoryBuilder.make(country: country, trips: trips, photos: photos,
                                     areas: areas, regionNames: names)
        }.value
    }

    /// A trip's photos per place or per day, for its page.
    func tripStory(for trip: Trip) async -> TripStory {
        let photos = trip.photoIDs.isEmpty ? [] : (try? await store.allPhotos()) ?? []
        let live = isLive(trip)
        return await Task.detached(priority: .userInitiated) {
            TripStoryBuilder.make(trip: trip, photos: photos, isLive: live)
        }.value
    }

    /// Where on a continent you were, for its page.
    func continentStory(for stat: ContinentStat, trips: [Trip]) async -> ContinentStory {
        let photos = stat.photoCount > 0 ? (try? await store.allPhotos()) ?? [] : []
        let outlines = await offlineGeocoder.outlines()
        let home = homeCountryCode
        return await Task.detached(priority: .userInitiated) {
            ContinentStoryBuilder.make(continent: stat.continent, countries: stat.countries, trips: trips,
                                       photos: photos, outlines: outlines, homeCode: home)
        }.value
    }

    /// Each time you were at a wonder, for its page.
    func wonderStory(for stat: WonderStat) async -> WonderStory {
        let photos = stat.photoIDs.isEmpty ? [] : (try? await store.allPhotos()) ?? []
        let trips = stats.trips
        return await Task.detached(priority: .userInitiated) {
            WonderStoryBuilder.make(stat: stat, trips: trips, photos: photos)
        }.value
    }

    /// Outer border rings per country, for the world poster. Only the requested codes are loaded.
    func borderRings(for codes: [String]) async -> [String: [[CLLocationCoordinate2D]]] {
        var result: [String: [[CLLocationCoordinate2D]]] = [:]
        for code in Set(codes) {
            let rings = await offlineGeocoder.borderRings(for: code)
            guard !rings.isEmpty else { continue }
            result[code] = rings.map { ring in
                ring.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            }
        }
        return result
    }

    /// How much of a country you've covered, 0…1 — the same number its detail page shows.
    /// Nil until `refreshCountryCoverage()` has run, or when there's nothing to show.
    func coverage(for country: CountryStat) -> Double? { countryCoverage[country.id] }

    /// Countries ranked by number of distinct trips (excluding home).
    var mostVisitedCountries: [CountryStat] {
        stats.countries
            .filter { $0.id != homeCountryCode }
            .sorted { ($0.tripCount, $0.photoCount) > ($1.tripCount, $1.photoCount) }
    }

    /// The trip furthest from the user's home (nil until home is set).
    var furthestTrip: FurthestTrip? {
        guard let home = homeCoordinate else { return nil }
        let homeLocation = CLLocation(latitude: home.latitude, longitude: home.longitude)

        let best = stats.trips
            .map { trip -> (Trip, Double) in
                let loc = CLLocation(latitude: trip.coordinate.latitude, longitude: trip.coordinate.longitude)
                return (trip, homeLocation.distance(from: loc) / 1000)
            }
            .max { $0.1 < $1.1 }

        return best.map { FurthestTrip(trip: $0.0, distanceKm: $0.1) }
    }

    /// The trip with the highest average steps per day, or nil when there is nothing honest to
    /// show. Resolved against the current trips, so a cached winner whose trip no longer exists
    /// simply disappears rather than pointing at a ghost.
    var mostActiveTrip: MostActiveTrip? {
        guard insightsEnabled,
              let record = mostActiveRecord,
              let trip = stats.trips.first(where: { $0.id == record.tripID })
        else { return nil }
        return MostActiveTrip(trip: trip, activity: record)
    }

    /// The trip with the most floors climbed. Same shape as `mostActiveTrip`.
    ///
    /// Deliberately *not* suppressed when the same trip also tops the step count: ranking by
    /// total means a long trip often wins both, and hiding the card would leave a hole in the
    /// row rather than the second, differently-measured fact it is there to show.
    var mostClimbedTrip: MostClimbedTrip? {
        guard insightsEnabled,
              let record = mostClimbedRecord,
              let trip = stats.trips.first(where: { $0.id == record.tripID })
        else { return nil }
        return MostClimbedTrip(trip: trip, floors: record.value)
    }

    /// How much a trip moved you, blended across every signal the cheap sweep has.
    ///
    /// Each divisor is what one comparably hard day looks like in that channel — roughly
    /// 2,000 steps, 3 floors, 75 kcal or 6 workout minutes per point — so no single signal can
    /// run away with the ranking, and a trip missing one entirely (no Watch, so no calories) is
    /// still ranked fairly on the rest rather than dropped.
    static func activityScore(_ record: TripActivityRecord) -> Double {
        Double(record.steps) / 2_000
            + Double(record.flights) / 3
            + Double(record.kcal) / 75
            + Double(record.workoutMinutes) / 6
    }

    /// Picks the most active trip: the highest blended score, with the same two guards as
    /// `rankTrips` — a superlative needs a field of at least two, and the winner has to clear
    /// a floor so a trip whose window caught one stray sample cannot take the crown.
    private static func rankMostActive(_ activity: [TripActivityRecord]) -> TripActivityRecord? {
        guard activity.count >= 2,
              let best = activity.max(by: { activityScore($0) < activityScore($1) }),
              activityScore(best) >= 10
        else { return nil }
        return best
    }

    /// Picks the winner from one of the sweep's trip totals, subject to two guards:
    /// a superlative needs a field of at least two, and a trip whose window caught one stray
    /// sample should not take the crown off the back of it.
    ///
    /// Ranked by trip total, not per day. Per-day averages were tried first and read badly: a
    /// single-day trip is one exceptional day with nothing to average it down, so day trips swept
    /// both cards while a fortnight of real walking lost. Totals reward the trip that actually
    /// added up to the most, which is what a lifetime superlative should mean.
    private static func rankTrips(_ totals: [String: Int], minimum: Int) -> TripSuperlativeRecord? {
        guard totals.count >= 2,
              let best = totals.max(by: { $0.value < $1.value }),
              best.value >= minimum
        else { return nil }
        return TripSuperlativeRecord(tripID: best.key, value: best.value)
    }

    /// True whenever a scan is running or queued — used to schedule/cancel BGProcessingTask.
    var isScanNeeded: Bool {
        switch scanProgress {
        case .scanning, .resolvingCountries, .geocoding: return true
        default: return false
        }
    }

    var hasSeenOnboarding: Bool {
        get { UserDefaults.standard.bool(forKey: "hasSeenOnboarding") }
        set { UserDefaults.standard.set(newValue, forKey: "hasSeenOnboarding") }
    }

    /// One-time gate for the post-onboarding "map reveal" celebration. Only genuinely-new
    /// users see it; existing users updating the app skip straight to the dashboard.
    var hasSeenMapReveal: Bool {
        get { UserDefaults.standard.bool(forKey: "hasSeenMapReveal") }
        set { UserDefaults.standard.set(newValue, forKey: "hasSeenMapReveal") }
    }

    private let scanService = PhotoScanService()
    private let offlineCityGeocoder = OfflineCityGeocoder()
    private let offlineGeocoder = OfflineCountryGeocoder()
    private let offlineRegions = OfflineRegions()
    private let offlineCoastline = OfflineCoastline()
    private let offlinePlaces = OfflinePlaces()
    private let photoCurator = PhotoCurator()
    private let store: PhotoStore
    private let statsEngine = StatisticsEngine()
    private let healthKit = HealthKitService()
    private let insightsEngine = TravelInsightsEngine()

    private let changeTokenKey = "lastChangeToken"
    private let datasetVersionKey = "datasetVersion"
    // Single version for all bundled geo datasets (countries.geojson, cities1000.tsv, …).
    // Lives in Version.xcconfig (DATASET_VERSION), read from Info.plist; bumping it forces a
    // one-time re-resolution of every photo's country and city on the next scan.
    private static let datasetVersion =
        (Bundle.main.object(forInfoDictionaryKey: "DatasetVersion") as? String).flatMap(Int.init) ?? 1

    // Tracks the active foreground scan task so we can cancel it on background
    private var foregroundScanTask: Task<Void, Never>?
    // Incremented on every new scan; progress closures from a cancelled scan bail when mismatched
    private var scanGeneration = 0
    // Country codes already encountered during the current scan (seeded from the store).
    private var scanSeenCountryCodes: Set<String> = []

    // Persisted set of countries we've already sent a "new country" notification for.
    private let notifiedCountryCodesKey = "notifiedCountryCodes"
    private var notifiedCountryCodes: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: notifiedCountryCodesKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: notifiedCountryCodesKey) }
    }

    init(store: PhotoStore) {
        self.store = store
        let loadedCountry = UserDefaults.standard.string(forKey: "homeCountryCode")
        let loadedName = UserDefaults.standard.string(forKey: "homeName")
        let loadedLat = UserDefaults.standard.object(forKey: "homeLatitude") as? Double
        let loadedLon = UserDefaults.standard.object(forKey: "homeLongitude") as? Double
        UserDefaults.standard.removeObject(forKey: "homeCityID")   // retired: home is now a Maps coordinate
        // Clean cutover: the legacy home only stored a country code (no coordinate). Clear it
        // fully so the user re-picks via Maps search — otherwise the dangling code hides the
        // "set home" prompt while the display name shows nothing. (Property observers don't
        // fire during init, so the stale keys are removed from UserDefaults explicitly.)
        let legacyHome = loadedCountry != nil && (loadedLat == nil || loadedLon == nil)
        if legacyHome {
            for key in ["homeCountryCode", "homeName", "homeLatitude", "homeLongitude"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        self.homeCountryCode = legacyHome ? nil : loadedCountry
        self.homeName = legacyHome ? nil : loadedName
        self.homeLatitude = legacyHome ? nil : loadedLat
        self.homeLongitude = legacyHome ? nil : loadedLon
        self.profileEmoji = UserDefaults.standard.string(forKey: "profileEmoji") ?? "🧭"
        if let data = UserDefaults.standard.data(forKey: personalityCacheKey),
           let cached = try? JSONDecoder().decode(TravelPersonalityProfile.self, from: data) {
            self.personalityProfile = cached
        }
        self.suggestionState = TripSuggestionStore.load()
        self.mostActiveRecord = TripSuperlativeStore.load(TripActivityRecord.self,
                                                          for: TripSuperlativeStore.mostActive)
        self.mostClimbedRecord = TripSuperlativeStore.load(TripSuperlativeRecord.self,
                                                          for: TripSuperlativeStore.mostClimbed)
        if let data = UserDefaults.standard.data(forKey: "manualTrips"),
           let decoded = try? JSONDecoder().decode([ManualTrip].self, from: data) {
            self.manualTrips = decoded
        } else {
            self.manualTrips = Self.migrateLegacyManualCountries()
        }
        if let data = UserDefaults.standard.data(forKey: "plannedTrips"),
           let decoded = try? JSONDecoder().decode([PlannedTrip].self, from: data) {
            self.plannedTrips = decoded
        }
        self.excludedPhotoIDs = ExcludedPhotosStore.load()
        if let enabled = UserDefaults.standard.object(forKey: "travelNudgesEnabled") as? Bool {
            self.travelNudgesEnabled = enabled
        }
        if let shown = UserDefaults.standard.object(forKey: "mapShowCountries") as? Bool {
            self.mapShowCountries = shown
        }
        self.mapShowWonders = UserDefaults.standard.bool(forKey: "mapShowWonders")
        self.mapShowVisitedAreas = UserDefaults.standard.bool(forKey: "mapShowVisitedAreas")
        self.insightsEnabled = UserDefaults.standard.bool(forKey: "insightsEnabled")
        self.insightsPromptDismissed = UserDefaults.standard.bool(forKey: "insightsPromptDismissed")
        self.untaggedPhotoNoticeDismissed = UserDefaults.standard.bool(forKey: "untaggedPhotoNoticeDismissed")
#if DEBUG
        self.forceUntaggedPhotoNotice = UserDefaults.standard.bool(forKey: "forceUntaggedPhotoNotice")
#endif
        self.explorerRarity = UserDefaults.standard.integer(forKey: "explorerRarity")
        self.unlockedAchievementIDs = AchievementStore.load()
        self.gameCenterEnabled = UserDefaults.standard.bool(forKey: "gameCenterEnabled")
        self.dailyPostcardEnabled = UserDefaults.standard.object(forKey: "dailyPostcardEnabled") as? Bool ?? true
        // Skip the onboarding flash on relaunch: if the user already onboarded,
        // start straight on the dashboard. The async permission check still runs
        // and will redirect to .permissionDenied if access was revoked.
        if UserDefaults.standard.bool(forKey: "hasSeenOnboarding") {
            self.navState = .dashboard
        }

        // Resolve the IAP entitlement (product, current entitlements, grandfathering) and
        // republish widget stats whenever it changes.
        storeService.onEntitlementChange = { [weak self] in self?.publishWidgetStats() }
        Task { [weak self] in
            await self?.storeService.start()
            self?.publishWidgetStats()
        }
    }

    /// In-memory instance for SwiftUI previews.
    @MainActor static var preview: AppViewModel {
        let container = try! ModelContainer(
            for: StoredPhoto.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let vm = AppViewModel(store: PhotoStore(modelContainer: container))
        vm.stats = .mock
        return vm
    }

    // MARK: - Achievements

    /// Re-evaluate every achievement against the current stats. Persists the unlocked set
    /// and queues genuinely-new unlocks for celebration. The very first evaluation after
    /// install/update adopts existing progress *silently* — so upgrading users don't get a
    /// stack of toasts for milestones they passed long ago.
    private func checkAchievements() {
        let currently = Set(AchievementCatalog.all.filter { $0.isUnlocked(stats) }.map(\.id))
        let newlyUnlocked = currently.subtracting(unlockedAchievementIDs)
        unlockedAchievementIDs.formUnion(currently)
        AchievementStore.save(unlockedAchievementIDs)

        guard UserDefaults.standard.bool(forKey: "achievementsInitialized") else {
            UserDefaults.standard.set(true, forKey: "achievementsInitialized")
            return   // seed silently on first run
        }
        guard !newlyUnlocked.isEmpty else { return }
        achievementQueue.append(contentsOf: AchievementCatalog.all.filter { newlyUnlocked.contains($0.id) })
    }

    /// Dismiss the achievement toast currently on screen and advance to the next, if any.
    func dismissTopAchievement() {
        if !achievementQueue.isEmpty { achievementQueue.removeFirst() }
    }

    /// Dismiss every queued achievement at once — the banner announced them as a group.
    func dismissAllAchievements() {
        achievementQueue.removeAll()
    }

    /// Open the achievements list from the banner, considering them all announced.
    func openAchievements() {
        achievementQueue.removeAll()
        presentedAchievements = true
    }

    // MARK: - Entry points

    // MARK: - Manual trips

    /// A representative coordinate inside a country (offline geocoder), used to bias the
    /// manual place search toward the selected country.
    func representativeCoordinate(for code: String) async -> (latitude: Double, longitude: Double)? {
        await offlineGeocoder.representativeCoordinate(for: code)
    }

    /// Add (or replace) a hand-entered trip, then refresh stats so its countries and places
    /// show everywhere. Fills in a representative coordinate for any country missing one.
    func saveManualTrip(_ trip: ManualTrip) {
        Task {
            var trip = trip
            for i in trip.countries.indices where trip.countries[i].latitude == nil {
                if let coord = await offlineGeocoder.representativeCoordinate(for: trip.countries[i].code) {
                    trip.countries[i].latitude = coord.latitude
                    trip.countries[i].longitude = coord.longitude
                }
            }
            if let idx = manualTrips.firstIndex(where: { $0.id == trip.id }) {
                manualTrips[idx] = trip
            } else {
                manualTrips.append(trip)
            }
            await refreshStatsWithManual()
        }
    }

    func removeManualTrip(id: String) {
        manualTrips.removeAll { $0.id == id }
        Task { await refreshStatsWithManual() }
    }

    /// The manual trip backing a synthesized `Trip`, if any — for the editor.
    func manualTrip(for trip: Trip) -> ManualTrip? {
        guard let id = trip.manualTripID else { return nil }
        return manualTrips.first { $0.id == id }
    }

    /// True when a country code only exists because of a manual entry (no photos).
    func isManualCountry(_ code: String) -> Bool {
        let fromManual = manualTrips.contains { $0.countryCodes.contains(code) }
        let fromPhotos = stats.countries.contains { $0.id == code && $0.photoCount > 0 }
        return fromManual && !fromPhotos
    }

    /// One-time migration of the old "manual countries" feature into single-country,
    /// undated manual trips, so nobody loses data. Persists the result and clears the old key.
    private static func migrateLegacyManualCountries() -> [ManualTrip] {
        struct LegacyManualCountry: Decodable {
            let code: String; let name: String; let flag: String
            let latitude: Double?; let longitude: Double?
        }
        guard let data = UserDefaults.standard.data(forKey: "manualCountries"),
              let legacy = try? JSONDecoder().decode([LegacyManualCountry].self, from: data),
              !legacy.isEmpty else { return [] }

        let trips = legacy.map { c in
            ManualTrip(id: UUID().uuidString, name: nil, startDate: nil, endDate: nil,
                       countries: [.init(code: c.code, name: c.name, flag: c.flag,
                                         latitude: c.latitude, longitude: c.longitude, places: [])])
        }
        if let encoded = try? JSONEncoder().encode(trips) {
            UserDefaults.standard.set(encoded, forKey: "manualTrips")
        }
        UserDefaults.standard.removeObject(forKey: "manualCountries")
        return trips
    }

    // MARK: - Excluded photos

    /// True when a photo is currently excluded from all stats.
    func isPhotoExcluded(_ id: String) -> Bool {
        excludedPhotoIDs.contains(id)
    }

    /// Exclude one or more photos: they're dropped from every stat, trip, city, country
    /// and memory. Persisted and reversible.
    func excludePhotos(ids: [String]) {
        guard !ids.isEmpty else { return }
        excludedPhotoIDs.formUnion(ids)
        ExcludedPhotosStore.save(excludedPhotoIDs)
        Task { await refreshStatsWithManual() }
    }

    /// Restore previously excluded photos so they count again everywhere.
    func includePhotos(ids: [String]) {
        guard !ids.isEmpty else { return }
        excludedPhotoIDs.subtract(ids)
        ExcludedPhotosStore.save(excludedPhotoIDs)
        Task { await refreshStatsWithManual() }
    }

    /// Toggle a single photo's exclusion — convenient for the full-screen viewer.
    func togglePhotoExcluded(_ id: String) {
        if excludedPhotoIDs.contains(id) { includePhotos(ids: [id]) }
        else { excludePhotos(ids: [id]) }
    }

    /// Give a trip a custom name (or clear it with an empty string) and recompute so the
    /// new title shows everywhere — lists, detail, and share cards.
    func renameTrip(_ name: String, tripID: String) {
        TripNameStore.setName(name, for: tripID)
        Task { await refreshStatsWithManual() }
    }

    // MARK: - HealthKit Insights

    /// A signature of the trip's photo set, so cached insights are invalidated when it changes.
    static func insightsSignature(for trip: Trip) -> String {
        "v5-\(trip.photoIDs.count)-\(Int(trip.startDate.timeIntervalSince1970))-\(Int(trip.endDate.timeIntervalSince1970))"
    }

    /// Whether Health may have more to say about a trip than its cached insights do.
    ///
    /// The cache is keyed on the trip's photos, but Health keeps filling in a trip's dates
    /// while it's under way, and for a while after: a Watch workout can take hours to reach
    /// the phone. So until two days after the trip's last day, a result older than ten
    /// minutes is recomputed. After that it is final. This also repairs results cached
    /// mid-trip by earlier versions, which never refreshed.
    static func insightsMayBeOutdated(_ insights: TripInsights, trip: Trip, now: Date) -> Bool {
        let calendar = Calendar.current
        guard let settled = calendar.date(byAdding: .day, value: 2,
                                          to: calendar.startOfDay(for: trip.endDate)) else { return false }
        return insights.computedAt < settled && now.timeIntervalSince(insights.computedAt) > 10 * 60
    }

    /// Fresh cached insights for a trip, or nil if none / stale.
    func cachedInsights(for trip: Trip) -> TripInsights? {
        TripInsightsStore.insights(for: trip.id, signature: Self.insightsSignature(for: trip))
    }

    /// Turn on the Insights module and present the Health permission sheet.
    /// Returns whether the authorization request completed (not whether reads were granted —
    /// HealthKit hides that; callers detect denial as "no data").
    func enableInsights() async -> Bool {
        insightsEnabled = true
        let granted = await healthKit.requestAuthorization()
        // Fold the newly-available Health signals into the lifetime personality.
        await recomputePersonality()
        return granted
    }

    /// Guards against several trips asking at once on the same launch.
    private var didRefreshHealthAuthorization = false

    /// Asks for any Health types the app has started reading since the user last saw the sheet,
    /// and throws away the insights cache when it does.
    ///
    /// Both halves are needed. iOS never re-presents the sheet for a type added after the user
    /// granted access, so `workoutRoute` — added late — was never authorised for existing users
    /// and every workout came back without its GPS track. And the cache is keyed on the trip's
    /// photos and dates, not on what Health returned, so the routeless chapters would survive
    /// the new permission indefinitely. Reinstalling the app happened to fix both at once; this
    /// is so nobody has to.
    private func refreshHealthAuthorizationIfNeeded() async {
        guard !didRefreshHealthAuthorization,
              insightsEnabled,
              HealthKitService.needsAuthorizationRefresh else { return }
        didRefreshHealthAuthorization = true
        guard await healthKit.requestAuthorization() else { return }
        TripInsightsStore.clearAll()
    }

    /// Compute (or reuse cached) insights for a trip. HealthKit queries run inside the
    /// service actor, off the main actor; the pure engine assembles the result.
    func computeInsights(for trip: Trip) async -> TripInsights {
        await refreshHealthAuthorizationIfNeeded()
        let signature = Self.insightsSignature(for: trip)
        if let cached = cachedInsights(for: trip),
           !Self.insightsMayBeOutdated(cached, trip: trip, now: Date()) { return cached }

        // The detail page and its insights section ask at the same moment; share one read.
        let key = "\(trip.id)|\(signature)"
        if let running = insightsInFlight[key] { return await running.value }
        let task = Task { await buildInsights(for: trip, signature: signature) }
        insightsInFlight[key] = task
        let result = await task.value
        insightsInFlight[key] = nil
        return result
    }

    @ObservationIgnored private var insightsInFlight: [String: Task<TripInsights, Never>] = [:]

    private func buildInsights(for trip: Trip, signature: String) async -> TripInsights {
        let now = Date()
        guard HealthKitService.isAvailable, insightsEnabled else {
            return .empty(tripID: trip.id, signature: signature, authorized: false, at: now)
        }

        // The trip's photos (dates + coordinates) for HR matching and workout grouping.
        let idSet = Set(trip.photoIDs)
        let photos = ((try? await store.allPhotos()) ?? []).filter { idSet.contains($0.id) }

        // Query the full calendar span of the trip (pads to whole days for morning workouts etc.).
        let cal = Calendar.current
        let windowStart = cal.startOfDay(for: trip.startDate)
        let windowEnd = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: trip.endDate)) ?? trip.endDate

        let heartRate = await healthKit.heartRateSamples(start: windowStart, end: windowEnd)
        let flights = await healthKit.flightsClimbed(start: windowStart, end: windowEnd)
        let energy = await healthKit.activeEnergyKcal(start: windowStart, end: windowEnd)
        let steps = await healthKit.steps(start: windowStart, end: windowEnd)
        let workouts = await healthKit.workouts(start: windowStart, end: windowEnd)

        // Restrict the Excitement Meter to photos the user likely captured themselves.
        let authored = await PhotoAuthorship().likelyAuthored(assetIDs: Array(idSet))

        let insights = insightsEngine.build(
            trip: trip, signature: signature, authorized: true, photos: photos,
            heartRate: heartRate, flightsClimbed: flights, activeEnergyKcal: energy,
            steps: steps, workouts: workouts, authoredPhotoIDs: authored,
            activeSpan: trip.startDate...max(trip.endDate, isLive(trip) ? now : trip.endDate),
            now: now)
        TripInsightsStore.save(insights)
        return insights
    }

    /// What one cheap Health sweep of a trip yields. `direction` feeds the lifetime personality
    /// tilt; `activity` feeds the "Most active" and "Most climbed" highlights. Both come out of
    /// the same handful of aggregates, so neither costs the other anything.
    struct TripHealthSweep: Sendable {
        let direction: TravelCategoryScores?   // nil when there is no directional signal
        let activity: TripActivityRecord?      // nil when Health has nothing for these dates
    }

    /// A trip's Health signals, for the lifetime personality tilt and the activity ranking.
    /// Cheap by design — three statistics queries + a route-less workout fetch, all on the
    /// HealthKit actor (off the main thread). No photos, heart rate, routes, or authorship.
    private func healthSweep(for trip: Trip) async -> TripHealthSweep {
        let cal = Calendar.current
        let windowStart = cal.startOfDay(for: trip.startDate)
        let windowEnd = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: trip.endDate)) ?? trip.endDate

        let flights = await healthKit.flightsClimbed(start: windowStart, end: windowEnd)
        let steps = await healthKit.steps(start: windowStart, end: windowEnd)
        // The one query this sweep didn't already make. Watch-only in practice, which is why
        // it is a contributor to the activity blend rather than the whole of it.
        let energy = await healthKit.activeEnergyKcal(start: windowStart, end: windowEnd)
        let workouts = await healthKit.workouts(start: windowStart, end: windowEnd, includeRoutes: false)

        let days = max(1, (cal.dateComponents([.day], from: trip.startDate, to: trip.endDate).day ?? 0) + 1)
        // Still per day for the personality tilt: that blend compares trips of any length
        // against fixed thresholds, so it needs a rate rather than a total.
        let avgSteps = steps.map { Double($0) / Double(days) }
        let activityKeys = workouts.map { TravelInsightsEngine.activity(for: $0.activityRawValue).key }

        let direction = TravelPersonalityEngine.healthDirection(
            flightsClimbed: flights, averageStepsPerDay: avgSteps, workoutActivityKeys: activityKeys)
        let workoutMinutes = workouts.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
        let activity = TripActivityRecord(tripID: trip.id,
                                          steps: steps ?? 0,
                                          flights: flights ?? 0,
                                          kcal: Int((energy ?? 0).rounded()),
                                          workoutMinutes: Int(workoutMinutes.rounded()),
                                          workoutCount: workouts.count)
        // A trip can legitimately have steps but no directional tilt, so the two are nil-ed
        // independently — the personality blend keeps the exact gate it had before.
        return TripHealthSweep(direction: direction.total > 0 ? direction : nil,
                               activity: Self.activityScore(activity) > 0 ? activity : nil)
    }

    private func refreshStatsWithManual() async {
        let photos = (try? await store.allPhotos()) ?? []
        stats = statsEngine.compute(from: photos, homeCountryCode: homeCountryCode,
                                    homeCoordinate: homeCoordinate, places: homePlaces, manualTrips: manualTrips, excludedPhotoIDs: excludedPhotoIDs)
        // Excluding a photo can move a trip's first day, and with it the trip's id. Only once a
        // scan has finished: before that the stored photos can be half a reindex.
        if hasFinishedScan && !scanProgress.isActive { relinkTripData() }
        publishWidgetStats()
        indexTripsForSearch()
    }

    /// Set once a scan has run to the end this session, so the stored photos are complete.
    @ObservationIgnored private var hasFinishedScan = false

    /// False until the dashboard has something true to show: the stored trips, or the end of
    /// a scan. Until then it shows placeholders, not a "no photos" state that's about to be wrong.
    private(set) var hasLoadedStats = false

    /// Moves names, notes, flights and the rest to trips whose id changed (see `TripIdentity`),
    /// and shows a moved name right away: `TripDetector` read the names before they moved.
    private func relinkTripData() {
        guard TripIdentity.relink(stats.trips) else { return }
        var trips = stats.trips
        var changed = false
        for i in trips.indices where trips[i].id.hasPrefix("trip-") {
            let name = TripNameStore.name(for: trips[i].id)
            if name != trips[i].customName {
                trips[i].customName = name
                changed = true
            }
        }
        if changed { stats.trips = trips }
    }

    func startOnboarding() {
        if hasSeenOnboarding {
            Task { await checkPermissionAndProceed() }
        }
    }

    func completeOnboarding() {
        hasSeenOnboarding = true
        onboardedThisLaunch = true
        Task { await requestPermissionAndProceed() }
    }

    func retryPermission() {
        Task { await requestPermissionAndProceed() }
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Scene phase handling

    /// Call from the app's `.onChange(of: scenePhase)` handler.
    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            // Cancel the foreground task — BGProcessingTask will resume it later.
            foregroundScanTask?.cancel()
            foregroundScanTask = nil
        case .active:
            foregroundRevision &+= 1
            Task { await connectGameCenter(interactive: false) }
            Task { await checkTodaysPostcard() }
            // If a scan was interrupted by backgrounding, resume it now.
            switch scanProgress {
            case .scanning, .resolvingCountries, .geocoding:
                startForegroundScan()
            default:
                // The app may have sat in memory for days. Without this a trip in progress
                // only grew on a cold launch: the day's photos (and the workouts matched to
                // them) stayed invisible until the user reindexed by hand.
                Task { await scanIfLibraryChanged() }
            }
        default:
            break
        }
    }

    /// Start a scan when the photo library changed since the last one. The change token
    /// makes this cheap, so it runs on every return to the foreground.
    private func scanIfLibraryChanged() async {
        guard navState == .dashboard || navState == .mapReveal, foregroundScanTask == nil else { return }
        let current = await scanService.currentChangeToken()
        let last = UserDefaults.standard.string(forKey: changeTokenKey)
        // No token (rare) means "can't tell" — leave it to the next cold launch rather than
        // rescanning the whole library on every app switch.
        guard let current, current != last else { return }
        startForegroundScan()
    }

    // MARK: - Background task entry point (called by BGProcessingTask handler)

    /// Runs a full scan pipeline. Safe to call from a background BGProcessingTask.
    /// Respects Swift Task cancellation — the BGTask expiration handler cancels the Task.
    func runBackgroundScan() async {
        await performScan()
    }

    /// Years with any trips, most recent first.
    var tripYears: [Int] {
        let calendar = Calendar.current
        return Set(stats.trips.flatMap { [calendar.component(.year, from: $0.startDate),
                                          calendar.component(.year, from: $0.endDate)] }).sorted(by: >)
    }

    /// The years to look back on in the Me tab. The current one joins when its recap comes out.
    var recapYears: [Int] {
        let latest = YearRecapSeason.latestYear(on: Date())
        return tripYears.filter { $0 <= latest }
    }

    /// The recap to show on Today: only around year-end, and only for a year with trips.
    var seasonalRecapYear: Int? {
        YearRecapSeason.year(on: Date()).flatMap { tripYears.contains($0) ? $0 : nil }
    }

    /// The current year when it has trips and its recap isn't out yet.
    var upcomingRecapYear: Int? {
        let year = Calendar.current.component(.year, from: Date())
        return YearRecapSeason.latestYear(on: Date()) < year && tripYears.contains(year) ? year : nil
    }

    /// The recap a notification or Siri opens: the one that's out, else the last one. On a cold
    /// launch the trips may not have loaded yet, and the latest year is right then too.
    var latestRecapYear: Int {
        seasonalRecapYear ?? recapYears.first ?? YearRecapSeason.latestYear(on: Date())
    }

    /// Build the Year in Travel recap for the given year.
    /// Year-scoped: filters photos to the year and runs the same engines as the dashboard.
    func makeYearRecap(year: Int) async -> RecapModel {
        let all = (try? await store.allPhotos()) ?? []
        let yearPhotos = all.filter {
            $0.isGeocoded && Calendar.current.component(.year, from: $0.date) == year
        }
        guard !yearPhotos.isEmpty else { return .empty(year: year) }

        // Manual countries are intentionally excluded from a year recap (they have no date).
        let yearStats = statsEngine.compute(from: yearPhotos, homeCountryCode: homeCountryCode,
                                            homeCoordinate: homeCoordinate,
                                            places: homePlaces,
                                            excludedPhotoIDs: excludedPhotoIDs)

        var wonderByPhoto: [String: String] = [:]
        for wonder in yearStats.wonders {
            for id in wonder.photoIDs { wonderByPhoto[id] = wonder.wonder.id }
        }
        let pointInput = yearPhotos.map { (id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        let coast = await offlineCoastline.distancesKm(pointInput)
        let cityDist = await offlinePlaces.distancesKm(pointInput)
        let home = homeCoordinate

        let profile = TravelPersonalityEngine().makeProfile(
            photos: yearPhotos,
            wonderIDByPhoto: wonderByPhoto,
            coastalDistanceByPhoto: coast,
            cityDistanceByPhoto: cityDist,
            trips: yearStats.trips,
            home: home
        )
        let distance = Self.totalDistanceKm(trips: yearStats.trips, home: home)

        // Countries visited for the first time *ever* this year: their earliest photo
        // across the whole library falls in this year.
        var earliestByCountry: [String: Date] = [:]
        for photo in all where photo.isGeocoded {
            guard let code = photo.countryCode else { continue }
            if let existing = earliestByCountry[code] {
                if photo.date < existing { earliestByCountry[code] = photo.date }
            } else {
                earliestByCountry[code] = photo.date
            }
        }
        let newCountries: [RecapModel.CountryBadge] = yearStats.countries
            .filter { country in
                country.id != homeCountryCode &&
                earliestByCountry[country.id].map { Calendar.current.component(.year, from: $0) == year } == true
            }
            .sorted { $0.firstVisit < $1.firstVisit }
            // English names — the recap cards stay English.
            .map { .init(id: $0.id,
                         name: Locale(identifier: "en_US").localizedString(forRegionCode: $0.id) ?? $0.name,
                         flag: $0.flag) }

        // Highest point reached this year (only surfaced above 1000 m).
        var highestAltitude: Double?
        var highestAltitudePlace: String?
        var highestPeakPhotoID: String?
        // Ground altitude only, so a photo from a plane can't become the year's "peak".
        if let peak = yearPhotos.compactMap({ p in p.groundAltitude.map { ($0, p) } }).max(by: { $0.0 < $1.0 }),
           peak.0 >= 1000 {
            highestAltitude = peak.0
            highestAltitudePlace = peak.1.country.map { "\(peak.1.flagEmoji) \($0)" }

            // Look for an actual mountain photo within 1 km of the highest point.
            let peakLoc = CLLocation(latitude: peak.1.coordinate.latitude, longitude: peak.1.coordinate.longitude)
            let nearbyIDs = yearPhotos
                .filter {
                    CLLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
                        .distance(from: peakLoc) <= 1000
                }
                .prefix(40)
                .map(\.id)
            highestPeakPhotoID = await photoCurator.bestPhoto(candidateIDs: Array(nearbyIDs), subject: .mountain)
        }

        // For each seen wonder, find a photo that actually depicts it (not a nearby selfie).
        var wonderPhotos: [String: String] = [:]
        for wonderStat in yearStats.wonders where wonderStat.seen {
            // Shared with the trip film and the wonder rows, so all three agree on which photo
            // represents a place — and so the Vision pass runs once per wonder rather than once
            // per recap. `WonderCover` also picks the subject more precisely than the
            // personality engine's kind, which calls the Statue of Liberty "coastal": true of
            // the visit, and exactly wrong for choosing a photo of it.
            if let id = await WonderCover.resolve(wonderID: wonderStat.wonder.id,
                                                  candidates: wonderStat.photoIDs) {
                wonderPhotos[wonderStat.wonder.id] = id
            }
        }

        // Vision-curated best shots from across *all* the year's trips (every non-home
        // country), so the collage reflects the whole year, not just one destination.
        // Ranked on-device by aesthetics + personality match, minus people/pet/screenshots.
        // Candidates are round-robined across countries and capped so the number of Vision
        // passes stays bounded regardless of library size.
        let candidateIDs = Self.balancedCandidateIDs(
            countries: yearStats.countries.filter { $0.id != homeCountryCode },
            perCountry: 25,
            total: 120
        )
        let highlightPhotoIDs = await photoCurator.bestPhotos(
            candidateIDs: candidateIDs,
            category: profile.dominantCategory
        )

        return RecapModel.make(year: year, stats: yearStats, profile: profile,
                               photoCount: yearPhotos.count, distanceKm: distance,
                               homeCountryCode: homeCountryCode, newCountries: newCountries,
                               highestAltitude: highestAltitude, highestAltitudePlace: highestAltitudePlace,
                               highestPeakPhotoID: highestPeakPhotoID,
                               highlightPhotoIDs: highlightPhotoIDs,
                               wonderPhotos: wonderPhotos)
    }

    /// Merges photo IDs from every country into one candidate list for curation, taking up
    /// to `perCountry` from each (most-photographed countries first) and round-robining them
    /// so no single destination dominates, then capping at `total`. Keeps the number of
    /// Vision scoring passes bounded no matter how large the library is.
    private static func balancedCandidateIDs(countries: [CountryStat],
                                             perCountry: Int,
                                             total: Int) -> [String] {
        let pools = countries
            .sorted { $0.photoCount > $1.photoCount }
            .map { Self.evenlySpaced($0.photoIDs, count: perCountry) }
        var result: [String] = []
        var index = 0
        while result.count < total {
            var added = false
            for pool in pools where index < pool.count {
                result.append(pool[index])
                added = true
                if result.count >= total { break }
            }
            if !added { break }   // every pool exhausted
            index += 1
        }
        return result
    }

    /// Up to `count` items sampled evenly across `ids`, rather than the first `count`.
    /// `photoIDs` accumulates in scan order, i.e. chronologically — so taking the head of
    /// a country visited twice puts only the earlier trip in the running, and the later one
    /// can never win a slot it was never a candidate for.
    private static func evenlySpaced(_ ids: [String], count: Int) -> [String] {
        guard ids.count > count, count > 0 else { return ids }
        let step = Double(ids.count) / Double(count)
        return (0..<count).map { ids[min(Int(Double($0) * step), ids.count - 1)] }
    }

    /// Approximate total distance: round trips from home if set, else hop-to-hop between trips.
    private static func totalDistanceKm(trips: [Trip], home: GeoPhoto.Coordinate?) -> Double {
        func loc(_ c: GeoPhoto.Coordinate) -> CLLocation { CLLocation(latitude: c.latitude, longitude: c.longitude) }
        if let home {
            let h = loc(home)
            return trips.reduce(0) { $0 + h.distance(from: loc($1.coordinate)) / 1000 * 2 }
        }
        let ordered = trips.sorted { $0.startDate < $1.startDate }
        var total = 0.0
        for i in 1..<max(ordered.count, 1) where ordered.count > 1 {
            total += loc(ordered[i - 1].coordinate).distance(from: loc(ordered[i].coordinate)) / 1000
        }
        return total
    }

    /// Wipe the cache and rebuild from scratch. Use when photos' locations changed
    /// after indexing (e.g. you set the location of a downloaded image in Photos),
    /// which a normal incremental scan won't pick up since the asset id is unchanged.
    func reindex() {
        foregroundScanTask?.cancel()
        foregroundScanTask = nil
        Task {
            try? await store.deleteAll()
            UserDefaults.standard.removeObject(forKey: changeTokenKey)
            TripInsightsStore.clearAll()
            stats = .empty
            hasLoadedStats = false
            startForegroundScan()
        }
    }

    // MARK: - Permission

    private func checkPermissionAndProceed() async {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            showDashboardAndScan()
        case .denied, .restricted:
            navState = .permissionDenied
        case .notDetermined:
            navState = .onboarding
        @unknown default:
            navState = .onboarding
        }
    }

    private func requestPermissionAndProceed() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        switch status {
        case .authorized, .limited:
            showDashboardAndScan()
        case .denied, .restricted:
            navState = .permissionDenied
        default:
            navState = .permissionDenied
        }
    }

    // MARK: - Foreground scan

    private func showDashboardAndScan() {
        // Load stored stats immediately so the dashboard isn't empty
        Task {
            if let stored = try? await store.allPhotos(), !stored.isEmpty {
                stats = statsEngine.compute(from: stored, homeCountryCode: homeCountryCode, homeCoordinate: homeCoordinate, places: homePlaces, manualTrips: manualTrips, excludedPhotoIDs: excludedPhotoIDs)
                memories = MemoriesEngine().memories(from: stored, homeCoordinate: homeCoordinate,
                                                     homeCountryCode: homeCountryCode,
                                                     places: homePlaces,
                                                     excludedPhotoIDs: excludedPhotoIDs)
                publishWidgetStats()
                hasLoadedStats = true
                await refreshHomeAirports()
            }
        }
        // Quietly authorize nudges so we can celebrate new countries while traveling. Deliberately
        // *provisional*: stacking a notification prompt behind the photo-library one is the fastest
        // way to get a reflexive "Don't Allow", and the user judges the first real nudge instead.
        Task {
            await NotificationService.requestProvisionalAuthorization()
            await reschedulePlannedTripReminders()
        }
        // First-time users get the map-reveal celebration, which occupies the scan wait.
        // Everyone else drops straight into the dashboard.
        navState = hasSeenMapReveal ? .dashboard : .mapReveal
        startForegroundScan()
    }

    /// Called by `MapRevealView` when the celebration is finished (or skipped). Marks the
    /// one-time gate and animates into the dashboard.
    func finishMapReveal() {
        hasSeenMapReveal = true
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
            navState = .dashboard
        }
    }

    private func startForegroundScan() {
        guard foregroundScanTask == nil else { return }
        foregroundScanTask = Task {
            await performScan()
            foregroundScanTask = nil
        }
    }

    // MARK: - Core scan pipeline (shared by foreground and background)

    private func performScan() async {
        scanGeneration &+= 1
        let generation = scanGeneration
        let store = self.store
        do {
            scanProgress = .scanning(progress: 0, found: 0)

            // Phase 1: enumerate the library only if it changed since last time.
            // New photos are inserted as rows; existing rows (and their geocoding) are untouched.
            let currentToken = await scanService.currentChangeToken()
            let lastToken = UserDefaults.standard.string(forKey: changeTokenKey)
            let storedCount = (try? await store.totalCount()) ?? 0
            libraryImageCount = await scanService.totalImageCount()

            if storedCount == 0 || currentToken == nil || currentToken != lastToken {
                let scanned = try await scanService.fetchGeotaggedPhotos { [weak self] progress, found in
                    Task { @MainActor in
                        guard let self, self.scanGeneration == generation else { return }
                        self.scanProgress = .scanning(progress: progress, found: found)
                    }
                }
                try await store.insertNewPhotos(scanned)
                UserDefaults.standard.set(currentToken, forKey: changeTokenKey)
            }

            try Task.checkCancellation()

            let statsEngine = self.statsEngine   // Sendable; captured so we can compute off-main

            // Did any bundled dataset change since this install last resolved? Checked once
            // up front; drives both the country re-resolution (Phase 2a) and the city reset
            // (Phase 3a). The new version is persisted only after both complete, so a
            // cancelled scan safely re-runs the migration next time.
            let datasetChanged =
                UserDefaults.standard.integer(forKey: datasetVersionKey) != Self.datasetVersion

            // Phase 2a: if a dataset changed, silently re-resolve countries for all
            // already-geocoded photos so stale codes from an older dataset are corrected.
            if datasetChanged {
                let resolved = ((try? await store.allPhotos()) ?? []).filter { $0.isGeocoded }
                try await resolveCountries(resolved, generation: generation,
                                           statsEngine: statsEngine, homeCode: homeCountryCode, notify: false)
            }

            // Seed the set of countries already known so new-country detection starts clean.
            let stored = (try? await store.allPhotos()) ?? []
            stats = statsEngine.compute(from: stored, homeCountryCode: homeCountryCode, homeCoordinate: homeCoordinate, places: homePlaces, manualTrips: manualTrips, excludedPhotoIDs: excludedPhotoIDs)
            scanSeenCountryCodes = Set(stored.compactMap { $0.isGeocoded ? $0.countryCode : nil })

            // Phase 2b: resolve countries OFFLINE for new photos (instant, no network).
            let pending = (try? await store.photosNeedingCountry()) ?? []
            try await resolveCountries(pending, generation: generation,
                                       statsEngine: statsEngine, homeCode: homeCountryCode, notify: true)

            // Phase 3a: if a dataset changed, reset every photo's city so the offline resolver
            // re-runs for all of them below (replacing any stale names, e.g. from the old
            // online CLGeocoder pass).
            if datasetChanged {
                try await store.resetCityResolution()
            }

            // Phase 3: enrich with city names offline from the bundled cities1000 dataset.
            try await resolveCities(generation: generation, statsEngine: statsEngine, homeCode: homeCountryCode)

            // Both dataset migrations are complete — record the version so they don't re-run.
            if datasetChanged {
                UserDefaults.standard.set(Self.datasetVersion, forKey: datasetVersionKey)
            }

            await completeScan()

        } catch is CancellationError {
            // Cancelled because the app moved to background — every completed geocode
            // is already persisted row-by-row, so there is nothing to flush.
        } catch {
            scanProgress = .failed(error.localizedDescription)
            hasLoadedStats = true
        }
    }

    /// Offline country resolution for a set of photos, in chunks so the UI updates
    /// as we go. `notify` fires new-country notifications (only for genuinely new
    /// photos — suppressed during a dataset re-resolution of existing photos).
    private func resolveCountries(_ pending: [GeoPhoto],
                                  generation: Int,
                                  statsEngine: StatisticsEngine,
                                  homeCode: String?,
                                  notify: Bool) async throws {
        let store = self.store
        let offline = self.offlineGeocoder
        guard !pending.isEmpty else { return }

        let total = pending.count
        scanProgress = .resolvingCountries(progress: 0, total: total)

        var processed = 0
        for chunk in pending.chunked(into: 500) {
            try Task.checkCancellation()

            let input = chunk.map { (id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
            let matches = await offline.resolve(input)

            // Build persistence rows + ordered list for new-country detection.
            var rows: [(id: String, country: String?, countryCode: String?)] = []
            var detected: [GeoPhoto] = []
            for (index, result) in matches.enumerated() {
                let (id, match) = result
                let code = match?.code
                let name = code.flatMap { Locale.current.localizedString(forRegionCode: $0) } ?? match?.fallbackName
                rows.append((id: id, country: name, countryCode: code))

                var photo = chunk[index]
                photo.country = name
                photo.countryCode = code
                photo.isGeocoded = true
                detected.append(photo)
            }

            try await store.applyCountries(rows)

            processed += chunk.count
            let snapshot = statsEngine.compute(from: (try? await store.allPhotos()) ?? [], homeCountryCode: homeCode, homeCoordinate: homeCoordinate, places: homePlaces, manualTrips: manualTrips, excludedPhotoIDs: excludedPhotoIDs)
            let progress = Double(processed) / Double(total)
            await MainActor.run {
                guard self.scanGeneration == generation else { return }
                self.scanProgress = .resolvingCountries(progress: progress, total: total)
                self.stats = snapshot
                if notify { for photo in detected { self.handlePossibleNewCountry(photo) } }
            }
        }

        // Core features are done — publish to widgets immediately.
        publishWidgetStats()
    }

    /// Phase 3 — offline city enrichment from the bundled `cities1000` dataset.
    /// No network, no rate limit: every photo is matched to its nearest city in memory,
    /// so even very large libraries resolve near-instantly.
    private func resolveCities(generation: Int, statsEngine: StatisticsEngine, homeCode: String?) async throws {
        let store = self.store
        let pending = (try? await store.photosNeedingCity()) ?? []
        guard !pending.isEmpty else { return }

        let total = pending.count
        scanProgress = .geocoding(progress: 0, total: total)

        var done = 0
        for chunk in pending.chunked(into: 1000) {
            try Task.checkCancellation()
            let input = chunk.map { (id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
            let results = await offlineCityGeocoder.resolve(input)
            for result in results {
                try? await store.applyCity(id: result.id, city: result.city, hasLocality: result.hasLocality)
            }
            done += chunk.count
            let snapshot = statsEngine.compute(from: (try? await store.allPhotos()) ?? [], homeCountryCode: homeCode, homeCoordinate: homeCoordinate, places: homePlaces, manualTrips: manualTrips, excludedPhotoIDs: excludedPhotoIDs)
            let progress = Double(done) / Double(total)
            await MainActor.run {
                guard self.scanGeneration == generation else { return }
                self.scanProgress = .geocoding(progress: progress, total: total)
                self.stats = snapshot
            }
        }

        try Task.checkCancellation()
        let finalPhotos = (try? await store.allPhotos()) ?? []
        stats = statsEngine.compute(from: finalPhotos, homeCountryCode: homeCode, homeCoordinate: homeCoordinate, places: homePlaces, manualTrips: manualTrips, excludedPhotoIDs: excludedPhotoIDs)
        memories = MemoriesEngine().memories(from: finalPhotos, homeCoordinate: homeCoordinate,
                                             homeCountryCode: homeCode,
                                             places: homePlaces,
                                             excludedPhotoIDs: excludedPhotoIDs)
    }

    // MARK: - Travel nudges

    private let lastNudgeDateKey = "lastNudgeDate"
    private let notifiedTripIDsKey = TripUserData.notifiedTripsKey
    private let notifiedRecapYearsKey = "notifiedRecapYears"

    /// Decide, after a scan, whether to send a (single) tasteful nudge. Conservative:
    /// at most one reactive nudge per 7 days, each thing announced only once.
    private func runNudges() async {
        guard travelNudgesEnabled else { return }
        await maybeNudgeTripReady()
        await maybeScheduleYearRecap()
    }

    /// "Your trip is ready" once you're home from a notable, recent trip.
    private func maybeNudgeTripReady() async {
        // Global 7-day cap on reactive nudges.
        if let last = UserDefaults.standard.object(forKey: lastNudgeDateKey) as? Date,
           Date().timeIntervalSince(last) < 7 * 86_400 { return }

        var notified = Set(UserDefaults.standard.stringArray(forKey: notifiedTripIDsKey) ?? [])
        let now = Date()
        // A trip that ended a couple days ago (likely home), still fresh, and worth sharing.
        let candidate = stats.trips.first { trip in
            let daysSinceEnd = now.timeIntervalSince(trip.endDate) / 86_400
            return daysSinceEnd >= 2 && daysSinceEnd <= 14
                && trip.photoCount >= 12
                && !notified.contains(trip.id)
        }
        guard let trip = candidate else { return }

        notified.insert(trip.id)
        UserDefaults.standard.set(Array(notified), forKey: notifiedTripIDsKey)
        UserDefaults.standard.set(now, forKey: lastNudgeDateKey)
        await NotificationService.notifyTripReady(tripID: trip.id, flag: trip.flag, country: trip.displayName)
    }

    /// Plan the "Year in Travel is ready" nudge for the evening the recap comes out, as soon as
    /// the year has a trip. Someone who first opens the app while the recap is already out gets
    /// it straight away. Once per year.
    private func maybeScheduleYearRecap() async {
        let year = YearRecapSeason.yearToNotify(on: Date())
        var years = Set(UserDefaults.standard.stringArray(forKey: notifiedRecapYearsKey) ?? [])
        guard !years.contains(String(year)), tripYears.contains(year) else { return }
        // Without permission nothing was planned, so try again after a later scan.
        guard await NotificationService.scheduleYearRecap(year: year) else { return }
        years.insert(String(year))
        UserDefaults.standard.set(Array(years), forKey: notifiedRecapYearsKey)
    }

    /// Nudges were turned off: take back a planned recap notification, and forget it so that
    /// turning nudges on again plans it anew.
    private func cancelPlannedYearRecap() async {
        let cancelled = await NotificationService.cancelYearRecaps()
        guard !cancelled.isEmpty else { return }
        let years = Set(UserDefaults.standard.stringArray(forKey: notifiedRecapYearsKey) ?? [])
        UserDefaults.standard.set(Array(years.subtracting(cancelled)), forKey: notifiedRecapYearsKey)
    }

    /// Fire a "new country" notification when a photo taken *today* is the first
    /// we've ever seen in its country. Processing in ascending date order means a
    /// country visited earlier already seeded `scanSeenCountryCodes`, so only a
    /// genuinely new-and-current trip triggers a notification (no initial-import spam).
    private func handlePossibleNewCountry(_ photo: GeoPhoto) {
        guard photo.isGeocoded,
              let code = photo.countryCode, !code.isEmpty,
              let name = photo.country else { return }

        let alreadySeen = scanSeenCountryCodes.contains(code)
        scanSeenCountryCodes.insert(code)

        guard travelNudgesEnabled,                           // master switch
              !alreadySeen,                                  // first sighting in this scan
              Calendar.current.isDateInToday(photo.date),    // taken today
              !notifiedCountryCodes.contains(code)           // not already notified
        else { return }

        var notified = notifiedCountryCodes
        notified.insert(code)
        notifiedCountryCodes = notified

        let flag = photo.flagEmoji
        Task { await NotificationService.notifyNewCountry(code: code, name: name, flag: flag) }
    }

    /// Publish the current trips to Spotlight, off the main actor.
    ///
    /// Called from the same two places as `publishWidgetStats()` — the points where stats are
    /// *final*. Deliberately not from `stats.didSet`, which fires once per geocoding chunk.
    private func indexTripsForSearch() {
        let trips = stats.trips
        Task.detached(priority: .utility) { await TripSearchIndexer.reindex(trips: trips) }
    }

    /// Publish the current stats to the shared App Group container and refresh widgets.
    private func publishWidgetStats() {
        // Also on every scan, so a plan that started or ended since the last change rolls over.
        publishCountdownWidget()
        WidgetSharedStore.save(stats.widgetSnapshot(hasLifetime: hasLifetime))
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Recompute the travel personality profile off the main actor and cache it.
    /// Skips work when the library signature is unchanged since the last computation.
    private func recomputePersonality() async {
        // Photos at the user's other places are everyday life, like those near home.
        let placeAreas = HomeAreas(home: nil, places: homePlaces)
        let photos = ((try? await store.allPhotos()) ?? []).filter { !placeAreas.contains($0) }
        guard !photos.isEmpty else { return }

        let geocodedCount = photos.lazy.filter { $0.isGeocoded }.count
        let home = homeCoordinate
        // Bump the trailing version to force a recompute when scoring logic changes.
        // `insightsEnabled` is part of the signature so toggling Health opt-in recomputes.
        let signature = "v14-\(geocodedCount)-\(stats.trips.count)-\(homeCountryCode ?? "")-\(homeName ?? "")-hk\(insightsEnabled ? 1 : 0)"
            + "-p\(homePlaces.signature)"
        let signatureKey = "personalitySignature"
        if personalityProfile != nil,
           UserDefaults.standard.string(forKey: signatureKey) == signature {
            return
        }

        // Build photoID → wonder id from the current wonder stats.
        var wonderByPhoto: [String: String] = [:]
        for wonder in stats.wonders {
            for id in wonder.photoIDs { wonderByPhoto[id] = wonder.wonder.id }
        }
        // Per-photo offline signals: distance to coast and to the nearest city.
        let pointInput = photos.map { (id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        let coastByPhoto = await offlineCoastline.distancesKm(pointInput)
        let cityByPhoto = await offlinePlaces.distancesKm(pointInput)

        // Explorer rarity: how remote your away-from-home photos are (distance to the
        // nearest town). Uses the 90th percentile so it reflects your most remote spots.
        let awayRemoteness: [Double] = photos.compactMap { photo in
            if let home {
                let d = photo.coordinate.clLocation.distance(from: home.clLocation) / 1000
                if d <= 50 { return nil }   // exclude everyday photos near home
            }
            return cityByPhoto[photo.id]
        }
        if !awayRemoteness.isEmpty {
            let sorted = awayRemoteness.sorted()
            let p90 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
            explorerRarity = max(0, min(100, Int((p90 / 60.0 * 100).rounded())))
        } else {
            explorerRarity = 0
        }
        UserDefaults.standard.set(explorerRarity, forKey: "explorerRarity")

        let trips = stats.trips

        // When the user opted into Insights, fold each trip's Health signals (climbs, steps,
        // workouts) into its personality flavour. This uses a lightweight, off-main path —
        // only three cheap aggregates + workout types per trip, no photos / heart rate /
        // routes / authorship — so it never blocks the UI. Degrades to photo-only with no data.
        var healthDirectionByTrip: [String: TravelCategoryScores] = [:]
        var activityByTrip: [TripActivityRecord] = []
        if insightsEnabled, HealthKitService.isAvailable {
            for trip in trips {
                let sweep = await healthSweep(for: trip)
                if let direction = sweep.direction { healthDirectionByTrip[trip.id] = direction }
                if let activity = sweep.activity { activityByTrip.append(activity) }
            }
        }
        // Written unconditionally, including the nil case: Health being switched off, or a
        // trip losing its data, has to take the card down rather than leave a stale verdict up.
        // The minimums only have to clear noise — a trip whose window caught a stray sample —
        // not prove the trip was strenuous.
        // `uniquingKeysWith:` rather than `uniqueKeysWithValues:`. Trip ids are unique as of
        // the fix in `TripDetector.makeTrip`, but a dictionary that traps on a duplicate turns
        // a cosmetic data defect into a launch crash the user cannot escape by relaunching —
        // this ran inside the scan that starts on every launch. Keeping the larger total is
        // the right answer for a superlative anyway.
        let flightsByTrip = Dictionary(
            activityByTrip.filter { $0.flights > 0 }.map { ($0.tripID, $0.flights) },
            uniquingKeysWith: max)
        mostActiveRecord = Self.rankMostActive(activityByTrip)
        mostClimbedRecord = Self.rankTrips(flightsByTrip, minimum: 20)
        TripSuperlativeStore.save(mostActiveRecord, for: TripSuperlativeStore.mostActive)
        TripSuperlativeStore.save(mostClimbedRecord, for: TripSuperlativeStore.mostClimbed)

        let profile = await Task.detached(priority: .utility) {
            TravelPersonalityEngine().makeProfile(photos: photos,
                                                  wonderIDByPhoto: wonderByPhoto,
                                                  coastalDistanceByPhoto: coastByPhoto,
                                                  cityDistanceByPhoto: cityByPhoto,
                                                  trips: trips,
                                                  home: home,
                                                  healthDirectionByTrip: healthDirectionByTrip)
        }.value

        personalityProfile = profile
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: personalityCacheKey)
        }
        UserDefaults.standard.set(signature, forKey: "personalitySignature")
    }

    // MARK: - Where next?

    /// What the ranking depends on. A new country, a new wonder, a move, a shift in the
    /// personality or a change of app language all invalidate it; nothing else does.
    private func tripSuggestionSignature(profile: TravelPersonalityProfile) -> String {
        let dominant = profile.dominantCategory?.rawValue ?? "-"
        return "v1-\(dominant)-\(profile.photoCount)-\(stats.countryCount)-\(stats.wondersSeenCount)"
            + "-\(homeCountryCode ?? "")-\(Locale.current.language.minimalIdentifier)"
    }

    /// Rebuild the shortlist of places to suggest.
    ///
    /// Runs after `recomputePersonality()` in `completeScan()`, because the profile it matches
    /// against has just been written. Skipped entirely when the signature is unchanged — the
    /// same traveller with the same history gets the same answer, and rebuilding it would only
    /// make the card flicker to a different destination for no reason.
    ///
    /// The pitch is deliberately *not* written here: it can involve a language model, and a
    /// scan must never wait on one. See `generateTripPitchIfNeeded()`.
    private func refreshTripSuggestion() async {
        // Below this there is nothing to reason from, and a confident suggestion drawn from
        // four photos would be worse than no card at all.
        guard let profile = personalityProfile, profile.isMeaningful, stats.countryCount >= 3 else {
            clearTripSuggestion()
            return
        }

        let signature = tripSuggestionSignature(profile: profile)
        if let existing = suggestionState, existing.signature == signature, !existing.shortlist.isEmpty {
            return
        }

        let builder = DestinationCandidateBuilder(coastline: offlineCoastline,
                                                  places: offlinePlaces,
                                                  geocoder: offlineGeocoder)
        let scored = await builder.build(
            visitedCountryCodes: Set(stats.countries.map(\.id)),
            seenWonderIDs: Set(stats.wonders.filter(\.seen).map(\.wonder.id)),
            homeCountryCode: homeCountryCode)
        guard !scored.isEmpty else {
            clearTripSuggestion()
            return
        }

        // Distance from home, per candidate — feeds the reachability adjustment. Left empty
        // when no home is set, which switches that adjustment off rather than guessing an origin.
        var distances: [String: Double] = [:]
        if let home = homeCoordinate {
            let origin = CLLocation(latitude: home.latitude, longitude: home.longitude)
            for item in scored {
                let there = CLLocation(latitude: item.candidate.latitude,
                                       longitude: item.candidate.longitude)
                distances[item.candidate.id] = origin.distance(from: there) / 1000
            }
        }

        let ranked = DestinationRanker.rank(scored, profile: profile, homeDistanceKm: distances)
        let shortlist = DestinationRanker.shortlist(from: ranked)
        guard !shortlist.isEmpty else {
            clearTripSuggestion()
            return
        }

        let state = StoredTripSuggestion(shortlist: shortlist, index: 0, pitch: nil,
                                         generatedByModel: false, signature: signature)
        suggestionState = state
        TripSuggestionStore.save(state)
    }

    private func clearTripSuggestion() {
        guard suggestionState != nil else { return }
        suggestionState = nil
        TripSuggestionStore.save(nil)
    }

    /// Write the sentence under the suggested destination, if it hasn't been written yet.
    ///
    /// Called from the card's `.task`, so the first launch after a scan pays for it and every
    /// launch after that reads the cached text. On an Apple Intelligence device this runs the
    /// on-device model; everywhere else it composes the localized template and returns at once.
    func generateTripPitchIfNeeded() async {
        guard hasLifetime,
              let state = suggestionState, state.pitch == nil,
              state.shortlist.indices.contains(state.index)
        else { return }

        // Whatever was being written for the previous destination is now the wrong sentence.
        pitchTask?.cancel()
        let task = Task { [weak self] in await self?.writePitch(for: state) ?? () }
        pitchTask = task
        await task.value
    }

    private func writePitch(for state: StoredTripSuggestion) async {
        // Before the user has cycled, the writer may choose from the whole shortlist — every
        // entry is one the ranker already vouched for. After a cycle the choice is theirs.
        let list = state.pinned ? [state.shortlist[state.index]] : state.shortlist
        let result = await TripPitchWriterFactory.make().pitch(shortlist: list,
                                                               context: makeSuggestionContext())

        // The model can take seconds; a rescan or a cycle may have moved things underneath.
        guard !Task.isCancelled,
              var latest = suggestionState,
              latest.signature == state.signature,
              latest.index == state.index,
              latest.pitch == nil
        else { return }

        if !latest.pinned, latest.shortlist.indices.contains(result.index) {
            latest.index = result.index
        }
        latest.pitch = result.text
        latest.generatedByModel = result.generatedByModel
        suggestionState = latest
        TripSuggestionStore.save(latest)
    }

    /// Move to the next entry in the shortlist. Writing the new pitch is left to the card's
    /// `.task`, which re-fires because the destination it is keyed on has changed — one driver
    /// for generation rather than two racing each other.
    func nextTripSuggestion() {
        guard var state = suggestionState, state.shortlist.count > 1 else { return }
        state.index = (state.index + 1) % state.shortlist.count
        state.pitch = nil
        state.generatedByModel = false
        state.pinned = true
        suggestionState = state
        TripSuggestionStore.save(state)
    }

    /// The traveller summary a pitch is allowed to draw on. Names and counts only — see
    /// `TripSuggestionContext`.
    private func makeSuggestionContext() -> TripSuggestionContext {
        let profile = personalityProfile
        let top = (profile?.visibleSlices ?? [])
            .prefix(3)
            .map { CategoryShare(category: $0.category, percentage: $0.percentage) }
        return TripSuggestionContext(
            dominant: profile?.dominantCategory,
            topCategories: Array(top),
            recentCountryNames: stats.recentCountries.prefix(4).map(\.name),
            seenWonderNames: stats.wonders.filter(\.seen).prefix(6).map(\.wonder.name),
            countryCount: stats.countryCount,
            languageIdentifier: Locale.current.language.minimalIdentifier)
    }

    private func completeScan() async {
        hasFinishedScan = true
        hasLoadedStats = true
        relinkTripData()
        await reconcilePlannedTrips()
        await refreshHomeAirports()
        publishWidgetStats()
        indexTripsForSearch()
        await runNudges()
        await recomputePersonality()
        await refreshTripSuggestion()
        withAnimation { scanProgress = .complete }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        withAnimation(.easeOut(duration: 0.4)) { scanProgress = .idle }
        checkWhatsNew()
        await connectGameCenter(interactive: false)
        await checkTodaysPostcard()
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0 ..< Swift.min($0 + size, count)])
        }
    }
}
