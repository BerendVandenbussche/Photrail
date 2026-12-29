import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// The photo at the top of a trip, or of a planned trip.
enum TripCover: Hashable, Sendable {
    /// A photo in the library.
    case asset(String)
    /// The picture the user added to a plan. The revision changes with the picture, so views
    /// that show it load it again.
    case added(planID: String, revision: Int)

    func image(size: CGSize) async -> UIImage? {
        switch self {
        case .asset(let id):
            return await MemoryPhotoLoader.image(id, size: size)
        case .added(let planID, _):
            return await PlannedTripCoverStore.image(for: planID, maxPixels: Int(max(size.width, size.height)))
        }
    }
}

/// The pictures users add to their planned trips, one file per plan.
///
/// A copy rather than a reference to the library: the picture may be a saved one that is
/// deleted later, and with limited access the app can't read everything the picker offers.
/// It never joins the trip's photos, and goes when the plan goes.
enum PlannedTripCoverStore {
    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "PlannedTripCovers") }
    private static func url(for planID: String) -> URL { folder.appending(path: "\(planID).jpg") }

    static func hasCover(for planID: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: planID).path)
    }

    /// Saves a picture made by `prepare(_:)`.
    static func save(_ jpeg: Data, for planID: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try jpeg.write(to: url(for: planID), options: .atomic)
    }

    static func remove(for planID: String) {
        try? FileManager.default.removeItem(at: url(for: planID))
    }

    /// The picked picture, upright and small enough to keep. Nil when it isn't a readable image.
    static func prepare(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = thumbnail(source, maxPixels: 1600) else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image,
                                       [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            return CGImageDestinationFinalize(destination) ? output as Data : nil
        }.value
    }

    static func image(for planID: String, maxPixels: Int) async -> UIImage? {
        let file = url(for: planID)
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
            return thumbnail(source, maxPixels: maxPixels).map { UIImage(cgImage: $0) }
        }.value
    }

    private static func thumbnail(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }
}
