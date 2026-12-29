import SwiftUI

/// The big cover at the top of a country's or trip's page: the photo, darkened towards the
/// bottom, with the page's title and buttons on it. Without a photo it's plain dark purple.
struct StoryHero<Content: View>: View {
    let cover: UIImage?
    /// Which photo `cover` is, so a better pick cross-fades in instead of popping.
    let coverID: String?
    let height: CGFloat
    /// Flags shown faintly until there is a cover.
    let placeholder: String
    let scroll: ScrollOffset
    @ViewBuilder var content: Content

    @State private var appeared = false
    /// The cover only stretches on a pull once the page has finished opening.
    @State private var isSettled = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                LinearGradient(colors: [Color(red: 0.35, green: 0.24, blue: 0.62),
                                        Color(red: 0.16, green: 0.13, blue: 0.34)],
                               startPoint: .top, endPoint: .bottom)
                if let cover {
                    // In an overlay on a sized frame: a landscape photo filling the hero would
                    // otherwise widen the whole page.
                    Color.clear
                        .frame(height: height)
                        .overlay { Image(uiImage: cover).resizable().scaledToFill() }
                        .clipped()
                        .id(coverID)
                        .transition(.opacity)
                } else {
                    Text(verbatim: placeholder)
                        .font(.system(size: 90))
                        .lineLimit(1).minimumScaleFactor(0.4)
                        .padding(.horizontal, 20)
                        .opacity(0.3)
                }
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                       .init(color: .clear, location: 0.24),
                                       .init(color: .black.opacity(0.08), location: 0.4),
                                       .init(color: .black.opacity(0.62), location: 0.66),
                                       .init(color: .black.opacity(0.88), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
            .parallaxHero(scroll, height: height, isEnabled: isSettled)

            VStack(alignment: .leading, spacing: 10) { content }
                .offset(y: appeared ? 0 : 18)
                .opacity(appeared ? 1 : 0)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .scrollFade(scroll, distance: 260)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        // Clipped at the sides and bottom only, so the stretch can spill upward.
        .mask(Rectangle().padding(.top, -1000))
        .animation(.easeInOut(duration: 0.6), value: coverID)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.82).delay(0.1)) { appeared = true }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            isSettled = true
        }
    }
}

/// The label above a page's title, in the theme's purple (orange is for On This Day): "6 months ago", "Added by you".
struct StoryPill: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .heavy)).tracking(1.4)
            .foregroundStyle(Color(red: 0.10, green: 0.07, blue: 0.22))
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(Capsule().fill(StoryColor.pill))
    }

    /// "yesterday", "6 months ago".
    static func ago(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: min(date, Date()), relativeTo: Date())
    }
}

/// The colours of what you visited on a map, and of the numbers that refer to it.
enum StoryColor {
    /// Lighter in the dark, to stand out from the map.
    static let route = Color(light: 0x5B50EA, dark: 0x9A8FFF)
    /// The theme colour: dark enough for white numbers on it.
    static let pin = Color.accentColor
    /// Softer than `route`, which marks the selected one.
    static let visited = Color(light: 0xC6C0FA, dark: 0x574EA6)
    /// Light in any appearance, for dark text on it.
    static let pill = Color(red: 0.78, green: 0.75, blue: 1.0)
}
