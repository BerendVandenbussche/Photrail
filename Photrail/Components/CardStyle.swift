import SwiftUI

/// The app's single card surface: white on the pages' light grey (`pageBackground()`), with
/// a consistent, continuous corner radius. Use it everywhere a "card" is drawn, so the UI feels
/// coherent instead of a stack of one-off backgrounds.
extension View {
    /// Standard content card (rounded, opaque background).
    func card(cornerRadius: CGFloat = AppCard.radius) -> some View {
        background(AppCard.fill,
                   in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// The light grey behind cards. On every scrolling page that has them.
    func pageBackground() -> some View { background(Color(.systemGroupedBackground)) }
}

enum AppCard {
    /// Corner radius for standard cards.
    static let radius: CGFloat = 20
    /// What cards are filled with.
    static let fill = Color(.secondarySystemGroupedBackground)
    /// Corner radius for small chips / thumbnails.
    static let chipRadius: CGFloat = 12
    /// Standard inner padding for a card.
    static let padding: CGFloat = 16
    /// Standard horizontal inset from the screen edge.
    static let inset: CGFloat = 20
}
