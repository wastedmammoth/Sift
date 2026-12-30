import AVFoundation
import Photos
import UIKit

struct Album: Identifiable {
    let id: String
    let title: String
    let count: Int?
    let collection: PHAssetCollection
}

enum DeckOrder: String, CaseIterable, Identifiable {
    case newest = "Newest first"
    case oldest = "Oldest first"
    case shuffled = "Shuffled"
    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .newest: return "Newest"
        case .oldest: return "Oldest"
        case .shuffled: return "Shuffled"
        }
    }
}

enum DeckFilter: String, CaseIterable, Identifiable {
    case all = "Everything"
    case photos = "Photos only"
    case videos = "Videos only"
    case screenshots = "Screenshots only"
    var id: String { rawValue }
}

/// Every direct call to Apple's photo library lives here.
/// Kept off the main actor because Photos runs its callbacks on its own queues.
enum PhotoLibrary {

    // MARK: Reading

    /// The LAST element is the first card shown, so taking a card is a cheap popLast().
    static func loadDeck(order: DeckOrder, filter: DeckFilter, excluding reviewed: Set<String>) -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: order != .oldest)]
        let image = PHAssetMediaType.image.rawValue
        let video = PHAssetMediaType.video.rawValue
        switch filter {
        case .all:
            options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", image, video)
        case .photos:
            options.predicate = NSPredicate(format: "mediaType == %d", image)
        case .videos:
            options.predicate = NSPredicate(format: "mediaType == %d", video)
        case .screenshots:
            options.predicate = NSPredicate(
                format: "mediaType == %d AND (mediaSubtypes & %d) != 0",
                image,
                PHAssetMediaSubtype.photoScreenshot.rawValue
            )
        }
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            if !reviewed.contains(asset.localIdentifier) { assets.append(asset) }
        }
        if order == .shuffled { assets.shuffle() }
        return assets
    }

    static func assets(withIDs ids: [String]) -> [PHAsset] {
        guard !ids.isEmpty else { return [] }
        var found: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            found[asset.localIdentifier] = asset
        }
        return ids.compactMap { found[$0] }
    }

    static func albums() -> [Album] {
        var albums: [Album] = []
        PHAssetCollection
            .fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { collection, _, _ in
                guard collection.canPerform(.addContent) else { return }
                let count = collection.estimatedAssetCount
                albums.append(Album(
                    id: collection.localIdentifier,
                    title: collection.localizedTitle ?? "Untitled",
                    count: count == NSNotFound ? nil : count,
                    collection: collection
                ))
            }
        return albums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func isInAlbum(_ asset: PHAsset, albumID: String) -> Bool {
        var match = false
        PHAssetCollection
            .fetchAssetCollectionsContaining(asset, with: .album, options: nil)
            .enumerateObjects { collection, _, stop in
                if collection.localIdentifier == albumID {
                    match = true
                    stop.pointee = true
                }
            }
        return match
    }

    // MARK: Changing

    static func add(_ asset: PHAsset, to album: PHAssetCollection) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.addAssets([asset] as NSArray)
        }
    }

    static func remove(_ asset: PHAsset, from album: PHAssetCollection) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.removeAssets([asset] as NSArray)
        }
    }

    static func createAlbum(named name: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
        }
    }

    /// iOS always shows its own confirmation here. Throws `.userCancelled` if you say no.
    static func delete(_ assets: [PHAsset]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }

    // MARK: Images and video

    /// Downloads from iCloud if the video isn't on the phone. Nil if it can't be loaded.
    static func video(for asset: PHAsset) async -> AVAsset? {
        let options = PHVideoRequestOptions()
        options.deliveryMode = .automatic
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, _ in
                continuation.resume(returning: video)
            }
        }
    }

    /// Yields a quick low-quality image first, then the sharp one (from iCloud if needed).
    static func images(for asset: PHAsset, pixelSize: CGSize, fill: Bool) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true

            let requestID = PHImageManager.default().requestImage(
                for: asset,
                targetSize: pixelSize,
                contentMode: fill ? .aspectFill : .aspectFit,
                options: options
            ) { image, info in
                if let image { continuation.yield(image) }
                let isPreview = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isPreview { continuation.finish() }
            }
            continuation.onTermination = { _ in
                PHImageManager.default().cancelImageRequest(requestID)
            }
        }
    }
}
