import SwiftUI

/// "Did you live in Lyon?" — a place Photrail thinks isn't travel, for the user to confirm.
/// On the Dashboard and on the page of a trip it's about.
struct PlaceSuggestionCard: View {
    let suggestion: PlaceSuggestion
    /// After "Add as Place": a trip page has nothing left to show then.
    var onAccept: (() -> Void)? = nil
    @Environment(AppViewModel.self) private var appVM

    private static let monthYear = Date.FormatStyle().month(.abbreviated).year()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: suggestion.kind.systemImage)
                    .font(.system(size: 20))
                    .foregroundStyle(.tint)
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    Haptics.success()
                    withAnimation(Motion.smooth) { appVM.acceptPlaceSuggestion(suggestion) }
                    onAccept?()
                } label: {
                    Text("Add as Place")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                }
                Button {
                    Haptics.soft()
                    withAnimation(Motion.smooth) { appVM.dismissPlaceSuggestion(suggestion) }
                } label: {
                    Text("It's a Trip")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.tint)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(AppCard.padding)
        .card()
    }

    private var title: LocalizedStringKey {
        switch suggestion.kind {
        case .lived: "Did you live in \(suggestion.name)?"
        case .family, .work: "Often in \(suggestion.name)?"
        }
    }

    private var detail: LocalizedStringKey {
        let since = suggestion.since.formatted(Self.monthYear)
        switch suggestion.kind {
        case .lived:
            let until = (suggestion.until ?? suggestion.since).formatted(Self.monthYear)
            return "From \(since) to \(until), mostly in one place. Add it as a place you lived and it won't count as a trip."
        case .family, .work:
            return "\(suggestion.visitCount) short visits since \(since). If family or friends live there, add it as a place and those visits won't count as trips."
        }
    }
}
