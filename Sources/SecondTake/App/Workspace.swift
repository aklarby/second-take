import AppKit
import SwiftUI

@MainActor
final class Workspace: ObservableObject {
    @Published var sources: Sources?
    @Published var scan: Scan?
    @Published var section: Destination? = .collection(.duplicates) {
        didSet {
            guard section != oldValue else { return }
            focused = nil
            search = ""
            filter = nil
            sort = section == .collection(.large) ? .largest : .newest
            refresh()
        }
    }
    @Published var visible: [Match] = []
    @Published var focused: Match?
    @Published var plan = ReviewPlan()
    @Published var summary = ReviewSummary()
    @Published var reserved = Set<String>()
    @Published var staged = [String: Decision]()
    @Published var counts = [CollectionKind: Int]()
    @Published var hidden = [Match]()
    @Published var settings = Settings.read()
    @Published var search = "" { didSet { if oldValue != search { refresh() } } }
    @Published var filter: MediaKind? { didSet { if oldValue != filter { refresh() } } }
    @Published var sort: SortBy = .newest { didSet { if oldValue != sort { refresh() } } }
    @Published var modal: Modal?
    @Published var notice: Notice?
    @Published var report: ChangeReport?
    @Published var progress: ProgressNote?
    @Published var isApplying = false
    @Published var paused = false
    @Published var confirmApply = false
    @Published var showInfo = false
    @Published var ready = [Decision]()
    @Published var message: String?

    var demo: Bool { sources?.demo == true }
    var selected: Destination { section ?? .collection(.duplicates) }
    var previous: Sources { history.last }
    var items: [String: Media] { scan?.items ?? [:] }
    var busy: Bool { progress != nil }
    private var history = History()
    private var dismissed = Set<String>()
    private var runID = UUID()
    private var job: Task<Void, Never>?
    private var pause = PauseControl()
    private var sample: SampleLibrary?
    private var clearMessage: Task<Void, Never>?
    private var needsNewScan = false
    private var batchSuggestions = [String: Decision]()
    private var suggestionsFor: Settings?

    init() {
        do { history = try History.load() } catch {
            notice = .init(title: "Couldn’t load previous decisions", message: error.localizedDescription)
        }
    }

    func members(_ match: Match) -> [Media] { match.ids.compactMap { items[$0] } }
    func total(_ match: Match) -> Int64 { match.ids.reduce(0) { $0 + (items[$1]?.bytes ?? 0) } }
    func isBlocked(_ match: Match) -> Bool { staged[match.id] == nil && !reserved.isDisjoint(with: match.ids) }

    func showMatches() {
        if let first = CollectionKind.allCases.first(where: { counts[$0, default: 0] > 0 }) {
            section = .collection(first)
        } else {
            section = hidden.isEmpty ? .collection(.duplicates) : .dismissed
        }
    }

    func refresh() {
        guard let scan else {
            visible = []
            return
        }
        var list: [Match]
        switch selected {
        case .collection(let kind): list = scan.results[kind].filter { !dismissed.contains($0.id) }
        case .dismissed: list = hidden
        case .review: list = plan.entries.map(\.match)
        }
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if filter != nil || !term.isEmpty {
            list = list.filter { match in
                match.ids.contains { key in
                    guard let item = scan.items[key], filter == nil || item.kind == filter else { return false }
                    return term.isEmpty || item.name.localizedCaseInsensitiveContains(term)
                        || item.origin.localizedCaseInsensitiveContains(term)
                        || item.albums.contains { $0.name.localizedCaseInsensitiveContains(term) }
                }
            }
        }
        if selected != .review {
            let keys = list.map { group -> (Match, Double) in
                let value: Double
                switch sort {
                case .newest, .oldest:
                    value = group.ids.compactMap { scan.items[$0]?.date }.min()?.timeIntervalSince1970 ?? 0
                case .largest: value = Double(total(group))
                case .count: value = Double(group.ids.count)
                }
                return (group, value)
            }
            list = keys.sorted { a, b in
                if a.1 == b.1 { return a.0.id < b.0.id }
                return sort == .oldest ? a.1 < b.1 : a.1 > b.1
            }.map(\.0)
        }
        visible = list
        if selected == .collection(.duplicates) {
            if suggestionsFor != settings {
                batchSuggestions.removeAll(keepingCapacity: true)
                for match in scan.results[.duplicates] {
                    let group = members(match)
                    let suggestion = Decision(match, members: group, settings: settings)
                    if suggestion.readyForBatch(group) { batchSuggestions[match.id] = suggestion }
                }
                suggestionsFor = settings
            }
            ready = list.compactMap { reserved.isDisjoint(with: $0.ids) ? batchSuggestions[$0.id] : nil }
        } else {
            ready = []
        }
    }

