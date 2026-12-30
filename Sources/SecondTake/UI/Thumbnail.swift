import AVFoundation
import ImageIO
import SwiftUI

actor PreviewLoader {
    static let shared = PreviewLoader()
    private let cache = NSCache<NSString, CGImage>()
    private var pending: [String: Task<CGImage, Error>] = [:]
    private var active = 0
    private var waiting = [CheckedContinuation<Void, Never>]()

    init() {
        cache.totalCostLimit = 144 * 1_024 * 1_024
        cache.countLimit = 480
    }

    static func video(_ item: Media, network: Bool) async throws -> AVAsset {
        if let id = item.sharedAssetID {
            return try await PhotosAccess.video(PhotosAccess.fetchShared(id), network: false)
        }
        if let id = item.assetID { return try await PhotosAccess.video(PhotosAccess.fetch(id), network: network) }
        if let url = item.file { return AVURLAsset(url: url) }
        throw AppIssue("Cannot open the video.")
    }

    private func permit() async {
        if active < 5 {
            active += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty { active -= 1 } else { waiting.removeFirst().resume() }
    }

    func clear() { cache.removeAllObjects() }

    func image(_ item: Media, pixels: Int, network: Bool) async throws -> CGImage {
        let key = "\(item.revision)|\(pixels)|\(network)"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if let task = pending[key] { return try await task.value }
        await permit()
        defer { release() }
        try Task.checkCancellation()
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if let task = pending[key] { return try await task.value }
        let task = Task.detached(priority: .userInitiated) { () -> CGImage in
            if let id = item.sharedAssetID {
                return try await PhotosAccess.localPreview(PhotosAccess.fetchShared(id), pixels: pixels)
            }
            if let id = item.assetID {
                let asset = try PhotosAccess.fetch(id)
                if !network { return try await PhotosAccess.localPreview(asset, pixels: pixels) }
                return try await PhotosAccess.preview(asset, pixels: pixels, network: true)
            }
            if item.isVideo {
                let asset = try await Self.video(item, network: network)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: pixels, height: pixels)
                let time = CMTime(seconds: min(item.duration * 0.24, 1.2), preferredTimescale: 600)
                return try await generator.image(at: time).image
            }
            guard let url = item.file, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw AppIssue("Preview unavailable")
            }
            return try Visual.thumbnail(source, size: pixels)
        }
        pending[key] = task
        defer { pending[key] = nil }
        let result = try await task.value
        cache.setObject(result, forKey: key as NSString, cost: result.bytesPerRow * result.height)
        return result
    }
}

struct MediaImage: View {
    @EnvironmentObject private var model: Workspace
    let item: Media
    var pixels = 540
    var fit = false
    var localOnly = false
    private var network: Bool { !localOnly && item.sharedAssetID == nil && model.settings.allowCloud }
    @State private var bitmap: CGImage?
    @State private var problem: String?
    var body: some View {
        GeometryReader { box in
            ZStack {
                if !fit { Color.secondary.opacity(0.09) }
                if let bitmap {
                    Image(decorative: bitmap, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: fit ? .fit : .fill)
                        .frame(width: box.size.width, height: box.size.height)
                } else if let problem {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary).help(problem)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: box.size.width, height: box.size.height)
            .clipped()
        }
        .task(id: item.revision + String(pixels) + String(network)) {
            bitmap = nil
            problem = nil
            do {
                let image = try await PreviewLoader.shared.image(
                    item, pixels: pixels, network: network)
                if !Task.isCancelled { bitmap = image }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
        .accessibilityLabel(item.name)
    }
}

struct Thumbnail: View {
    let item: Media
    var compact = false
    var localOnly = false

    var body: some View {
        MediaImage(item: item, pixels: compact ? 200 : 540, localOnly: localOnly)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 5) {
                    if item.traits.contains(.favorite) { Image(systemName: "heart.fill") }
                    if item.traits.contains(.live) { Image(systemName: "livephoto") }
                    if item.isVideo {
                        Image(systemName: "play.fill").imageScale(.small)
                        if !compact { Text(item.duration.clockTime).monospacedDigit() }
                    }
                    if item.traits.contains(.raw) && !compact { Text("RAW") }
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.85), radius: 3)
                .padding(compact ? 4 : 8)
            }
    }
}

struct MediaSummary: View {
    let item: Media
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
            Text([item.origin, item.dimensions, item.sizeText].joined(separator: ", "))
                .foregroundStyle(.secondary).font(.callout).lineLimit(1)
        }
        .help(item.file?.path ?? item.name)
    }
}
