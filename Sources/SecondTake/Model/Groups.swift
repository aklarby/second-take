import Foundation

enum CollectionKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case duplicates = "Duplicates"
    case versions = "Different Versions"
    case similar = "Similar Shots"
    case excerpts = "Shorter Clips"
    case bursts = "Bursts"
    case blurry = "Blurry Photos"
    case dark = "Very Dark"
    case screenshots = "Screenshots"
    case recordings = "Screen Recordings"
    case large = "Large Videos"
    case dates = "Check Dates"

    var id: Self { self }
    static let matches: [Self] = [.duplicates, .versions, .similar, .excerpts, .bursts]
    static let cleanup: [Self] = [.blurry, .dark, .screenshots, .recordings, .large, .dates]

    var symbol: String {
        switch self {
        case .duplicates: "square.on.square"
        case .versions: "square.stack.3d.up"
        case .similar: "rectangle.on.rectangle.angled"
        case .excerpts: "scissors"
        case .bursts: "square.stack.3d.down.right"
        case .blurry: "camera.aperture"
        case .dark: "moon"
        case .screenshots: "viewfinder"
        case .recordings: "record.circle"
        case .large: "film"
        case .dates: "calendar.badge.exclamationmark"
        }
    }

    var detail: String {
        switch self {
        case .duplicates: "Matching original files, even with different names or dates."
        case .versions: "The same scene saved with different quality, edits or metadata."
        case .similar: "Visually related shots. Keep as many as you like."
        case .excerpts: "Short clips that appear inside longer videos. Check the sound and edits."
        case .bursts: "Shots from the same camera burst."
        case .blurry: "Low detail can also mean soft light or a shallow depth of field."
        case .dark: "Almost black frames. Some may be intentional."
        case .screenshots: "Screen captures from your library and folders."
        case .recordings: "Videos captured from a screen."
        case .large: "Videos above your size threshold."
        case .dates: "Missing, unusual or conflicting dates."
        }
    }
}

struct Match: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let kind: CollectionKind
    let ids: [String]
    let reason: String
    // A decision to keep everything survives date, album and favorite edits.
    // A destructive proposal still has to match the entire reviewed revision.
    private let keptOriginals: String?
    var dismissalID: String { keptOriginals ?? id }
    /// Playback start for the longer video in a clip comparison.
    var offsets: [String: Double] = [:]

    init(_ kind: CollectionKind, _ members: [Media], _ reason: String, offsets: [String: Double] = [:]) {
        self.kind = kind
        ids = members.map(\.id)
        id = fingerprint(([kind.rawValue] + members.map(\.revision).sorted()).joined(separator: "\u{1E}"))
        if members.count > 1 && members.allSatisfy(\.verified) {
            let originals = members.map { "\($0.id.utf8.count):\($0.id)\($0.digest ?? "")" }.sorted()
            keptOriginals = fingerprint((["kept", kind.rawValue] + originals).joined(separator: "\u{1E}"))
        } else {
            keptOriginals = nil
        }
        self.reason = reason
        self.offsets = offsets
    }
}

enum DateRule: String, CaseIterable, Codable, Identifiable, Sendable {
    case earliest = "Earliest capture"
    case latest = "Latest capture"
    case original = "Kept item’s date"
    case ask = "Ask when dates differ"
    var id: Self { self }
}

enum Scope: String, CaseIterable, Identifiable, Codable, Sendable {
    case moment = "Same moment"
    case all = "Across library"
    var id: Self { self }
}

enum Sensitivity: String, CaseIterable, Identifiable, Codable, Sendable {
    case close = "Very close"
    case standard = "Balanced"
    case broad = "More matches"
    var id: Self { self }
}

struct Settings: Codable, Equatable, Sendable {
    var dateRule: DateRule = .earliest
    var scope: Scope = .moment
    var seconds: Double = 90
    var sensitivity: Sensitivity = .standard
    var largeMB = 250
    var allowCloud = false
    var carryFavorite = true
    var carryAlbums = true
    var carryLocation = true
    var carryText = true
}

struct Results: Sendable {
    var groups: [CollectionKind: [Match]] = [:]
    var count: Int { groups.values.reduce(0) { $0 + $1.count } }
    mutating func add(_ group: Match) { groups[group.kind, default: []].append(group) }
    subscript(_ kind: CollectionKind) -> [Match] { groups[kind, default: []] }
}

enum Ranking {
    /// Resolution is the main signal. Preserve motion, RAW, dynamic range, audio,
    /// edit history and focus when choosing between otherwise comparable files.
    static func quality(_ item: Media) -> Double {
        let frame = item.analysis.frames.first
        var score = log2(Double(item.pixels))
        if item.traits.contains(.live) { score += 2.5 }
        if item.traits.contains(.raw) { score += 1.7 }
        if item.traits.contains(.hdr) { score += 0.4 }
        if item.traits.contains(.edited) { score += 0.3 }
        if item.isVideo {
            if item.traits.contains(.audio) { score += 1.2 }
            score += min(1.5, item.frameRate / 60)
            score += min(1.2, log2(1 + item.duration) * 0.12)
        } else {
            score += min(1, Double(frame?.detail ?? 0) * 7)
            score += Double(item.analysis.faceQuality ?? 0) * 0.9
            if item.analysis.isDark { score -= 1 }
        }
        if item.isPhotoLibrary { score += 0.15 }
        if item.traits.contains(.favorite) { score += 0.1 }
        if !item.evidence.isEmpty { score += 0.06 }
        return score
    }

    static func preferred(_ a: Media, _ b: Media) -> Bool {
        let lhs = quality(a)
        let rhs = quality(b)
        if lhs != rhs { return lhs > rhs }
        if a.bytes != b.bytes { return a.bytes > b.bytes }
        return a.id < b.id
    }

    static func explanation(_ best: Media, among items: [Media]) -> String? {
        let others = items.filter { $0.id != best.id }
        if best.traits.contains(.live) && others.contains(where: { !$0.traits.contains(.live) }) { return "Live Photo" }
        if best.traits.contains(.raw) && others.contains(where: { !$0.traits.contains(.raw) }) { return "RAW" }
        if best.pixels > (others.map(\.pixels).max() ?? Int.max) { return "Higher Resolution" }
        if best.traits.contains(.audio) && others.contains(where: { !$0.traits.contains(.audio) }) {
            return "Includes Sound"
        }
        if let q = best.analysis.faceQuality, q > (others.compactMap(\.analysis.faceQuality).max() ?? q) {
            return "Clearer Faces"
        }
        if let detail = best.analysis.frames.first?.detail,
            let other = others.compactMap({ $0.analysis.frames.first?.detail }).max(),
            detail > other * 1.15
        {
            return "Sharper"
        }
        return nil
    }
}
