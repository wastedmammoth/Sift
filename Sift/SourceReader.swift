import Foundation
import Photos

struct SourceGroup: Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

/// Works out which app each photo or video was saved from.
///
/// Apple has no official way to read the "Saved from" line in the Photos app, so this asks for the
/// same information through an undocumented property. That's fine for a personal app but would be
/// rejected by the App Store. Every step is checked first, and if iOS doesn't answer, items are
/// grouped by album instead (WhatsApp, Instagram and others make their own albums).
enum SourceReader {
    static let unknown = "No source listed"
    static let screenshots = "Screenshots"

    struct Result {
        var sourceByID: [String: String]
        var usedAlbums: Bool
    }

    static func read(
        _ assets: [PHAsset],
        known: [String: String],
        albumsOnly: Bool = false,
        progress: @escaping @Sendable (Double) -> Void
    ) -> Result {
        if !albumsOnly, let map = readFromSystem(assets, known: known, progress: progress) {
            return Result(sourceByID: map, usedAlbums: false)
        }
        return Result(sourceByID: readFromAlbums(assets), usedAlbums: true)
    }

    // MARK: "Saved from" information

    private static let probeKey = "sourceProbeRunning"

    /// Nil when this version of iOS doesn't give the information out.
    private static func readFromSystem(
        _ assets: [PHAsset],
        known: [String: String],
        progress: @Sendable (Double) -> Void
    ) -> [String: String]? {
        let defaults = UserDefaults.standard
        // Still set from last time? Then the first read crashed the app, so don't try again.
        if defaults.bool(forKey: probeKey) { return nil }

        var map = known
        let missing = assets.filter { known[$0.localIdentifier] == nil }
        for (index, asset) in missing.enumerated() {
            autoreleasepool {
                if index == 0 { defaults.set(true, forKey: probeKey) }
                map[asset.localIdentifier] = sourceName(of: asset)
                if index == 0 { defaults.set(false, forKey: probeKey) }
            }
            if index % 100 == 0 { progress(Double(index) / Double(missing.count)) }
        }
        let foundAny = map.values.contains { $0 != unknown && $0 != screenshots }
        return foundAny ? map : nil
    }

    private static func sourceName(of asset: PHAsset) -> String {
        if asset.mediaSubtypes.contains(.photoScreenshot) { return screenshots }

        var places: [NSObject] = []
        if let details = value("importProperties", of: asset) as? NSObject { places.append(details) }
        places.append(asset)

        for place in places {
            let bundle = text("importedByBundleIdentifier", of: place) ?? text("creatorBundleID", of: place)
            if let bundle, let name = appleApps[bundle.lowercased()] { return name }
            if let name = text("importedByDisplayName", of: place) { return name }
            if let bundle { return bundle }
        }
        return unknown
    }

    /// Asks only if the object says it can answer, because asking for a missing key crashes.
    private static func value(_ key: String, of object: NSObject) -> Any? {
        guard object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key)
    }

    private static func text(_ key: String, of object: NSObject) -> String? {
        guard let string = value(key, of: object) as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static let appleApps: [String: String] = [
        "com.apple.camera": "Camera",
        "com.apple.mobilesms": "Messages",
        "com.apple.mobilesafari": "Safari",
        "com.apple.mobileslideshow": "Photos",
        "com.apple.sharingd": "AirDrop",
        "com.apple.springboard": "Screenshots and recordings"
    ]

    // MARK: Fallback

    private static func readFromAlbums(_ assets: [PHAsset]) -> [String: String] {
        var map: [String: String] = [:]
        for album in PhotoLibrary.albums() {
            PHAsset.fetchAssets(in: album.collection, options: nil).enumerateObjects { asset, _, _ in
                if map[asset.localIdentifier] == nil { map[asset.localIdentifier] = album.title }
            }
        }
        for asset in assets where map[asset.localIdentifier] == nil {
            map[asset.localIdentifier] = asset.mediaSubtypes.contains(.photoScreenshot) ? screenshots : unknown
        }
        return map
    }
}
