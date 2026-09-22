import Foundation
import XCTest
import CameraLUTCore

final class RegionLUTSnapshotTests: XCTestCase {
    func testSnapshotRoundTripsOptionalRegions() throws {
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "region-test"
        )
        let original = RegionLUTSnapshot(
            person: cube,
            personIntensity: 0.4,
            background: nil,
            backgroundIntensity: 0.8
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RegionLUTSnapshot.self, from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.hasEffect)
        XCTAssertEqual(decoded.person?.descriptor.identifier, "region-test")
        XCTAssertNil(decoded.background)
    }

    func testIdentityRegionDoesNotBypassOtherActiveRegion() throws {
        let identity = LUTCatalog.identity3D(size: 2)
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "background-test"
        )
        let snapshot = RegionLUTSnapshot(
            person: identity,
            personIntensity: 1,
            background: cube,
            backgroundIntensity: 1
        )

        XCTAssertTrue(snapshot.hasEffect)
        XCTAssertEqual(snapshot.metadataIdentifier, "regions-background-test")
    }

    func testEmptySnapshotHasNoEffect() {
        let snapshot = RegionLUTSnapshot(
            person: nil,
            personIntensity: 1,
            background: nil,
            backgroundIntensity: 1
        )

        XCTAssertFalse(snapshot.hasEffect)
        XCTAssertEqual(snapshot.metadataIdentifier, "identity")
        XCTAssertEqual(snapshot.maximumIntensity, 1)
    }
}
