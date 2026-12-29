import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ScanProblem: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let message: String
}

enum Folder {
    static func allowed(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return !parts.contains { part in
            let name = part.lowercased()
            return [".photoslibrary", ".photolibrary", ".aplibrary", ".migratedphotolibrary", ".app"].contains(
                where: name.hasSuffix)
                || [".trash", ".trashes"].contains(name)
        }
    }

    static func kind(_ url: URL) -> MediaKind? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        if type.conforms(to: .image) { return .photo }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        return nil
    }

    static func inventory(_ roots: [URL], dates: inout ExportDates, problems: inout [ScanProblem]) throws -> [Media] {
        var known = Set<String>()
        var files = [Media]()
        var companions = [String: Companions]()
        let manager = FileManager.default
        let properties: Set<URLResourceKey> = [
            .isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey,
            .isPackageKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
        ]
        for root in roots {
            try Task.checkCancellation()
            guard allowed(root), (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
            else {
                throw AppIssue("Choose a normal folder outside a Photos library or app package.")
            }
            var walkErrors: [ScanProblem] = []
            guard
                let enumerator = manager.enumerator(
                    at: root, includingPropertiesForKeys: Array(properties),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants],
                    errorHandler: { url, error in
                        walkErrors.append(.init(name: url.lastPathComponent, message: error.localizedDescription))
                        return true
                    })
            else { throw AppIssue("Can’t read \(root.lastPathComponent). Check folder access.") }
            for case let file as URL in enumerator {
                try Task.checkCancellation()
                let url = file.standardizedFileURL
                do {
                    let info = try file.resourceValues(forKeys: properties)
                    if info.isSymbolicLink == true { continue }
                    if info.isDirectory == true {
                        if info.isPackage == true || !allowed(url) { enumerator.skipDescendants() }
                        continue
                    }
                    guard info.isRegularFile == true, known.insert(url.path).inserted else { continue }
                    companions[url.deletingLastPathComponent().path, default: Companions()].insert(url)
                    guard kind(url) != nil || ExportDates.recognizes(url) else { continue }
                    if info.isUbiquitousItem == true && info.ubiquitousItemDownloadingStatus == .notDownloaded {
                        throw AppIssue("Download this file in Finder first.")
                    }
                    if ExportDates.recognizes(url) {
                        try dates.read(url)
                        continue
                    }
                    files.append(try snapshot(url))
                } catch is CancellationError { throw CancellationError() } catch {
                    problems.append(.init(name: url.lastPathComponent, message: error.localizedDescription))
                }
            }
            problems += walkErrors
        }
        for i in files.indices {
            if let url = files[i].file, companions[url.deletingLastPathComponent().path]?.protects(url) == true {
                files[i].traits.insert(.companion)
            }
        }
        return files
    }

    static func snapshot(_ url: URL) throws -> Media {
        guard let kind = kind(url), allowed(url), url.standardizedFileURL.path == url.resolvingSymlinksInPath().path
        else {
            throw AppIssue("Unsupported file, link or library package.")
        }
        let info = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
            .fileResourceIdentifierKey, .contentModificationDateKey, .creationDateKey, .attributeModificationDateKey,
        ])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
            size > 0, let modified = info.contentModificationDate
        else { throw AppIssue("Missing or empty file.") }
        let identity = info.fileResourceIdentifier.map { String(describing: $0) } ?? ""
        let stamp =
            "\(identity)|\(size)|\(modified.timeIntervalSince1970)|\(info.attributeModificationDate?.timeIntervalSince1970 ?? 0)"
        let name = url.lastPathComponent
        var item = Media(id: "file:" + url.path, stamp: stamp, name: name, kind: kind, bytes: Int64(size))
        if let date = info.creationDate { item.dates.append(.init(value: date, source: .filesystem)) }
        if let hint = ExportDates.filenameDate(name) { item.dates.insert(hint, at: 0) }
        let lower = name.lowercased().replacingOccurrences(of: "_", with: " ")
        if lower.hasPrefix("screenshot") || lower.hasPrefix("screen shot") { item.traits.insert(.screenshot) }
        if lower.hasPrefix("screen recording") || lower.hasPrefix("screenrecording") { item.traits.insert(.recording) }
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true { item.traits.insert(.raw) }
        if !FileManager.default.isDeletableFile(atPath: url.path) { item.traits.insert(.readOnly) }
        return item
    }

    static func hasSidecar(_ url: URL) -> Bool {
        let base = url.deletingPathExtension()
        return ["xmp", "XMP", "aae", "AAE"].contains { ext in
            FileManager.default.fileExists(atPath: base.appendingPathExtension(ext).path)
                || FileManager.default.fileExists(atPath: url.appendingPathExtension(ext).path)
        }
    }

    static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hasher = SHA256()
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
        }
        return Data(hasher.finalize()).base64EncodedString()
    }

    static func analyze(_ original: Media) async throws -> Media {
        guard let url = original.file else { throw AppIssue("Missing file URL.") }
        var item = original
        let fallback = item.dates
        item.dates = []
        item.digest = try digest(url)
        if item.isVideo {
            item = try await Movie.analyze(AVURLAsset(url: url), base: item)
        } else {
            item = try autoreleasepool {
                guard
                    let source = CGImageSourceCreateWithURL(
                        url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
                else { throw AppIssue("Unsupported photo format.") }
                return try photo(source, item)
            }
        }
        item.dates.append(contentsOf: fallback)
        guard try snapshot(url).stamp == original.stamp else {
            throw AppIssue("File changed during the scan. Scan again.")
        }
        return item
    }

    static func photo(_ source: CGImageSource, _ base: Media) throws -> Media {
        var item = base
        let image = try Visual.thumbnail(source, size: 640)
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        var w = props[kCGImagePropertyPixelWidth] as? Int ?? image.width
        var h = props[kCGImagePropertyPixelHeight] as? Int ?? image.height
        if (props[kCGImagePropertyOrientation] as? Int ?? 1) > 4 { swap(&w, &h) }
        if item.width == 0 {
            item.width = w
            item.height = h
        }
        if CGImageSourceGetCount(source) > 1 { item.traits.insert(.animated) }
        if let date = CaptureTime.fromProperties(props) { item.dates.append(date) }
        if !item.isPhotoLibrary, let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
            let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
            let lon = gps[kCGImagePropertyGPSLongitude] as? Double
        {
            let point = Place(
                latitude: gps[kCGImagePropertyGPSLatitudeRef] as? String == "S" ? -lat : lat,
                longitude: gps[kCGImagePropertyGPSLongitudeRef] as? String == "W" ? -lon : lon)
            if point.valid { item.place = point }
        }
        item.analysis = try Visual.analyze(image)
        return item
    }
}
