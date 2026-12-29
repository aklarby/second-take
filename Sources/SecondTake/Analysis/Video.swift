import AVFoundation
import Foundation

enum Movie {
    static func analyze(_ asset: AVAsset, base: Media) async throws -> Media {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw AppIssue("This file has no readable video track.")
        }
        var item = base
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite && duration > 0 else { throw AppIssue("The video has no usable duration.") }
        item.duration = duration
        let (size, transform, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let oriented = size.applying(transform)
        if item.width == 0 {
            item.width = Int(abs(oriented.width))
            item.height = Int(abs(oriented.height))
        }
        item.frameRate = rate.isFinite ? Double(rate) : 0
        if let audio = try? await asset.loadTracks(withMediaType: .audio), !audio.isEmpty { item.traits.insert(.audio) }
        if let creation = try? await asset.load(.creationDate), let date = try? await creation.load(.dateValue) {
            item.dates.append(.init(value: date, source: .movie))
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        let count = min(64, max(6, Int(ceil(min(duration, 64)))))
        let tolerance = CMTime(seconds: min(0.15, duration / Double(count) * 0.2), preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = tolerance
        generator.requestedTimeToleranceBefore = tolerance
        var frames = [Frame]()
        for i in 0..<count {
            try Task.checkCancellation()
            let time = (Double(i) + 0.5) * duration / Double(count)
            let request = CMTime(seconds: time, preferredTimescale: 600)
            if let (image, _) = try? await generator.image(at: request) {
                frames.append(try Visual.frame(image, at: time, still: false))
            }
        }
        if frames.count < count / 2 { item.traits.insert(.incomplete) }
        item.analysis.frames = frames
        return item
    }

    struct Alignment: Equatable {
        let offset: Double
        let excerpt: Bool
    }

    /// Compare in playback order. A shorter clip has to match at a consistent offset,
    /// with several distinct frames. Matching intro cards alone aren't enough.
    static func alignment(_ first: Media, _ second: Media) -> Alignment? {
        let (short, long) = first.duration < second.duration ? (first, second) : (second, first)
        let a = short.analysis.frames
        let b = long.analysis.frames
        guard a.count >= 3, b.count >= 3, short.duration > 0 else { return nil }
        let excerpt = long.duration - short.duration > max(0.5, short.duration * 0.025)
        if !excerpt {
            var hits = 0
            var distinct = Set<UInt64>()
            for (i, f) in a.enumerated() {
                let other = b[min(b.count - 1, Int((Double(i) + 0.5) * Double(b.count) / Double(a.count)))]
                let d = f.difference(other)
                if d.hash <= 18 && d.color <= 0.052 && max(f.contrast, other.contrast) > 0.025 {
                    hits += 1
                    distinct.insert(f.light)
                }
            }
            guard distinct.count >= 2 else { return nil }
            return Float(hits) >= Float(a.count) * 0.8 ? Alignment(offset: 0, excerpt: false) : nil
        }
        let interval = long.duration / Double(b.count)
        guard short.duration >= 2 * interval else { return nil }
        var bestError = Double.infinity
        var bestOffset = 0.0
        var bestDrift = Double.infinity
        let last = long.duration - short.duration
        let offsets = stride(from: 0.0, through: last, by: interval / 2)
        for offset in Array(offsets) + [last] {
            var hits = 0
            var unique = Set<Int>()
            var content = Set<UInt64>()
            var error = 0.0
            var drift = 0.0
            for frame in a {
                let t = frame.time + offset
                guard t >= 0, t < long.duration else { continue }
                let j = min(b.count - 1, Int(t / interval))
                let d = frame.difference(b[j])
                drift += abs(b[j].time - t)
                error += Double(d.hash) / 128 + Double(d.color) * 2
                if d.hash <= 19 && d.color <= 0.055 && frame.contrast > 0.03 {
                    hits += 1
                    unique.insert(j)
                    content.insert(frame.light)
                }
            }
            let meanError = error / Double(a.count)
            // Neighboring offsets can sample the same frames. Align their
            // centers instead of starting playback half a sample too early.
            if Double(hits) >= Double(a.count) * 0.75, unique.count >= 3, content.count >= 2,
                meanError < bestError || (meanError == bestError && drift < bestDrift)
            {
                bestDrift = drift
                bestError = meanError
                bestOffset = offset
            }
        }
        return bestError < 0.145 ? Alignment(offset: bestOffset, excerpt: true) : nil
    }
}
