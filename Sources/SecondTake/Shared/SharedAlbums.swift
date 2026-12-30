import Foundation

/// A shared entry has its own identity even when PhotoKit exposes the same
/// asset in both collections. It must never become a library change target.
extension Media {
    var sharedAssetID: String? { id.hasPrefix("shared:") ? String(id.dropFirst(7)) : nil }

    func inSharedAlbum() -> Media {
        var copy = self
        if let assetID { copy.id = "shared:" + assetID }
        copy.traits.insert(.readOnly)
        copy.albums = []
        return copy
    }
}

struct SharedCatalog: Sendable {
    private(set) var albums: [Album] = []
    private(set) var items: [Media] = []
    private var position: [String: Int] = [:]

    mutating func add(_ album: Album, contents: [Media]) {
        let shared = Album(id: album.id, name: album.name, editable: false)
        albums.append(shared)
        for source in contents {
            var item = source.inSharedAlbum()
            if let index = position[item.id] {
                if !items[index].albums.contains(where: { $0.id == shared.id }) {
                    items[index].albums.append(shared)
                }
            } else {
                position[item.id] = items.count
                item.albums = [shared]
                items.append(item)
            }
        }
    }
}

enum SharedStatus: String, Identifiable, CaseIterable, Sendable {
    case noMatch = "No Local Match"
    case possible = "Possible Matches"
    case unchecked = "Unchecked"
    case saved = "In Library"
    var id: Self { self }

    var explanation: String {
        switch self {
        case .noMatch: "No match in the previews checked. A copy could still be in your library."
        case .possible: "Open an item to compare it with a possible copy in your library."
        case .unchecked: "There wasn’t enough local information to check these items."
        case .saved: "Photos identified the same item or the original files matched exactly."
        }
    }
}

struct SharedFinding: Identifiable, Sendable {
    enum Evidence: Sendable {
        case sameAsset, sameOriginal, similarImage, similarPoster, captureTime
        case noMatch, missingPreview, noCoverage, limitedAccess

        var status: SharedStatus {
            switch self {
            case .sameAsset, .sameOriginal: .saved
            case .similarImage, .similarPoster, .captureTime: .possible
            case .noMatch: .noMatch
            case .missingPreview, .noCoverage, .limitedAccess: .unchecked
            }
        }

        var explanation: String {
            switch self {
            case .sameAsset: "Photos lists this item in both places."
            case .sameOriginal: "The original files match exactly. Edits and dates can differ."
            case .similarImage: "The previews look alike. Double-click either image to compare the details."
            case .similarPoster: "The video thumbnails and lengths are close. Check the motion and sound."
            case .captureTime: "The capture time and dimensions are close. A preview was unavailable for comparison."
            case .noMatch: SharedStatus.noMatch.explanation
            case .missingPreview: "The local preview was unavailable or had too little detail to compare."
            case .noCoverage: "No comparable library previews were available on this Mac."
            case .limitedAccess:
                "Second Take can only see part of your library. Check Photos access in System Settings."
            }
        }
    }

    var id: String { shared.id }
    let shared: Media
    let library: Media?
    let evidence: Evidence
    var status: SharedStatus { evidence.status }
    var explanation: String {
        guard evidence == .similarImage, let library else { return evidence.explanation }
        if shared.traits.contains(.live) != library.traits.contains(.live) {
            return "Only one copy is a Live Photo. Compare the still images before saving."
        }
        if shared.traits.contains(.live) {
            return "The still images look alike. Second Take couldn’t verify the Live Photo motion."
        }
        return evidence.explanation
    }
}

/// Retain one row per shared identifier and lightweight indices per album.
/// The same row may belong to several albums but counts only once in All Albums.
struct SharedReport: Sendable {
    struct Group: Sendable {
        private var positions: [SharedStatus: [Int]] = [:]
        private(set) var count = 0

        subscript(status: SharedStatus) -> [Int] { positions[status] ?? [] }
        var first: SharedStatus {
            SharedStatus.allCases.first { !self[$0].isEmpty } ?? .noMatch
        }
        mutating func append(_ index: Int, status: SharedStatus) {
            count += 1
            positions[status, default: []].append(index)
        }
    }

    let albums: [Album]
    let rows: [SharedFinding]
    let checked: Int
    let total: Int
    let limited: Bool
    private var groups: [String: Group] = [:]
    private var all = Group()

    init(albums: [Album], rows: [SharedFinding], checked: Int, total: Int, limited: Bool) {
        self.albums = albums.sorted { first, second in
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
        self.rows = rows.sorted {
            let a = $0.shared.date ?? .distantPast
            let b = $1.shared.date ?? .distantPast
            return a == b ? $0.id < $1.id : a > b
        }
        self.checked = checked
        self.total = total
        self.limited = limited
        for (index, row) in self.rows.enumerated() {
            all.append(index, status: row.status)
            for album in row.shared.albums {
                groups[album.id, default: Group()].append(index, status: row.status)
            }
        }
    }

    func group(_ albumID: String?) -> Group {
        guard let albumID else { return all }
        return groups[albumID] ?? Group()
    }
}
