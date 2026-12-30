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

    /// Nil means every source.
    @Published private(set) var source: String?
    @Published private(set) var sources: [SourceGroup] = []
    @Published private(set) var sourcesAreAlbums = false
    /// Nil when no scan is running.
    @Published private(set) var scanProgress: Double?
    private var knownSources: [String: String] = [:]

    private var saved: SavedState
    private var loadNumber = 0
    private var backgroundToken: PHPersistentChangeToken?

    private static let saveQueue = DispatchQueue(label: "sift.save")
    private static let saveURL = URL.applicationSupportDirectory.appending(path: "sift-state.json")
    private static let sourcesURL = URL.applicationSupportDirectory.appending(path: "sift-sources.json")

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
        if let data = try? Data(contentsOf: Self.sourcesURL),
           let map = try? JSONDecoder().decode([String: String].self, from: data) {
            knownSources = map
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
        let source = source
        let known = knownSources
        let albumsOnly = sourcesAreAlbums
        isLoading = true

        Task {
            let result: LoadedDeck = await Task.detached(priority: .userInitiated) {
                var cards = PhotoLibrary.loadDeck(order: order, filter: filter, excluding: reviewed)
                if let source {
                    cards = Self.only(source, in: cards, known: known, albumsOnly: albumsOnly)
                }
                return LoadedDeck(cards: cards, pending: PhotoLibrary.assets(withIDs: pendingIDs))
            }.value
            guard thisLoad == loadNumber else { return }
            // The deck is hidden while loading, but re-check in case anything changed.
            deck = result.cards.filter { !saved.reviewed.contains($0.localIdentifier) }
            let stillPending = Set(saved.pendingDelete)
            pendingDelete = result.pending.filter { stillPending.contains($0.localIdentifier) }
            isLoading = false
        }
    }

    private struct LoadedDeck {
        let cards: [PHAsset]
        let pending: [PHAsset]
    }

    func startOver() {
        saved.reviewed = Set(saved.pendingDelete)
        history = []
        save()
        reload()
    }

    // MARK: Sources

    /// Picking a source shows photos and videos from it, so the count in the list matches the deck.
    func setSource(_ name: String?) {
        source = name
        if name != nil {
            filter = .all
            UserDefaults.standard.set(filter.rawValue, forKey: "filter")
        }
        reload()
    }

    /// Lists each source with how many items are still unsorted.
    func scanSources() {
        guard scanProgress == nil else { return }
        scanProgress = 0
        let reviewed = saved.reviewed
        let known = knownSources

        let progress: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                self?.updateScan(to: value)
            }
        }

        Task {
            let scan: SourceScan = await Task.detached(priority: .userInitiated) {
                Self.runScan(reviewed: reviewed, known: known, progress: progress)
            }.value
            finishScan(scan)
        }
    }

    /// Ignores a late update that arrives after the scan has finished.
    private func updateScan(to value: Double) {
        guard let current = scanProgress, value > current else { return }
        scanProgress = value
    }

    private func finishScan(_ scan: SourceScan) {
        sources = scan.groups
        sourcesAreAlbums = scan.found.usedAlbums
        if !scan.found.usedAlbums {
            knownSources = scan.found.sourceByID
            write(knownSources, to: Self.sourcesURL)
        }
        scanProgress = nil
    }

    nonisolated private static func only(
        _ source: String,
        in cards: [PHAsset],
        known: [String: String],
        albumsOnly: Bool
    ) -> [PHAsset] {
        let found = SourceReader.read(cards, known: known, albumsOnly: albumsOnly, progress: { _ in })
        return cards.filter { (card: PHAsset) -> Bool in
            found.sourceByID[card.localIdentifier] == source
        }
    }

    private struct SourceScan {
        let found: SourceReader.Result
        let groups: [SourceGroup]
    }

    nonisolated private static func runScan(
        reviewed: Set<String>,
        known: [String: String],
        progress: @escaping @Sendable (Double) -> Void
    ) -> SourceScan {
        let assets = PhotoLibrary.loadDeck(order: .newest, filter: .all, excluding: reviewed)
        let found = SourceReader.read(assets, known: known, progress: progress)

        var counts: [String: Int] = [:]
        for asset in assets {
            let name: String = found.sourceByID[asset.localIdentifier] ?? SourceReader.unknown
            counts[name, default: 0] += 1
        }

        var groups: [SourceGroup] = []
        for (name, count) in counts {
            groups.append(SourceGroup(name: name, count: count))
        }
        groups.sort { (first: SourceGroup, second: SourceGroup) -> Bool in
            if first.count != second.count { return first.count > second.count }
            return first.name < second.name
        }
        return SourceScan(found: found, groups: groups)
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
        write(saved, to: Self.saveURL)
    }

    private func write<Value: Encodable>(_ state: Value, to url: URL) {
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
