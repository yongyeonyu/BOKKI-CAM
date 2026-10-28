import XCTest
@testable import CameraModesKit

/// SNSMNU1028A: sensor menu rules. Lens sets follow iPhone 18 Pro Max.
final class SensorMenuPolicyTests: XCTestCase {
    private let back = ["ultraWide", "wide", "tele"]
    private let front = ["frontWide", "frontUltraWide"]
    private let capable: Set<String> = ["wide", "frontUltraWide"]

    func testCinematicListsOnlyTheBackWideAndTheFrontUltraWide() {
        XCTAssertEqual(SensorMenuPolicy.cinematicLensIDs(back, cinematicCapable: capable), ["wide"])
        XCTAssertEqual(SensorMenuPolicy.cinematicLensIDs(front, cinematicCapable: capable), ["frontUltraWide"])
    }

    func testWithoutCinematicFormatsTheListIsKept() {
        XCTAssertEqual(SensorMenuPolicy.cinematicLensIDs(back, cinematicCapable: []), back)
    }

    func testAPinnedLensWithoutCinematicIsReplaced() {
        XCTAssertTrue(SensorMenuPolicy.cinematicLensNeedsReplacement(
            lensID: "frontWide", sideLensIDs: front, cinematicCapable: capable))
        XCTAssertTrue(SensorMenuPolicy.cinematicLensNeedsReplacement(
            lensID: "tele", sideLensIDs: back, cinematicCapable: capable))
        XCTAssertFalse(SensorMenuPolicy.cinematicLensNeedsReplacement(
            lensID: "frontUltraWide", sideLensIDs: front, cinematicCapable: capable))
        XCTAssertFalse(SensorMenuPolicy.cinematicLensNeedsReplacement(
            lensID: nil, sideLensIDs: front, cinematicCapable: capable))
        XCTAssertFalse(SensorMenuPolicy.cinematicLensNeedsReplacement(
            lensID: "tele", sideLensIDs: back, cinematicCapable: []), "no Cinematic on this device")
    }

    func testTheSelectionAlwaysNamesAListedLens() {
        XCTAssertEqual(SensorMenuPolicy.selectedID(preferred: ["wide"], listed: back), "wide")
        XCTAssertEqual(SensorMenuPolicy.selectedID(preferred: [nil, "gone", "tele"], listed: back), "tele")
        XCTAssertEqual(SensorMenuPolicy.selectedID(preferred: [nil], listed: ["frontUltraWide"]), "frontUltraWide")
        XCTAssertNil(SensorMenuPolicy.selectedID(preferred: ["wide"], listed: []))
    }
}
