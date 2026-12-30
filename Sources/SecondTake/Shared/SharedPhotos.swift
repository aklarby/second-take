import CoreGraphics
import Foundation
import Photos

extension PhotosAccess {
    private static func sharedOptions() -> PHFetchOptions {
        let options = mediaOptions()
        // Some album members may already be library assets. Only an independent
        // fetch of the main library establishes membership there.
        options.includeAssetSourceTypes = [.typeCloudShared, .typeUserLibrary]
        return options
    }

    static func sharedCatalog() throws -> SharedCatalog {
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
        let options = sharedOptions()
        var catalog = SharedCatalog()
        for i in 0..<albums.count {
            try Task.checkCancellation()
            let album = albums.object(at: i)
            let contents = PHAsset.fetchAssets(in: album, options: options)
            var members = [Media]()
            members.reserveCapacity(contents.count)
            for j in 0..<contents.count {
                try Task.checkCancellation()
                autoreleasepool {
                    let asset = contents.object(at: j)
                    var item = snapshot(asset, albums: [])
                    item.name = displayName(for: asset, fallback: item.name)
                    members.append(item)
                }
            }
            catalog.add(albumInfo(album), contents: members)
        }
        return catalog
    }

    static func fetchShared(_ id: String) throws -> PHAsset {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: sharedOptions()).firstObject else {
            throw AppIssue("This shared item is no longer available. Check the album again.")
        }
        return asset
    }

    static func localPreview(_ asset: PHAsset, pixels: Int) async throws -> CGImage {
        do {
            return try await preview(asset, pixels: pixels, network: false)
        } catch {
            try Task.checkCancellation()
            // An optimized library can still have a smaller cached thumbnail.
            return try await preview(asset, pixels: min(256, pixels), network: false, quick: true)
        }
    }
}

struct SharedPhotos: Sendable {
    let previous: [String: Media]
    let previews: SharedPreviewCache

    private func asset(for item: Media) throws -> PHAsset {
        let asset: PHAsset
        if let id = item.sharedAssetID {
            asset = try PhotosAccess.fetchShared(id)
        } else if let id = item.assetID {
            asset = try PhotosAccess.fetch(id)
        } else {
            throw AppIssue("Expected a Photos library item.")
        }
        guard PhotosAccess.stamp(asset) == item.stamp else {
            throw AppIssue("This item changed. Check the album again.")
        }
        return asset
    }

    func prepare(_ base: Media) async throws -> Media {
        var item = base
        if let saved = previous[item.id], item.isPhotoLibrary, saved.stamp == item.stamp,
            saved.kind == item.kind, saved.verified
        {
            item.name = saved.name
            item.digest = saved.digest
            item.bytes = saved.bytes
            if !item.isVideo, let frame = saved.analysis.frames.first, let detail = saved.analysis.localEdges {
                item.analysis = Analysis(frames: [frame], localEdges: detail)
                return item
            }
        }
        if let signature = await previews.lookup(item) {
            item.analysis = signature
            return item
        }
        do {
            let asset = try asset(for: item)
            let image = try await PhotosAccess.localPreview(asset, pixels: 320)
            try Task.checkCancellation()
            guard max(image.width, image.height) >= 48 else { return item }
            item.analysis = try autoreleasepool {
                Analysis(frames: [try Visual.frame(image, still: false)], localEdges: try Visual.localEdges(image))
            }
            await previews.store(item)
        } catch {
            try Task.checkCancellation()
            // Keep unavailable items in coverage counts and in album results.
            item.analysis = Analysis()
        }
        return item
    }

    func original(_ base: Media) async throws -> Media {
        try await PhotosAccess.originals(asset(for: base), base: base, network: false)
    }
}
