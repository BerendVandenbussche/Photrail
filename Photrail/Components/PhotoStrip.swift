import SwiftUI

/// A row of photos to swipe through sideways. Tapping one opens it full screen, where you can
/// swipe on through the row.
struct PhotoStrip: View {
    let photoIDs: [String]
    /// Longer rows show this many, spread evenly over the whole.
    var limit = 12
    /// Heart-rate "vibe" per photo, from Trip Insights: a badge on the tile and in the viewer.
    var excitementByPhotoID: [String: ExcitementSample] = [:]

    @State private var opened: OpenedPhoto?
    @Namespace private var zoom
    private struct OpenedPhoto: Identifiable { let id: String }

    var body: some View {
        let shown = Self.sample(photoIDs, limit: limit)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(shown, id: \.self) { id in
                    Button { opened = OpenedPhoto(id: id) } label: {
                        MemoryPhotoTile(assetID: id)
                            .frame(width: 128, height: 168)
                            .overlay(alignment: .topTrailing) {
                                if let sample = excitementByPhotoID[id] {
                                    Text(sample.badge.emoji)
                                        .font(.system(size: 13))
                                        .padding(4)
                                        .background(Circle().fill(.black.opacity(0.35)))
                                        .padding(6)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .zoomSource(id: id, in: zoom)
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 168)
        .scrollClipDisabled()
        .fullScreenCover(item: $opened) {
            FullScreenPhotoView(assetIDs: shown, startID: $0.id,
                                excitementByPhotoID: excitementByPhotoID, zoomNamespace: zoom)
        }
    }

    /// At most `limit` of the photos, spread evenly.
    nonisolated static func sample(_ ids: [String], limit: Int) -> [String] {
        guard limit > 1, ids.count > limit else { return ids }
        return (0..<limit).map { ids[$0 * (ids.count - 1) / (limit - 1)] }
    }
}

/// All photos of a country, region, trip, place or day in one grid.
struct PhotosPage: View {
    let title: String
    let photoIDs: [String]
    var excitementByPhotoID: [String: ExcitementSample] = [:]

    var body: some View {
        ScrollView {
            PhotoGridSection(photoIDs: photoIDs, limit: photoIDs.count, excitementByPhotoID: excitementByPhotoID)
                .padding(.vertical, 12)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.automatic, for: .navigationBar)
    }
}
