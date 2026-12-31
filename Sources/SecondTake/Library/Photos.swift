import AVFoundation
import AppKit
import CryptoKit
import Photos
import UniformTypeIdentifiers

enum PhotosPermissionError: LocalizedError, Sendable {
    case denied, restricted, unavailable

    var title: String {
        switch self {
        case .denied: "Allow Photos Access"
        case .restricted: "Photos Access Is Restricted"
        case .unavailable: "Couldn’t Confirm Photos Access"
        }
    }

    var errorDescription: String? {
        switch self {
        case .denied:
            "In System Settings, go to Privacy & Security → Photos and allow Second Take. Then try again."
        case .restricted:
            "Screen Time or a device policy may be limiting Photos access on this Mac. You can still scan a folder."
        case .unavailable:
            "macOS didn’t confirm access. Quit Second Take and reopen the latest version, or choose a folder to scan."
        }
    }
}

enum PhotosAccess {
    @MainActor @discardableResult
    static func authorize(
        status: () -> PHAuthorizationStatus = { PHPhotoLibrary.authorizationStatus(for: .readWrite) },
        request: () async -> PHAuthorizationStatus = { await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
    ) async throws -> PHAuthorizationStatus {
        try Task.checkCancellation()
        var access = status()
        if access == .notDetermined {
            access = await request()
            try Task.checkCancellation()
            // macOS may decline to show a prompt without recording a user decision.
            if access == .denied || access == .notDetermined { access = status() }
        }
        switch access {
        case .authorized, .limited: return access
        case .denied: throw PhotosPermissionError.denied
        case .restricted: throw PhotosPermissionError.restricted
        case .notDetermined: throw PhotosPermissionError.unavailable
        @unknown default: throw PhotosPermissionError.unavailable
        }
    }

    static func fetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.includeHiddenAssets = false
        options.includeAssetSourceTypes = [.typeUserLibrary]
        return options
    }

    static func mediaOptions() -> PHFetchOptions {
        let options = fetchOptions()
        #if compiler(>=6.4)
            if #available(macOS 27, *) { options.prefetchAssetExtendedMetadata = true }
        #endif
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        return options
    }

    static func inventory(includingAlbums: Bool = true) throws -> [Media] {
        let results = PHAsset.fetchAssets(with: mediaOptions())
        let albums = includingAlbums ? try albumMembership() : [:]
        var items = [Media]()
        items.reserveCapacity(results.count)
        for i in 0..<results.count {
            try Task.checkCancellation()
            autoreleasepool {
                let asset = results.object(at: i)
                items.append(snapshot(asset, albums: albums[asset.localIdentifier] ?? []))
            }
        }
        return items
    }

    /// Fetch once per ordinary album rather than issuing a containing-albums
    /// query per asset across a large library. Smart albums manage themselves.
    static func albumMembership() throws -> [String: [Album]] {
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var map = [String: [Album]]()
        for i in 0..<albums.count {
            try Task.checkCancellation()
            autoreleasepool {
                let album = albums.object(at: i)
                let info = albumInfo(album)
                let contents = PHAsset.fetchAssets(in: album, options: fetchOptions())
                contents.enumerateObjects { asset, _, _ in
                    map[asset.localIdentifier, default: []].append(info)
                }
            }
        }
        return map
    }

    static func albumInfo(_ album: PHAssetCollection) -> Album {
        Album(
            id: album.localIdentifier, name: album.localizedTitle ?? "Untitled Album",
            editable: album.canPerform(.addContent))
    }

    /// A cleanup usually touches only a handful of assets. Query the same
    /// ordinary albums as inventory, without enumerating their contents.
    static func albums(containing asset: PHAsset) -> [Album] {
        let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        var albums = [Album]()
        for index in 0..<collections.count {
            let album = collections.object(at: index)
            if album.assetCollectionSubtype == .albumRegular { albums.append(albumInfo(album)) }
        }
        return albums
    }

    static func refreshMetadata(for item: Media) throws -> Media {
        guard let key = item.assetID else { throw AppIssue("Missing Photos identifier.") }
        let asset = try fetch(key)
        var fresh = snapshot(asset, albums: albums(containing: asset))
        fresh.name = item.name
        fresh.bytes = item.bytes
        fresh.digest = item.digest
        fresh.analysis = item.analysis
        fresh.frameRate = item.frameRate
        fresh.traits.formUnion(item.traits.intersection([.raw, .audio, .animated, .ambiguousDate]))
        fresh.dates += item.dates.filter { $0.source != .library }
        return fresh
    }

