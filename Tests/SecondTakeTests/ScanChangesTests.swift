import Foundation
import XCTest

@testable import SecondTake

final class ScanChangesTests: XCTestCase {
    private let settings = Settings()

    private func snapshot(_ items: [Media]) throws -> Scan {
        Scan(
            items: Fixture.items(items), results: try Matcher(settings: settings).find(items),
            problems: [], reused: 0, visualFallbacks: 0, needsCloud: ["offline"])
    }

    func testAnIndividualMoveUpdatesEveryAffectedCategoryOnly() throws {
        let a = Fixture.media("a", hash: "same", traits: [.screenshot])
        let b = Fixture.media("b", hash: "same", traits: [.screenshot])
        let c = Fixture.media("c", hash: "same")
        let other = Fixture.movie("unrelated", 0..<8)
        let original = try snapshot([a, b, c, other])
        let after = original.applying(ChangeReport(removedIDs: [a.id]), settings: settings)
        XCTAssertEqual(Set(after.results[.duplicates].first?.ids ?? []), [b.id, c.id])
        XCTAssertEqual(after.results[.screenshots].map(\.ids), [[b.id]])
        XCTAssertEqual(after.needsCloud, original.needsCloud)
        XCTAssertEqual(after.items[other.id]?.revision, other.revision)
        XCTAssertNotNil(original.items[a.id])
        let final = after.applying(ChangeReport(removedIDs: [c.id]), settings: settings)
        XCTAssertTrue(final.results[.duplicates].isEmpty)
        XCTAssertNotNil(final.items[b.id])
        XCTAssertEqual(final.results[.screenshots], after.results[.screenshots])
    }

    func testRemovingTheOnlyDifferentVersionDoesNotLeaveTwoIdenticalVersions() throws {
        let a = Fixture.media("a", hash: "same")
        let b = Fixture.media("b", hash: "same")
        let c = Fixture.media("version", hash: "other")
        let original = try snapshot([a, b, c])
        XCTAssertEqual(original.results[.versions].first?.ids.count, 3)
        let after = original.applying(ChangeReport(removedIDs: [c.id]), settings: settings)
        XCTAssertTrue(after.results[.versions].isEmpty)
        XCTAssertEqual(after.results[.duplicates], original.results[.duplicates])
    }

    func testIdenticalSurvivorCanRepresentSimilarShotsAndChangedDatesCanSplitThem() throws {
        let a = Fixture.media("a", hash: "same")
        let b = Fixture.media("b", hash: "same")
        var c = Fixture.media("c", at: 1)
        c.analysis.frames[0].edges ^= (1 << 28) - 1
        let original = try snapshot([a, b, c])
        XCTAssertTrue(try XCTUnwrap(original.results[.similar].first).ids.contains(a.id))
        let after = original.applying(ChangeReport(removedIDs: [a.id]), settings: settings)
        XCTAssertEqual(Set(after.results[.similar].first?.ids ?? []), [b.id, c.id])
        c.dates[0].value.addTimeInterval(500)
        let final = after.applying(ChangeReport(updatedItems: [c.id: c]), settings: settings)
        XCTAssertTrue(final.results[.similar].isEmpty)
    }

    func testVideoOffsetsFollowTheSurvivingFullRecording() throws {
        let first = Fixture.movie("first", 0..<8)
        var second = Fixture.movie("second", 0..<8)
        second.digest = first.digest
        let clip = Fixture.movie("clip", 2..<6)
        let original = try snapshot([first, second, clip])
        let initial = try XCTUnwrap(original.results[.excerpts].first)
        let after = original.applying(ChangeReport(removedIDs: [first.id]), settings: settings)
        let next = try XCTUnwrap(after.results[.excerpts].first)
        XCTAssertEqual(next.ids, [second.id, clip.id])
        XCTAssertNotNil(initial.offsets[first.id])
        XCTAssertEqual(next.offsets[second.id], initial.offsets[first.id])
        XCTAssertNil(next.offsets[first.id])
    }

    func testNoWritePreservesTheEntireReviewInventory() throws {
        let first = Fixture.media("first", hash: "same")
        let second = Fixture.media("second", hash: "same")
        let original = try snapshot([first, second])
        let after = original.applying(ChangeReport(failure: "Verification failed."), settings: settings)
        XCTAssertEqual(after.results.groups, original.results.groups)
        XCTAssertEqual(after.items.count, 2)
    }
}
