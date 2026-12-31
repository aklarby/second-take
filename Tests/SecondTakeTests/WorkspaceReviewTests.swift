import Foundation
import XCTest

@testable import SecondTake

final class WorkspaceReviewTests: XCTestCase {
    private var directory: URL!
    private var history: URL { directory.appendingPathComponent("choices.json") }

    override func setUpWithError() throws { directory = try Fixture.directory() }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func library() throws -> Scan {
        var items = [Media]()
        for i in 0..<4 {
            let time = Double(i) * 100
            items += [
                Fixture.media("image \(i)", at: time, hash: "photo\(i)", traits: [.screenshot], library: true),
                Fixture.media("copy \(i)", at: time, hash: "photo\(i)", library: true),
            ]
        }
        return Scan(
            items: Fixture.items(items), results: try Matcher(settings: Settings()).find(items), problems: [],
            reused: 0, visualFallbacks: 0)
    }

    @MainActor private func makeWorkspace(demo: Bool = false) throws -> Workspace {
        let model = Workspace(historyFile: history)
        model.settings = Settings()
        model.accept(try library(), sources: demo ? Sources(demo: true) : Sources(photos: true))
        return model
    }

    @MainActor private func choose(_ group: Match, _ side: Int, in model: Workspace) {
        let items = model.members(group)
        var decision = model.staged[group.id] ?? Decision(group, members: items, settings: model.settings)
        XCTAssertNil(decision.toggle(items[side], members: items, settings: model.settings))
        model.stage(decision)
    }

    @MainActor
    func testChoosingTheDefaultAdvancesAndBackCanReplaceIt() async throws {
        let model = try makeWorkspace()
        let groups = model.visible
        XCTAssertEqual(groups.count, 4)
        model.show(groups[0])
        choose(groups[0], 0, in: model)
        XCTAssertEqual(model.focused, groups[1])
        XCTAssertTrue(model.canGoBack)
        XCTAssertEqual(model.summary.removed, 1)
        XCTAssertEqual(model.items.count, 8)
        model.navigate(-1)
        XCTAssertEqual(model.focused, groups[0])
        choose(groups[0], 1, in: model)
        XCTAssertEqual(model.focused, groups[1])
        XCTAssertEqual(model.plan.entries.count, 1)
        XCTAssertEqual(model.staged[groups[0].id]?.keeper, groups[0].ids[1])
        model.undoChoice()
        XCTAssertEqual(model.focused, groups[0])
        XCTAssertEqual(model.staged[groups[0].id]?.keeper, groups[0].ids[0])
        XCTAssertEqual(try makeWorkspace().plan.entries, model.plan.entries)
    }

    @MainActor
    func testSkipHasNoSideEffectsButKeepBothSurvivesRelaunchAndCanBeRestored() async throws {
        let model = try makeWorkspace()
        let groups = model.visible
        model.show(groups[0])
        model.skip()
        XCTAssertEqual(model.focused, groups[1])
        XCTAssertTrue(model.hidden.isEmpty)
        XCTAssertTrue(model.plan.entries.isEmpty)
        model.dismiss(groups[1])
        XCTAssertEqual(model.focused, groups[2])
        XCTAssertEqual(model.hidden, [groups[1]])
        XCTAssertEqual(model.counts[.duplicates], 3)
        model.navigate(-1)
        XCTAssertEqual(model.focused, groups[1])
        XCTAssertTrue(model.isDismissed(groups[1]))
        let reopened = try makeWorkspace()
        XCTAssertFalse(reopened.visible.contains(groups[1]))
        XCTAssertTrue(reopened.visible.contains(groups[0]))
        reopened.restore(groups[1])
        XCTAssertEqual(try makeWorkspace().visible, groups)
    }

    @MainActor
    func testKeepBothReversesPendingRemovalAndUndoRestoresOnlyThatChoice() async throws {
        let model = try makeWorkspace()
        let groups = model.visible
        choose(groups[0], 1, in: model)
        choose(groups[1], 0, in: model)
        XCTAssertNil(model.focused)
        XCTAssertEqual(model.selected, .collection(.duplicates))
        let prior = model.plan.entries
        model.dismiss(groups[0])
        XCTAssertEqual(model.plan.entries, [prior[1]])
        model.undoChoice()
        XCTAssertEqual(Set(model.plan.entries.map(\.id)), Set(prior.map(\.id)))
        XCTAssertTrue(model.hidden.isEmpty)
        model.unstage(groups[0])
        XCTAssertEqual(model.plan.entries, [prior[1]])
        XCTAssertEqual(model.ready.count, 3)
    }

