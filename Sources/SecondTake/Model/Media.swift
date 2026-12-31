import CryptoKit
import Foundation

enum MediaKind: String, Codable, CaseIterable, Sendable {
    case photo, video
    var label: String { self == .photo ? "Photos" : "Videos" }
    var symbol: String { self == .photo ? "photo" : "video" }
}

enum Trait: String, Codable, Sendable {
    case favorite, edited, live, raw, animated, burst, screenshot, recording, companion
    case hdr, audio, readOnly, ambiguousDate, incomplete, spatial, cinematic, limitedMetadata

    var label: String {
        switch self {
        case .favorite: "Favorite"
        case .edited: "Edited"
        case .live: "Live Photo"
        case .raw: "RAW"
        case .animated: "Animated"
        case .burst: "Burst"
        case .screenshot: "Screenshot"
        case .recording: "Screen recording"
        case .companion: "Companion file"
        case .hdr: "HDR"
        case .audio: "Audio"
        case .readOnly: "Read-only"
        case .ambiguousDate: "Uncertain date"
        case .incomplete: "Partial scan"
        case .spatial: "Spatial"
        case .cinematic: "Cinematic"
        case .limitedMetadata: "Limited metadata"
        }
    }
}

enum DateSource: String, Codable, CaseIterable, Sendable {
    case library = "Photos"
    case camera = "Camera"
    case movie = "Video Metadata"
    case memory = "Snapchat Memory"
    case message = "Chat Sent"
    case inferred = "Possible Memory Time"
    case filename = "Filename (Day Only)"
    case filesystem = "File Created"
    case manual = "Custom"
    case sidecar = "XMP"

    var label: String {
        switch self {
        case .camera, .movie: "Embedded Date"
        case .library: "Photos Date"
        case .sidecar: "Saved Date (XMP)"
        default: rawValue
        }
    }

    var reliable: Bool {
        switch self {
        case .library, .camera, .movie, .memory, .manual, .sidecar: true
        case .filename, .filesystem, .message, .inferred: false
        }
    }
}

struct DateEvidence: Codable, Equatable, Hashable, Sendable {
    var value: Date
    var source: DateSource
    var zone: String?
    var timeZone: TimeZone? { zone.flatMap(TimeZone.init(identifier:)) }

    var plausible: Bool {
        value.timeIntervalSince1970.isFinite && value < Date.now.addingTimeInterval(86_400)
            && value > Date(timeIntervalSince1970: -4_102_444_800)
            && abs(value.timeIntervalSince1970) > 86_400
    }
    var display: String {
        var format = Date.FormatStyle(date: .abbreviated, time: source == .filename ? .omitted : .standard)
        if let timeZone, timeZone.secondsFromGMT(for: value) != TimeZone.current.secondsFromGMT(for: value) {
            format.timeZone = timeZone
            return value.formatted(format) + " " + (timeZone.abbreviation(for: value) ?? timeZone.identifier)
        }
        return value.formatted(format)
    }
}

struct Place: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double
    var valid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
    var display: String { String(format: "%.5f, %.5f", latitude, longitude) }
}

struct Album: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var editable: Bool
}

/// A tiny visual signature. A video stores a time ordered series, never decoded frames.
struct Frame: Codable, Equatable, Sendable {
    var time: Double = 0
    var edges: UInt64
    var light: UInt64
    var rgb: Data
    var contrast: Float
    var brightness: Float
    var detail: Float
}

struct Analysis: Codable, Sendable {
    var frames: [Frame] = []
    var feature: Data?
    var faceQuality: Float?
    var faceCount: Int = 0
    var localEdges: Data?
    var isDark: Bool {
        guard let f = frames.first else { return false }
        return f.brightness < 0.085 && f.contrast < 0.045
    }
    var isSoft: Bool {
        guard let f = frames.first, !isDark else { return false }
        return f.detail < 0.014 && f.contrast > 0.04
    }
}

