import Foundation
import XCTest

@testable import SecondTake

final class FileChangesTests: XCTestCase {
    private var root: URL!
    private var safeTrash: URL!
    private var first: Media!
    private var second: Media!

    override func setUpWithError() throws {
        root = try Fixture.directory()
        safeTrash = root.appendingPathComponent(".quarantine", isDirectory: true)
        try LocalStorage.create(safeTrash)
        let original = root.appendingPathComponent("Original.jpg")
        let copy = root.appendingPathComponent("Copy.jpg")
        let canvas = try XCTUnwrap(SampleLibrary.context(40, 32))
        canvas.setFillColor(CGColor(gray: 0.45, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 40, height: 32))
        try SampleLibrary.jpeg(try XCTUnwrap(canvas.makeImage()), to: original, date: "2025:01:01 01:02:03")
        try FileManager.default.copyItem(at: original, to: copy)
        first = try snapshot(original)
        second = try snapshot(copy)
    }

    private func snapshot(_ url: URL) throws -> Media {
        var item = try Folder.snapshot(url)
        item.digest = try Folder.digest(url)
        return item
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }

    private func action(withDate: Bool = false, sources: Sources? = nil) -> ApplyChanges {
        let originals: [Media] = [first, second]
        var decision = Fixture.decision(originals)
        if withDate {
            decision.selectDate(.init(value: Fixture.date, source: .manual))
            decision.location = Place(latitude: 33.205, longitude: -76.75)
        }
        let destination = safeTrash!
        return ApplyChanges(
            sources: sources ?? Sources(folders: [root]), items: Fixture.items(originals),
            plan: ReviewPlan(entries: [decision]),
            trash: { url in
                try FileManager.default.moveItem(at: url, to: destination.appendingPathComponent(url.lastPathComponent))
            })
    }

    func testSidecarRoundTripWithoutModifyingOriginal() async throws {
        let report = await action(withDate: true).run()
        XCTAssertNil(report.failure)
        XCTAssertEqual(report.updated, 1)
        XCTAssertEqual(report.removed, 1)
        XCTAssertEqual(report.sidecars.count, 1)
        XCTAssertEqual(report.removedIDs, [second.id])
        let saved = try XCTUnwrap(report.updatedItems[first.id])
        XCTAssertEqual(saved.recordedEvidence, DateEvidence(value: Fixture.date, source: .sidecar))
        XCTAssertTrue(saved.traits.contains(.companion))
        XCTAssertEqual(try Folder.digest(XCTUnwrap(first.file)), first.digest)
        XCTAssertTrue(FileManager.default.fileExists(atPath: safeTrash.appendingPathComponent("Copy.jpg").path))
        let scanner = Scanner(sources: Sources(folders: [root], demo: true), settings: Settings())
        let scanned = try await scanner.run()
        let retained = try XCTUnwrap(scanned.items[first.id])
        XCTAssertEqual(retained.dates.first, DateEvidence(value: Fixture.date, source: .sidecar))
        XCTAssertEqual(retained.place, Place(latitude: 33.205, longitude: -76.75))
        XCTAssertNil(retained.dateIssue)
        XCTAssertTrue(retained.traits.contains(.companion))
    }

    func testExistingSidecarIsNeverOverwritten() async throws {
        let sidecar = root.appendingPathComponent("Original.xmp")
        let previous = Data("other editor".utf8)
        try previous.write(to: sidecar)
        let result = await action(withDate: true).run()
        XCTAssertNotNil(result.failure)
        XCTAssertFalse(result.hasWrites)
        XCTAssertEqual(try Data(contentsOf: sidecar), previous)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.file!.path))
    }

    func testLateLivePhotoAndSidecarBlockAllWrites() async throws {
        for name in ["Copy.MOV", "Copy.AaE", "Copy.jpg.xmp", "Copy.dng"] {
            let sibling = root.appendingPathComponent(name)
            try Data([9]).write(to: sibling)
            var companions = Companions()
            let original = try XCTUnwrap(second.file)
            let files = try FileManager.default.contentsOfDirectory(
                at: original.deletingLastPathComponent(),
                includingPropertiesForKeys: nil)
            for file in files { companions.insert(file) }
            XCTAssertTrue(companions.protects(original), "\(original.path) alongside \(files.map(\.path))")
            let result = await action(withDate: true).run()
            XCTAssertNotNil(result.failure, name)
            XCTAssertFalse(result.hasWrites, name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), name)
            try FileManager.default.removeItem(at: sibling)
        }
    }

    func testModifiedKeeperStopsCleanupBeforeWriting() async throws {
        try Data("changed".utf8).write(to: first.file!)
        let result = await action(withDate: true).run()
        XCTAssertNotNil(result.failure)
        XCTAssertFalse(result.hasWrites)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.file!.path))
    }

    func testSameStampDoesNotBypassFullByteVerification() async throws {
        first.digest = "wrong"
        second.digest = "wrong"
        let result = await action(withDate: true).run()
        XCTAssertNotNil(result.failure)
        XCTAssertFalse(result.hasWrites)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.file!.path))
    }

    func testSourceBoundariesAreCheckedAtApply() async {
        let request = action(withDate: true, sources: Sources(folders: [safeTrash]))
        let result = await request.run()
        XCTAssertNotNil(result.failure)
        XCTAssertFalse(result.hasWrites)
    }

    func testSimulatedChangesDoNotWriteAnything() async {
        var request = action(withDate: true, sources: Sources(demo: true))
        request.trash = { _ in XCTFail("A sample must never call Trash.") }
        let report = await request.run()
        XCTAssertEqual(report.updated, 1)
        XCTAssertEqual(report.removed, 1)
        XCTAssertTrue(report.sidecars.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.file!.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Original.xmp").path))
    }

    func testPartialFailureIsReportedAndDoesNotPermanentlyDelete() async {
        var request = action(withDate: true)
        request.trash = { _ in throw AppIssue("Test volume has no Trash.") }
        let report = await request.run()
        XCTAssertEqual(report.failure, "Test volume has no Trash.")
        XCTAssertEqual(report.removed, 0)
        XCTAssertEqual(report.updated, 1)
        XCTAssertEqual(report.sidecars.count, 1)
        XCTAssertEqual(report.changedIDs, [first.id])
        XCTAssertTrue(report.removedIDs.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.file!.path))
    }

    func testSuccessfulIndividualMoveFollowedByFailureOnlyRemovesTheFirstItem() async throws {
        first.traits.insert(.screenshot)
        second.traits.insert(.screenshot)
        let items = Fixture.items([first, second])
        let groups = [Match(.screenshots, [first], ""), Match(.screenshots, [second], "")]
        var plan = ReviewPlan()
        try plan.addRemovals(groups, items: items)
        let original = try XCTUnwrap(first.file)
        let destination = try XCTUnwrap(safeTrash).appendingPathComponent(original.lastPathComponent)
        let action = ApplyChanges(
            sources: Sources(folders: [root]), items: items, plan: plan,
            trash: { url in
                guard url == original else { throw AppIssue("Test move failed.") }
                try FileManager.default.moveItem(at: url, to: destination)
            })
        let report = await action.run()
        XCTAssertEqual(report.failure, "Test move failed.")
        XCTAssertEqual(report.removedIDs, [first.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.file!.path))
        let scan = Scan(
            items: items, results: Results(groups: [.screenshots: groups]), problems: [],
            reused: 0, visualFallbacks: 0)
        let updated = scan.applying(report, settings: Settings())
        XCTAssertEqual(updated.results[.screenshots], [groups[1]])
        XCTAssertEqual(Set(updated.items.keys), [second.id])
    }
}
