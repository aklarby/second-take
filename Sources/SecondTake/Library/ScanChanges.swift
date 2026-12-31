import Foundation

extension Scan {
    /// Keep the existing library and its analysis. Only groups containing a
    /// successful write can be invalidated by a cleanup. In particular, a
    /// representative used in Similar Shots may have an identical survivor.
    func applying(_ report: ChangeReport, settings: Settings) -> Scan {
        guard report.hasWrites else { return self }
        var revised = self
        let changed = report.changedIDs
        for id in report.removedIDs {
            if let removed = revised.items.removeValue(forKey: id),
                !removed.isVideo && removed.analysis.feature == nil
            {
                revised.visualFallbacks = max(0, revised.visualFallbacks - 1)
            }
        }
        revised.items.merge(report.updatedItems) { _, updated in updated }
        let matcher = Matcher(settings: settings)
        var replacement = [String: Media]()
        var next = Results()
        for group in results[.duplicates] {
            guard !changed.isDisjoint(with: group.ids) else {
                next.add(group)
                continue
            }
            let remaining = group.ids.compactMap { revised.items[$0] }.sorted(by: Ranking.preferred)
            if let best = remaining.first {
                for id in group.ids where report.removedIDs.contains(id) { replacement[id] = best }
            }
            if remaining.count > 1 {
                let edited = remaining.contains { $0.traits.contains(.edited) }
                next.add(Match(.duplicates, remaining, edited ? "Same Original With Edits" : "Identical Files"))
            }
        }
        for kind in CollectionKind.matches where kind != .duplicates {
            for group in results[kind] {
                guard !changed.isDisjoint(with: group.ids) else {
                    next.add(group)
                    continue
                }
                let representative = kind == .similar || kind == .excerpts
                let remaining = group.ids.compactMap { revised.items[$0] ?? (representative ? replacement[$0] : nil) }
                guard remaining.count > 1 else { continue }
                if kind == .bursts {
                    next.add(Match(kind, remaining.sorted(by: Ranking.preferred), group.reason))
                } else if let matches = try? matcher.find(remaining) {
                    // Dropping the common shot may split a cluster. Never
                    // propose merging the other members on that basis alone.
                    for match in matches[kind] { next.add(match) }
                }
            }
        }
        for kind in CollectionKind.cleanup {
            next.groups[kind] = results[kind].filter { changed.isDisjoint(with: $0.ids) }
        }
        for item in report.updatedItems.values { matcher.collect(item, into: &next) }
        revised.results = next
        return revised
    }
}
