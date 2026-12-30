import Foundation

/// Owned by the open Shared Albums sheet. Rechecking always fetches current
/// membership. Only derived signatures with the same asset revision are reusable.
actor SharedPreviewCache {
    private final class Entry {
        let stamp: String
        let kind: MediaKind
        let signature: Analysis

        init(_ item: Media, frame: Frame, detail: Data) {
            stamp = item.stamp
            kind = item.kind
            signature = Analysis(frames: [frame], localEdges: detail)
        }
    }

    private let values = NSCache<NSString, Entry>()

    init() {
        values.countLimit = 24_000
        values.totalCostLimit = 48 * 1_024 * 1_024
    }

    func lookup(_ item: Media) -> Analysis? {
        guard let entry = values.object(forKey: item.id as NSString),
            entry.stamp == item.stamp, entry.kind == item.kind
        else { return nil }
        return entry.signature
    }

    func store(_ item: Media) {
        guard let frame = item.analysis.frames.first, frame.contrast > 0.018, frame.rgb.count == 192,
            let detail = item.analysis.localEdges, detail.count == 1024
        else { return }
        values.setObject(
            Entry(item, frame: frame, detail: detail), forKey: item.id as NSString, cost: detail.count + frame.rgb.count
        )
    }
}
