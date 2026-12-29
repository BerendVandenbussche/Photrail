import UIKit
import Photos
import MapKit

/// Everything a postcard card needs: the day, its best photos and a map of its route.
///
/// `@unchecked Sendable`: the images are immutable once loaded and only handed from the
/// loading task to the view.
struct PostcardContent: @unchecked Sendable {
    let postcard: DayPostcard
    /// At most three: the day's wonders first, then its best photos.
    let photos: [UIImage]
    /// The day's route, or nil without network/map tiles (the card then leaves it out).
    let map: MapShot?

    /// How big the map appears on the card.
    static let mapSize = CGSize(width: 150, height: 110)
    /// How big it's rendered: twice the size, then scaled down into `mapSize`. The Apple Maps
    /// attribution has a fixed size in points and must stay, but this way it takes half the
    /// room on a map this small. Same pixels in the end (2× the points at 1.5× scale).
    static let mapRenderSize = CGSize(width: mapSize.width * 2, height: mapSize.height * 2)
    static let mapRenderScale: CGFloat = 1.5

    /// Picks the day's best photos and renders the map. Safe to call from any context.
    static func load(for postcard: DayPostcard) async -> PostcardContent {
        let curator = PhotoCurator()
        // A wonder belongs on the card even when another photo of the day looks better. At most
        // two, so there's always room for something else from the day.
        var wonderPhotos: [String] = []
        for wonder in postcard.wonders.prefix(2) {
            // Not `WonderCover`: that remembers one photo per wonder, maybe from another visit.
            let pick = await curator.bestPhoto(candidateIDs: spread(wonder.photoIDs, limit: 24),
                                               subject: .forWonder(id: wonder.id),
                                               minMatch: 0.15, allowFallback: true)
            // Two wonders close together, such as in one city, can share a photo.
            if let pick, !wonderPhotos.contains(pick) { wonderPhotos.append(pick) }
        }
        let best = await curator.bestPhotos(candidateIDs: postcard.photoIDs, category: nil,
                                            limit: 3, minSpacing: 1800, startingWith: wonderPhotos)
        var photos: [UIImage] = []
        for id in best {
            if let image = await image(id, size: CGSize(width: 1080, height: 1080)) { photos.append(image) }
        }

        var map: MapShot?
        if !postcard.route.isEmpty {
            let coordinates = postcard.route.map(\.coordinate)
            map = await MapShotLoader.shot(
                region: MapShotLoader.region(fitting: coordinates, padding: 0.4, minimumMeters: 3_000),
                size: mapRenderSize, markers: coordinates, scale: mapRenderScale)
        }
        return PostcardContent(postcard: postcard, photos: photos, map: map)
    }

    /// At most `limit` of the photos, spread evenly over them.
    private static func spread(_ ids: [String], limit: Int) -> [String] {
        guard ids.count > limit else { return ids }
        return (0..<limit).map { ids[$0 * ids.count / limit] }
    }

    private static func image(_ id: String, size: CGSize) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true   // Optimised Storage: fetch the original
            options.resizeMode = .exact
            PHImageManager.default().requestImage(for: asset, targetSize: size,
                                                  contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}
