import Foundation
import XCTest

@testable import SecondTake

final class HistoryTests: XCTestCase {
    func testReviewStateBelongsToTheSameSourcesRegardlessOfSelectionOrder() throws {
        let folder = try Fixture.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Review.json")
        let a = folder.appendingPathComponent("a")
        let b = folder.appendingPathComponent("b")
        let folders = Sources(folders: [a, b])
        let library = Sources(photos: true)
        let folderDecision = Fixture.decision([Fixture.media("original"), Fixture.media("message")], .versions)
        let photosDecision = Fixture.decision(
            [
                Fixture.media("first", library: true),
                Fixture.media("second", library: true),
            ], .versions)
        var history = try History.load(from: file)
        history.savePlan(ReviewPlan(entries: [folderDecision]), for: folders)
        history.savePlan(ReviewPlan(entries: [photosDecision]), for: library)
        history.savePlan(ReviewPlan(entries: [folderDecision]), for: Sources(demo: true))
        history.dismissed.insert("dismissed")
        try history.save(to: file)
        var restored = try History.load(from: file)
        XCTAssertEqual(restored.last, library)
        XCTAssertEqual(restored.dismissed, ["dismissed"])
        XCTAssertEqual(restored.review(for: Sources(folders: [b, a])).entries, [folderDecision])
        XCTAssertEqual(restored.review(for: library).entries, [photosDecision])
        XCTAssertTrue(restored.review(for: Sources(photos: true, folders: [a, b])).entries.isEmpty)
        XCTAssertTrue(restored.review(for: Sources(demo: true)).entries.isEmpty)
        restored.savePlan(ReviewPlan(), for: library)
        try restored.save(to: file)
        let after = try History.load(from: file)
        XCTAssertTrue(after.review(for: library).entries.isEmpty)
        XCTAssertEqual(after.review(for: folders).entries, [folderDecision])
        try History().save(to: file)
        XCTAssertTrue(try History.load(from: file).review(for: folders).entries.isEmpty)
    }

    func testDateMenuHidesLessPreciseEvidenceForTheSameMoment() {
        var a = Fixture.media("original")
        a.dates.append(.init(value: Fixture.date, source: .filesystem))
        a.dates.append(.init(value: Fixture.date.addingTimeInterval(1), source: .filename))
        let b = Fixture.media("copy")
        let draft = Fixture.decision([a, b], .versions)
        XCTAssertEqual(draft.dateChoices([a, b]), [a.dates[0]])
    }
}
