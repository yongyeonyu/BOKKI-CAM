import XCTest
@testable import CameraContracts

/// RELPAY1123: the free trial as a 0-price non-consumable next to the paid unlock.
final class AccessEntitlementTests: XCTestCase {
    private let unlockID = "com.taption.shotguide.unlock"
    private let trialID = "com.taption.shotguide.trial7"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    private func read(_ list: [StoreEntitlement]) -> (unlocked: Bool, trialStart: Date?) {
        AccessPolicy.entitlements(list, unlockID: unlockID, trialID: trialID)
    }

    func testNothingOwnedIsNeitherUnlockedNorStarted() {
        let result = read([])
        XCTAssertFalse(result.unlocked)
        XCTAssertNil(result.trialStart)
    }

    func testTrialProductGivesAStartButNeverAnUnlock() {
        let result = read([StoreEntitlement(productID: trialID, purchaseDate: start)])
        XCTAssertFalse(result.unlocked, "the trial product must never count as the unlock")
        XCTAssertEqual(result.trialStart, start)
        let late = start.addingTimeInterval(8 * day)
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: result.trialStart, unlocked: result.unlocked, now: late), .expired)
    }

    func testUnlockProductUnlocksAndKeepsTheTrialStart() {
        let result = read([StoreEntitlement(productID: trialID, purchaseDate: start),
                           StoreEntitlement(productID: unlockID, purchaseDate: start.addingTimeInterval(3 * day))])
        XCTAssertTrue(result.unlocked)
        XCTAssertEqual(result.trialStart, start)
    }

    func testRevokedTransactionsCountForNothing() {
        let result = read([StoreEntitlement(productID: trialID, purchaseDate: start, revoked: true),
                           StoreEntitlement(productID: unlockID, purchaseDate: start, revoked: true)])
        XCTAssertFalse(result.unlocked)
        XCTAssertNil(result.trialStart)
    }

    func testEarliestTrialDateWinsAcrossTransactionsAndOriginalDate() {
        let result = read([StoreEntitlement(productID: trialID, purchaseDate: start.addingTimeInterval(2 * day),
                                            originalPurchaseDate: start),
                           StoreEntitlement(productID: trialID, purchaseDate: start.addingTimeInterval(day))])
        XCTAssertEqual(result.trialStart, start)
    }

    func testOtherProductsAreIgnored() {
        let result = read([StoreEntitlement(productID: "com.example.other", purchaseDate: start)])
        XCTAssertFalse(result.unlocked)
        XCTAssertNil(result.trialStart)
    }

    func testEarliestTrialStartAcrossSources() {
        XCTAssertNil(AccessPolicy.earliestTrialStart([]))
        XCTAssertNil(AccessPolicy.earliestTrialStart([nil, nil]))
        let keychain = start.addingTimeInterval(day)
        XCTAssertEqual(AccessPolicy.earliestTrialStart([keychain, nil]), keychain)
        XCTAssertEqual(AccessPolicy.earliestTrialStart([keychain, start]), start, "the App Store's earlier date wins")
        XCTAssertEqual(AccessPolicy.earliestTrialStart([start, keychain]), start, "a later source never restarts the trial")
    }
}
