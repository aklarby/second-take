import Foundation

/// Only the main Photos library is indexed. A shared item can never serve as
/// evidence that another shared item was saved.
struct SharedIndex: Sendable {
    private struct Original: Hashable {
        let digest: String
        let bytes: Int64
        let kind: MediaKind
        let live: Bool

        init?(_ item: Media) {
            guard item.verified, let digest = item.digest else { return nil }
            self.digest = digest
            bytes = item.bytes
            kind = item.kind
            live = item.traits.contains(.live)
        }
    }

    private let library: [Media]
    private let limited: Bool
    private var assets: [String: Int] = [:]
    private var originals: [Original: Int] = [:]
    private var dates: [TimeInterval: [Int]] = [:]
    private var bands: [UInt32: [Int]] = [:]
    private var available = [MediaKind: Int]()
    private var counts = [MediaKind: Int]()
    var checked: Int { available.values.reduce(0, +) }

    init(_ library: [Media], limited: Bool) throws {
        self.library = library
        self.limited = limited
        for (index, item) in library.enumerated() {
            if index.isMultiple(of: 128) { try Task.checkCancellation() }
            guard item.sharedAssetID == nil else { continue }
            counts[item.kind, default: 0] += 1
            if let id = item.assetID { assets[id] = index }
            if let key = Original(item) { originals[key] = index }
            if let date = item.date, date.timeIntervalSince1970.isFinite {
                dates[date.timeIntervalSince1970.rounded(), default: []].append(index)
            }
            if let frame = Self.signature(item) {
                available[item.kind, default: 0] += 1
                for key in Self.keys(frame, video: item.isVideo) { bands[key, default: []].append(index) }
            }
        }
    }

    private static func signature(_ item: Media) -> Frame? {
        guard let frame = item.analysis.frames.first, frame.contrast > 0.018, frame.rgb.count == 192 else { return nil }
        return frame
    }

    // With 8 disjoint bands, two signatures differing in at most 15 bits
    // must share a band with at most one changed bit. Probe its 16 neighbors.
    private static func keys(_ frame: Frame, video: Bool) -> [UInt32] {
        (0..<8).map { i in
            let bits = i < 4 ? frame.light : frame.edges
            let value = UInt32((bits >> ((i % 4) * 16)) & 0xFFFF)
            return UInt32(i + (video ? 8 : 0)) << 16 | value
        }
    }

    private static func comparable(_ a: Media, _ b: Media) -> Bool {
        guard a.kind == b.kind, a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return false }
        let left = Double(a.width) * Double(b.height)
        let right = Double(a.height) * Double(b.width)
        guard abs(left - right) < max(left, right) * 0.04 else { return false }
        return !a.isVideo || (min(a.duration, b.duration) > 0 && abs(a.duration - b.duration) < 0.5)
    }

    private func closest(_ item: Media, frame: Frame) throws -> Media? {
        var visited = Set<Int>()
        var best: (index: Int, score: Float)?
        for key in Self.keys(frame, video: item.isVideo) {
            try Task.checkCancellation()
            for bit in 0...16 {
                let next = bit == 16 ? key : key ^ (1 << bit)
                guard let positions = bands[next] else { continue }
                for index in positions where visited.insert(index).inserted {
                    let other = library[index]
                    guard Self.comparable(item, other), let candidate = other.analysis.frames.first else { continue }
                    let changed =
                        (frame.edges ^ candidate.edges).nonzeroBitCount
                        + (frame.light ^ candidate.light).nonzeroBitCount
                    guard changed <= 12 else { continue }
                    let difference = frame.difference(candidate)
                    guard difference.color < 0.032, Visual.consistentDetail(item.analysis, other.analysis) else {
                        continue
                    }
                    var score = Float(changed) + difference.color * 400
                    if item.width == other.width && item.height == other.height { score -= 0.5 }
                    if let a = item.date, let b = other.date, abs(a.timeIntervalSince(b)) < 1 { score -= 0.5 }
                    if let previous = best,
                        previous.score < score || (previous.score == score && previous.index < index)
                    {
                        continue
                    }
                    best = (index, score)
                }
            }
        }
        return best.map { library[$0.index] }
    }

    private func hint(_ item: Media, hasPreview: Bool) -> Media? {
        guard let date = item.date, date.timeIntervalSince1970.isFinite else { return nil }
        let second = date.timeIntervalSince1970.rounded()
        for offset in [0.0, -1.0, 1.0] {
            for index in dates[second + offset] ?? [] {
                let other = library[index]
                guard let time = other.date, abs(date.timeIntervalSince(time)) < 1,
                    !hasPreview || Self.signature(other) == nil, Self.comparable(item, other),
                    item.width == other.width, item.height == other.height
                else { continue }
                return other
            }
        }
        return nil
    }

    func find(_ item: Media) throws -> SharedFinding {
        if let key = item.sharedAssetID, let index = assets[key], library[index].kind == item.kind {
            return SharedFinding(shared: item, library: library[index], evidence: .sameAsset)
        }
        if let key = Original(item), let index = originals[key] {
            return SharedFinding(shared: item, library: library[index], evidence: .sameOriginal)
        }
        let frame = Self.signature(item)
        if let frame, let similar = try closest(item, frame: frame) {
            return SharedFinding(
                shared: item, library: similar, evidence: item.isVideo ? .similarPoster : .similarImage)
        }
        if let suggestion = hint(item, hasPreview: frame != nil) {
            return SharedFinding(shared: item, library: suggestion, evidence: .captureTime)
        }
        let reason: SharedFinding.Evidence
        if limited {
            reason = .limitedAccess
        } else if frame == nil {
            reason = .missingPreview
        } else if counts[item.kind] != nil && available[item.kind] == nil {
            reason = .noCoverage
        } else {
            reason = .noMatch
        }
        return SharedFinding(shared: item, library: nil, evidence: reason)
    }

    /// Hash only plausible same-size pairs. A downscaled shared copy stays
    /// a suggestion, even if every pixel in its local preview lines up.
    func confirm(
        _ finding: SharedFinding, read: @Sendable (Media) async throws -> Media
    ) async throws -> SharedFinding {
        guard finding.status == .possible, let candidate = finding.library,
            candidate.width == finding.shared.width, candidate.height == finding.shared.height,
            candidate.traits.contains(.live) == finding.shared.traits.contains(.live)
        else { return finding }
        do {
            try Task.checkCancellation()
            let shared = finding.shared.verified ? finding.shared : try await read(finding.shared)
            guard let key = Original(shared) else { return finding }
            if let index = originals[key] {
                return SharedFinding(shared: shared, library: library[index], evidence: .sameOriginal)
            }
            try Task.checkCancellation()
            let other = candidate.verified ? candidate : try await read(candidate)
            if Original(other) == key {
                return SharedFinding(shared: shared, library: other, evidence: .sameOriginal)
            }
        } catch {
            try Task.checkCancellation()
            // A local preview can exist even when the original is only in iCloud.
        }
        return finding
    }
}
