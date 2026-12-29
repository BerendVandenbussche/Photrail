import SwiftUI

extension Trip {
    /// The trip's remembered cover, else its first photo. Nil for a trip without photos.
    var cover: TripCover? {
        (TripCoverStore.coverID(for: id) ?? photoIDs.first).map(TripCover.asset)
    }
}

/// A trip in a list: its cover with the flags in the corner, or just the flags without one.
struct CoverThumb: View {
    let cover: TripCover?
    let flags: [String]

    private static let size: CGFloat = 60

    var body: some View {
        Group {
            if let cover {
                CoverTile(cover: cover)
                    .frame(width: Self.size, height: Self.size)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        FlagCluster(flags: flags, size: 26)
                            .background(Circle().fill(AppCard.fill))
                            .offset(x: 6, y: 5)
                    }
            } else {
                FlagCluster(flags: flags, size: 48)
                    .frame(width: Self.size, height: Self.size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small cover that fades in. Fills whatever frame it's given; clip it there.
struct CoverTile: View {
    let cover: TripCover
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: image != nil)
            .task(id: cover) { image = await cover.image(size: CGSize(width: 240, height: 240)) }
    }
}

/// A past trip in a list on Today or in Places.
struct TripListRow: View {
    let trip: Trip

    var body: some View {
        HStack(spacing: 18) {
            CoverThumb(cover: trip.cover, flags: trip.countries.map(\.flag))
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.displayName)
                    .font(.headline).foregroundStyle(.primary).lineLimit(1)
                Text(trip.dateRangeText)
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if trip.isManual {
                Image(systemName: "hand.draw")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .accessibilityLabel(Text("Added by hand"))
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    /// Between two rows, starting at the text.
    static var divider: some View { Divider().padding(.leading, 92) }
}
