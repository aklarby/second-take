import Foundation
import XCTest

@testable import SecondTake

final class InteractionTests: XCTestCase {
    func testSwitchingPhotosAndDatesAreSeparateActions() {
        let a = Fixture.media("camera", at: 0)
        let b = Fixture.media("message", at: 300)
        let pair = [a, b]
        var draft = Fixture.decision(pair, .versions)
        XCTAssertEqual(draft.retained, [a.id])
        XCTAssertNil(draft.toggle(b, members: pair, settings: Settings()))
        XCTAssertEqual(draft.retained, [b.id])
        XCTAssertEqual(draft.selectedDate, a.dates.first)
        draft.selectDate(b.dates.first)
        XCTAssertNil(draft.toggle(a, members: pair, settings: Settings()))
        XCTAssertEqual(draft.retained, [a.id])
        XCTAssertEqual(draft.selectedDate, b.dates.first)
        XCTAssertNil(draft.toggle(a, members: pair, settings: Settings()))
        XCTAssertEqual(draft.retained, [a.id])
    }

    func testMultiSelectAllowsSeveralKeepersAndAlwaysRetainsOne() {
        let a = Fixture.media("one")
        let b = Fixture.media("two")
        let c = Fixture.media("three")
        let group = [a, b, c]
        var draft = Fixture.decision(group, .versions)
        XCTAssertNil(draft.toggle(c, members: group, settings: Settings()))
        XCTAssertEqual(draft.retained, [a.id, c.id])
        XCTAssertNil(draft.toggle(a, members: group, settings: Settings()))
        XCTAssertEqual(draft.keeper, c.id)
        XCTAssertEqual(draft.retained, [c.id])
        XCTAssertNotNil(draft.toggle(c, members: group, settings: Settings()))
        XCTAssertEqual(draft.retained, [c.id])
        XCTAssertNil(draft.problem(group))
    }

    func testProtectedPairCannotFlipTheOnlyPossibleKeeper() {
        let a = Fixture.media("one")
        let b = Fixture.media("two", traits: [.companion])
        let pair = [a, b]
        var draft = Fixture.decision(pair, .versions)
        XCTAssertEqual(draft.keeper, b.id)
        XCTAssertNotNil(draft.toggle(a, members: pair, settings: Settings()))
        XCTAssertEqual(draft.keeper, b.id)
        let c = Fixture.media("three", traits: [.readOnly])
        XCTAssertNotNil(Decision.protection([b, c], kind: .versions))
    }

    func testReviewOfExplicitRemovalsIsAllOrNothing() throws {
        let a = Fixture.media("a")
        let b = Fixture.media("b", library: true)
        let c = Fixture.media("c", traits: [.readOnly])
        let input = Fixture.items([a, b, c])
        let choices = [a, b, c].map { Match(.screenshots, [$0], "Capture") }
        var plan = ReviewPlan()
        XCTAssertThrowsError(try plan.addRemovals(choices, items: input))
        XCTAssertTrue(plan.entries.isEmpty)
        try plan.addRemovals(Array(choices.prefix(2)), items: input)
        XCTAssertThrowsError(try plan.addRemovals([choices[0]], items: input))
        XCTAssertEqual(plan.removals, [a.id, b.id])
        let summary = ReviewSummary(plan, items: input)
        XCTAssertEqual(summary.removed, 2)
        XCTAssertTrue(summary.confirmation.contains("1 file to the Finder Trash"))
        XCTAssertTrue(summary.confirmation.contains("1 item to Recently Deleted"))
        XCTAssertFalse(summary.confirmation.contains("new XMP"))
        XCTAssertFalse(summary.confirmation.contains("Update details"))
    }

    func testDateReviewDoesNotImplyRemoval() {
        let item = Fixture.media("photo", library: true)
        var decision = Fixture.decision([item], .dates)
        decision.selectDate(.init(value: Fixture.date.addingTimeInterval(7200), source: .manual))
        let plan = ReviewPlan(entries: [decision])
        let summary = ReviewSummary(plan, items: Fixture.items([item]))
        XCTAssertEqual(summary.removed, 0)
        XCTAssertTrue(summary.confirmation.contains("Update details for 1 item"))
        XCTAssertFalse(summary.confirmation.contains("Trash"))
        XCTAssertFalse(summary.confirmation.contains("Recently Deleted"))
    }

    func testConflictingEmbeddedTimeStopsBatchReview() {
        var a = Fixture.media("a", hash: "same", library: true)
        let b = Fixture.media("b", hash: "same", library: true)
        a.dates.append(.init(value: Fixture.date.addingTimeInterval(-50_000), source: .camera))
        let pair = [a, b]
        let choice = Fixture.decision(pair)
        XCTAssertFalse(choice.readyForBatch(pair))
        XCTAssertEqual(choice.selectedDate?.source, .camera)
    }

    func testReviewWarnsAboutChoosingLowerResolution() {
        let a = Fixture.media("original")
        var b = Fixture.media("chat")
        b.width /= 2
        b.height /= 2
        let pair = [a, b]
        var draft = Fixture.decision(pair, .versions)
        XCTAssertTrue(draft.warnings(pair).isEmpty)
        XCTAssertNil(draft.toggle(b, members: pair, settings: Settings()))
        XCTAssertTrue(draft.warnings(pair).contains { $0.contains("higher-resolution") })
    }
}
