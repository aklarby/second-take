import Foundation
import XCTest

@testable import SecondTake

final class MatchingTests: XCTestCase {
    private let matcher = Matcher(settings: Settings())

    func testMatchingSizeAndNameAreInsufficient() throws {
        let a = Fixture.media("same.jpg", library: true)
        var b = Fixture.media("same.jpg", library: false)
        b.digest = fingerprint("something else")
        XCTAssertEqual(a.bytes, b.bytes)
        let result = try matcher.find([a, b])
        XCTAssertTrue(result[.duplicates].isEmpty)
        XCTAssertEqual(result[.versions].count, 1)
    }

    func testExactMatchesAcrossSourcesAndYears() throws {
        let a = Fixture.media("a", hash: "original", library: true)
        let b = Fixture.media("b", at: 5 * 365 * 86400, hash: "original")
        var missing = Fixture.media("c")
        missing.digest = nil
        let partial = Fixture.media("d", hash: "original", traits: [.incomplete])
        var video = Fixture.movie("movie", 0..<8)
        video.digest = "original"
        let results = try matcher.find([missing, a, partial, b, video])
        XCTAssertEqual(results[.duplicates].count, 1)
        XCTAssertEqual(results[.duplicates].first?.ids, [a.id, b.id])
        XCTAssertFalse(results[.duplicates].contains { $0.ids.contains(missing.id) })
    }

    func testOlderChatCopyWithDifferentResolutionAndMetadata() throws {
        let a = Fixture.media("large", at: 300_000)
        var b = Fixture.media("small")
        b.width = 600
        b.height = 450
        b.analysis.frames[0].edges ^= 7
        b.analysis.frames[0].rgb = Data(repeating: 126, count: 192)
        let result = try matcher.find([b, a])
        XCTAssertEqual(result[.versions].first?.ids, [a.id, b.id])
        XCTAssertTrue(result[.duplicates].isEmpty)
        XCTAssertTrue(result[.similar].isEmpty)
    }

    func testSimilarHasTimeScopeAndAdjustableSensitivity() throws {
        let a = Fixture.media("a")
        var b = Fixture.media("b", at: 20)
        b.analysis.frames[0].edges ^= (1 << 28) - 1
        XCTAssertEqual(matcher.classify(a, b), .similar)
        var settings = Settings()
        settings.sensitivity = .close
        XCTAssertNil(Matcher(settings: settings).classify(a, b))
        b.dates[0].value.addTimeInterval(120)
        XCTAssertNil(matcher.classify(a, b))
        settings.scope = .all
        settings.sensitivity = .standard
        XCTAssertEqual(Matcher(settings: settings).classify(a, b), .similar)
    }

    func testSimilarityDoesNotBridgeLongChains() throws {
        let a = Fixture.media("a")
        var b = Fixture.media("b", at: 5)
        var c = Fixture.media("c", at: 10)
        b.analysis.frames[0].edges ^= (1 << 24) - 1
        c.analysis.frames[0].edges ^= (1 << 48) - 1
        XCTAssertEqual(matcher.classify(a, b), .similar)
        XCTAssertEqual(matcher.classify(b, c), .similar)
        XCTAssertNil(matcher.classify(a, c))
        let result = try matcher.find([c, b, a])
        XCTAssertEqual(result[.similar].map(\.ids), [[a.id, b.id]])
    }

    func testLocalChangesAndDifferentFaceCountsBelongWithSimilarShots() {
        var a = Fixture.media("a")
        var b = Fixture.media("b", at: 1)
        a.analysis.localEdges = Data(repeating: 128, count: 1024)
        b.analysis.localEdges = a.analysis.localEdges
        XCTAssertEqual(matcher.classify(a, b), .versions)
        b.analysis.faceCount = 1
        XCTAssertEqual(matcher.classify(a, b), .similar)
        b.analysis.faceCount = 0
        for row in 8..<12 {
            for x in 16..<20 { b.analysis.localEdges?[row * 32 + x] = 208 }
        }
        XCTAssertEqual(matcher.classify(a, b), .similar)
    }

