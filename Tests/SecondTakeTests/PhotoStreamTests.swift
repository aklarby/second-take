import Foundation
import ImageIO
import XCTest

@testable import SecondTake

final class PhotoStreamTests: XCTestCase {
    func testBoundedHeaderAndStreamDigestMatchFullFile() throws {
        let folder = try Fixture.directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("photo.jpg")
        let context = try XCTUnwrap(SampleLibrary.context(40, 40))
        let image = try XCTUnwrap(context.makeImage())
        try SampleLibrary.jpeg(image, to: file, date: "2022:01:20 10:00:03")
        let data = try Data(contentsOf: file)
        let short = HashStream(headerLimit: 64)
        let full = HashStream(headerLimit: 512 * 1024)
        let video = HashStream(headerLimit: 0)
        for left in stride(from: 0, to: data.count, by: 27) {
            let piece = data.subdata(in: left..<min(data.count, left + 27))
            for stream in [short, full, video] { stream.append(piece) }
        }
        let expected = try Folder.digest(file)
        let (digest, bytes, header) = short.finish()
        XCTAssertEqual(digest, expected)
        XCTAssertEqual(bytes, Int64(data.count))
        XCTAssertEqual(header, data.prefix(64))
        XCTAssertTrue(video.finish().2.isEmpty)
        let date = try XCTUnwrap(CaptureTime.fromHeader(full.finish().2, complete: true))
        XCTAssertEqual(date.source, .camera)
        XCTAssertEqual(Calendar.current.component(.day, from: date.value), 20)
        XCTAssertEqual(Calendar.current.component(.second, from: date.value), 3)
    }

    func testExifOffsetIsRespected() throws {
        let data: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifOffsetTimeOriginal: "+05:30",
                kCGImagePropertyExifDateTimeOriginal: "2021:07:06 09:24:35",
            ]
        ]
        let time = try XCTUnwrap(CaptureTime.fromProperties(data))
        XCTAssertEqual(ISO8601DateFormatter().string(from: time.value), "2021-07-06T03:54:35Z")
        XCTAssertEqual(time.timeZone?.secondsFromGMT(for: time.value), 19_800)
    }

    func testPhotoCallbackCanFinishBeforeTheRequestTokenArrives() async throws {
        let request = PhotoRequest<Int>()
        let value = try await request.run { finish in
            finish(.success(42))
            finish(.failure(AppIssue("Spurious second callback")))
            return { XCTFail("Completed work should not be cancelled.") }
        }
        XCTAssertEqual(value, 42)
    }

    func testCancelCancelsPhotoKitRequestOnceAndIgnoresLateResult() async {
        let started = expectation(description: "Started")
        let cancelled = expectation(description: "Cancelled")
        let request = PhotoRequest<Int>()
        let task = Task {
            try await request.run { finish in
                started.fulfill()
                return {
                    cancelled.fulfill()
                    finish(.success(1))
                }
            }
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        await fulfillment(of: [cancelled], timeout: 3)
        switch await task.result {
        case .success: XCTFail("Cancelled request returned a value")
        case .failure(let error): XCTAssertTrue(error is CancellationError)
        }
    }
}
