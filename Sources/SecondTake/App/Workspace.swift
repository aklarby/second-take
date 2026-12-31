import AppKit
import SwiftUI

@MainActor
final class Workspace: ObservableObject {
    @Published var sources: Sources?
    @Published var scan: Scan? { didSet { cachedSummary = nil } }
    @Published var section: Destination? = .collection(.duplicates) {
        didSet {
            guard section != oldValue else { return }
            message = nil
            lastChoice = nil
            if let oldValue, oldValue != .review, section == .review {
                lastBrowse = BrowsePosition(
                    section: oldValue, search: search, filter: filter, sort: sort, anchor: anchor,
                    index: visible.firstIndex { $0.id == anchor })
            }
            focused = nil
            let returning = oldValue == .review && lastBrowse?.section == section ? lastBrowse : nil
            moving = true
            search = returning?.search ?? ""
            filter = returning?.filter
            sort = returning?.sort ?? (section == .collection(.large) ? .largest : .newest)
            anchor = returning?.anchor
            moving = false
            refresh()
        }
    }
    @Published var visible: [Match] = []
    @Published var focused: Match? {
        didSet {
            if focused == nil { sequence = [] }
            if let focused, selected.category != nil { anchor = focused.id }
        }
    }
    // Keep the original ordering while comparing, even when Keep Both
    // removes an item from the grid. Back can revisit that decision.
    var sequence = [Match]() { didSet { visited = [] } }
    var visited = [Int]()
    var anchor: String?
    var lastBrowse: BrowsePosition?
    private var moving = false
    var lastChoice: PreviousChoice?
    @Published var plan = ReviewPlan() { didSet { cachedSummary = nil } }
    private var cachedSummary: ReviewSummary?
    var summary: ReviewSummary {
        if let cachedSummary { return cachedSummary }
        let value = ReviewSummary(plan, items: items)
        cachedSummary = value
        return value
    }
    @Published var reserved = Set<String>()
    @Published var staged = [String: Decision]()
    @Published var counts = [CollectionKind: Int]()
    @Published var hidden = [Match]()
    @Published var settings = Settings.read()
    @Published var search = "" { didSet { if !moving && oldValue != search { refresh() } } }
    @Published var filter: MediaKind? { didSet { if !moving && oldValue != filter { refresh() } } }
    @Published var sort: SortBy = .newest { didSet { if !moving && oldValue != sort { refresh() } } }
    @Published var modal: Modal?
    @Published var notice: Notice?
    @Published var report: ChangeReport?
    @Published var progress: ProgressNote? {
        didSet { if progress == nil { inPlace = false } }
    }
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
    var dismissed = Set<String>()
    private var runID = UUID()
    private var job: Task<Void, Never>?
    private var pause = PauseControl()
    private var sample: SampleLibrary?
    private var clearMessage: Task<Void, Never>?
    private let historyFile: URL
    @Published var inPlace = false
    private var batchSuggestions = [String: Decision]()
    private var suggestionsFor: Settings?

    init(historyFile: URL = History.url) {
        self.historyFile = historyFile
        do { history = try History.load(from: historyFile) } catch {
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
            section = .collection(.duplicates)
        }
    }

    func refresh() {
        guard let scan else {
            visible = []
            return
        }
        var list: [Match]
        switch selected {
        case .collection(let kind): list = scan.results[kind].filter { !isDismissed($0) }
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
        refreshSuggestions()
    }

    private func refreshSuggestions() {
        if selected == .collection(.duplicates) {
            guard let scan else {
                ready = []
                return
            }
            if suggestionsFor != settings {
                batchSuggestions.removeAll(keepingCapacity: true)
                for match in scan.results[.duplicates] { cacheSuggestion(match) }
                suggestionsFor = settings
            }
            ready = visible.compactMap { reserved.isDisjoint(with: $0.ids) ? batchSuggestions[$0.id] : nil }
        } else {
            ready = []
        }
    }

    private func cacheSuggestion(_ match: Match) {
        let group = members(match)
        let decision = Decision(match, members: group, settings: settings)
        if decision.readyForBatch(group) { batchSuggestions[match.id] = decision }
    }

    private func replaceResults(_ revised: Scan, changed: Set<String>) {
        let previous = scan?.results[.duplicates] ?? []
        scan = revised
        guard suggestionsFor == settings else { return }
        // Reconsider shortened groups even if the only changed member was
        // removed. Unrelated groups keep their already-validated suggestions.
        var affected = Set<String>()
        for group in previous where !changed.isDisjoint(with: group.ids) {
            batchSuggestions[group.id] = nil
            affected.formUnion(group.ids)
        }
        for group in revised.results[.duplicates] where !affected.isDisjoint(with: group.ids) {
            cacheSuggestion(group)
        }
    }

    func updatePlan(refreshing: Bool = false) {
        reserved = plan.touched
        staged = Dictionary(plan.entries.map { ($0.id, $0) }, uniquingKeysWith: { _, later in later })
        guard !refreshing else { return }
        if selected == .review { visible = plan.entries.map(\.match) }
        refreshSuggestions()
    }

    func rebuild() {
        var totals = [CollectionKind: Int]()
        var skipped = [Match]()
        for kind in CollectionKind.allCases {
            let matches = scan?.results[kind] ?? []
            let rows = matches.filter(isDismissed)
            totals[kind] = matches.count - rows.count
            skipped += rows
        }
        counts = totals
        hidden = skipped
        updatePlan(refreshing: true)
        refresh()
    }

    func remember() {
        guard let sources, !sources.demo else { return }
        history.dismissed = dismissed
        history.savePlan(plan, for: sources)
        do { try history.save(to: historyFile) } catch { fail(error) }
    }

    func forgetHistory() throws {
        let cleared = History()
        try cleared.save(to: historyFile)
        history = cleared
        if !demo {
            dismissed.removeAll()
            plan = ReviewPlan()
            focused = nil
            rebuild()
        }
        objectWillChange.send()
    }

    func status(_ text: String, undo: PreviousChoice? = nil) {
        lastChoice = undo
        clearMessage?.cancel()
        message = text
        clearMessage = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled {
                message = nil
                lastChoice = nil
            }
        }
    }

