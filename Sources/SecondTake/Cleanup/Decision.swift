import Foundation

/// A proposed change is an instruction, never a mutation. References are
/// resolved against the scan again during review and before the first write.
struct Decision: Identifiable, Codable, Equatable, Sendable {
    let match: Match
    var keeper: String
    var remove: Set<String>
    var selectedDate: DateEvidence?
    var needsDate = false
    var explicitDate: Bool?
    var favorite: Bool
    var albums: Bool
    var location: Place?
    var text: Bool
    var caption: String?
    var id: String { match.id }
    var combines: Bool { match.kind == .duplicates || match.kind == .versions }
    var singleRemoval: Bool { match.ids.count == 1 && remove.contains(keeper) }

    init(_ match: Match, members: [Media], settings: Settings) {
        self.match = match
        let merge = match.kind == .duplicates || match.kind == .versions
        let best = (merge ? members.first(where: { !$0.canRemove }) : nil) ?? members.first
        keeper = best?.id ?? ""
        remove = merge ? Set(members.filter { $0.id != best?.id && $0.canRemove }.map(\.id)) : []
        favorite = false
        albums = settings.carryAlbums && merge
        text = settings.carryText && merge
        resetMetadata(members, settings: settings)
    }

    static func protection(_ members: [Media], kind: CollectionKind) -> String? {
        if members.contains(where: { !$0.verified }) {
            return "Some originals couldn’t be verified. Scan again before making changes."
        }
        guard
            kind == .dates ? members.first?.traits.contains(.companion) == true : members.allSatisfy({ !$0.canRemove })
        else { return nil }
        if members.contains(where: { $0.traits.contains(.companion) }) {
            return "These files have related media or edits. They’ll stay together."
        }
        return "These items are read-only."
    }

    var retained: [String] { match.ids.filter { !remove.contains($0) } }

    func contributors(_ members: [Media]) -> [Media] {
        members.filter { $0.id == keeper || (combines && remove.contains($0.id)) }
    }

    func dateChoices(_ members: [Media]) -> [DateEvidence] {
        let values = members.flatMap(\.dates)
        let captureDays = Set(values.filter { $0.source.reliable }.map { Calendar.current.startOfDay(for: $0.value) })
        let ordered = values.sorted { a, b in
            if a.source.reliable != b.source.reliable { return a.source.reliable }
            if (a.source == .filesystem) != (b.source == .filesystem) { return b.source == .filesystem }
            if a.value == b.value { return a.source.rawValue < b.source.rawValue }
            return a.value < b.value
        }
        var seconds = Set<Double>()
        return ordered.filter { time in
            if time.source == .filename && captureDays.contains(Calendar.current.startOfDay(for: time.value)) {
                return false
            }
            return seconds.insert(time.value.timeIntervalSince1970.rounded(.down)).inserted
        }
    }

    mutating func selectDate(_ option: DateEvidence?) {
        explicitDate = true
        selectedDate = option
        needsDate = false
    }

    mutating func resetMetadata(_ members: [Media], settings: Settings) {
        let sources = contributors(members)
        guard let best = members.first(where: { $0.id == keeper }) else { return }
        let evidence = sources.flatMap(\.evidence).sorted { $0.value < $1.value }
        if explicitDate != true {
            needsDate = false
            selectedDate = nil
        }
        let protectedFile = best.file != nil && best.traits.contains(.companion)
        if protectedFile {
            explicitDate = false
            selectedDate = nil
            needsDate = false
        }
        if combines && explicitDate != true && !protectedFile {
            switch settings.dateRule {
            case .earliest: selectedDate = evidence.first
            case .latest: selectedDate = evidence.last
            case .original: selectedDate = nil
            case .ask:
                let dates = sources.flatMap { item -> [Date] in
                    let capture = item.dates.filter { $0.source != .filesystem }
                    return (capture.isEmpty ? item.dates : capture).map(\.value)
                }
                if let first = dates.first { needsDate = dates.contains { abs($0.timeIntervalSince(first)) > 1 } }
            }
        }
        if match.kind == .dates, best.recordedDate == nil, explicitDate != true {
            selectedDate = evidence.first
        }
        if combines || match.kind == .dates {
            favorite =
                best.traits.contains(.favorite)
                || (settings.carryFavorite && sources.contains { $0.traits.contains(.favorite) })
            location =
                best.place ?? (!protectedFile && settings.carryLocation ? sources.compactMap(\.place).first : nil)
            caption = best.caption ?? (text ? sources.compactMap(\.caption).first : nil)
        }
    }

    mutating func chooseKeeper(_ id: String, members: [Media], settings: Settings) {
        let previous = keeper
        guard previous != id else { return }
        keeper = id
        let wasRemoved = remove.remove(id) != nil
        if wasRemoved && combines && members.contains(where: { $0.id == previous && $0.canRemove }) {
            remove.insert(previous)
        }
        resetMetadata(members, settings: settings)
    }

