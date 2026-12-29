import SwiftUI

extension PlannedTrip {
    /// "Today", "Tomorrow" or "in 12 days".
    func countdownText(now: Date = Date()) -> String {
        let days = daysUntilStart(now: now)
        switch days {
        case ...0: return String(localized: "Today")
        case 1:    return String(localized: "Tomorrow")
        default:   return String(localized: "in \(days) days")
        }
    }

    /// "12 – 19 Mar" style range in the app's locale.
    var dateRangeText: String {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: startDate, to: endDate)
    }
}

/// Today-tab countdown to the next planned trip. Taps through to the plan.
struct UpcomingTripCard: View {
    let plan: PlannedTrip
    @Environment(AppViewModel.self) private var appVM

    var body: some View {
        header
        .padding(16)
        .card()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(spacing: 18) {
            CoverThumb(cover: appVM.cover(for: plan), flags: plan.countryCodes.map(CountryCatalog.flag(for:)))
            VStack(alignment: .leading, spacing: 3) {
                Text("Next trip")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tint)
                    .textCase(.uppercase)
                Text(plan.displayName).font(.headline).lineLimit(1)
                Text(plan.dateRangeText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(plan.countdownText())
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.tint)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// A plan in the Places trip list.
struct PlannedTripRow: View {
    let plan: PlannedTrip
    @Environment(AppViewModel.self) private var appVM

    var body: some View {
        HStack(spacing: 18) {
            CoverThumb(cover: appVM.cover(for: plan), flags: plan.countryCodes.map(CountryCatalog.flag(for:)))
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.displayName).font(.headline).lineLimit(1)
                Text(plan.dateRangeText).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            // The countdown on a label: planned, not travelled yet.
            Text(plan.countdownText())
                .font(.footnote.weight(.bold))
                .foregroundStyle(.tint)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.14), in: Capsule())
                .fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}