    func fail(_ error: Error) {
        notice = .forError(error)
    }

    private func startJob(_ label: String, inPlace: Bool = false) -> UUID {
        self.inPlace = inPlace
        lastChoice = nil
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
        let refreshing = scan != nil && chosen == sources && !chosen.demo
        let token = startJob(chosen.demo ? "Preparing sample library" : "Opening sources", inPlace: refreshing)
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
            case .success(let (scan, folder)):
                self.accept(scan, sources: chosen, sample: folder, refreshing: refreshing)
            }
        }
    }

    func accept(_ result: Scan, sources chosen: Sources, sample: SampleLibrary? = nil, refreshing: Bool = false) {
        self.sample?.discard()
        self.sample = sample
        if !refreshing {
            focused = nil
            anchor = nil
            lastBrowse = nil
            search = ""
            filter = nil
        }
        lastChoice = nil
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
                guard let current = records[decision.id], !isDismissed(current),
                    reserved.isDisjoint(with: decision.match.ids),
                    decision.problem(members(decision.match)) == nil
                else { continue }
                reserved.formUnion(decision.match.ids)
                plan.entries.append(decision)
            }
            if plan.entries.count < pending.entries.count { status("Some previous choices no longer match this scan.") }
        }
        rebuild()
        if refreshing {
            reconcileFocus()
        } else {
            showMatches()
            if result.items.isEmpty || result.hasWarnings { modal = .details }
        }
        remember()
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
        let token = startJob("Comparing matches", inPlace: true)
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
                self.reconcileFocus()
                self.remember()
            }
        }
    }

    private func reconcileFocus() {
        guard let focused else { return }
        sequence = visible
        self.focused = visible.first { $0.id == focused.id }
        if self.focused == nil { status("This group changed during the scan.") }
    }

    func apply() {
        guard let sources, let scan, !busy, !plan.entries.isEmpty else { return }
        let token = startJob("Verifying originals", inPlace: true)
        isApplying = true
        focused = nil
        let action = ApplyChanges(
            sources: sources, items: items, plan: plan, allowCloud: settings.allowCloud,
            progress: listener(token))
        let settings = settings
        let task = Task.detached(priority: .userInitiated) {
            let report = await action.run()
            return (report, scan.applying(report, settings: settings))
        }
        job = Task { [weak self] in
            let (report, revised) = await task.value
            guard let self, self.runID == token else { return }
            self.job = nil
            self.finishApply(report, revised: revised)
            self.isApplying = false
            self.progress = nil
        }
    }

    func finishApply(_ result: ChangeReport, revised: Scan) {
        if result.hasWrites {
            let changed = result.changedIDs
            let resolved = Set(
                plan.entries.compactMap { entry -> String? in
                    guard let date = entry.changes(members(entry.match))?.date,
                        let item = result.updatedItems[entry.keeper], item.verified,
                        let actual = item.recordedDate, abs(date.value.timeIntervalSince(actual)) < 1
                    else { return nil }
                    return item.id
                })
            // A corrected Photos date may still disagree with its filename.
            // Remember the choice for this new revision only.
            for group in revised.results[.dates] where !resolved.isDisjoint(with: group.ids) {
                dismissed.insert(group.id)
            }
            plan.entries.removeAll { !changed.isDisjoint(with: $0.match.ids) }
            let oldIndex = lastBrowse?.index
            replaceResults(revised, changed: changed)
            rebuild()
            if selected == .review && plan.entries.isEmpty {
                resumeBrowsing()
                if let oldIndex, let anchor, !visible.contains(where: { $0.id == anchor }) {
                    self.anchor = visible.isEmpty ? nil : visible[min(oldIndex, visible.count - 1)].id
                }
            } else {
                reconcileFocus()
            }
            remember()
        }
        if result.failure != nil || !result.sidecars.isEmpty {
            report = result
            modal = .report
        } else {
            status(demo ? "Sample changes applied. " + result.summary : result.summary)
        }
    }

    func returnHome() {
        guard !busy else { return }
        sample?.discard()
        sample = nil
        Task { await PreviewLoader.shared.clear() }
        sources = nil
        lastBrowse = nil
        anchor = nil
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
