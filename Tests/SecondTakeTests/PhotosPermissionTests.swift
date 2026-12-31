import Photos
import XCTest

@testable import SecondTake

final class PhotosPermissionTests: XCTestCase {
    @MainActor
    func testExistingAccessNeverPromptsAndKeepsLimitedScope() async throws {
        for status in [PHAuthorizationStatus.authorized, .limited] {
            let access = try await PhotosAccess.authorize(
                status: { status },
                request: {
                    XCTFail("Unexpected request")
                    return .denied
                })
            XCTAssertEqual(access, status)
        }
    }

    @MainActor
    func testFirstRequestReturnsTheChosenLevel() async throws {
        for status in [PHAuthorizationStatus.authorized, .limited] {
            var prompts = 0
            let access = try await PhotosAccess.authorize(
                status: { .notDetermined },
                request: {
                    prompts += 1
                    return status
                })
            XCTAssertEqual(prompts, 1)
            XCTAssertEqual(access, status)
        }
    }

    @MainActor
    func testNoPermissionRecordedDoesNotBlameTheUser() async {
        for response in [PHAuthorizationStatus.denied, .notDetermined] {
            do {
                try await PhotosAccess.authorize(status: { .notDetermined }, request: { response })
                XCTFail("An unanswered request must stop the scan")
            } catch {
                XCTAssertEqual(error as? PhotosPermissionError, .unavailable)
                XCTAssertFalse(Notice.forError(error).opensPhotosSettings)
            }
        }
    }

    @MainActor
    func testDenialAfterPromptOffersSettings() async {
        var status = PHAuthorizationStatus.notDetermined
        do {
            try await PhotosAccess.authorize(
                status: { status },
                request: {
                    status = .denied
                    return status
                })
            XCTFail("Denied access must stop the scan")
        } catch {
            XCTAssertEqual(error as? PhotosPermissionError, .denied)
            XCTAssertTrue(Notice.forError(error).opensPhotosSettings)
        }
    }

    @MainActor
    func testKnownDenialAndRestrictionHaveDifferentRecovery() async {
        for status in [PHAuthorizationStatus.denied, .restricted] {
            do {
                try await PhotosAccess.authorize(
                    status: { status },
                    request: {
                        XCTFail("A settled decision must not prompt again")
                        return .authorized
                    })
                XCTFail("Blocked access must stop the scan")
            } catch {
                XCTAssertEqual(error as? PhotosPermissionError, status == .denied ? .denied : .restricted)
                XCTAssertEqual(Notice.forError(error).opensPhotosSettings, status == .denied)
            }
        }
    }
}
