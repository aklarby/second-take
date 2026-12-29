import Foundation

/// Exact equality is independent of the visual index. Only verified originals
/// enter the duplicate collection. The approximate index is for review prompts.
struct Matcher {
    let settings: Settings
    var progress: @Sendable (Int, Int) -> Void = { _, _ in }

    func find(_ all: [Media]) throws -> Results {
        var results = Results()
        var hashes: [String: [Media]] = [:]
        var bursts: [String: [Media]] = [:]
        var representatives = [Media]()
        var copies = [String: [Media]]()
        for item in all {
            try Task.checkCancellation()
            collect(item, into: &results)
            if let id = item.burstID { bursts[id, default: []].append(item) }
            if let digest = item.digest, !item.traits.contains(.incomplete), item.bytes > 0 {
                hashes[item.kind.rawValue + digest, default: []].append(item)
            } else {
                representatives.append(item)
            }
        }
        for group in hashes.values {
            let members = group.sorted(by: Ranking.preferred)
            if members.count > 1 {
                let edited = members.contains { $0.traits.contains(.edited) }
                results.add(
                    Match(
                        .duplicates, members,
                        edited ? "Same Original With Edits" : "Identical Files"))
                // Compare once per unique original. Present every physical
                // copy together when another rendition is found.
                copies[members[0].id] = members
            }
            representatives.append(members[0])
        }
        for burst in bursts.values where burst.count > 1 {
            results.add(Match(.bursts, burst.sorted(by: Ranking.preferred), "One camera burst"))
        }
        let sorted = representatives.sorted {
            if $0.date != $1.date { return ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            return $0.id < $1.id
        }
        try compare(sorted, copies: copies, into: &results)
        return results
    }

    private func collect(_ item: Media, into results: inout Results) {
        func add(_ kind: CollectionKind, _ reason: String) { results.add(Match(kind, [item], reason)) }
        if let problem = item.dateIssue { add(.dates, problem) }
        if item.traits.contains(.recording) { add(.recordings, "Screen recording") }
        if item.traits.contains(.screenshot) { add(.screenshots, "Screenshot") }
        if item.isVideo {
            if item.bytes >= Int64(settings.largeMB) * 1_000_000 { add(.large, item.sizeText) }
        } else if item.analysis.isDark {
            add(.dark, "Very little light or contrast")
        } else if item.analysis.isSoft && !item.traits.contains(.screenshot) {
            add(.blurry, "Low edge detail")
        }
    }

    private func compare(_ media: [Media], copies: [String: [Media]], into results: inout Results) throws {
        var index = Candidates()
        var versions = Clusters()
        var similar = Clusters()
        var clips: [Int: (Int, Double)] = [:]
        for (i, item) in media.enumerated() {
            if i % 128 == 0 {
                try Task.checkCancellation()
                progress(i, media.count)
            }
            if item.analysis.frames.isEmpty { continue }
            let matches = index.add(item, at: i)
            for j in matches {
                let other = media[j]
                guard item.kind == other.kind else { continue }
                if item.digest != nil && item.digest == other.digest { continue }
                if item.isVideo {
                    guard let alignment = Movie.alignment(item, other) else { continue }
                    if alignment.excerpt {
                        let (s, l) = item.duration < other.duration ? (i, j) : (j, i)
                        if let (prior, _) = clips[s], media[prior].duration >= media[l].duration { continue }
                        clips[s] = (l, alignment.offset)
                    } else {
                        versions.join(i, to: j)
                    }
                } else {
                    if let b = item.burstID, other.burstID == b { continue }
                    switch classify(item, other) {
                    case .versions: versions.join(i, to: j)
                    case .similar: similar.join(i, to: j)
                    default: break
                    }
                }
            }
        }
        for ids in versions.groups.values {
            let members = ids.flatMap { copies[media[$0].id] ?? [media[$0]] }.sorted(by: Ranking.preferred)
            results.add(Match(.versions, members, members[0].isVideo ? "Matching Video Frames" : "Different Versions"))
        }
        for ids in similar.groups.values {
            let members = ids.map { media[$0] }.sorted(by: Ranking.preferred)
            results.add(Match(.similar, members, settings.scope == .moment ? "Same Moment" : "Similar Composition"))
        }
        for (s, pair) in clips {
            let (l, start) = pair
            results.add(
                Match(
                    .excerpts, [media[l], media[s]], "Possible excerpt at \(start.clockTime)",
                    offsets: [media[l].id: start]))
        }
        progress(media.count, media.count)
    }

    func classify(_ a: Media, _ b: Media) -> CollectionKind? {
        guard let x = a.analysis.frames.first, let y = b.analysis.frames.first else { return nil }
        let aspectA = Double(a.width) / Double(max(a.height, 1))
        let aspectB = Double(b.width) / Double(max(b.height, 1))
        let ratio = abs(aspectA - aspectB) / max(0.01, aspectA, aspectB)
        let d = x.difference(y)
        guard max(x.contrast, y.contrast) > 0.022 else { return nil }
        // The time window only constrains similar shots. A chat save can be years later.
        let distance = Visual.distance(a.analysis.feature, b.analysis.feature)
        // Resampling and JPEG blocking can move a Vision print considerably.
        // Require much tighter pixel agreement than for neighboring shots.
        let sameLayout = ratio < 0.025 && d.hash <= 6 && d.color < 0.013
        let closePrint = (distance ?? .infinity) < 0.19 && ratio < 0.12 && d.hash <= 12 && d.color < 0.035
        if (sameLayout || closePrint) && Visual.consistentDetail(a.analysis, b.analysis) { return .versions }
        if settings.scope == .moment {
            guard let first = a.date, let second = b.date,
                abs(first.timeIntervalSince(second)) <= settings.seconds
            else { return nil }
        }
        let thresholds: (vision: Float, hash: Int, color: Float)
        switch settings.sensitivity {
        case .close: thresholds = (0.36, 21, 0.09)
        case .standard: thresholds = (0.62, 35, 0.16)
        case .broad: thresholds = (0.82, 45, 0.23)
        }
        if let distance {
            if distance < thresholds.vision && (d.color < thresholds.color * 1.6 || distance < thresholds.vision * 0.72)
            {
                return .similar
            }
        } else if d.hash <= thresholds.hash && d.color <= thresholds.color && ratio < 0.3 {
            return .similar
        }
        return nil
    }
}

/// Every new member has to match the same anchor. Transitive similarity would
/// turn a slow pan into one huge group even when the end frames share nothing.
private struct Clusters {
    var groups: [Int: [Int]] = [:]
    private var anchor: [Int: Int] = [:]
    mutating func join(_ i: Int, to j: Int) {
        guard anchor[i] == nil, anchor[j] == nil || anchor[j] == j else { return }
        anchor[i] = j
        anchor[j] = j
        groups[j, default: [j]].append(i)
    }
}

/// Inverted locality-sensitive bands. Bound very common buckets (e.g. title
/// cards) so scanning many screenshots doesn't degenerate to all pairs.
private struct Candidates {
    var buckets: [UInt32: [Int]] = [:]
    var previous: [MediaKind: [Int]] = [:]

