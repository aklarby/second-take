import Foundation

struct History {
    var dismissed: Set<String> = []
    var last = Sources()
    private var plans: [String: ReviewPlan] = [:]
    private static var url: URL { LocalStorage.support.appendingPathComponent("Review.json") }

    private struct Archive: Codable {
        var dismissed: Set<String>
        var plans: [String: ReviewPlan]?
        var last: Sources
        // Legacy single-source reviews are imported the first time they're read.
        var pending: ReviewPlan?
    }

    static func load(from file: URL = url) throws -> History {
        guard FileManager.default.fileExists(atPath: file.path) else { return History() }
        let saved = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: file))
        var history = History(dismissed: saved.dismissed, last: saved.last, plans: saved.plans ?? [:])
        if let legacy = saved.pending { history.savePlan(legacy, for: saved.last) }
        return history
    }

    func save(to file: URL = url) throws {
        try LocalStorage.create(file.deletingLastPathComponent())
        let state = Archive(dismissed: dismissed, plans: plans, last: last)
        try JSONEncoder().encode(state).write(to: file, options: .atomic)
    }

    func review(for sources: Sources) -> ReviewPlan {
        guard !sources.demo else { return ReviewPlan() }
        return plans[sources.reviewKey] ?? ReviewPlan()
    }

    mutating func savePlan(_ plan: ReviewPlan, for sources: Sources) {
        guard !sources.demo, !sources.isEmpty else { return }
        last = sources
        plans[sources.reviewKey] = plan.entries.isEmpty ? nil : plan
    }
}

extension Sources {
    /// The order folders were picked in doesn't change which files were reviewed.
    fileprivate var reviewKey: String {
        let roots = Set(folders.map { $0.standardizedFileURL.path }).sorted()
        return fingerprint(([String(photos)] + roots).joined(separator: "\0"))
    }
}

extension Settings {
    private static let key = "SearchSettings"
    static func read() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
            let saved = try? JSONDecoder().decode(Self.self, from: data)
        else { return Settings() }
        return saved
    }
    func save() {
        if let bytes = try? JSONEncoder().encode(self) { UserDefaults.standard.set(bytes, forKey: Self.key) }
    }
}

enum Destination: Hashable, Identifiable {
    case collection(CollectionKind)
    case dismissed
    case review
    var id: Self { self }
    var title: String {
        switch self {
        case .collection(let category): category.rawValue
        case .dismissed: "Dismissed"
        case .review: "Review Changes"
        }
    }
    var category: CollectionKind? {
        if case .collection(let value) = self { return value }
        return nil
    }
}

enum SortBy: String, CaseIterable, Identifiable {
    case newest = "Newest First"
    case oldest = "Oldest First"
    case largest = "Largest First"
    case count = "Most Copies"
    var id: Self { self }
}

enum Modal: String, Identifiable {
    case sources, details, settings, report, shortcuts, shared
    var id: Self { self }
}

struct Notice: Identifiable {
    var id = UUID()
    var title: String
    var message: String
    var opensPhotosSettings = false

    static func forError(_ error: Error, title: String = "Second Take") -> Notice {
        let permission = error as? PhotosPermissionError
        return Notice(
            title: permission?.title ?? title, message: error.localizedDescription,
            opensPhotosSettings: permission == .denied)
    }
}