    static func fetch(_ id: String) throws -> PHAsset {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: fetchOptions()).firstObject else {
            throw AppIssue("An item is missing or no longer accessible in Photos. Scan again.")
        }
        return asset
    }

    static func stamp(_ asset: PHAsset) -> String {
        let modified = asset.modificationDate?.timeIntervalSince1970 ?? 0
        return "\(modified)|\(asset.pixelWidth)x\(asset.pixelHeight)|\(asset.duration)|\(asset.hasAdjustments)"
    }

    static func snapshot(_ asset: PHAsset, albums: [Album]) -> Media {
        let isVideo = asset.mediaType == .video
        var item = Media(
            id: "photos:" + asset.localIdentifier, stamp: stamp(asset),
            name: isVideo ? "Video" : "Photo", kind: isVideo ? .video : .photo,
            width: asset.pixelWidth, height: asset.pixelHeight, duration: asset.duration)
        if let date = asset.creationDate { item.dates.append(.init(value: date, source: .library)) }
        item.albums = albums.sorted { $0.id < $1.id }
        if let point = asset.location?.coordinate {
            item.place = Place(latitude: point.latitude, longitude: point.longitude)
        }
        if asset.isFavorite { item.traits.insert(.favorite) }
        if asset.hasAdjustments { item.traits.insert(.edited) }
        if let id = asset.burstIdentifier {
            item.traits.insert(.burst)
            item.burstID = id
        }
        if asset.mediaSubtypes.contains(.photoLive) { item.traits.insert(.live) }
        if asset.mediaSubtypes.contains(.photoScreenshot) { item.traits.insert(.screenshot) }
        if asset.mediaSubtypes.contains(.videoScreenRecording) { item.traits.insert(.recording) }
        if asset.mediaSubtypes.contains(.photoHDR) { item.traits.insert(.hdr) }
        if asset.mediaSubtypes.contains(.photoAnimation) { item.traits.insert(.animated) }
        if asset.mediaSubtypes.contains(.spatialMedia) { item.traits.insert(.spatial) }
        if asset.mediaSubtypes.contains(.videoCinematic) { item.traits.insert(.cinematic) }
        if !asset.canPerform(.delete) { item.traits.insert(.readOnly) }
        #if compiler(>=6.4)
            if #available(macOS 27, *) {
                let metadata = asset.extendedMetadata
                item.name = metadata.originalFilename ?? item.name
                item.caption = metadata.caption
                item.keywords = metadata.keywords.sorted()
                #if compiler(>=6.4.4)
                    if #available(macOS 27.3, *), !item.dates.isEmpty {
                        item.dates[0].zone = metadata.timeZone?.identifier
                    }
                #endif
            } else {
                item.traits.insert(.limitedMetadata)
            }
        #else
            item.traits.insert(.limitedMetadata)
        #endif
        return item
    }

    static func displayName(for asset: PHAsset, fallback: String) -> String {
        guard fallback == "Photo" || fallback == "Video" else { return fallback }
        let primary: PHAssetResourceType = asset.mediaType == .video ? .video : .photo
        let resource = PHAssetResource.assetResources(for: asset).first { $0.type == primary }
        return resource.map(filename) ?? fallback
    }

    static func filename(_ resource: PHAssetResource) -> String {
        #if compiler(>=6.4)
            if #available(macOS 27, *) { return resource.filename ?? "Untitled" }
        #endif
        return resource.originalFilename
    }

    static func analyze(_ base: Media, network: Bool) async throws -> Media {
        guard let key = base.assetID else { throw AppIssue("Missing Photos identifier.") }
        let asset = try fetch(key)
        var item = try await originals(asset, base: base, network: network, includeTime: true)
        try Task.checkCancellation()
        if item.isVideo {
            let movie = try await video(asset, network: network)
            item = try await Movie.analyze(movie, base: item)
        } else {
            let image = try await preview(asset, pixels: 640, network: network)
            item.analysis = try autoreleasepool { try Visual.analyze(image) }
        }
        if let date = ExportDates.filenameDate(item.name) { item.dates.append(date) }
        return item
    }

    /// Hash every original component of compound assets. A matching JPEG is
    /// insufficient evidence if a Live Photo's motion or RAW alternate differs.
    static func originals(_ asset: PHAsset, base: Media, network: Bool, includeTime: Bool = false) async throws -> Media
    {
        let resources = PHAssetResource.assetResources(for: asset).filter {
            [.photo, .video, .pairedVideo, .alternatePhoto, .audio].contains($0.type)
        }
        guard let primary = resources.first(where: { $0.type == (base.isVideo ? .video : .photo) }),
            !base.traits.contains(.live) || resources.contains(where: { $0.type == .pairedVideo })
        else {
            throw AppIssue("Not all original components are available in Photos.")
        }
        var item = base
        item.name = filename(primary)
        item.bytes = 0
        var parts = [String]()
        for resource in resources {
            try Task.checkCancellation()
            if UTType(filenameExtension: (filename(resource) as NSString).pathExtension)?.conforms(to: .rawImage)
                == true
            {
                item.traits.insert(.raw)
            }
            let (hash, bytes, header) = try await resourceDigest(
                resource, network: network,
                includeHeader: includeTime && resource.type == .photo)
            if !header.isEmpty, let time = CaptureTime.fromHeader(header, complete: Int64(header.count) == bytes) {
                item.dates.append(time)
            }
            guard bytes > 0 else { throw AppIssue("Photos returned an empty original.") }
            item.bytes += bytes
            parts.append(resources.count == 1 ? hash : "\(resource.type.rawValue)=\(hash)")
        }
        item.digest = parts.count == 1 ? parts[0] : fingerprint(parts.sorted().joined(separator: "|"))
        return item
    }

    private static func resourceDigest(
        _ resource: PHAssetResource, network: Bool,
        includeHeader: Bool
    ) async throws -> (String, Int64, Data) {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = network
        let manager = PHAssetResourceManager.default()
        let stream = HashStream(headerLimit: includeHeader ? 512 * 1024 : 0)
        let request = PhotoRequest<(String, Int64, Data)>()
        return try await request.run { complete in
            let token = manager.requestData(for: resource, options: options, dataReceivedHandler: stream.append) {
                error in
                if let error { complete(.failure(error)) } else { complete(.success(stream.finish())) }
            }
            return { manager.cancelDataRequest(token) }
        }
    }

    static func needsCloud(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == PHPhotosErrorDomain && error.code == PHPhotosError.networkAccessRequired.rawValue
    }

    static func missingMedia(_ info: [AnyHashable: Any]?, fallback: String) -> Error {
        if info?[PHImageCancelledKey] as? Bool == true { return CancellationError() }
        if let error = info?[PHImageErrorKey] as? Error { return error }
        if info?[PHImageResultIsInCloudKey] as? Bool == true {
            return NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.networkAccessRequired.rawValue)
        }
        return AppIssue(fallback)
    }

    static func preview(_ asset: PHAsset, pixels: Int, network: Bool, quick: Bool = false) async throws -> CGImage {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = network
        options.deliveryMode = quick ? .fastFormat : .highQualityFormat
        options.resizeMode = .fast
        let size = CGSize(width: pixels, height: pixels)
        let manager = PHImageManager.default()
        let request = PhotoRequest<CGImage>()
        return try await request.run { complete in
            let token = manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) {
                image, info in
                let error = info?[PHImageErrorKey] as? Error
                let localThumbnail = quick && !network && error.map(needsCloud) == true
                if let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                    info?[PHImageCancelledKey] as? Bool != true, error == nil || localThumbnail
                {
                    complete(.success(cg))
                } else {
                    complete(.failure(missingMedia(info, fallback: "Photos couldn’t provide a preview.")))
                }
            }
            return { manager.cancelImageRequest(token) }
        }
    }

    static func video(_ asset: PHAsset, network: Bool) async throws -> AVAsset {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = network
        options.deliveryMode = .highQualityFormat
        let manager = PHImageManager.default()
        let request = PhotoRequest<AVAsset>()
        return try await request.run { complete in
            let token = manager.requestAVAsset(forVideo: asset, options: options) { movie, _, info in
                if let movie {
                    complete(.success(movie))
                } else {
                    complete(.failure(missingMedia(info, fallback: "Photos couldn’t open the video.")))
                }
            }
            return { manager.cancelImageRequest(token) }
        }
    }
}

