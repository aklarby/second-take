import Foundation
import Photos
import XCTest

@testable import SecondTake

final class OfflineScanTests: XCTestCase {
    func testDownloadsRemainOptInAndOnlyNetworkRequiredIsGrouped() {
        XCTAssertFalse(Settings().allowCloud)
        XCTAssertTrue(PhotosAccess.needsCloud(NSError(domain: PHPhotosErrorDomain, code: 3164)))
        XCTAssertFalse(PhotosAccess.needsCloud(NSError(domain: PHPhotosErrorDomain, code: 3169)))
        XCTAssertFalse(PhotosAccess.needsCloud(NSError(domain: NSCocoaErrorDomain, code: 3164)))
        XCTAssertFalse(PhotosAccess.needsCloud(AppIssue("Possibly in iCloud")))
    }

    func testExplicitPreviewCloudHintRespectsCancellationAndOtherErrors() {
        var info: [AnyHashable: Any] = [PHImageResultIsInCloudKey: true]
        XCTAssertTrue(PhotosAccess.needsCloud(PhotosAccess.missingMedia(info, fallback: "Preview")))
        info[PHImageErrorKey] = AppIssue("Decoder error")
        XCTAssertFalse(PhotosAccess.needsCloud(PhotosAccess.missingMedia(info, fallback: "Preview")))
        info[PHImageCancelledKey] = true
        XCTAssertTrue(PhotosAccess.missingMedia(info, fallback: "Preview") is CancellationError)
        XCTAssertFalse(PhotosAccess.needsCloud(PhotosAccess.missingMedia(nil, fallback: "Preview")))
    }

    func testLargeCloudCountIsSeparateFromProblems() {
        var note = ProgressNote(label: "Analyzing photos and videos", done: 5_000, total: 20_000)
        XCTAssertEqual(note.summary, "")
        note.needsCloud = 4_500
        XCTAssertTrue(note.summary.contains(note.needsCloud.formatted()))
        XCTAssertTrue(note.summary.contains("iCloud"))
        XCTAssertFalse(note.summary.contains("issues"))
        XCTAssertFalse(note.summary.contains("previous"))
        note.issues = 2
        XCTAssertTrue(note.summary.contains("2 issues"))
        let unavailable = 18_000
        let scan = Scan(
            items: [:], results: Results(), problems: [], reused: 0, visualFallbacks: 0,
            needsCloud: Array(repeating: "Photo", count: unavailable))
        XCTAssertTrue(scan.hasWarnings)
        XCTAssertTrue(scan.problems.isEmpty)
        XCTAssertEqual(scan.needsCloud.count, unavailable)
    }
}
