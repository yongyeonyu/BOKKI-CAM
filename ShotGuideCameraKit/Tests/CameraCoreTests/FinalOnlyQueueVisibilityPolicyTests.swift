import XCTest
@testable import CameraCore

final class FinalOnlyQueueVisibilityPolicyTests: XCTestCase {
    func testLUTFST1011DefersOnlyActiveForegroundFinalOnlyWorkDuringGracePeriod() {
        let startedAt = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(FinalOnlyQueueVisibilityPolicy.shouldDeferFromRetryInventory(
            publishesOriginalsToPhotos: false,
            isForeground: true,
            isProcessing: true,
            hasFailure: false,
            isWaiting: false,
            processingStartedAt: startedAt,
            now: startedAt.addingTimeInterval(11.9)
        ))
        XCTAssertFalse(FinalOnlyQueueVisibilityPolicy.shouldDeferFromRetryInventory(
            publishesOriginalsToPhotos: true,
            isForeground: true,
            isProcessing: true,
            hasFailure: false,
            isWaiting: false,
            processingStartedAt: startedAt,
            now: startedAt.addingTimeInterval(1)
        ))
    }

    func testLUTFST1011RevealsFailureWaitStopBackgroundAndLongRunningWork() {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let common = (publishesOriginalsToPhotos: false, isForeground: true, isProcessing: true,
                      hasFailure: false, isWaiting: false, processingStartedAt: Optional(startedAt),
                      now: startedAt.addingTimeInterval(13))
        XCTAssertFalse(FinalOnlyQueueVisibilityPolicy.shouldDeferFromRetryInventory(
            publishesOriginalsToPhotos: common.publishesOriginalsToPhotos,
            isForeground: common.isForeground,
            isProcessing: common.isProcessing,
            hasFailure: common.hasFailure,
            isWaiting: common.isWaiting,
            processingStartedAt: common.processingStartedAt,
            now: common.now
        ))

        let cases: [(foreground: Bool, processing: Bool, failure: Bool, waiting: Bool, startedAt: Date?)] = [
            (false, true, false, false, startedAt),
            (true, false, false, false, startedAt),
            (true, true, true, false, startedAt),
            (true, true, false, true, startedAt),
            (true, true, false, false, nil)
        ]
        for input in cases {
            XCTAssertFalse(FinalOnlyQueueVisibilityPolicy.shouldDeferFromRetryInventory(
                publishesOriginalsToPhotos: false,
                isForeground: input.foreground,
                isProcessing: input.processing,
                hasFailure: input.failure,
                isWaiting: input.waiting,
                processingStartedAt: input.startedAt,
                now: startedAt.addingTimeInterval(1)
            ))
        }
    }
}