final class HashStream: @unchecked Sendable {
    private let lock = NSLock()
    private var hasher = SHA256()
    private var bytes: Int64 = 0
    private let headerLimit: Int
    private var header = Data()
    init(headerLimit: Int) { self.headerLimit = headerLimit }
    func append(_ data: Data) {
        lock.withLock {
            if header.count < headerLimit { header.append(data.prefix(headerLimit - header.count)) }
            hasher.update(data: data)
            bytes += Int64(data.count)
        }
    }
    func finish() -> (String, Int64, Data) {
        lock.withLock { (Data(hasher.finalize()).base64EncodedString(), bytes, header) }
    }
}

/// A Photos callback may arrive before the request identifier, after cancellation
/// or more than once. Complete a Swift task at most once in all three cases.
final class PhotoRequest<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var finished = false
    private var stop: (() -> Void)?

    func run(_ start: (@escaping (Result<Value, Error>) -> Void) -> () -> Void) async throws -> Value {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let cancelled = lock.withLock {
                    if finished { return true }
                    self.continuation = continuation
                    return false
                }
                if cancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let cancel = start { [self] result in finish(result) }
                let late = lock.withLock {
                    if finished { return true }
                    stop = cancel
                    return false
                }
                if late && Task.isCancelled { cancel() }
            }
        } onCancel: {
            self.finish(.failure(CancellationError()), cancel: true)
        }
    }

    private func finish(_ result: Result<Value, Error>, cancel: Bool = false) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let current = continuation
        let action = stop
        continuation = nil
        stop = nil
        lock.unlock()
        if cancel { action?() }
        current?.resume(with: result)
    }
}

#if compiler(<6.4)
    // The macOS 27 SDK names the animation bit that PhotoKit has returned since macOS 10.15.
    extension PHAssetMediaSubtype {
        fileprivate static var photoAnimation: Self { Self(rawValue: 1 << 6) }
    }
#endif
