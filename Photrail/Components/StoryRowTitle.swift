import SwiftUI

/// The title above a row of photos, with a chevron: tapping it opens the trip or country.
struct StoryRowTitle: View {
    var flag: String?
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            if let flag { Text(flag).font(.system(size: 30)) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// The button on a page's cover that opens all its photos.
struct AllPhotosPill: View {
    let count: Int

    var body: some View {
        Text(count == 1 ? String(localized: "See the photo") : String(localized: "See all \(L.photos(count))"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
            .contentShape(Capsule())
    }
}
