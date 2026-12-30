import Foundation
import XCTest

@testable import SecondTake

final class ExportDateTests: XCTestCase {
    private let sampleMediaID = UUID().uuidString.lowercased()

    private func apply(
        _ records: [[String: Any]], file: String = "memories_history.json",
        to items: inout [Media]
    ) throws {
        let folder = try Fixture.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(file)
        let object = ["Export": ["Events": records]]
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        var dates = ExportDates()
        try dates.read(url)
        dates.apply(to: &items)
    }

    func testUUIDMatchesAndLeavesPhotosDateAndLocationUntouched() throws {
        let name = "2021-04-12_\(sampleMediaID)-main.jpg"
        var items = [Fixture.media(name), Fixture.media(name, library: true), Fixture.media("unrelated.jpg")]
        try apply(
            [
                [
                    "Date": "2021-04-12 13:01:02 UTC", "Media Type": "Image",
                    "Download Link": "https://example.invalid/sample/\(sampleMediaID.uppercased())",
                    "Location": "Latitude, Longitude: 20.5, -30.125",
                ]
            ], to: &items)
        let memory = try XCTUnwrap(items[0].dates.first)
        XCTAssertEqual(memory.source, .memory)
        XCTAssertEqual(ISO8601DateFormatter().string(from: memory.value), "2021-04-12T13:01:02Z")
        XCTAssertEqual(items[0].place, Place(latitude: 20.5, longitude: -30.125))
        XCTAssertEqual(items[1].dates.first?.source, .library)
        XCTAssertEqual(items[1].dates.last, memory)
        XCTAssertNil(items[1].place)
        XCTAssertEqual(items[2].dates.count, 1)
    }

    func testChatSentTimeIsManualEvidenceOnly() throws {
        var file = Fixture.media("2021-04-12_b~TokenExample32__2.jpeg")
        file.dates = [.init(value: Fixture.date, source: .camera)]
        var items = [file]
        try apply(
            [
                [
                    "Created": "2021-04-12 13:01:02 UTC", "Media IDs": "b~TokenExample32 | otherID",
                    "Content": "Never retain this", "From": "Someone",
                ]
            ],
            file: "chat_history.json", to: &items)
        XCTAssertEqual(items[0].dates.first?.source, .camera)
        XCTAssertTrue(items[0].dates.contains { $0.source == .message })
        XCTAssertEqual(items[0].evidence, file.dates)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(items), as: UTF8.self).contains("Never retain"))
    }

    func testMultipleTimesForAnIDAreNotGuessed() throws {
        var items = [Fixture.media("\(sampleMediaID)-main.jpg")]
        try apply(
            [
                ["Date": "2021-04-12 01:00:00 UTC", "Memory ID": sampleMediaID],
                ["Date": "2021-04-12 02:00:00 UTC", "Memory ID": sampleMediaID],
            ], to: &items)
        XCTAssertTrue(items[0].traits.contains(.ambiguousDate))
        XCTAssertEqual(items[0].dates.count, 1)
    }

    func testDayAndMediaTypeRequireOneToOneEvidence() throws {
        let row = ["Date": "2021-04-12 13:01:02 UTC", "Media Type": "Image"]
        let photo = Fixture.media("2021-04-12_abc-main.jpeg")
        let second = Fixture.media("2021-04-12_def-main.jpg")
        let movie = Fixture.movie("2021-04-12_xyz-main.mp4", 0..<5)
        var items = [photo, second, movie]
        try apply([row], to: &items)
        XCTAssertTrue(items[0].traits.contains(.ambiguousDate))
        XCTAssertTrue(items[1].traits.contains(.ambiguousDate))
        XCTAssertFalse(items[2].traits.contains(.ambiguousDate))
        items = [photo, movie]
        try apply([row], to: &items)
        XCTAssertTrue(items[0].dates.contains { $0.source == .inferred })
        XCTAssertEqual(items[0].evidence, photo.evidence)
        XCTAssertEqual(items[1].dates.count, 1)
    }

    func testInvalidDaysAndLocations() throws {
        XCTAssertNil(ExportDates.filenameDate("2025-02-29_main.jpg"))
        XCTAssertNil(ExportDates.filenameDate("2026-13-10.jpg"))
        XCTAssertEqual(ExportDates.filenameDate("2024_02_29-file.jpg")?.source, .filename)
        var items = [Fixture.media("\(sampleMediaID)-main.jpeg")]
        try apply([["Media ID": sampleMediaID, "Date": "2021-04-12T12:34:56Z", "Location": "0, 0"]], to: &items)
        XCTAssertNil(items[0].place)
        XCTAssertFalse(ExportDates.recognizes(URL(fileURLWithPath: "/folder/contacts.json")))
    }
}
