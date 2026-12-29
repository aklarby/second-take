import Foundation
import XCTest

@testable import SecondTake

final class DecisionTests: XCTestCase {
    func testResolutionAndTimeAreIndependent() throws {
        var smaller = Fixture.media("memory", library: true)
        smaller.width = 600
        smaller.height = 450
        let large = Fixture.media("camera", at: 2_000_000, library: true)
        let items = [large, smaller]
        let choice = Fixture.decision(items, .versions)
        XCTAssertEqual(choice.keeper, large.id)
        XCTAssertEqual(choice.remove, [smaller.id])
        XCTAssertEqual(choice.changes(items)?.date?.value, smaller.date)
        XCTAssertNil(choice.problem(items))
        XCTAssertFalse(choice.readyForBatch(items))
    }

    func testDatePoliciesAndManualOverrideSurviveChangingThePhoto() throws {
        let a = Fixture.media("first")
        let b = Fixture.media("later", at: 300)
        let items = [a, b]
        var settings = Settings()
        settings.dateRule = .latest
        var decision = Fixture.decision(items, .versions, settings: settings)
        XCTAssertEqual(decision.changes(items)?.date?.value, b.date)
        settings.dateRule = .original
        decision.resetMetadata(items, settings: settings)
        XCTAssertNil(decision.changes(items))
        settings.dateRule = .ask
        decision.resetMetadata(items, settings: settings)
        XCTAssertTrue(decision.needsDate)
        XCTAssertNotNil(decision.problem(items))
        let manual = DateEvidence(value: Fixture.date.addingTimeInterval(150), source: .manual)
        decision.selectDate(manual)
        decision.chooseKeeper(b.id, members: items, settings: settings)
        XCTAssertEqual(decision.keeper, b.id)
        XCTAssertEqual(decision.remove, [a.id])
        XCTAssertEqual(decision.changes(items)?.date, manual)
        XCTAssertNil(decision.problem(items))
        let data = try JSONEncoder().encode(ReviewPlan(entries: [decision]))
        let loaded = try JSONDecoder().decode(ReviewPlan.self, from: data)
        XCTAssertEqual(loaded.entries.first, decision)
        XCTAssertNoThrow(try loaded.validate(Fixture.items(items)))
    }

    func testAutomaticDatesIgnoreReceiptDatesAndImplausibleDates() {
        let a = Fixture.media("photo")
        var b = Fixture.media("chat")
        b.dates = [
            .init(value: Fixture.date.addingTimeInterval(-1_000), source: .message),
            .init(value: .init(timeIntervalSince1970: 0), source: .memory),
            .init(value: Fixture.date.addingTimeInterval(-20_000), source: .filesystem),
            .init(value: Fixture.date.addingTimeInterval(-30_000), source: .filename),
        ]
        let decision = Fixture.decision([a, b], .versions)
        XCTAssertEqual(decision.selectedDate, a.dates[0])
        XCTAssertNil(decision.changes([a, b]))
    }

    func testAskPolicyIncludesFileDatesWhenNoOtherDateIsAvailable() {
        var a = Fixture.media("first")
        var b = Fixture.media("later", at: 900)
        a.dates[0].source = .filesystem
        b.dates[0].source = .filesystem
        var settings = Settings()
        settings.dateRule = .ask
        XCTAssertTrue(Fixture.decision([a, b], .versions, settings: settings).needsDate)
        a.dates.insert(.init(value: Fixture.date, source: .camera), at: 0)
        b.dates.insert(.init(value: Fixture.date, source: .camera), at: 0)
        XCTAssertFalse(Fixture.decision([a, b], .versions, settings: settings).needsDate)
    }

    func testMissingLibraryDateCanBeFilledFromExport() {
        var photo = Fixture.media("snap", library: true)
        photo.dates = [.init(value: Fixture.date, source: .memory)]
        var choice = Fixture.decision([photo], .dates)
        choice.selectDate(photo.dates[0])
        XCTAssertEqual(choice.changes([photo])?.date?.value, Fixture.date)
        XCTAssertNotNil(photo.dateIssue)
    }

    func testPreservesFavoriteLocationAndOnlyNewEditableAlbumsAndKeywords() throws {
        var a = Fixture.media("a", hash: "same", library: true)
        var b = Fixture.media("b", hash: "same", traits: [.favorite], library: true)
        let old = Album(id: "1", name: "A", editable: true)
        let new = Album(id: "2", name: "B", editable: true)
        a.albums = [old]
        a.keywords = ["Islands"]
        b.albums = [new, old, Album(id: "3", name: "Shared", editable: false)]
        b.caption = "Ocean"
        b.keywords = ["Beach", "Islands"]
        b.place = Place(latitude: 13, longitude: 60)
        let items = [a, b]
        let choice = Fixture.decision(items)
        let meta = try XCTUnwrap(choice.changes(items))
        XCTAssertEqual(meta.favorite, true)
        XCTAssertEqual(meta.location, b.place)
        XCTAssertEqual(meta.caption, b.caption)
        XCTAssertEqual(meta.keywords, ["Beach"])
        XCTAssertEqual(meta.albums, [new])
        XCTAssertFalse(choice.readyForBatch(items))
        XCTAssertFalse(choice.warnings(items).isEmpty)
        XCTAssertNil(choice.problem(items))
    }