    @MainActor
    func testGridCleanupDoesNotNavigateAndReviewDoesNotStageAnotherChoice() async throws {
        let model = try makeWorkspace()
        model.section = .collection(.screenshots)
        model.sort = .oldest
        model.search = "image"
        model.filter = .photo
        let groups = model.visible
        model.stageRemoval(groups[1])
        XCTAssertEqual(model.selected, .collection(.screenshots))
        XCTAssertNil(model.focused)
        XCTAssertTrue(
            model.isBlocked(try XCTUnwrap(model.scan?.results[.duplicates].first { $0.ids.contains(groups[1].ids[0]) }))
        )
        model.show(groups[2])
        model.openReview()
        XCTAssertEqual(model.visible, [groups[1]])
        model.resumeBrowsing()
        XCTAssertEqual(model.search, "image")
        XCTAssertEqual(model.sort, .oldest)
        XCTAssertEqual(model.filter, .photo)
        XCTAssertEqual(model.anchor, groups[2].id)
        XCTAssertEqual(model.visible, groups)
    }

    @MainActor
    func testApplyingFromReviewReturnsToFilteredCleanupWithoutAnotherScan() async throws {
        let model = try makeWorkspace(demo: true)
        model.section = .collection(.screenshots)
        model.sort = .oldest
        model.filter = .photo
        model.search = "image"
        let groups = model.visible
        model.stageRemoval(groups[1])
        model.openReview()
        model.apply()
        XCTAssertTrue(model.inPlace)
        XCTAssertTrue(model.isApplying)
        model.unstage(groups[1])
        XCTAssertEqual(model.plan.entries.count, 1)
        for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.report)
        XCTAssertNil(model.modal)
        XCTAssertEqual(model.items.count, 7)
        XCTAssertEqual(model.counts[.duplicates], 3)
        XCTAssertEqual(model.visible, [groups[0], groups[2], groups[3]])
        XCTAssertEqual(model.anchor, groups[2].id)
        XCTAssertEqual(model.selected, .collection(.screenshots))
        XCTAssertEqual(model.filter, .photo)
        XCTAssertEqual(model.search, "image")
        XCTAssertEqual(model.sort, .oldest)
        model.stageRemoval(groups[2])
        XCTAssertEqual(model.summary.removed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.path))
    }

    @MainActor
    func testPartialApplyRetainsUntouchedChoicesAndOriginals() async throws {
        let model = try makeWorkspace()
        model.section = .collection(.screenshots)
        let groups = model.visible
        model.stageRemoval(groups[0])
        model.stageRemoval(groups[2])
        model.openReview()
        let report = ChangeReport(removedIDs: Set(groups[0].ids), failure: "Couldn’t move another file.")
        let revised = try XCTUnwrap(model.scan).applying(report, settings: model.settings)
        model.finishApply(report, revised: revised)
        XCTAssertNil(model.items[groups[0].ids[0]])
        XCTAssertNotNil(model.items[groups[2].ids[0]])
        XCTAssertEqual(model.selected, .review)
        XCTAssertEqual(model.visible, [groups[2]])
        XCTAssertEqual(model.modal, .report)
        XCTAssertEqual(model.summary.removed, 1)
        let saved = try History.load(from: history).review(for: Sources(photos: true))
        XCTAssertEqual(saved.entries, model.plan.entries)
    }

    @MainActor
    func testApplyingACorrectedLibraryDateSuppressesOnlyTheConfirmedRevision() async throws {
        var photo = Fixture.media("hike", library: true)
        photo.dates.append(.init(value: Fixture.date.addingTimeInterval(900_000), source: .camera))
        let model = Workspace(historyFile: history)
        func scan(_ image: Media) throws -> Scan {
            Scan(
                items: Fixture.items([image]), results: try Matcher(settings: Settings()).find([image]),
                problems: [], reused: 0, visualFallbacks: 0)
        }
        model.accept(try scan(photo), sources: Sources(photos: true))
        let group = try XCTUnwrap(model.visible.first)
        var choice = Decision(group, members: [photo], settings: Settings())
        choice.selectDate(.init(value: Fixture.date.addingTimeInterval(-500_000), source: .manual))
        model.stage(choice)
        model.openReview()
        photo.dates[0].value = try XCTUnwrap(choice.selectedDate?.value)
        photo.stamp = "new date"
        let receipt = ChangeReport(updatedItems: [photo.id: photo])
        model.finishApply(receipt, revised: try XCTUnwrap(model.scan).applying(receipt, settings: Settings()))
        XCTAssertTrue(model.visible.isEmpty)
        XCTAssertEqual(model.hidden.count, 1)
        let restored = Workspace(historyFile: history)
        restored.accept(try scan(photo), sources: Sources(photos: true))
        XCTAssertEqual(restored.counts[.dates], 0)
        photo.stamp = "external edit"
        restored.accept(try scan(photo), sources: Sources(photos: true))
        XCTAssertEqual(restored.counts[.dates], 1)
    }

    @MainActor
    func testRefreshKeepsBrowsingAndAcceptsUnchangedChoicesMadeDuringTheScan() async throws {
        let model = try makeWorkspace()
        model.filter = .photo
        model.search = "copy"
        let rows = model.visible
        model.inPlace = true
        model.progress = ProgressNote(label: "Checking saved scans")
        model.show(rows[0])
        choose(rows[0], 1, in: model)
        model.accept(try library(), sources: Sources(photos: true), refreshing: true)
        XCTAssertEqual(model.focused, rows[1])
        XCTAssertEqual(model.filter, .photo)
        XCTAssertEqual(model.search, "copy")
        XCTAssertEqual(model.staged[rows[0].id]?.keeper, rows[0].ids[1])
    }

    @MainActor
    func testBackReturnsToThePreviousChoiceAcrossAlreadyReviewedGroups() async throws {
        let model = try makeWorkspace()
        let groups = model.visible
        choose(groups[1], 0, in: model)
        model.show(groups[0])
        choose(groups[0], 1, in: model)
        XCTAssertEqual(model.focused, groups[2])
        model.navigate(-1)
        XCTAssertEqual(model.focused, groups[0])
        XCTAssertEqual(model.summary.removed, 2)
    }

    @MainActor
    func testKeepBothFollowsTheSameOriginalsAcrossMetadataChangesOnly() async throws {
        let model = try makeWorkspace()
        let original = try XCTUnwrap(model.visible.first)
        model.dismiss(original)
        var copies = model.members(original)
        copies[0].traits.insert(.favorite)
        copies[0].stamp = "updated"
        copies[0].dates[0].value = .now
        let afterEdit = Match(.duplicates, copies.reversed(), "")
        XCTAssertNotEqual(original.id, afterEdit.id)
        XCTAssertTrue(try makeWorkspace().isDismissed(afterEdit))
        copies[0].digest = "new contents"
        XCTAssertFalse(model.isDismissed(Match(.duplicates, copies, "")))
        model.restore(afterEdit)
        XCTAssertFalse(try makeWorkspace().isDismissed(original))
    }

    @MainActor
    func testOldDismissalsStillRestoreAndNeverOpenAutomatically() async throws {
        let model = try makeWorkspace()
        let group = try XCTUnwrap(model.visible.first)
        var stored = History()
        stored.dismissed.insert(group.id)
        try stored.save(to: history)
        let onePair = Scan(
            items: Fixture.items(model.members(group)), results: Results(groups: [.duplicates: [group]]),
            problems: [], reused: 0, visualFallbacks: 0)
        let reopened = Workspace(historyFile: history)
        reopened.accept(onePair, sources: Sources(photos: true))
        XCTAssertTrue(reopened.visible.isEmpty)
        XCTAssertEqual(reopened.hidden, [group])
        reopened.restoreAll()
        XCTAssertEqual(reopened.visible, [group])
    }
}