    /// A two-copy comparison works like radio buttons. In other groups,
    /// each checkmark is independent, with at least one survivor.
    mutating func toggle(_ item: Media, members: [Media], settings: Settings) -> String? {
        guard match.ids.contains(item.id) else { return "This item is no longer available." }
        if combines && members.count == 2 {
            guard keeper != item.id else { return nil }
            guard let other = members.first(where: { $0.id == keeper }), other.canRemove else {
                return "The other copy is protected. You can keep both."
            }
            remove = [other.id]
            keeper = item.id
        } else if !remove.contains(item.id) {
            guard item.canRemove else { return "This item is protected." }
            guard let next = retained.first(where: { $0 != item.id }) else { return "Keep at least one item." }
            if keeper == item.id { keeper = next }
            remove.insert(item.id)
        } else {
            remove.remove(item.id)
        }
        resetMetadata(members, settings: settings)
        return nil
    }

    func changes(_ members: [Media]) -> MetadataChange? {
        guard !singleRemoval, let target = members.first(where: { $0.id == keeper }),
            combines || match.kind == .dates
        else { return nil }
        let contributing = contributors(members)
        var change = MetadataChange()
        if let selectedDate, target.recordedDate.map({ abs($0.timeIntervalSince(selectedDate.value)) >= 0.5 }) ?? true {
            change.date = selectedDate
        }
        if target.isPhotoLibrary {
            if favorite != target.traits.contains(.favorite) { change.favorite = favorite }
            if albums {
                let current = Set(target.albums.map(\.id))
                let additions = contributing.flatMap(\.albums).filter { $0.editable && !current.contains($0.id) }
                change.albums = Array(Set(additions)).sorted { $0.id < $1.id }
            }
            if text && !target.traits.contains(.limitedMetadata) {
                if let caption, caption != target.caption { change.caption = caption }
                change.keywords = Array(Set(contributing.flatMap(\.keywords)).subtracting(target.keywords)).sorted()
            }
        }
        if location != target.place { change.location = location }
        return change.empty ? nil : change
    }

    func warnings(_ members: [Media]) -> [String] {
        guard let target = members.first(where: { $0.id == keeper }) else { return [] }
        let discarded = members.filter { remove.contains($0.id) }
        var notes: [String] = []
        if combines && discarded.contains(where: { $0.pixels > target.pixels }) {
            notes.append("A higher-resolution copy will be removed.")
        }
        if discarded.contains(where: { $0.traits.contains(.edited) }) {
            notes.append("Edits on removed copies won’t transfer.")
        }
        if discarded.contains(where: { $0.traits.contains(.live) }) && !target.traits.contains(.live) {
            notes.append("The kept photo won’t have Live Photo motion.")
        }
        if discarded.contains(where: { $0.traits.contains(.raw) }) && !target.traits.contains(.raw) {
            notes.append("A RAW original will be removed.")
        }
        if discarded.contains(where: { $0.traits.contains(.favorite) })
            && (!combines || !favorite || !target.isPhotoLibrary)
        {
            notes.append("You’re removing a favorite.")
        }
        if match.kind != .duplicates && discarded.contains(where: { $0.isVideo }) {
            notes.append(
                members.contains { $0.traits.contains(.audio) }
                    ? "Check audio, timing and edits before removing videos."
                    : "Check timing and edits before removing videos.")
        }
        if combines && Set(contributors(members).compactMap(\.place)).count > 1 {
            notes.append("The copies have different locations. Choose one in File Information.")
        }
        if discarded.contains(where: { $0.isPhotoLibrary }) {
            if !target.isPhotoLibrary {
                notes.append(
                    "Only the Finder copy will remain. Photos albums, favorites and edits won’t transfer to it.")
            }
            if discarded.contains(where: { $0.traits.contains(.limitedMetadata) }) {
                notes.append("This system doesn’t expose captions and keywords for transfer.")
            }
            if discarded.contains(where: { $0.albums.contains { !$0.editable } }) {
                notes.append("Some album memberships can’t transfer.")
            }
            if Set(members.compactMap(\.caption)).count > 1 { notes.append("Only one caption can be kept.") }
        }
        if target.file != nil && changes(members) != nil {
            notes.append("The new details go in a separate XMP file. The original stays unchanged.")
        }
        return notes
    }

