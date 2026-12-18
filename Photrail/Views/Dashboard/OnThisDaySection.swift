import SwiftUI
import Photos

/// "On this day" — resurfaces photos taken on today's calendar day in past years.
struct OnThisDaySection: View {
    let memories: [Memory]
    @State private var selected: Memory?
    @Namespace private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "On This Day", systemImage: "clock.arrow.circlepath")
                .padding(.horizontal, 20)

            if memories.count == 1, let memory = memories.first {
                Button { selected = memory } label: {
                    MemoryCard(memory: memory).zoomSource(id: memory.id, in: zoom)
                }
                .buttonStyle(.pressable)
                .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(memories) { memory in
                            Button { selected = memory } label: {
                                MemoryCard(memory: memory).frame(width: 300)
                                    .zoomSource(id: memory.id, in: zoom)
                            }
                            .buttonStyle(.pressable)
                            .carouselItem()
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 20)
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
        .sheet(item: $selected) { memory in
            MemoryDayView(memory: memory).zoomTransition(sourceID: memory.id, in: zoom)
        }
    }
}

// MARK: - Card

private struct MemoryCard: View {
    let memory: Memory
    /// The same photo the day page and the film open on (see `MemoryCoverStore`).
    @State private var coverID: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            MemoryCover(assetID: coverID ?? MemoryCoverStore.coverID(for: memory))
                .frame(height: 220)
                .clipped()

            LinearGradient(colors: [.black.opacity(0.15), .clear, .black.opacity(0.8)],
                           startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 6) {
                Text(memory.yearsAgoText.uppercased())
                    .font(.system(size: 11, weight: .heavy)).tracking(1.4)
                    .foregroundStyle(Color(red: 0.10, green: 0.07, blue: 0.22))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(MemoryDayView.accent))
                Text("\(memory.flag) \(memory.placeText)")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 6) {
                    Text("\(L.photos(memory.photoCount)) · \(memory.year.description)")
                    Spacer()
                    Label("Relive", systemImage: "play.fill")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .environment(\.colorScheme, .dark)
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
            }
            .padding(16)
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: AppCard.radius, style: .continuous))
        // Pick the day's best photo while the card is on screen, so it's settled before the
        // day page opens and the page never swaps its cover.
        .task(id: memory.id) {
            if let best = await MemoryCoverStore.pickIfNeeded(for: memory) { coverID = best }
        }
    }
}

/// A rectangular cover loader (PhotoThumbnail is square-only).
private struct MemoryCover: View {
    let assetID: String?
    @State private var image: UIImage?

    var body: some View {
        LinearGradient(colors: [Color(red: 0.31, green: 0.27, blue: 0.9),
                                Color(red: 0.55, green: 0.3, blue: 0.85)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            // In an overlay, so a wide photo can't widen the card's layout.
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .id(ObjectIdentifier(image))
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: assetID) {
                let loaded = await load()
                withAnimation(.easeInOut(duration: 0.5)) { image = loaded }
            }
    }

    private func load() async -> UIImage? {
        guard let assetID else { return nil }
        return await withCheckedContinuation { continuation in
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject
            else { continuation.resume(returning: nil); return }
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 1000, height: 660),
                contentMode: .aspectFill, options: options
            ) { img, _ in continuation.resume(returning: img) }
        }
    }
}
