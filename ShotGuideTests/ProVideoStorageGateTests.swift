import XCTest
@testable import ShotGuide

/// PROVIDSTOR1124: iPhone 18 Pro Max (iOS 27) refused ProRes on the movie output without Pro Video Storage.
final class ProVideoStorageGateTests: XCTestCase {
    func testHEVCAndPhonesWithoutTheStorageAreNeverRefused() {
        XCTAssertEqual(ProVideoStorageGate.refusal(writesProRes: false, systemSupported: true, outputSupported: true,
                                                   remainingBytes: 0, busy: true, applied: true), .none)
        XCTAssertEqual(ProVideoStorageGate.refusal(writesProRes: true, systemSupported: false, outputSupported: false,
                                                   remainingBytes: 0, busy: false, applied: true), .none)
    }

    func testProResOnEmptyOrUnsupportedStorageIsRefusedBeforeStart() {
        XCTAssertEqual(ProVideoStorageGate.refusal(writesProRes: true, systemSupported: true, outputSupported: true,
                                                   remainingBytes: 0, busy: false, applied: true), .notSetUp)
        XCTAssertEqual(ProVideoStorageGate.refusal(writesProRes: true, systemSupported: true, outputSupported: false,
                                                   remainingBytes: 1 << 30, busy: false, applied: true), .notSetUp)
        XCTAssertEqual(ProVideoStorageGate.refusal(writesProRes: true, systemSupported: true, outputSupported: true,
                                                   remainingBytes: 1 << 30, busy: false, applied: false), .notSetUp)
    }

    func testBusyStorageWaitsAndReadyStorageRecords() {
        XCTAssertEqual(ProVideoStorageGate.refusal(writesProRes: true, systemSupported: true, outputSupported: true,
                                                   remainingBytes: 1 << 30, busy: true, applied: true), .busy)
        XCTAssertEqual(ProVideoStorageGate.refusal(writesProRes: true, systemSupported: true, outputSupported: true,
                                                   remainingBytes: 1 << 30, busy: false, applied: true), .none)
    }
}
