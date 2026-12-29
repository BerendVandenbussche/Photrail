import SwiftUI

/// "▶ Watch trip film" on the trip page's cover photo. Without it the film is only reachable
/// through the toolbar's share icon, and most people never find it.
struct TripFilmButton: View {
    let status: FreeFilmAllowance.Status

    var body: some View {
        HStack(spacing: 8) {
            Label("Watch the film", systemImage: "play.fill")
                .font(.subheadline.weight(.semibold))
            badge
        }
        .foregroundStyle(.black)
        .padding(.leading, 16)
        .padding(.trailing, status == .freeLeft || status == .locked ? 6 : 16)
        .frame(height: 44)
        .background(.white, in: Capsule())
        .contentShape(Capsule())
    }

    /// Free users only: whether the film is still free.
    @ViewBuilder
    private var badge: some View {
        switch status {
        case .freeLeft:
            Text("1 free")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.accentColor, in: Capsule())
        case .locked:
            Image(systemName: "lock.fill")
                .font(.caption2.weight(.bold))
                .padding(6)
                .background(.black.opacity(0.1), in: Circle())
        case .unlimited, .thisTripIsFree:
            EmptyView()
        }
    }
}
