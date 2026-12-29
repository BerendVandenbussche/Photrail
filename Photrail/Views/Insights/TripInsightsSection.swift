import SwiftUI

/// The "Trip Insights" section rendered inside `TripDetailView`. Handles the late opt-in,
/// loading, empty state, and the per-feature cards. Excitement badges themselves appear on
/// individual photos (full-screen viewer); here we show a summary.
struct TripInsightsSection: View {
    let trip: Trip
    /// Populated after computing so the trip's photo grid can badge photos with their vibe.
    @Binding var excitement: [String: ExcitementSample]

    @Environment(AppViewModel.self) private var appVM
    @State private var insights: TripInsights?
    @State private var loading = false
    @State private var selectedChapter: WorkoutChapter?
    /// Dismissed once, gone for good on every trip — the tip is worth saying once, not on
    /// every trip detail a Garmin owner ever opens.
    @AppStorage("routeTipDismissed") private var routeTipDismissed = false

    /// Once the user dismisses the opt-in card, hide the whole section on every trip so
    /// they're greeted with useful content instead. They can still enable it from the Me tab.
    private var isHidden: Bool { !appVM.insightsEnabled && appVM.insightsPromptDismissed }

    var body: some View {
        Group {
            if isHidden {
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "How active you were").padding(.horizontal, 20)

                    if !appVM.hasLifetime {
                        LockedFeaturePrompt(
                            icon: "heart.text.square.fill",
                            title: "Trip Insights",
                            message: "See your heart rate, climbs and workouts from this trip with Lifetime.")
                            .padding(.horizontal, 20)
                    } else if !appVM.insightsEnabled {
                        InsightsPermissionPrompt(
                            onEnable: { Task { await enable() } },
                            onDismiss: { appVM.insightsPromptDismissed = true })
                    } else if let insights {
                        if !insights.authorized || !insights.hasAnyContent {
                            InsightsEmptyState { appVM.openSettings() }
                        } else {
                            content(insights)
                        }
                    } else {
                        loadingCard
                    }
                }
            }
        }
        // Keyed so a trip in progress refreshes as it gains photos, and whenever the app
        // returns to the foreground (new workouts may have synced from the Watch since).
        .task(id: refreshKey) { if appVM.insightsEnabled { await load() } }
        .sheet(item: $selectedChapter) { WorkoutChapterView(chapter: $0) }
    }

    private var refreshKey: String {
        "\(AppViewModel.insightsSignature(for: trip))-\(appVM.foregroundRevision)"
    }

    // MARK: - State transitions

    private func enable() async {
        _ = await appVM.enableInsights()
        await load()
    }

    private func load() async {
        loading = true
        let result = await appVM.computeInsights(for: trip)
        insights = result
        excitement = Dictionary(result.excitement.map { ($0.photoID, $0) }, uniquingKeysWith: { a, _ in a })
        loading = false
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Reading your Health data…").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppCard.padding)
        .card()
        .padding(.horizontal, 20)
    }

    // MARK: - Content

    @ViewBuilder
    private func content(_ insights: TripInsights) -> some View {
        VStack(spacing: 12) {
            // Two next to each other, equally high.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tiles(insights)
            }
            if !insights.workoutChapters.isEmpty {
                workoutsCard(insights.workoutChapters)
            }
            if let tip = routeTip(insights) {
                routeTipCard(tip)
            }
        }
        .padding(.horizontal, 20)
    }

    /// Activities that happen outdoors and normally record a track. A yoga session or a pool
    /// swim has no GPS to lose, so it must never trigger a tip about missing routes — the advice
    /// would be unfollowable and would make the app look like it misunderstands its own data.
    private static let routeBearing: Set<String> = [
        "running", "walking", "cycling", "hiking", "skiing", "snowboarding", "snowSports", "skating"
    ]

    private enum RouteTip {
        /// Outdoor workouts arrived, none of them carrying a route.
        case routeless
        /// No workouts arrived at all, on a trip where the other Health data says you moved.
        case missing
    }

    /// Whether to explain the gap, and which gap it is.
    ///
    /// Two different failures produce the same silent emptiness. Workouts relayed into Health
    /// from a Garmin or Zwift arrive stripped of their GPS. And Strava's Health sync is **off
    /// until you go and switch it on**, so someone recording every hike in Strava can have
    /// nothing at all in Health — which the earlier version of this check missed entirely,
    /// because it required workouts to exist before it would say anything.
    private func routeTip(_ insights: TripInsights) -> RouteTip? {
        guard !routeTipDismissed else { return nil }
        let outdoor = insights.workoutChapters.filter { Self.routeBearing.contains($0.activityKey) }
        if !outdoor.isEmpty {
            return outdoor.allSatisfy { !$0.hasRoute } ? .routeless : nil
        }
        return wasActive(insights) ? .missing : nil
    }

    /// Evidence the trip involved real activity, so "no workouts" reads as something missing
    /// rather than something that never happened.
    ///
    /// Without a gate like this the note would greet everyone who spent a week on a beach.
    /// 12,000 steps a day is a walking holiday; 40 flights is about 120 m of climbing; 1,500 m
    /// of altitude is a mountain. Any one of them means the trip had legs.
    private func wasActive(_ insights: TripInsights) -> Bool {
        if let steps = insights.persona?.steps, Double(steps) / Double(tripDays) >= 12_000 { return true }
        if let flights = insights.flightsClimbed, flights >= 40 { return true }
        if let peak = trip.highestAltitude, peak >= 1_500 { return true }
        return false
    }

    private var tripDays: Int {
        max((Calendar.current.dateComponents([.day], from: trip.startDate, to: trip.endDate).day ?? 0) + 1, 1)
    }

    private func routeTipCard(_ tip: RouteTip) -> some View {
        InsightCard(icon: "map", tint: .teal,
                    title: tip == .routeless ? "No routes in these workouts"
                                             : "No workouts from this trip") {
            Text(tip == .routeless
                 ? "Photrail can retrace the route of a workout on a map. These ones arrived without one."
                 : "Photrail can retrace a recorded workout on a map. Nothing from this trip reached Apple Health.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            // Plain factual text, no logos: Strava's brand guidelines allow naming them this way
            // but not in a heading or anywhere more prominent than Photrail itself.
            Text("If you record in the Strava app, open Settings → Manage Apps and Devices → Health, tap Connect, enable Workouts & Routes, then turn on Send to Health.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Activities uploaded to Strava from a Garmin or similar device don't carry their route, and neither will Health.")
                .font(.caption).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Got it") { routeTipDismissed = true }
                .font(.caption.weight(.semibold))
                .padding(.top, 2)
        }
    }

    // MARK: - Feature cards

    /// The numbers, each with a line that puts it in perspective.
    @ViewBuilder
    private func tiles(_ insights: TripInsights) -> some View {
        if let persona = insights.persona {
            InsightTile(value: persona.steps.formatted(),
                        label: tripDays > 1 ? Text("steps, \((persona.steps / tripDays).formatted()) a day") : Text("steps"),
                        detail: Text(verbatim: "\(persona.emoji) ") + Text(LocalizedStringKey(persona.titleKey)))
        }
        if let flights = insights.flightsClimbed, let milestone = insights.elevationMilestone {
            InsightTile(value: flights.formatted(), label: Text("floors climbed"),
                        detail: Text(verbatim: "\(milestone.emoji) \(formatted(milestone.multiple))× \(milestone.landmarkName)"))
        }
        if let kcal = insights.activeEnergyKcal, let food = insights.foodEquivalent {
            InsightTile(value: Int(kcal).formatted(), label: Text("kcal burned"),
                        detail: Text(verbatim: "\(food.emoji) ≈ \(food.count) ") + Text(foodLabel(food.foodKey)))
        }
        if let peak = insights.excitement.max(by: { $0.bpm < $1.bpm }) {
            InsightTile(value: "\(Int(peak.bpm))", label: Text("highest heart rate"),
                        detail: Text(verbatim: "\(peak.badge.emoji) ") + Text(LocalizedStringKey(peak.badge.labelKey)))
        }
    }

    private func workoutsCard(_ chapters: [WorkoutChapter]) -> some View {
        InsightCard(icon: "figure.run", tint: .blue, title: "Workout Chapters") {
            VStack(spacing: 0) {
                ForEach(chapters) { chapter in
                    Button { selectedChapter = chapter } label: {
                        HStack(spacing: 12) {
                            Text(chapter.emoji).font(.system(size: 24))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(chapterTitle(chapter.activityKey)).font(.subheadline.weight(.semibold))
                                Text(chapter.durationText).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !chapter.photoIDs.isEmpty {
                                Text("\(chapter.photoIDs.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                Image(systemName: "photo.stack").font(.caption).foregroundStyle(.tertiary)
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    if chapter.id != chapters.last?.id { Divider() }
                }
            }
        }
    }

    // MARK: - Helpers

    private func formatted(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func chapterTitle(_ key: String) -> LocalizedStringKey {
        switch key {
        case "running":      return "Run"
        case "walking":      return "Walk"
        case "cycling":      return "Ride"
        case "hiking":       return "Hike"
        case "swimming":     return "Swim"
        case "yoga":         return "Yoga"
        case "climbing":     return "Climb"
        case "snowboarding": return "Snowboard"
        case "skiing":       return "Ski"
        case "snowSports":   return "Snow Sports"
        case "skating":      return "Skating"
        default:             return "Workout"
        }
    }

    private func foodLabel(_ key: String) -> LocalizedStringKey {
        switch key {
        case "croissant":    return "croissants"
        case "pizza slice":  return "pizza slices"
        case "sushi piece":  return "sushi pieces"
        case "burger":       return "burgers"
        case "tapa":         return "tapas"
        case "waffle":       return "waffles"
        case "stroopwafel":  return "stroopwafels"
        case "pretzel":      return "pretzels"
        case "pad thai plate": return "pad thai plates"
        case "taco":         return "tacos"
        case "samosa":       return "samosas"
        case "fish & chips": return "fish & chips"
        case "gyro":         return "gyros"
        case "chocolate bar": return "chocolate bars"
        case "strudel slice": return "strudel slices"
        case "custard tart": return "custard tarts"
        default:             return "meals"
        }
    }
}

/// A small titled card used for each insight feature.
private struct InsightCard<Content: View>: View {
    let icon: String
    let tint: Color
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                Text(title).font(.subheadline.weight(.semibold))
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppCard.padding)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous))
    }
}

/// One number, what it is, and a line that puts it in perspective.
private struct InsightTile: View {
    let value: String
    let label: Text
    let detail: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 25, weight: .black, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.6)
            label
                .font(.subheadline)
                .foregroundStyle(.secondary)
            detail
                .font(.caption.weight(.semibold))
                .padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous))
    }
}
