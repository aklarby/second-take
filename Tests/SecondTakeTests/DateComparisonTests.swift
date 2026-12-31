import Foundation
import XCTest

@testable import SecondTake

final class DateComparisonTests: XCTestCase {
    func testLibraryAndFilenameAreDistinctOptionsAndOnlyOneHasATime() throws {
        let filename = try XCTUnwrap(ExportDates.filenameDate("2023-03-18_spring.jpg"))
        var photo = Fixture.media("spring", library: true)
        photo.dates += [filename, DateEvidence(value: photo.dates[0].value, source: .camera)]
        let choices = DateComparison(item: photo)
        XCTAssertEqual(choices.current?.source, .library)
        XCTAssertNotNil(choices.current?.timeText)
        XCTAssertEqual(choices.alternatives, [filename])
        XCTAssertNil(filename.timeText)
        XCTAssertNotEqual(choices.current?.dayText, filename.dayText)
    }

    func testFilenameSuggestsOriginalClockInItsOwnTimeZoneAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        calendar.timeZone = zone
        let winter = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2021, month: 1, day: 2, hour: 23, minute: 52, second: 41)))
        let recorded = DateEvidence(value: winter, source: .library, zone: zone.identifier)
        let filename = try XCTUnwrap(ExportDates.filenameDate("2022-07-03_summer.mp4"))
        let value = filename.suggestedTime(from: recorded)
        XCTAssertEqual(value.source, .manual)
        XCTAssertEqual(value.timeZone, zone)
        let local = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: value.value)
        XCTAssertEqual(local, DateComponents(year: 2022, month: 7, day: 3, hour: 23, minute: 52, second: 41))
        XCTAssertNotEqual(zone.secondsFromGMT(for: winter), zone.secondsFromGMT(for: value.value))
    }

    func testFilenameCannotBecomeAnInventedCaptureTimeWithoutConfirmation() throws {
        let filename = try XCTUnwrap(ExportDates.filenameDate("2021-10-21_pic.jpg"))
        var photo = Fixture.media("pic", library: true)
        photo.dates.append(filename)
        var decision = Fixture.decision([photo], .dates)
        decision.selectDate(filename)
        XCTAssertNotNil(decision.problem([photo]))
        decision.selectDate(filename.suggestedTime(from: photo.recordedEvidence))
        XCTAssertNil(decision.problem([photo]))
        XCTAssertEqual(decision.changes([photo])?.date?.source, .manual)
        XCTAssertTrue(decision.remove.isEmpty)
    }

    func testExportAtTheFrontDoesNotReplaceTheActualFileDate() {
        var file = Fixture.media("beach")
        let capture = file.dates[0]
        let memory = DateEvidence(value: Fixture.date.addingTimeInterval(-300_000), source: .memory)
        let sent = DateEvidence(value: Fixture.date.addingTimeInterval(100_000), source: .message)
        file.dates = [memory, capture, sent, .init(value: .now, source: .filesystem)]
        let choices = DateComparison(item: file)
        XCTAssertEqual(choices.current, capture)
        XCTAssertEqual(choices.alternatives, [memory, sent])
    }

    func testNoStoredDateDoesNotDescribeAnExportAsCurrent() {
        var photo = Fixture.media("trip", library: true)
        photo.dates = [.init(value: Fixture.date, source: .memory)]
        let choices = DateComparison(item: photo)
        XCTAssertNil(choices.current)
        XCTAssertEqual(choices.alternatives, photo.dates)
        photo.dates = []
        let empty = DateComparison(item: photo)
        XCTAssertNil(empty.current)
        XCTAssertTrue(empty.alternatives.isEmpty)
    }

    func testChoosingTheOtherCopyPreservesExplicitDateAndRequiresAskWhenDifferent() {
        let items = [Fixture.media("large", hash: "same"), Fixture.media("chat", at: 56_000, hash: "same")]
        var settings = Settings()
        settings.dateRule = .ask
        var draft = Fixture.decision(items, settings: settings)
        XCTAssertTrue(draft.needsDate)
        XCTAssertNotNil(draft.problem(items))
        draft.selectDate(items[0].recordedEvidence)
        XCTAssertNil(draft.toggle(items[1], members: items, settings: settings))
        XCTAssertEqual(draft.keeper, items[1].id)
        XCTAssertEqual(draft.changes(items)?.date, items[0].recordedEvidence)
        XCTAssertNil(draft.problem(items))
    }
}