    func testSameStaticCardIsNotEnoughForAWholeMovieMatch() {
        var a = Fixture.movie("a", 0..<8)
        var b = Fixture.movie("b", 0..<8)
        a.analysis.frames = Array(repeating: Fixture.frame(1), count: 8)
        b.analysis.frames = a.analysis.frames
        XCTAssertNil(Movie.alignment(a, b))
    }

    func testEmptyAndFlatFramesCannotSuggestVersions() throws {
        var a = Fixture.media("a")
        var b = Fixture.media("b")
        a.analysis.frames[0].contrast = 0.001
        b.analysis.frames[0].contrast = 0
        XCTAssertNil(matcher.classify(a, b))
        b.analysis.frames = []
        XCTAssertNil(matcher.classify(a, b))
        XCTAssertTrue(try matcher.find([]).groups.isEmpty)
    }

    func testGroupIDIndependentOfOrderButSensitiveToContent() {
        let a = Fixture.media("a")
        var b = Fixture.media("b")
        let first = Match(.versions, [a, b], "first")
        XCTAssertEqual(first.id, Match(.versions, [b, a], "other").id)
        XCTAssertNotEqual(first.id, Match(.similar, [a, b], "other").id)
        b.digest = "new"
        XCTAssertNotEqual(first.id, Match(.versions, [a, b], "first").id)
    }

    func testBurstStaysSeparateFromLookalikeSuggestions() throws {
        var a = Fixture.media("a")
        var b = Fixture.media("b")
        a.burstID = "sequence"
        b.burstID = "sequence"
        let result = try matcher.find([a, b])
        XCTAssertEqual(result[.bursts].count, 1)
        XCTAssertTrue(result[.similar].isEmpty)
        XCTAssertTrue(result[.versions].isEmpty)
    }

    func testReviewCollectionsAreIndependent() throws {
        var dark = Fixture.media("dark")
        dark.analysis.frames[0].brightness = 0.01
        dark.analysis.frames[0].contrast = 0.01
        var blurry = Fixture.media("blur")
        blurry.analysis.frames[0].detail = 0.002
        var screen = Fixture.media("screen", traits: [.screenshot])
        screen.dates = []
        screen.analysis.frames[0].detail = 0
        var movie = Fixture.movie("recording", 0..<5)
        movie.traits.insert(.recording)
        movie.bytes = 250_000_000
        let result = try matcher.find([screen, movie, blurry, dark])
        XCTAssertEqual(result[.dark].map(\.ids), [[dark.id]])
        XCTAssertEqual(result[.blurry].map(\.ids), [[blurry.id]])
        XCTAssertEqual(result[.dates].map(\.ids), [[screen.id]])
        XCTAssertEqual(result[.screenshots].map(\.ids), [[screen.id]])
        XCTAssertEqual(result[.recordings].map(\.ids), [[movie.id]])
        XCTAssertEqual(result[.large].map(\.ids), [[movie.id]])
    }

    func testVideoOffsetsRequireOrderedChangingFrames() throws {
        let whole = Fixture.movie("whole", 0..<10)
        let short = Fixture.movie("short", 2..<7)
        let result = try matcher.find([short, whole])
        let match = try XCTUnwrap(result[.excerpts].first)
        XCTAssertEqual(match.offsets[whole.id], 2, "Playback should start on the same frame")
        var reversed = short
        reversed.analysis.frames = short.analysis.frames.reversed().enumerated().map { index, frame in
            var f = frame
            f.time = Double(index) + 0.5
            return f
        }
        XCTAssertNil(Movie.alignment(reversed, whole))
        var still = short
        still.analysis.frames = Array(repeating: Fixture.frame(2), count: 5)
        XCTAssertNil(Movie.alignment(still, whole))
    }

    func testNearIdenticalVideosStayOutOfExactMatches() throws {
        let a = Fixture.movie("a", 0..<10)
        var b = Fixture.movie("b", 0..<10)
        b.traits = [.audio]
        let result = try matcher.find([a, b])
        XCTAssertEqual(result[.versions].first?.ids, [b.id, a.id])
        XCTAssertTrue(result[.duplicates].isEmpty)
        b.analysis.frames.replaceSubrange(4..<10, with: (30..<36).map { Fixture.frame($0) })
        XCTAssertNil(Movie.alignment(a, b))
    }
}
