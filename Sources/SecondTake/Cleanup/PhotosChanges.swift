import CoreLocation
import Foundation
import Photos

/// All Photos edits, ordinary album additions and removals share a single
/// PhotoKit transaction. If the system denies it, no Finder files are trashed.
struct PhotosChanges {
    let updates: [(PHAsset, MetadataChange)]
    let removals: [PHAsset]
    let albums: [(PHAssetCollection, [PHAsset])]

    static func prepare(_ items: [Media], changes: Changes, allowCloud: Bool, advance: () -> Void) async throws -> Self?
    {
        guard !items.isEmpty else { return nil }
        try await PhotosAccess.authorize()
        let memberships = try PhotosAccess.albumMembership()
        var verified = [String: PHAsset]()
        var removals: [PHAsset] = []
        var updates: [(PHAsset, MetadataChange)] = []
        var additions: [String: [PHAsset]] = [:]
        for reviewed in items {
            try Task.checkCancellation()
            guard let key = reviewed.assetID else { throw AppIssue("Missing Photos identifier.") }
            let asset = try PhotosAccess.fetch(key)
            let now = PhotosAccess.snapshot(asset, albums: memberships[key] ?? [])
            guard now.stamp == reviewed.stamp, now.albums == reviewed.albums,
                now.traits.contains(.favorite) == reviewed.traits.contains(.favorite),
                now.place == reviewed.place, now.caption == reviewed.caption,
                now.keywords == reviewed.keywords,
                now.dates.first == reviewed.dates.first(where: { $0.source == .library })
            else {
                throw AppIssue("\(reviewed.name) changed in Photos. Scan again.")
            }
            let fresh = try await PhotosAccess.originals(asset, base: now, network: allowCloud)
            guard fresh.digest == reviewed.digest else {
                throw AppIssue("The original of \(reviewed.name) changed. Scan again.")
            }
            verified[reviewed.id] = asset
            if changes.removals.contains(reviewed.id) {
                guard asset.canPerform(.delete) else {
                    throw AppIssue("Photos won’t allow removal of \(reviewed.name).")
                }
                removals.append(asset)
            }
            if let edit = changes.metadata[reviewed.id] {
                guard asset.canPerform(.properties) else {
                    throw AppIssue("Photos won’t allow changes to \(reviewed.name).")
                }
                for album in edit.albums { additions[album.id, default: []].append(asset) }
                updates.append((asset, edit))
            }
            advance()
        }
        var albums = [(PHAssetCollection, [PHAsset])]()
        for (id, photos) in additions {
            guard
                let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
                    .firstObject,
                album.assetCollectionSubtype == .albumRegular, album.canPerform(.addContent)
            else {
                throw AppIssue("A target album is missing or can no longer be edited. Scan again.")
            }
            albums.append((album, photos))
        }
        // Hashing a large batch takes time. Detect edits made during that window.
        for original in verified.values {
            guard try PhotosAccess.fetch(original.localIdentifier).modificationDate == original.modificationDate else {
                throw AppIssue("A Photos item changed during verification. Scan again.")
            }
        }
        return Self(updates: updates, removals: removals, albums: albums)
    }

    func commit() async throws {
        guard !updates.isEmpty || !removals.isEmpty else { return }
        let albumFailure = AlbumFailure()
        try await PHPhotoLibrary.shared().performChanges {
            // Resolve every collection request before scheduling even one deletion.
            var requests = [(PHAssetCollectionChangeRequest, [PHAsset])]()
            for (album, assets) in albums {
                guard let request = PHAssetCollectionChangeRequest(for: album) else {
                    albumFailure.mark()
                    return
                }
                requests.append((request, assets))
            }
            for (request, assets) in requests { request.addAssets(assets as NSArray) }
            for (asset, edit) in updates {
                let request = PHAssetChangeRequest(for: asset)
                if let date = edit.date {
                    request.creationDate = date.value
                    #if compiler(>=6.4.4)
                        if #available(macOS 27.3, *), let zone = date.timeZone { request.timeZone = zone }
                    #endif
                }
                if let favorite = edit.favorite { request.isFavorite = favorite }
                if let place = edit.location {
                    request.location = CLLocation(latitude: place.latitude, longitude: place.longitude)
                }
                #if compiler(>=6.4)
                    if #available(macOS 27, *) {
                        if let caption = edit.caption { request.caption = caption }
                        for keyword in edit.keywords { request.addKeyword(keyword) }
                    }
                #endif
            }
            if !removals.isEmpty { PHAssetChangeRequest.deleteAssets(removals as NSArray) }
        }
        if albumFailure.failed { throw AppIssue("An album couldn’t be edited. Scan again.") }
    }
}

private final class AlbumFailure: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func mark() { lock.withLock { value = true } }
    var failed: Bool { lock.withLock { value } }
}
