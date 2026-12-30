import Foundation

extension SharedCheck {
    /// Partition the generated files into a small mock Photos library and
    /// two albums. This path never asks for real Photos authorization.
    func sample(_ files: [Media]) async throws -> SharedReport {
        let samples = Dictionary(files.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        func items(_ names: [String]) -> [Media] { names.compactMap { samples[$0] } }

        var catalog = SharedCatalog()
        catalog.add(
            Album(id: "mountains", name: "Cabin Weekend", editable: false),
            contents: items([
                "Alpine Lake from chat.jpg", "Cabin weekend.jpg", "Wildflowers.jpg", "Hillside.jpg",
                "Coffee Break.jpg",
            ]))
        catalog.add(
            Album(id: "beach", name: "Summer at Sea", editable: false),
            contents: items([
                "Last Light copy.jpg", "At sea.mp4", "Winston at the beach.jpg", "Sailing from chat.jpg",
                "Evening sail copy.mp4", "Coffee Break.jpg",
            ]))
        let library = items([
            "Alpine Lake.jpg", "The Cabin.jpg", "Last Light.jpg", "Sailing.jpg", "Evening sail.mp4", "Winston.jpg",
        ])
        return try await compare(catalog, library: library, prepare: { $0 }, original: { $0 })
    }
}
