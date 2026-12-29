import SwiftUI

/// A country or continent in the Places grid: its cover photo, name, a line about it and a bar
/// for how much of it you've seen. Without a photo, its emoji takes the photo's place.
struct PhotoGridCard: View {
    let title: String
    let emoji: String
    let photoID: String?
    let detail: String
    /// 0–1, or nil for no bar.
    let progress: Double?
    /// Not visited yet.
    var isDimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color(.secondarySystemFill)
                .frame(height: 104)
                .overlay {
                    if let photoID {
                        MemoryPhotoTile(assetID: photoID).id(photoID)
                    } else {
                        Text(verbatim: emoji)
                            .font(.system(size: 44))
                            .grayscale(isDimmed ? 1 : 0)
                            .opacity(isDimmed ? 0.5 : 1)
                    }
                }
                .clipped()

            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: photoID == nil ? title : "\(emoji) \(title)")
                        .font(.headline)
                        .foregroundStyle(isDimmed ? .secondary : .primary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if let progress {
                    RevealedProgress(value: min(1, max(0, progress))) { shown in
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.1))
                                Capsule().fill(Color.accentColor)
                                    .frame(width: max(progress > 0 ? 6 : 0, geo.size.width * shown))
                            }
                        }
                    }
                    .frame(height: 6)
                } else {
                    // Keeps the cards of a row the same height.
                    Color.clear.frame(height: 6)
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 11)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppCard.fill)
        .clipShape(RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous))
        .contentShape(Rectangle())
    }
}
