import Foundation
import Photos
import XCTest

@testable import SecondTake

final class SharedAlbumTests: XCTestCase {
    private let trip = Album(id: "a", name: "Trip", editable: true)
    private let beach = Album(id: "b", name: "Trip", editable: false)

    func testSharedIdentifierIsOutsideLibraryAndCleanup() throws {
        let item = Fixture.media("a", library: true)
        let shared = item.inSharedAlbum()
        XCTAssertEqual(shared.sharedAssetID, item.assetID)
        XCTAssertNil(shared.assetID)
        XCTAssertNil(shared.file)
        XCTAssertFalse(shared.canRemove)
        let decision = Fixture.decision([item, shared])
        XCTAssertEqual(decision.problem([item, shared]), "Shared Albums are read-only.")
        let same = try SharedIndex([item], limited: false).find(shared)
        XCTAssertEqual(same.evidence, .sameAsset)
        XCTAssertEqual(same.status, .saved)
        let alone = try SharedIndex([shared], limited: false).find(shared)
        XCTAssertNil(alone.library)
        XCTAssertNotEqual(alone.status, .saved)
    }

    func testSameAlbumTitleDistinctMembershipAndNoDoubleCounting() async throws {
        let first = Fixture.media("shared", library: true)
        let second = Fixture.media("other", library: true)
        var catalog = SharedCatalog()
        catalog.add(trip, contents: [first, first])
        catalog.add(beach, contents: [first, second])
        catalog.add(Album(id: "empty", name: "Empty", editable: false), contents: [])
        let report = try await SharedCheck().compare(
            catalog, library: [], prepare: { $0 }, original: { _ in throw AppIssue("Unexpected read") })
        XCTAssertEqual(report.albums.count, 3)
        XCTAssertTrue(report.albums.allSatisfy { !$0.editable })
        XCTAssertEqual(report.rows.count, 2)
        XCTAssertEqual(report.group(nil)[.noMatch].count, 2)
        XCTAssertEqual(report.group(trip.id).count, 1)
        XCTAssertEqual(report.group(beach.id).count, 2)
        XCTAssertEqual(report.group("empty").count, 0)
        XCTAssertEqual(report.rows.first { $0.shared.name == "shared" }?.shared.albums.count, 2)
    }

    func testAllOriginalComponentsAndMediaTypeMustMatch() throws {
        let library = Fixture.media("original", hash: "digest", library: true)
        var shared = Fixture.media("renamed", at: 100_000, hash: "digest", library: true).inSharedAlbum()
        let index = try SharedIndex([library], limited: false)
        XCTAssertEqual(try index.find(shared).evidence, .sameOriginal)
        shared.traits.insert(.live)
        XCTAssertEqual(try index.find(shared).status, .possible)
        shared.traits = [.incomplete]
        XCTAssertEqual(try index.find(shared).status, .possible)
        shared.traits = []
        shared.bytes += 2
        XCTAssertEqual(try index.find(shared).status, .possible)
        shared.bytes = library.bytes
        shared.kind = .video
        XCTAssertEqual(try index.find(shared).status, .noMatch)
    }

    func testDownscaledPreviewAndChangedDateArePossibleOnly() async throws {
        let library = Fixture.media("original", library: true)
        var shared = Fixture.media("chat", at: 985_000, library: true).inSharedAlbum()
        shared.width /= 2
        shared.height /= 2
        shared.digest = nil
        // One changed bit per band. A search for exact matching bands misses this pair.
        shared.analysis.frames[0].edges ^= 0x0001_0001_0001_0001
        shared.analysis.frames[0].light ^= 0x0001_0001_0001_0001
        let index = try SharedIndex([library], limited: false)
        let possible = try index.find(shared)
        XCTAssertEqual(possible.evidence, .similarImage)
        let result = try await index.confirm(possible) { _ in
            XCTFail("A resized pair should not read the originals")
            throw AppIssue("Unexpected read")
        }
        XCTAssertEqual(result.status, .possible)
        XCTAssertEqual(result.library?.id, library.id)
    }

    func testLocalVerificationAndCloudFallback() async throws {
        var library = Fixture.media("one", library: true)
        library.digest = nil
        var shared = Fixture.media("two", library: true).inSharedAlbum()
        shared.digest = nil
        let index = try SharedIndex([library], limited: false)
        let possible = try index.find(shared)
        let confirmed = try await index.confirm(possible) { item in
            var verified = item
            verified.digest = "all-original-bytes"
            return verified
        }
        XCTAssertEqual(confirmed.evidence, .sameOriginal)
        let offline = try await index.confirm(possible) { _ in
            throw NSError(domain: PHPhotosErrorDomain, code: 3164)
        }
        XCTAssertEqual(offline.status, .possible)
        XCTAssertNil(offline.shared.digest)
    }

    func testEqualTimeAloneDoesNotOverrideDifferentImages() throws {
        let library = Fixture.media("library", library: true)
        var shared = Fixture.media("shared", library: true).inSharedAlbum()
        shared.analysis.frames = [Fixture.frame(83)]
        let index = try SharedIndex([library], limited: false)
        XCTAssertEqual(try index.find(shared).status, .noMatch)
        shared.analysis = Analysis()
        XCTAssertEqual(try index.find(shared).evidence, .captureTime)
        shared.dates.removeAll()
        XCTAssertEqual(try index.find(shared).evidence, .missingPreview)
        XCTAssertEqual(try index.find(shared).status, .unchecked)
    }

