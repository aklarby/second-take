import Foundation

struct Sources: Codable, Equatable, Sendable {
    var photos = false
    var folders: [URL] = []
    var demo = false
    var isEmpty: Bool { !photos && folders.isEmpty && !demo }
    var title: String {
        if demo { return "Sample Library" }
        if photos && folders.isEmpty { return "Photos Library" }
        if !photos && folders.count == 1 { return folders[0].lastPathComponent }
        return "\(folders.count + (photos ? 1 : 0)) Sources"
    }
}

struct ProgressNote: Sendable {
    var label: String
    var done = 0
    var total = 0
    var reused = 0
    var issues = 0
    var needsCloud = 0
    var summary: String {
        var lines = [String]()
        if needsCloud > 0 {
            lines.append("Skipped \(needsCloud.formatted()) \(needsCloud == 1 ? "item" : "items") requiring iCloud.")
        }
        if reused > 0 { lines.append("Reused \(reused.formatted()) from a previous scan.") }
        if issues > 0 { lines.append("\(issues.formatted()) \(issues == 1 ? "issue" : "issues") in Scan Details.") }
        return lines.joined(separator: " ")
    }
    var fraction: Double? { total > 0 ? min(1, Double(done) / Double(total)) : nil }
}

struct Scan: Sendable {
    var items: [String: Media]
    var results: Results
    var problems: [ScanProblem]
    var reused: Int
    var visualFallbacks: Int
    var needsCloud: [String] = []
    var hasWarnings: Bool { !needsCloud.isEmpty || !problems.isEmpty }
}

final class PauseControl: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var paused: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
    func wait() async throws {
        while paused { try await Task.sleep(for: .milliseconds(120)) }
        try Task.checkCancellation()
    }
}

struct Scanner: Sendable {
    var sources: Sources
    var settings: Settings
    var pause = PauseControl()
    var cacheDirectory: URL = LocalStorage.cache
    var update: @Sendable (ProgressNote) -> Void = { _ in }

    func run() async throws -> Scan {
        guard !sources.isEmpty else { throw AppIssue("Choose a source.") }
        update(.init(label: "Reading your library"))
        var exports = ExportDates()
        var problems = [ScanProblem]()
        var needsCloud = [String]()
        var inventory = [Media]()
        if sources.photos {
            try await PhotosAccess.authorize()
            inventory = try PhotosAccess.inventory()
        }
        let folders = sources.folders.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        if !folders.isEmpty {
            inventory += try Folder.inventory(folders, dates: &exports, problems: &problems)
        }
        var cache: AnalysisCache?
        if !sources.demo {
            do { cache = try AnalysisCache(directory: cacheDirectory) } catch {
                problems.append(.init(name: "Scan cache", message: error.localizedDescription))
            }
        }
        var note = ProgressNote(label: "Analyzing photos and videos", total: inventory.count)
        update(note)
        var finished = [Media]()
        finished.reserveCapacity(inventory.count)
        var misses = [Media]()
        for (index, item) in inventory.enumerated() {
            if index % 128 == 0 {
                try await pause.wait()
                if index % 512 == 0 {
                    update(
                        .init(
                            label: "Checking saved scans", done: index, total: inventory.count, reused: finished.count))
                }
            }
            if let existing = cache?.lookup(item) { finished.append(existing) } else { misses.append(item) }
        }
        note.done = finished.count
        note.reused = finished.count
        update(note)
        let limit = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        try await withThrowingTaskGroup(of: Outcome.self) { tasks in
            var cursor = 0
            func schedule() {
                let item = misses[cursor]
                cursor += 1
                tasks.addTask { try await analyze(item) }
            }
            for _ in 0..<min(limit, misses.count) { schedule() }
            var last = Date.distantPast
            while let row = try await tasks.next() {
                try await pause.wait()
                switch row {
                case .read(let item):
                    finished.append(item)
                    if item.traits.contains(.incomplete) {
                        problems.append(
                            .init(
                                name: item.name, message: "Only some video frames were available. Cleanup is disabled.")
                        )
                    }
                    do { try cache?.store(item) } catch {
                        cache = nil
                        problems.append(.init(name: "Scan cache", message: error.localizedDescription))
                    }
                case .needsCloud(let name): needsCloud.append(name)
                case .skipped(let problem): problems.append(problem)
                }
                note.done += 1
                if Date.now.timeIntervalSince(last) > 0.14 || note.done == note.total {
                    note.issues = problems.count
                    note.needsCloud = needsCloud.count
                    update(note)
                    last = .now
                }
                if cursor < misses.count { schedule() }
            }
        }
        try Task.checkCancellation()
        exports.apply(to: &finished)
        for i in finished.indices where finished[i].traits.contains(.companion) {
            Sidecar.read(into: &finished[i])
        }
        let results = try match(finished)
        let fallbacks = finished.lazy.filter { !$0.isVideo && $0.analysis.feature == nil }.count
        return Scan(
            items: Dictionary(uniqueKeysWithValues: finished.map { ($0.id, $0) }),
            results: results, problems: problems, reused: note.reused, visualFallbacks: fallbacks,
            needsCloud: needsCloud.sorted())
    }

    func match(_ items: [Media]) throws -> Results {
        update(.init(label: "Comparing matches"))
        let matcher = Matcher(settings: settings) { done, total in
            update(.init(label: "Comparing matches", done: done, total: total))
        }
        return try matcher.find(items)
    }

    private enum Outcome: Sendable {
        case read(Media)
        case skipped(ScanProblem)
        case needsCloud(String)
    }

    private func analyze(_ item: Media) async throws -> Outcome {
        try await pause.wait()
        do {
            if item.isPhotoLibrary {
                return .read(try await PhotosAccess.analyze(item, network: settings.allowCloud))
            }
            return .read(try await Folder.analyze(item))
        } catch {
            try Task.checkCancellation()
            if let id = item.assetID, PhotosAccess.needsCloud(error) {
                if item.name == "Photo" || item.name == "Video", let asset = try? PhotosAccess.fetch(id) {
                    return .needsCloud(PhotosAccess.displayName(for: asset, fallback: item.name))
                }
                return .needsCloud(item.name)
            }
            return .skipped(.init(name: item.name, message: error.localizedDescription))
        }
    }
}