    private func rebuild() {
        summary = ReviewSummary(plan, items: items)
        reserved = plan.touched
        staged = Dictionary(plan.entries.map { ($0.id, $0) }, uniquingKeysWith: { _, later in later })
        var totals = [CollectionKind: Int]()
        var skipped = [Match]()
        for kind in CollectionKind.allCases {
            let matches = scan?.results[kind] ?? []
            let rows = matches.filter { dismissed.contains($0.id) }
            totals[kind] = matches.count - rows.count
            skipped += rows
        }
        counts = totals
        hidden = skipped
        refresh()
    }

    func show(_ match: Match) {
        guard !busy else { return }
        focused = match
        if selected == .dismissed { showInfo = false }
    }

    func navigate(_ delta: Int) {
        guard let focused, let index = visible.firstIndex(where: { $0.id == focused.id }),
            visible.indices.contains(index + delta)
        else { return }
        show(visible[index + delta])
    }

    private func advance(after group: Match) {
        guard focused != nil else { return }
        if selected != .review, let index = visible.firstIndex(where: { $0.id == group.id }),
            let next = visible.dropFirst(index + 1).first(where: { reserved.isDisjoint(with: $0.ids) })
        {
            focused = next
        } else {
            focused = nil
        }
    }

    func stage(_ decision: Decision, thenReview: Bool = true) {
        do {
            try plan.stage(decision, items: items)
            rebuild()
            remember()
            if thenReview {
                focused = nil
                section = .review
            } else {
                advance(after: decision.match)
                status("Choice saved. Review changes before applying them.")
            }
        } catch { fail(error) }
    }

    func stageReady() {
        guard !ready.isEmpty else { return }
        do {
            try plan.append(ready, items: items)
            openReview()
        } catch { fail(error) }
    }

    func reviewRemovals(_ selected: Set<String>) {
        guard !selected.isEmpty else { return }
        do {
            let groups = visible.filter { selected.contains($0.id) }
            guard groups.count == selected.count else { throw AppIssue("Review the current selection and try again.") }
            try plan.addRemovals(groups, items: items)
            openReview()
        } catch { fail(error) }
    }

    private func openReview() {
        focused = nil
        section = .review
        rebuild()
        remember()
    }

    func unstage(_ match: Match) {
        plan.entries.removeAll { $0.id == match.id }
        if selected == .review { focused = nil }
        rebuild()
        remember()
    }

    func clearPlan() {
        plan = ReviewPlan()
        focused = nil
        rebuild()
        remember()
    }

    func dismiss(_ group: Match) {
        advance(after: group)
        dismissed.insert(group.id)
        plan.entries.removeAll { $0.id == group.id }
        rebuild()
        remember()
        status("Moved to Dismissed")
    }

    func restore(_ group: Match) {
        dismissed.remove(group.id)
        focused = nil
        rebuild()
        remember()
    }

    func restoreAll() {
        dismissed.subtract(hidden.map(\.id))
        focused = nil
        rebuild()
        remember()
    }

    func remember() {
        guard let sources, !sources.demo else { return }
        history.dismissed = dismissed
        history.savePlan(plan, for: sources)
        do { try history.save() } catch { fail(error) }
    }

    func forgetHistory() throws {
        let cleared = History()
        try cleared.save()
        history = cleared
        if !demo {
            dismissed.removeAll()
            plan = ReviewPlan()
            focused = nil
            rebuild()
        }
        objectWillChange.send()
    }

