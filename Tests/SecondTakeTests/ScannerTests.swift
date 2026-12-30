import Foundation
import XCTest

@testable import SecondTake

final class ScannerTests: XCTestCase {
    func testSampleExercisesRealImageAndVideoPipelineAndCache() async throws {
        let demo = try await SampleLibrary.create()
        defer { demo.discard() }
        let cache = demo.root.appendingPathComponent("cache")
        let scanner = Scanner(
            sources: Sources(folders: [demo.root, demo.root.appendingPathComponent("Camera")]),
            settings: Settings(), cacheDirectory: cache)
        let result = try await scanner.run()
        XCTAssertEqual(result.items.count, 25)
        let memory = try XCTUnwrap(result.items.values.first { $0.origin == "Snapchat" })
        XCTAssertEqual(memory.dates.first?.source, .memory)
        XCTAssertNotNil(memory.dateIssue)
        XCTAssertEqual(result.reused, 0)
        XCTAssertTrue(result.problems.isEmpty, result.problems.map(\.message).joined(separator: ", "))
        XCTAssertEqual(result.results[.duplicates].count, 6)
        XCTAssertTrue(result.results[.duplicates].contains { group in group.ids.count == 3 })
        XCTAssertTrue(
            result.results[.versions].contains { group in
                let names = Set(group.ids.compactMap { result.items[$0]?.name })
                return names == ["Alpine Lake.jpg", "Alpine Lake from chat.jpg", "Alpine Lake copy.jpg"]
            })
        XCTAssertTrue(
            result.results[.excerpts].contains { match in
                guard let offset = match.offsets.values.first else { return false }
                return abs(offset - 2.0) <= 0.5
            })
        XCTAssertEqual(result.results[.dark].count, 1)
        XCTAssertEqual(result.results[.screenshots].count, 2)
        let albumCheck = try await SharedCheck().sample(Array(result.items.values))
        XCTAssertEqual(albumCheck.albums.count, 2)
        XCTAssertEqual(albumCheck.rows.count, 10)
        XCTAssertEqual(albumCheck.group(nil)[.noMatch].count, 5)
        XCTAssertEqual(albumCheck.group(nil)[.possible].count, 2)
        XCTAssertEqual(albumCheck.group(nil)[.saved].count, 3)
        XCTAssertEqual(albumCheck.group("mountains").count, 5)
        XCTAssertEqual(albumCheck.group("beach").count, 6)
        let sharedMovie = albumCheck.rows.first { $0.shared.name == "Evening sail copy.mp4" }
        XCTAssertEqual(sharedMovie?.evidence, .sameOriginal)
        let reencoded = albumCheck.rows.first { $0.shared.name == "Alpine Lake from chat.jpg" }
        XCTAssertEqual(reencoded?.library?.name, "Alpine Lake.jpg")
        XCTAssertEqual(reencoded?.evidence, .similarImage)
        let second = try await scanner.run()
        XCTAssertEqual(second.reused, result.items.count)
        for kind in CollectionKind.allCases {
            XCTAssertEqual(Set(result.results[kind].map(\.id)), Set(second.results[kind].map(\.id)), kind.rawValue)
        }
        try AnalysisCache.clear(directory: cache)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.appendingPathComponent("Analysis.sqlite").path))
    }

    func testCacheReusesFeaturesWithoutReplayingStaleMetadata() throws {
        let folder = try Fixture.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = try AnalysisCache(directory: folder)
        var original = Fixture.media("photo", traits: [.favorite, .edited], library: true)
        original.place = Place(latitude: 1, longitude: 2)
        original.caption = "Original"
        original.keywords = ["Event"]
        original.albums = [.init(id: "1", name: "Trip", editable: true)]
        try cache.store(original)
        var current = Fixture.media("photo", at: 300, library: true)
        current.analysis = Analysis()
        current.digest = nil
        let item = try XCTUnwrap(cache.lookup(current))
        XCTAssertEqual(item.dates, current.dates)
        XCTAssertNil(item.caption)
        XCTAssertNil(item.place)
        XCTAssertTrue(item.albums.isEmpty)
        XCTAssertTrue(item.traits.isEmpty)
        XCTAssertTrue(item.keywords.isEmpty)
        XCTAssertEqual(item.analysis.frames, original.analysis.frames)
        current.stamp = "revised"
        XCTAssertNil(cache.lookup(current))
    }

    func testFolderExcludesSymlinksHiddenFilesAndLibraryPackages() throws {
        let root = try Fixture.directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = root.appendingPathComponent("photo.jpg")
        try Data([1]).write(to: photo)
        try Data([2]).write(to: root.appendingPathComponent(".hidden.jpg"))
        let linked = root.appendingPathComponent("link.jpg")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: photo)
        for name in ["Test.photoslibrary", "Test.aplibrary", "Test.app", ".Trash"] {
            let folder = root.appendingPathComponent(name)
            try LocalStorage.create(folder)
            let original = folder.appendingPathComponent("inside.jpg")
            try Data([3]).write(to: original)
            XCTAssertFalse(Folder.allowed(original))
            XCTAssertThrowsError(try Folder.snapshot(original))
        }
        var dates = ExportDates()
        var problems = [ScanProblem]()
        let items = try Folder.inventory([root, root], dates: &dates, problems: &problems)
        XCTAssertEqual(items.map(\.name), ["photo.jpg"])
        XCTAssertThrowsError(try Folder.snapshot(linked))
    }

    func testPausedWorkCanBeCancelled() async throws {
        let pause = PauseControl()
        pause.paused = true
        let task = Task { try await pause.wait() }
        task.cancel()
        do {
            try await task.value
            XCTFail("Cancellation should end a paused scan.")
        } catch is CancellationError {}
    }

    func testBadMediaIsReportedWithoutADeletionCandidate() async throws {
        let folder = try Fixture.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("broken.jpg"))
        let scan = try await Scanner(sources: Sources(folders: [folder], demo: true), settings: Settings()).run()
        XCTAssertTrue(scan.items.isEmpty)
        XCTAssertEqual(scan.problems.map(\.name), ["broken.jpg"])
        XCTAssertEqual(scan.results.count, 0)
    }
}
