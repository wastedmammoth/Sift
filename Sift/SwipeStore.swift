import Photos
import SwiftUI

enum LibraryAccess {
    case notAsked, full, needsSettings
}

/// What gets remembered between launches. Only photo IDs, never the photos.
private struct SavedState: Codable {
    var reviewed: Set<String> = []
    var pendingDelete: [String] = []
    var recentAlbums: [String] = []
}

@MainActor
final class SwipeStore: ObservableObject {

    enum Decision {
        case keep
        case delete
        /// `added` is false when the photo was already in that album.
        case album(PHAssetCollection, added: Bool)
    }

    struct HistoryItem {
        let asset: PHAsset
        let decision: Decision
    }

    @Published private(set) var access: LibraryAccess = .notAsked
    @Published private(set) var isLoading = true
    /// Last element is the card on top.
    @Published private(set) var deck: [PHAsset] = []
    @Published private(set) var pendingDelete: [PHAsset] = []
    @Published private(set) var history: [HistoryItem] = []
    @Published private(set) var order: DeckOrder
    @Published private(set) var filter: DeckFilter
    @Published var errorMessage: String?

    private var saved: SavedState
    private var loadNumber = 0
    private var backgroundToken: PHPersistentChangeToken?

    private static let saveQueue = DispatchQueue(label: "sift.save")
    private static let saveURL = URL.applicationSupportDirectory.appending(path: "sift-state.json")

    init() {
        let defaults = UserDefaults.standard
        order = DeckOrder(rawValue: defaults.string(forKey: "order") ?? "") ?? .newest
        filter = DeckFilter(rawValue: defaults.string(forKey: "filter") ?? "") ?? .all
        if let data = try? Data(contentsOf: Self.saveURL),
           let state = try? JSONDecoder().decode(SavedState.self, from: data) {
            saved = state
        } else {
            saved = SavedState()
        }
        refreshAccess()
        if access == .full { reload() }
    }

    // MARK: Access