    func problem(_ members: [Media]) -> String? {
        let ids = Set(match.ids)
        guard !members.isEmpty, ids == Set(members.map(\.id)), ids.count == members.count,
            match.id == Match(match.kind, members, "").id, ids.contains(keeper), remove.isSubset(of: ids)
        else { return "The group changed. Scan again." }
        guard members.allSatisfy({ $0.sharedAssetID == nil }) else { return "Shared Albums are read-only." }
        guard members.allSatisfy(\.verified) else { return "Some originals couldn’t be verified. Scan again." }
        if match.kind == .duplicates && Set(members.compactMap(\.digest)).count != 1 {
            return "The original files differ. Scan again."
        }
        guard
            (singleRemoval && CollectionKind.cleanup.contains(match.kind) && match.kind != .dates)
                || (!remove.contains(keeper) && !retained.isEmpty)
        else { return "Keep at least one item." }
        if members.contains(where: { remove.contains($0.id) && !$0.canRemove }) {
            return "A protected file can’t be removed."
        }
        if needsDate { return "Choose the date you want to keep." }
        if let change = changes(members), let target = members.first(where: { $0.id == keeper }) {
            if target.file != nil && target.traits.contains(.companion) {
                return "An existing companion file is protected."
            }
            if let point = change.location, !point.valid { return "Invalid location." }
            if let date = change.date, !date.value.timeIntervalSince1970.isFinite { return "Invalid date." }
        } else if remove.isEmpty {
            return "Choose a change first."
        }
        return nil
    }

    func readyForBatch(_ members: [Media]) -> Bool {
        guard match.kind == .duplicates, members.count > 1, !needsDate,
            Set(members.map(\.isPhotoLibrary)).count == 1,
            let hash = members.first?.digest, !hash.isEmpty,
            members.allSatisfy({ $0.digest == hash && !$0.sensitive && $0.canRemove }),
            Set(members.compactMap(\.place)).count <= 1,
            members.allSatisfy({ item in
                let reliable = item.evidence.map(\.value)
                guard let first = reliable.first else { return true }
                return reliable.allSatisfy { abs($0.timeIntervalSince(first)) < 1 }
            }),
            members.count == remove.count + 1
        else { return false }
        return problem(members) == nil
    }
}

struct MetadataChange: Sendable {
    var date: DateEvidence?
    var favorite: Bool?
    var location: Place?
    var albums: [Album] = []
    var keywords: [String] = []
    var caption: String?
    var empty: Bool {
        date == nil && favorite == nil && location == nil && albums.isEmpty && keywords.isEmpty && caption == nil
    }
    var descriptions: [String] {
        var parts = [String]()
        if let date { parts.append("Set date to \(date.display)") }
        if let favorite { parts.append(favorite ? "Mark as favorite" : "Remove favorite") }
        if let location { parts.append("Set location to \(location.display)") }
        if !albums.isEmpty { parts.append("Add to " + albums.map(\.name).joined(separator: ", ")) }
        if caption != nil { parts.append("Transfer caption") }
        if !keywords.isEmpty { parts.append("Add keywords " + keywords.joined(separator: ", ")) }
        return parts
    }
}

struct ReviewPlan: Codable, Sendable {
    var entries: [Decision] = []
    var touched: Set<String> { Set(entries.flatMap { $0.match.ids }) }

    mutating func addRemovals(_ groups: [Match], items: [String: Media]) throws {
        guard !groups.isEmpty else { throw AppIssue("Select at least one item.") }
        var additions = [Decision]()
        for group in groups {
            guard CollectionKind.cleanup.contains(group.kind), group.kind != .dates,
                group.ids.count == 1, let id = group.ids.first, let item = items[id], item.canRemove
            else {
                throw AppIssue("The selection includes a protected item. Check the selection and try again.")
            }
            var decision = Decision(group, members: [item], settings: Settings())
            decision.remove = [id]
            additions.append(decision)
        }
        try append(additions, items: items)
    }

    mutating func append(_ additions: [Decision], items: [String: Media]) throws {
        let proposed = ReviewPlan(entries: entries + additions)
        try proposed.validate(items)
        self = proposed
    }

    mutating func stage(_ decision: Decision, items: [String: Media]) throws {
        let members = decision.match.ids.compactMap { items[$0] }
        if let issue = decision.problem(members) { throw AppIssue(issue) }
        let reserved = Set(entries.lazy.filter { $0.id != decision.id }.flatMap { $0.match.ids })
        guard reserved.isDisjoint(with: decision.match.ids) else {
            throw AppIssue("One of these items already has a change in Review. Remove that change first.")
        }
        if let i = entries.firstIndex(where: { $0.id == decision.id }) {
            entries[i] = decision
        } else {
            entries.append(decision)
        }
    }

    func validate(_ items: [String: Media]) throws {
        guard !entries.isEmpty else { throw AppIssue("There’s nothing to apply.") }
        var seen = Set<String>()
        for decision in entries {
            guard seen.isDisjoint(with: decision.match.ids) else { throw AppIssue("Two changes affect the same file.") }
            if let issue = decision.problem(decision.match.ids.compactMap { items[$0] }) { throw AppIssue(issue) }
            seen.formUnion(decision.match.ids)
        }
    }

    var removals: Set<String> { Set(entries.flatMap(\.remove)) }
    func estimatedBytes(_ items: [String: Media]) -> Int64 { removals.reduce(0) { $0 + (items[$1]?.bytes ?? 0) } }
}
