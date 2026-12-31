import Foundation

struct BrowsePosition {
    let section: Destination
    let search: String
    let filter: MediaKind?
    let sort: SortBy
    let anchor: String?
    let index: Int?
}

struct PreviousChoice {
    let group: Match
    let decision: Decision?
    let fromComparison: Bool
}

extension Workspace {
    var position: Int? {
        guard let focused else { return nil }
        return sequence.firstIndex { $0.id == focused.id }
    }
    var canGoBack: Bool { (position ?? 0) > 0 }
    var canGoForward: Bool { position.map { $0 + 1 < sequence.count } ?? false }
    var canUndo: Bool { lastChoice != nil && !isApplying }

    func isDismissed(_ match: Match) -> Bool {
        dismissed.contains(match.dismissalID) || dismissed.contains(match.id)
    }

    private func clearDismissal(_ match: Match) {
        dismissed.remove(match.dismissalID)
        dismissed.remove(match.id)
    }

    func show(_ match: Match) {
        guard visible.contains(where: { $0.id == match.id }) else { return }
        sequence = visible
        focused = match
        if selected == .dismissed { showInfo = false }
    }

    func navigate(_ delta: Int) {
        guard let position, sequence.indices.contains(position + delta) else { return }
        if delta < 0, let previous = visited.popLast() {
            focused = sequence[previous]
            return
        }
        if delta > 0 { visited.append(position) }
        focused = sequence[position + delta]
    }

    func skip() {
        guard let focused else { return }
        advance(after: focused)
    }

    var nextUnreviewed: Match? {
        guard selected.category != nil, let position else { return nil }
        return sequence.dropFirst(position + 1).first {
            !isDismissed($0) && reserved.isDisjoint(with: $0.ids)
        }
    }

    private func advance(after group: Match) {
        guard focused?.id == group.id else { return }
        if let position { visited.append(position) }
        focused = nextUnreviewed
    }

    private func previousChoice(for group: Match) -> PreviousChoice {
        PreviousChoice(group: group, decision: staged[group.id], fromComparison: focused != nil)
    }

    func stage(_ decision: Decision) {
        let match = decision.match
        guard !isApplying, !isDismissed(match) else { return }
        let prior = previousChoice(for: match)
        do {
            try plan.stage(decision, items: items)
            if focused == nil, selected.category != nil { anchor = match.id }
            updatePlan()
            advance(after: match)
            remember()
            let message: String
            if decision.singleRemoval {
                message = "Marked for removal in Review."
            } else if match.kind == .dates, let date = decision.selectedDate {
                message = "Added \(date.display) to Review."
            } else if decision.combines && match.ids.count == 2 {
                let left = decision.keeper == match.ids.first
                if prior.fromComparison {
                    message =
                        left
                        ? "Right copy of the last pair marked for removal."
                        : "Left copy of the last pair marked for removal."
                } else {
                    message = left ? "Right copy marked for removal." : "Left copy marked for removal."
                }
            } else {
                message = "Keeping \(decision.retained.count). Marked \(decision.remove.count) for removal."
            }
            status(message, undo: prior)
        } catch { fail(error) }
    }

    func stageRemoval(_ match: Match) {
        guard match.kind != .dates, CollectionKind.cleanup.contains(match.kind),
            match.ids.count == 1, let id = match.ids.first, let item = items[id], item.canRemove
        else { return }
        var decision = Decision(match, members: [item], settings: settings)
        decision.remove = [id]
        stage(decision)
    }

    func stageReady() {
        guard !isApplying, !ready.isEmpty else { return }
        do {
            try plan.append(ready, items: items)
            updatePlan()
            remember()
            openReview()
        } catch { fail(error) }
    }

    func reviewRemovals(_ selected: Set<String>) {
        guard !isApplying, !selected.isEmpty else { return }
        do {
            let groups = visible.filter { selected.contains($0.id) }
            guard groups.count == selected.count else { throw AppIssue("Review the current selection and try again.") }
            try plan.addRemovals(groups, items: items)
            updatePlan()
            remember()
            openReview()
        } catch { fail(error) }
    }

    func openReview() {
        focused = nil
        section = .review
    }

    func resumeBrowsing() {
        if let lastBrowse {
            section = lastBrowse.section
        } else {
            showMatches()
        }
    }

    func unstage(_ match: Match) {
        guard !isApplying else { return }
        lastChoice = nil
        message = nil
        plan.entries.removeAll { $0.id == match.id }
        if selected == .review || match.id == focused?.id { focused = nil }
        updatePlan()
        remember()
    }

    func clearPlan() {
        guard !isApplying else { return }
        lastChoice = nil
        message = nil
        plan = ReviewPlan()
        focused = nil
        updatePlan()
        remember()
    }

    func dismiss(_ group: Match) {
        guard !isApplying, !isDismissed(group), !isBlocked(group) else { return }
        let prior = previousChoice(for: group)
        advance(after: group)
        dismissed.insert(group.dismissalID)
        plan.entries.removeAll { $0.id == group.id }
        hidden.append(group)
        counts[group.kind] = max(0, counts[group.kind, default: 0] - 1)
        visible.removeAll { $0.id == group.id }
        updatePlan()
        remember()
        let kept = group.kind == .dates ? "Date unchanged." : (group.ids.count == 2 ? "Both kept." : "Kept.")
        status("\(kept) Moved to Dismissed.", undo: prior)
    }

    func undoChoice() {
        guard !isApplying, let old = lastChoice else { return }
        let group = old.group
        var restored = plan
        restored.entries.removeAll { $0.id == group.id }
        do {
            if let decision = old.decision { try restored.stage(decision, items: items) }
        } catch {
            fail(error)
            return
        }
        plan = restored
        clearDismissal(group)
        lastChoice = nil
        message = nil
        rebuild()
        if old.fromComparison, visible.contains(where: { $0.id == group.id }) {
            show(group)
        }
        remember()
    }

    func restore(_ group: Match) {
        guard !isApplying else { return }
        lastChoice = nil
        message = nil
        clearDismissal(group)
        if selected == .dismissed { focused = nil }
        rebuild()
        remember()
    }

    func restoreAll() {
        guard !isApplying else { return }
        lastChoice = nil
        message = nil
        for match in hidden { clearDismissal(match) }
        focused = nil
        rebuild()
        remember()
    }
}