    func testUncheckableAndLimitedLibrariesNeverClaimAbsence() throws {
        var library = Fixture.media("library", library: true)
        let shared = Fixture.media("shared", at: 4, library: true).inSharedAlbum()
        library.analysis = Analysis()
        let index = try SharedIndex([library], limited: false)
        XCTAssertEqual(index.checked, 0)
        XCTAssertEqual(try index.find(shared).evidence, .noCoverage)
        let limited = try SharedIndex([], limited: true)
        XCTAssertEqual(try limited.find(shared).evidence, .limitedAccess)
        var flat = shared
        flat.analysis.frames[0].contrast = 0
        XCTAssertEqual(try index.find(flat).status, .unchecked)
    }

    func testVideoPosterIsOnlyAHintAndDurationMatters() throws {
        let video = Fixture.movie("library", 0..<6)
        var shared = Fixture.movie("shared", 0..<6).inSharedAlbum()
        let index = try SharedIndex([video], limited: false)
        XCTAssertEqual(try index.find(shared).evidence, .similarPoster)
        shared.duration = 13
        XCTAssertEqual(try index.find(shared).status, .noMatch)
        shared.duration = 6
        shared.digest = video.digest
        XCTAssertEqual(try index.find(shared).evidence, .sameOriginal)
    }

    func testPartialCoverageKeepsUnscannedAlbumMembersVisible() async throws {
        var catalog = SharedCatalog()
        var unknown = Fixture.media("no-preview", at: 30, library: true)
        unknown.analysis = Analysis()
        catalog.add(trip, contents: [unknown, Fixture.media("shared", at: 15, library: true)])
        var inaccessible = Fixture.media("iCloud", library: true)
        inaccessible.analysis = Analysis()
        var other = Fixture.media("local", library: true)
        other.analysis.frames = [Fixture.frame(55)]
        let report = try await SharedCheck().compare(
            catalog, library: [other, inaccessible], prepare: { $0 }, original: { $0 })
        XCTAssertEqual(report.total, 2)
        XCTAssertEqual(report.checked, 1)
        XCTAssertEqual(report.group(nil)[.noMatch].count, 1)
        XCTAssertEqual(report.group(nil)[.unchecked].count, 1)
        XCTAssertEqual(report.group(nil).first, .noMatch)
    }

    func testLargeLibraryWithUnavailableOriginalsAndChangedDates() async throws {
        let librarySize = 15_000
        let localOriginals = librarySize / 20
        let library = (0..<librarySize).map { index -> Media in
            var item = Fixture.media("IMG_\(index)", at: Double(index * 3), library: true)
            item.analysis.frames = [Fixture.frame(index, color: UInt8(index % 251))]
            if index >= localOriginals { item.digest = nil }
            return item
        }
        var catalog = SharedCatalog()
        var shared = [Media]()
        for index in stride(from: 0, to: library.count, by: 15) {
            var item = library[index]
            item.id = "photos:resized-\(index)"
            item.width /= 2
            item.height /= 2
            item.dates = []
            item.digest = nil
            shared.append(item)
        }
        catalog.add(trip, contents: shared)
        let report = try await SharedCheck().compare(
            catalog, library: library, prepare: { $0 },
            original: { _ in
                XCTFail("Different-size previews should not require the originals")
                throw AppIssue("Unexpected read")
            })
        XCTAssertEqual(report.checked, library.count)
        XCTAssertEqual(report.group(nil)[.possible].count, shared.count)
        for row in report.rows { XCTAssertEqual(row.shared.name, row.library?.name) }
    }

    func testExactAssetStillCountsWhenLocalPreviewsAreUnavailable() throws {
        var item = Fixture.media("in both", library: true)
        item.analysis = Analysis()
        item.digest = nil
        let index = try SharedIndex([item], limited: true)
        let match = try index.find(item.inSharedAlbum())
        XCTAssertEqual(index.checked, 0)
        XCTAssertEqual(match.status, .saved)
        XCTAssertEqual(match.evidence, .sameAsset)
    }

    func testMatchingStillsWithDifferentLiveMotionAreNeverConfirmed() throws {
        let library = Fixture.media("one", library: true)
        let shared = Fixture.media("two", traits: [.live], library: true).inSharedAlbum()
        let match = try SharedIndex([library], limited: false).find(shared)
        XCTAssertEqual(match.status, .possible)
        XCTAssertTrue(match.explanation.contains("Only one copy is a Live Photo"))
        XCTAssertTrue(match.shared.traits.contains(.readOnly))
    }

    func testRecheckUsesOnlyValidSignaturesAndFreshMetadata() async throws {
        let memory = SharedPreviewCache()
        var item = Fixture.media("test", library: true)
        item.digest = nil
        item.analysis.feature = Data(repeating: 3, count: 512)
        item.analysis.localEdges = Data(repeating: 44, count: 1024)
        await memory.store(item)
        var updated = item
        updated.dates = [.init(value: Fixture.date.addingTimeInterval(1), source: .library)]
        updated.analysis = Analysis()
        let hit = await memory.lookup(updated)
        XCTAssertEqual(hit?.frames, item.analysis.frames)
        XCTAssertNil(hit?.feature)
        XCTAssertEqual(hit?.localEdges, item.analysis.localEdges)
        updated.stamp = "edited"
        let edited = await memory.lookup(updated)
        XCTAssertNil(edited)
        let otherSource = await memory.lookup(item.inSharedAlbum())
        XCTAssertNil(otherSource)
        updated.analysis.frames = []
        await memory.store(updated)
        let unavailable = await memory.lookup(updated)
        XCTAssertNil(unavailable)
        let separateWindow = await SharedPreviewCache().lookup(item)
        XCTAssertNil(separateWindow)
    }

    func testCancellationStopsTheLibraryPass() async {
        let task = Task {
            try await SharedCheck().compare(
                SharedCatalog(), library: [Fixture.media("preview")],
                prepare: { item in
                    try await Task.sleep(for: .seconds(10))
                    return item
                }, original: { $0 })
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation returned an incomplete report")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
