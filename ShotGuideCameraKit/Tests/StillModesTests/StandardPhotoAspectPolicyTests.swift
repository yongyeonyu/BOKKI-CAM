import XCTest
@testable import StillModes

/// The photo resolution list is whatever rasters the sensor advertises. Rows
/// whose shape the app cannot save are removed; every standard-ratio raster stays.
final class StandardPhotoAspectPolicyTests: XCTestCase {
    func testSensorRastersAreStandard() {
        // 12MP / 24MP / 48MP, all 4:3.
        XCTAssertTrue(StandardPhotoAspectPolicy.isStandard(width: 4_032, height: 3_024))
        XCTAssertTrue(StandardPhotoAspectPolicy.isStandard(width: 5_712, height: 4_284))
        XCTAssertTrue(StandardPhotoAspectPolicy.isStandard(width: 8_064, height: 6_048))
        // Portrait orientation of the same raster.
        XCTAssertTrue(StandardPhotoAspectPolicy.isStandard(width: 3_024, height: 4_032))
    }

    func testOfferedAspectsAreStandard() {
        XCTAssertTrue(StandardPhotoAspectPolicy.isStandard(width: 5_712, height: 3_213)) // 16:9
        XCTAssertTrue(StandardPhotoAspectPolicy.isStandard(width: 3_213, height: 5_712)) // 9:16
        XCTAssertTrue(StandardPhotoAspectPolicy.isStandard(width: 4_284, height: 4_284)) // 1:1
    }

    func testNonStandardRastersAreRejected() {
        // 33:67 — the shape that prompted this filter.
        XCTAssertFalse(StandardPhotoAspectPolicy.isStandard(width: 1_320, height: 2_680))
        // 3:2 is a real camera ratio, but this app cannot save it: it crops to
        // the selected aspect, so the row would promise a shape it never keeps.
        XCTAssertFalse(StandardPhotoAspectPolicy.isStandard(width: 6_000, height: 4_000))
        // 16:10 and 5:4 are equally unsaveable here.
        XCTAssertFalse(StandardPhotoAspectPolicy.isStandard(width: 1_920, height: 1_200))
        XCTAssertFalse(StandardPhotoAspectPolicy.isStandard(width: 1_280, height: 1_024))
    }

    func testFilteringKeepsOrderAndDropsOnlyNonStandardRows() {
        let rasters = [(4_032, 3_024), (1_320, 2_680), (8_064, 6_048), (6_000, 4_000)]
        let kept = StandardPhotoAspectPolicy.filtering(rasters) { ($0.0, $0.1) }
        XCTAssertEqual(kept.map(\.0), [4_032, 8_064])
    }

    func testFilteringFallsBackWhenNothingIsStandard() {
        let rasters = [(1_320, 2_680), (6_000, 4_000)]
        let kept = StandardPhotoAspectPolicy.filtering(rasters) { ($0.0, $0.1) }
        XCTAssertEqual(kept.count, 2, "a camera with no standard raster must still offer a choice")
    }
}
