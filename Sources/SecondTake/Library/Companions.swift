import Foundation
import UniformTypeIdentifiers

/// This index belongs to one directory. Compare basenames because macOS
/// can report the same parent with and without a /private prefix.
/// Rebuilding the index before applying changes catches newly arrived siblings.
struct Companions {
    private var counts: [String: Int] = [:]
    private var compound = Set<String>()
    private var sidecars = Set<String>()
    private var overlays = Set<String>()

    mutating func insert(_ url: URL) {
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if ["xmp", "aae"].contains(ext) {
            sidecars.insert(stem)
            return
        }
        guard let kind = Folder.kind(url) else { return }
        counts[stem, default: 0] += 1
        if kind == .video || UTType(filenameExtension: ext)?.conforms(to: .rawImage) == true {
            compound.insert(stem)
        }
        if stem.hasSuffix("-overlay") {
            overlays.insert(stem)
            overlays.insert(String(stem.dropLast(8)) + "-main")
        }
    }

    func protects(_ file: URL, writingMetadata: Bool = false) -> Bool {
        let stem = file.deletingPathExtension().lastPathComponent.lowercased()
        if sidecars.contains(stem) || sidecars.contains(file.lastPathComponent.lowercased()) || overlays.contains(stem)
        {
            return true
        }
        return counts[stem, default: 0] > 1 && (writingMetadata || compound.contains(stem))
    }

    static func verify(_ files: [Media], changes: Changes) throws {
        let affected = files.filter { changes.removals.contains($0.id) || changes.metadata[$0.id] != nil }
        let groups = Dictionary(grouping: affected.compactMap(\.file), by: { $0.deletingLastPathComponent() })
        for (parent, urls) in groups {
            try Task.checkCancellation()
            var index = Companions()
            for sibling in try FileManager.default.contentsOfDirectory(
                at: parent, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
            {
                index.insert(sibling)
            }
            for file in urls where index.protects(file, writingMetadata: changes.metadata["file:" + file.path] != nil) {
                throw AppIssue("A related file was found beside \(file.lastPathComponent). Scan again before cleanup.")
            }
        }
    }
}

/// Only read our own small, local packets. Other applications' XMP and
/// adjustment data stay opaque and protected from automatic cleanup.
extension Sidecar {
    static func read(into item: inout Media) {
        guard let file = item.file, item.traits.contains(.companion) else { return }
        let packet = file.deletingPathExtension().appendingPathExtension("xmp")
        guard
            let info = try? packet.resourceValues(forKeys: [
                .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey,
                .ubiquitousItemDownloadingStatusKey,
            ]),
            info.isRegularFile == true, info.isSymbolicLink == false,
            info.ubiquitousItemDownloadingStatus != .notDownloaded,
            let size = info.fileSize, size > 0, size < 65_536,
            let text = try? String(contentsOf: packet, encoding: .utf8),
            text.contains("xmp:CreatorTool=\"Second Take\"")
        else { return }
        func attribute(_ name: String) -> String? {
            guard let start = text.range(of: " " + name + "=\"")?.upperBound,
                let end = text[start...].firstIndex(of: "\"")
            else { return nil }
            return String(text[start..<end])
        }
        if let value = attribute("exif:DateTimeOriginal"), let date = ISO8601DateFormatter().date(from: value) {
            item.dates.insert(.init(value: date, source: .sidecar), at: 0)
        }
        if let lat = degrees(attribute("exif:GPSLatitude")), let lon = degrees(attribute("exif:GPSLongitude")) {
            let position = Place(latitude: lat, longitude: lon)
            if position.valid { item.place = position }
        }
    }

    private static func degrees(_ value: String?) -> Double? {
        guard let value, let sign = value.last, "NSEW".contains(sign) else { return nil }
        let parts = value.dropLast().split(separator: ",")
        guard parts.count == 2, let whole = Double(parts[0]), let minutes = Double(parts[1]),
            whole >= 0, (0...60).contains(minutes)
        else { return nil }
        return (whole + minutes / 60) * ("SW".contains(sign) ? -1 : 1)
    }
}