    func requestAccess() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refreshAccess()
        if access == .full { reload() }
    }

    private func refreshAccess() {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: access = .full
        case .notDetermined: access = .notAsked
        default: access = .needsSettings
        }
    }

    func didEnterBackground() {
        guard access == .full else { return }
        backgroundToken = PHPhotoLibrary.shared().currentChangeToken
    }

    /// Reloads only if the library changed while the app was away.
    func didBecomeActive() {
        let previous = access
        refreshAccess()
        guard access == .full else { return }
        if previous != .full {
            reload()
        } else if let token = backgroundToken {
            backgroundToken = nil
            if token != PHPhotoLibrary.shared().currentChangeToken { reload() }
        }
    }

    // MARK: Deck

    func setOrder(_ newValue: DeckOrder) {
        order = newValue
        UserDefaults.standard.set(newValue.rawValue, forKey: "order")
        reload()
    }

    func setFilter(_ newValue: DeckFilter) {
        filter = newValue
        UserDefaults.standard.set(newValue.rawValue, forKey: "filter")
        reload()
    }

    func reload() {
        loadNumber += 1
        let thisLoad = loadNumber
        let order = order
        let filter = filter
        let reviewed = saved.reviewed
        let pendingIDs = saved.pendingDelete
        isLoading = true

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                (
                    PhotoLibrary.loadDeck(order: order, filter: filter, excluding: reviewed),
                    PhotoLibrary.assets(withIDs: pendingIDs)
                )
            }.value
            guard thisLoad == loadNumber else { return }
            // The deck is hidden while loading, but re-check in case anything changed.
            deck = result.0.filter { !saved.reviewed.contains($0.localIdentifier) }
            let stillPending = Set(saved.pendingDelete)
            pendingDelete = result.1.filter { stillPending.contains($0.localIdentifier) }
            isLoading = false
        }
    }

    func startOver() {
        saved.reviewed = Set(saved.pendingDelete)
        history = []
        save()
        reload()
    }

    // MARK: Decisions

    func keep(_ asset: PHAsset) {
        record(asset, .keep)
    }

    func markForDeletion(_ asset: PHAsset) {
        guard asset.canPerform(.delete) else {
            errorMessage = "iOS doesn't allow this one to be deleted. It may have been synced from a computer."
            return
        }
        pendingDelete.append(asset)
        saved.pendingDelete.append(asset.localIdentifier)
        record(asset, .delete)
    }

    /// Returns true once the photo is in the album.
    func add(_ asset: PHAsset, to album: Album) async -> Bool {
        do {
            let alreadyThere = PhotoLibrary.isInAlbum(asset, albumID: album.id)
            if !alreadyThere {
                try await PhotoLibrary.add(asset, to: album.collection)
            }
            saved.recentAlbums.removeAll { $0 == album.id }
            saved.recentAlbums.insert(album.id, at: 0)
            saved.recentAlbums = Array(saved.recentAlbums.prefix(4))
            pendingAlbum = (asset.localIdentifier, album.collection, !alreadyThere)
            return true
        } catch {
            errorMessage = "Couldn't add to \(album.title). \(error.localizedDescription)"
            return false
        }
    }

    /// Set by `add`, consumed by `finishAlbum` after the card has flown off.
    private var pendingAlbum: (id: String, collection: PHAssetCollection, added: Bool)?

    func finishAlbum(_ asset: PHAsset) {
        guard let done = pendingAlbum, done.id == asset.localIdentifier else { return }
        pendingAlbum = nil
        record(asset, .album(done.collection, added: done.added))
    }

    private func record(_ asset: PHAsset, _ decision: Decision) {
        saved.reviewed.insert(asset.localIdentifier)
        history.append(HistoryItem(asset: asset, decision: decision))
        if deck.last?.localIdentifier == asset.localIdentifier {
            deck.removeLast()
        } else {
            deck.removeAll { $0.localIdentifier == asset.localIdentifier }
        }
        save()
    }

    func undo() async {
        guard let last = history.popLast() else { return }
        let id = last.asset.localIdentifier

        switch last.decision {
        case .keep:
            break
        case .delete:
            removeFromPile(id)
        case .album(let collection, let added):
            if added {
                do {
                    try await PhotoLibrary.remove(last.asset, from: collection)
                } catch {
                    history.append(last)
                    errorMessage = "Couldn't undo. \(error.localizedDescription)"
                    return
                }
            }
        }
        saved.reviewed.remove(id)
        deck.removeAll { $0.localIdentifier == id }
        deck.append(last.asset)
        save()
    }

    // MARK: Delete pile

    /// Takes a photo out of the pile and counts it as kept.
    func rescue(_ asset: PHAsset) {
        removeFromPile(asset.localIdentifier)
        save()
    }

    private func removeFromPile(_ id: String) {
        pendingDelete.removeAll { $0.localIdentifier == id }
        saved.pendingDelete.removeAll { $0 == id }
    }

    /// Returns true if the photos were deleted, false if cancelled or failed.
    func deletePile() async -> Bool {
        let batch = pendingDelete
        guard !batch.isEmpty else { return false }
        do {
            try await PhotoLibrary.delete(batch)
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return false
        } catch {
            errorMessage = "Nothing was deleted. \(error.localizedDescription)"
            return false
        }
        let gone = Set(batch.map(\.localIdentifier))
        pendingDelete.removeAll { gone.contains($0.localIdentifier) }
        saved.pendingDelete.removeAll { gone.contains($0) }
        saved.reviewed.subtract(gone)
        history.removeAll { gone.contains($0.asset.localIdentifier) }
        save()
        return true
    }

    // MARK: Albums

    /// Recently used albums first, then the rest alphabetically.
    func albums() -> (recent: [Album], others: [Album]) {
        let all = PhotoLibrary.albums()
        let recent = saved.recentAlbums.compactMap { id in all.first { $0.id == id } }
        let recentIDs = Set(recent.map(\.id))
        return (recent, all.filter { !recentIDs.contains($0.id) })
    }

    // MARK: Saving

    private func save() {
        let state = saved
        let url = Self.saveURL
        Self.saveQueue.async {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if let data = try? JSONEncoder().encode(state) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