    func testNoMetadataTransferAcrossSimilarShots() {
        let a = Fixture.media("a", library: true)
        let b = Fixture.media("b", at: -20, traits: [.favorite], library: true)
        for kind in [CollectionKind.similar, .bursts, .excerpts] {
            var choice = Fixture.decision([a, b], kind)
            XCTAssertTrue(choice.remove.isEmpty)
            XCTAssertNotNil(choice.problem([a, b]))
            choice.remove = [b.id]
            XCTAssertNil(choice.changes([a, b]))
            XCTAssertFalse(choice.readyForBatch([a, b]))
            XCTAssertTrue(choice.warnings([a, b]).contains { $0.contains("favorite") })
            choice.remove = [a.id, b.id]
            XCTAssertNotNil(choice.problem([a, b]))
        }
    }

    func testOnlyPlainVerifiedCopiesAreEligibleForBatchReview() {
        let a = Fixture.media("a", hash: "same", library: true)
        let b = Fixture.media("b", hash: "same", library: true)
        XCTAssertTrue(Fixture.decision([a, b]).readyForBatch([a, b]))
        for trait in [
            Trait.live, .companion, .readOnly, .incomplete, .animated, .raw, .favorite, .edited,
            .burst, .limitedMetadata, .spatial, .cinematic, .ambiguousDate,
        ] {
            var restricted = b
            restricted.traits.insert(trait)
            XCTAssertFalse(Fixture.decision([a, restricted]).readyForBatch([a, restricted]), trait.rawValue)
        }
        let folder = Fixture.media("file", hash: "same")
        XCTAssertFalse(Fixture.decision([a, folder]).readyForBatch([a, folder]))
        let different = Fixture.media("other", library: true)
        XCTAssertNotNil(Fixture.decision([a, different]).problem([a, different]))
    }

    func testProtectedKeeperDoesNotAuthorizeRemovingTheLastVerifiedOriginal() {
        let a = Fixture.media("verified")
        let b = Fixture.media("partial", traits: [.incomplete])
        let choice = Fixture.decision([a, b], .versions)
        XCTAssertNotNil(choice.problem([a, b]))
        let companion = Fixture.media("companion", traits: [.companion])
        var result = Fixture.decision([a, companion], .versions)
        result.remove = [companion.id]
        result.keeper = a.id
        XCTAssertNotNil(result.problem([a, companion]))
    }

    func testStaleDecisionsAndOverlappingGroupsFailBeforeAnyWrites() throws {
        let a = Fixture.media("a", hash: "same", library: true)
        let b = Fixture.media("b", hash: "same", library: true)
        let c = Fixture.media("c", library: true)
        let first = Fixture.decision([a, b])
        let second = Fixture.decision([b, c], .versions)
        var items = Fixture.items([a, b, c])
        var plan = ReviewPlan()
        try plan.stage(first, items: items)
        try plan.stage(first, items: items)
        XCTAssertEqual(plan.entries.count, 1)
        XCTAssertThrowsError(try plan.stage(second, items: items))
        XCTAssertThrowsError(try ReviewPlan(entries: [first, second]).validate(items))
        XCTAssertEqual(plan.estimatedBytes(items), b.bytes)
        items[b.id]?.traits.insert(.favorite)
        XCTAssertThrowsError(try plan.validate(items))
        items[b.id] = b
        items[a.id]?.albums = [.init(id: "event", name: "Event", editable: true)]
        XCTAssertThrowsError(try plan.validate(items))
        items[a.id] = a
        items[b.id]?.dates.append(.init(value: Fixture.date.addingTimeInterval(-200), source: .memory))
        XCTAssertThrowsError(try plan.validate(items))
        items.removeValue(forKey: b.id)
        XCTAssertThrowsError(try plan.validate(items))
    }

    func testSingleItemRemovalOnlyInCleanupCollections() {
        let item = Fixture.media("screen")
        for kind in CollectionKind.allCases {
            var choice = Fixture.decision([item], kind)
            choice.remove = [item.id]
            let allowed = CollectionKind.cleanup.contains(kind) && kind != .dates
            XCTAssertEqual(choice.problem([item]) == nil, allowed, kind.rawValue)
        }
    }
}
