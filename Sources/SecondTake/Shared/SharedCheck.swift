import Foundation
import Photos

struct SharedCheck: Sendable {
    var progress: @Sendable (ProgressNote) async -> Void = { _ in }

    func run(previous: [String: Media], previews: SharedPreviewCache) async throws -> SharedReport {
        await progress(.init(label: "Reading Shared Albums"))
        try await PhotosAccess.authorize()
        try Task.checkCancellation()
        let limited = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited
        let catalog = try PhotosAccess.sharedCatalog()
        guard !catalog.items.isEmpty else {
            return SharedReport(albums: catalog.albums, rows: [], checked: 0, total: 0, limited: limited)
        }
        await progress(.init(label: "Reading your Photos library"))
        let inventory = try PhotosAccess.inventory(includingAlbums: false)
        let reader = SharedPhotos(previous: previous, previews: previews)
        return try await compare(
            catalog, library: inventory, limited: limited,
            prepare: { try await reader.prepare($0) }, original: { try await reader.original($0) })
    }

    func compare(
        _ catalog: SharedCatalog, library: [Media], limited: Bool = false,
        prepare: @escaping @Sendable (Media) async throws -> Media,
        original: @escaping @Sendable (Media) async throws -> Media
    ) async throws -> SharedReport {
        let prepared = try await process(library, label: "Checking library previews", operation: prepare)
        let index = try SharedIndex(prepared, limited: limited)
        let rows = try await process(catalog.items, label: "Comparing shared photos and videos") { source in
            let item = try await prepare(source)
            let finding = try index.find(item)
            return try await index.confirm(finding, read: original)
        }
        try Task.checkCancellation()
        return SharedReport(
            albums: catalog.albums, rows: rows, checked: index.checked,
            total: library.count, limited: limited)
    }

    /// Limit concurrent PhotoKit requests and keep collection order stable
    /// when several potential matches have the same score.
    private func process<Output: Sendable>(
        _ items: [Media], label: String,
        operation: @escaping @Sendable (Media) async throws -> Output
    ) async throws -> [Output] {
        try Task.checkCancellation()
        guard !items.isEmpty else { return [] }
        var note = ProgressNote(label: label, total: items.count)
        await progress(note)
        return try await withThrowingTaskGroup(of: (Int, Output).self) { group in
            var output = [Output?](repeating: nil, count: items.count)
            var cursor = 0
            var last = Date.now
            func enqueue() {
                let index = cursor
                cursor += 1
                group.addTask {
                    try Task.checkCancellation()
                    return (index, try await operation(items[index]))
                }
            }
            for _ in 0..<min(4, items.count) { enqueue() }
            while let (index, value) = try await group.next() {
                try Task.checkCancellation()
                output[index] = value
                note.done += 1
                if Date.now.timeIntervalSince(last) > 0.15 || note.done == note.total {
                    await progress(note)
                    last = .now
                }
                if cursor < items.count { enqueue() }
            }
            return output.compactMap { $0 }
        }
    }
}
