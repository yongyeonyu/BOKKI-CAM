import CameraContracts
import XCTest
@testable import ShotGuide

/// PAY1120: a take that is running when the trial ends is kept to its end; only the next start is blocked.
@MainActor
final class PurchaseStoreHoldTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeStore(now: @escaping () -> Date, running: @escaping () -> Bool) -> PurchaseStore {
        let trial = KeychainDateStore(service: "test.\(UUID().uuidString)", account: "trialStart")
        let floor = KeychainDateStore(service: "test.\(UUID().uuidString)", account: "clockFloor")
        trial.save(start)
        return PurchaseStore(clock: now, trialStore: trial, floorStore: floor, captureRunning: running,
                             honorsLaunchArguments: false)
    }

    func testRunningTakeHoldsTheCameraAfterTrialEndsAndReleasesWhenSaved() async {
        var now = start.addingTimeInterval(3 * 86_400)
        var running = true
        let store = makeStore(now: { now }, running: { running })
        await store.refreshEntitlements()
        XCTAssertTrue(store.allowsUse)
        XCTAssertTrue(store.keepsCameraOpen)

        now = start.addingTimeInterval(7 * 86_400 + 5)
        store.recompute()
        XCTAssertFalse(store.allowsUse, "a new start is refused at once")
        XCTAssertTrue(store.holdingForCapture)
        XCTAssertTrue(store.keepsCameraOpen, "the running take keeps its camera")

        running = false
        store.recompute()
        XCTAssertFalse(store.holdingForCapture)
        XCTAssertFalse(store.keepsCameraOpen, "the lock shows once the take is saved")
    }

    func testNoTakeMeansNoHold() async {
        let now = start.addingTimeInterval(8 * 86_400)
        let store = makeStore(now: { now }, running: { false })
        await store.refreshEntitlements()
        XCTAssertFalse(store.allowsUse)
        XCTAssertFalse(store.keepsCameraOpen)
    }

    func testLockScreenContextAllowsOnlyBeforeItsDate() {
        var context = ShotGuideCameraContext.default
        XCTAssertFalse(context.allowsCapture(at: start), "no date, no Lock Screen capture")
        context.accessAllowedUntil = start.addingTimeInterval(100)
        XCTAssertTrue(context.allowsCapture(at: start))
        XCTAssertFalse(context.allowsCapture(at: start.addingTimeInterval(100)))
        context.accessAllowedUntil = .distantFuture
        XCTAssertTrue(context.allowsCapture(at: start.addingTimeInterval(1_000_000_000)))
    }

    func testOldContextWithoutAccessDateStillDecodes() throws {
        let old = Data(#"{"cameraPosition":"back","mode":"photo"}"#.utf8)
        let context = try JSONDecoder().decode(ShotGuideCameraContext.self, from: old)
        XCTAssertNil(context.accessAllowedUntil)
        XCTAssertFalse(context.allowsCapture(at: start))
    }
}