    mutating func add(_ item: Media, at index: Int) -> [Int] {
        var keys = Set<UInt32>()
        let video: UInt32 = item.isVideo ? 1 << 31 : 0
        let frames = item.analysis.frames
        let strideSize = max(1, frames.count / 12)
        for i in stride(from: 0, to: frames.count, by: strideSize) {
            let frame = frames[i]
            guard frame.contrast > 0.015 else { continue }
            let bands = item.isVideo ? 4 : 8
            for j in 0..<bands {
                let shift = (j * 7) % 52
                let combined = frame.light ^ (frame.edges << 1)
                let h = j % 3 == 0 ? frame.light : (j % 3 == 1 ? frame.edges : combined)
                keys.insert(video | UInt32(j) << 16 | UInt32((h >> shift) & 4095))
            }
        }
        if let data = item.analysis.feature, data.count >= 16 * 12 * 4 {
            data.withUnsafeBytes { raw in
                for j in 0..<16 {
                    var key: UInt32 = UInt32(j + 10) << 16
                    for k in 0..<12 where raw.loadUnaligned(fromByteOffset: 4 * (12 * j + k), as: Float.self) > 0 {
                        key |= 1 << k
                    }
                    keys.insert(key)
                }
            }
        }
        var votes: [Int: Int] = [:]
        for key in keys {
            if let prior = buckets[key] {
                for candidate in prior { votes[candidate, default: 0] += 1 }
            }
            if buckets[key, default: []].count == 40 { buckets[key]?.removeFirst() }
            buckets[key, default: []].append(index)
        }
        let recent = previous[item.kind, default: []]
        previous[item.kind] = Array((recent + [index]).suffix(item.isVideo ? 4 : 12))
        let ranked = votes.keys.filter { votes[$0, default: 0] >= (item.isVideo ? 3 : 1) }.sorted {
            let a = votes[$0, default: 0]
            let b = votes[$1, default: 0]
            return a != b ? a > b : $0 < $1
        }
        var best = Array(ranked.prefix(item.isVideo ? 16 : 48))
        for i in recent where !best.contains(i) { best.append(i) }
        return best
    }
}