/// Identity tracks a library entry, independent of its file bytes, date and group.
struct Media: Identifiable, Codable, Sendable {
    var id: String
    var stamp: String
    var name: String
    var kind: MediaKind
    var bytes: Int64 = 0
    var width = 0
    var height = 0
    var duration: Double = 0
    var frameRate: Double = 0
    var digest: String?
    var traits: Set<Trait> = []
    var dates: [DateEvidence] = []
    var place: Place?
    var albums: [Album] = []
    var caption: String?
    var keywords: [String] = []
    var burstID: String?
    var analysis = Analysis()

    var file: URL? { id.hasPrefix("file:") ? URL(fileURLWithPath: String(id.dropFirst(5))) : nil }
    var assetID: String? { id.hasPrefix("photos:") ? String(id.dropFirst(7)) : nil }
    var isPhotoLibrary: Bool { assetID != nil }
    var origin: String { file?.deletingLastPathComponent().lastPathComponent ?? "Photos" }
    var isVideo: Bool { kind == .video }
    var pixels: Int { max(width, 1) * max(height, 1) }
    var dimensions: String { width > 0 && height > 0 ? "\(width) × \(height)" : "Unknown dimensions" }
    var sizeText: String { bytes > 0 ? bytes.storage : "Size unknown" }
    var date: Date? { dates.first?.value }
    /// This is the stored value a change would replace. An export can suggest
    /// a good time even when the Photos asset still has no date of its own.
    var recordedEvidence: DateEvidence? {
        if isPhotoLibrary { return dates.first { $0.source == .library } }
        return dates.first { [.camera, .movie, .sidecar].contains($0.source) }
    }
    var recordedDate: Date? { recordedEvidence?.value }
    var evidence: [DateEvidence] { dates.filter { $0.source.reliable && $0.plausible } }
    var verified: Bool { digest?.isEmpty == false && bytes > 0 && !traits.contains(.incomplete) }
    var canRemove: Bool { verified && traits.isDisjoint(with: [.readOnly, .companion]) }
    var sensitive: Bool {
        !traits.isDisjoint(with: [
            .favorite, .edited, .live, .raw, .animated, .burst, .companion, .spatial,
            .cinematic, .ambiguousDate, .limitedMetadata,
        ])
            || caption?.isEmpty == false || !keywords.isEmpty || albums.contains { !$0.editable }
    }
    /// Choices are only valid for the metadata that was reviewed. Albums
    /// and export timestamps can change without touching an original file.
    var revision: String {
        var fields = [id, stamp, digest ?? "", name, String(bytes), burstID ?? "", caption ?? ""]
        fields.append(contentsOf: traits.map { "t:" + $0.rawValue }.sorted())
        fields.append(contentsOf: keywords.sorted().map { "k:" + $0 })
        for album in albums.sorted(by: { $0.id < $1.id }) {
            fields += ["a:" + album.id, album.name, String(album.editable)]
        }
        for d in dates {
            fields += [
                "d:" + d.source.rawValue, String(d.value.timeIntervalSinceReferenceDate.bitPattern), d.zone ?? "",
            ]
        }
        if let place { fields += ["p:", String(place.latitude), String(place.longitude)] }
        return fingerprint(fields.map { "\($0.utf8.count):\($0)" }.joined())
    }

    var dateIssue: String? {
        guard let first = dates.first, !isPhotoLibrary || recordedDate != nil else { return "Missing capture date" }
        if !first.plausible { return "Unusual capture date" }
        if traits.contains(.ambiguousDate) { return "Multiple possible capture times" }
        if first.source == .sidecar { return nil }
        if first.source == .filesystem { return "Only a file date was found" }
        if [.filename, .message, .inferred].contains(first.source) { return "Capture time unknown" }
        if dates.contains(where: { $0.source != .filesystem && abs(first.value.timeIntervalSince($0.value)) > 86_400 })
        {
            return "Capture dates disagree"
        }
        return nil
    }
}

extension Int64 {
    var storage: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension Double {
    var clockTime: String {
        let t = Int(max(0, min(isFinite ? self : 0, 360_000_000)))
        if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) }
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

func fingerprint(_ input: String) -> String {
    Data(SHA256.hash(data: Data(input.utf8))).base64EncodedString()
}

struct AppIssue: LocalizedError, Sendable {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
