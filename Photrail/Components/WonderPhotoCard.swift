import SwiftUI

/// A wonder as a picture card.
struct WonderPhotoCard: View {
    let name: String
    let emoji: String
    /// The photo that shows it best; the emoji stands in until it's known.
    let photoID: String?
    /// When it was seen.
    let detail: String?
    let isLocked: Bool
    /// Fixed in a row to swipe through; nil fills a grid column.
    var width: CGFloat? = 170

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color(.secondarySystemFill)
                .frame(height: 104)
                .overlay {
                    if let photoID {
                        MemoryPhotoTile(assetID: photoID).id(photoID)
                    } else {
                        Text(emoji).font(.system(size: 40))
                    }
                }
                .clipped()

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.subheadline.weight(.bold)).lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if isLocked {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
        }
        .frame(width: width)
        .background(AppCard.fill)
        .clipShape(RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous))
        .contentShape(Rectangle())
    }
}