    func status(_ text: String) {
        clearMessage?.cancel()
        message = text
        clearMessage = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { message = nil }
        }
    }

    private func fail(_ error: Error) {
        notice = Notice(title: "Second Take", message: error.localizedDescription)
    }

    private func startJob(_ label: String) -> UUID {
        let token = UUID()
        runID = token
        progress = ProgressNote(label: label)
        paused = false
        pause = PauseControl()
        message = nil
        return token
    }

    private func listener(_ token: UUID) -> @Sendable (ProgressNote) -> Void {
        { [weak self] note in
            Task { @MainActor in
                guard let self, self.runID == token, self.busy else { return }
                self.progress = note
            }
        }
    }

    func start(_ chosen: Sources) {
        guard !busy, !chosen.isEmpty else { return }
        modal = nil
        let token = startJob(chosen.demo ? "Preparing sample library" : "Opening sources")
        let worker = Scanner(sources: chosen, settings: settings, pause: pause, update: listener(token))
        let task = Task.detached(priority: .userInitiated) { () throws -> (Scan, SampleLibrary?) in
            var runner = worker
            var sample: SampleLibrary?
            if chosen.demo {
                let fixture = try await SampleLibrary.create()
                sample = fixture
                runner.sources = Sources(folders: [fixture.root], demo: true)
            }
            do { return (try await runner.run(), sample) } catch {
                sample?.discard()
                throw error
            }
        }
        job = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await task.result
            } onCancel: {
                task.cancel()
            }
            guard let self, token == self.runID else {
                if case .success((_, let folder)) = result { folder?.discard() }
                return
            }
            self.progress = nil
            self.job = nil
            switch result {
            case .failure(let error): if !(error is CancellationError) { self.fail(error) }
            case .success(let (scan, folder)): self.accept(scan, sources: chosen, sample: folder)
            }
        }
    }

    private func accept(_ result: Scan, sources chosen: Sources, sample: SampleLibrary?) {
        self.sample?.discard()
        self.sample = sample
        focused = nil
        search = ""
        filter = nil
        sources = chosen
        suggestionsFor = nil
        scan = result
        dismissed = chosen.demo ? [] : history.dismissed
        plan = ReviewPlan()
        let pending = history.review(for: chosen)
        if !pending.entries.isEmpty {
            let records = Dictionary(
                uniqueKeysWithValues: result.results.groups.values.flatMap { $0 }.map { ($0.id, $0) })
            var reserved = Set<String>()
            for decision in pending.entries {
                guard records[decision.id] != nil, reserved.isDisjoint(with: decision.match.ids),
                    decision.problem(members(decision.match)) == nil
                else { continue }
                reserved.formUnion(decision.match.ids)
                plan.entries.append(decision)
            }
            if plan.entries.count < pending.entries.count { status("Some previous choices no longer match this scan.") }
        }
        rebuild()
        showMatches()
        remember()
        if result.items.isEmpty || !result.problems.isEmpty { modal = .details }
    }

    func togglePause() {
        paused.toggle()
        pause.paused = paused
    }
    func cancel() {
        guard !isApplying else { return }
        job?.cancel()
        paused = false
    }

    func recompare() {
        guard !busy, let scan, let sources else { return }
        focused = nil
        let token = startJob("Comparing matches")
        let worker = Scanner(sources: sources, settings: settings, update: listener(token))
        let task = Task.detached(priority: .userInitiated) { try worker.match(Array(scan.items.values)) }
        job = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await task.result
            } onCancel: {
                task.cancel()
            }
            guard let self, self.runID == token else { return }
            self.job = nil
            self.progress = nil
            switch result {
            case .failure(let error): if !(error is CancellationError) { self.fail(error) }
            case .success(let results):
                self.suggestionsFor = nil
                self.scan?.results = results
                self.rebuild()
                self.remember()
            }
        }
    }

    func apply() {
        guard let sources, !busy, !plan.entries.isEmpty else { return }
        let token = startJob("Verifying originals")
        isApplying = true
        focused = nil
        let action = ApplyChanges(
            sources: sources, items: items, plan: plan, allowCloud: settings.allowCloud,
            progress: listener(token))
        let task = Task.detached(priority: .userInitiated) { await action.run() }
        job = Task { [weak self] in
            let result = await task.value
            guard let self, self.runID == token else { return }
            self.report = result
            self.progress = nil
            self.isApplying = false
            self.job = nil
            if result.hasWrites {
                if self.demo { self.simulate(action.plan) }
                self.clearPlan()
            }
            self.needsNewScan = result.hasWrites
            self.modal = .report
        }
    }

    private func simulate(_ applied: ReviewPlan) {
        for entry in applied.entries {
            if let date = entry.changes(members(entry.match))?.date {
                scan?.items[entry.keeper]?.dates = [date]
            }
            for id in entry.remove { scan?.items.removeValue(forKey: id) }
        }
    }

    func reportClosed() {
        report = nil
        guard needsNewScan, let sources else { return }
        needsNewScan = false
        section = .collection(.duplicates)
        if demo { recompare() } else { start(sources) }
    }

    func returnHome() {
        guard !busy else { return }
        sample?.discard()
        sample = nil
        Task { await PreviewLoader.shared.clear() }
        sources = nil
        scan = nil
        suggestionsFor = nil
        batchSuggestions.removeAll()
        ready = []
        plan = ReviewPlan()
        dismissed = []
        focused = nil
        modal = nil
        rebuild()
    }

    func shutdown() {
        job?.cancel()
        sample?.discard()
    }
}
