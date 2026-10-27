import XCTest
@testable import StillModes

/// The resolution page folds the intermediate rasters behind "More…". The split
/// is an explicit list per mode and position, so these tests pin the lists the
/// user asked for rather than a size rule.
final class PhotoResolutionMenuPolicyTests: XCTestCase {
    private func assertMore(
        _ rasters: [(Int, Int)],
        mode: PhotoResolutionMenuPolicy.Mode,
        position: PhotoResolutionMenuPolicy.Position,
        line: UInt = #line
    ) {
        for (width, height) in rasters {
            XCTAssertTrue(
                PhotoResolutionMenuPolicy.isMore(width: width, height: height, mode: mode, position: position),
                "\(width)x\(height) should fold in \(mode)/\(position)",
                line: line
            )
            // The sensor advertises one orientation and the label rotates it, so
            // the swapped sides must resolve to the same entry.
            XCTAssertTrue(
                PhotoResolutionMenuPolicy.isMore(width: height, height: width, mode: mode, position: position),
                "\(height)x\(width) should fold in \(mode)/\(position)",
                line: line
            )
        }
    }

    private func assertPrimary(
        _ rasters: [(Int, Int)],
        mode: PhotoResolutionMenuPolicy.Mode,
        position: PhotoResolutionMenuPolicy.Position,
        line: UInt = #line
    ) {
        for (width, height) in rasters {
            XCTAssertFalse(
                PhotoResolutionMenuPolicy.isMore(width: width, height: height, mode: mode, position: position),
                "\(width)x\(height) should stay primary in \(mode)/\(position)",
                line: line
            )
        }
    }

    func testBackPhotoFoldsTheListedRasters() {
        assertMore(
            [
                (768, 1_024), (1_080, 1_440), (1_188, 2_112), (1_512, 2_016), (1_944, 2_592),
                (2_448, 3_264), (2_376, 4_224), (4_284, 5_712)
            ],
            mode: .photo,
            position: .back
        )
    }

    func testBackPhotoKeepsThePrimaryRasters() {
        // 24MP folds while 12MP and 48MP stay: this is why the split cannot be a
        // size threshold. FIX26-1028 (#19): 1080x1440 folds now.
        assertPrimary(
            [
                (4_032, 3_024), (8_064, 6_048),
                (1_920, 1_080), (1_920, 1_440), (3_840, 2_160)
            ],
            mode: .photo,
            position: .back
        )
    }

    func testFrontPhotoFoldsTheListedRasters() {
        assertMore(
            [
                (768, 1_024), (1_136, 2_016), (1_512, 2_016),
                (2_316, 3_088), (2_268, 4_032)
            ],
            mode: .photo,
            position: .front
        )
    }

    func testFrontPhotoKeepsThePrimaryRaster() {
        assertPrimary([(4_032, 3_024)], mode: .photo, position: .front)
    }

    func testBackPortraitOmitsTheRastersPortraitDoesNotOffer() {
        assertMore(
            [
                (768, 1_024), (1_080, 1_440), (1_188, 2_112), (1_512, 2_016),
                (2_376, 4_224), (4_284, 5_712)
            ],
            mode: .portrait,
            position: .back
        )
        // Photo folds these two; portrait never advertises them, so they must not
        // be marked secondary there.
        assertPrimary([(1_944, 2_592), (2_448, 3_264)], mode: .portrait, position: .back)
        assertMore([(1_944, 2_592), (2_448, 3_264)], mode: .photo, position: .back)
    }

    func testPortraitFrontMatchesPhotoFront() {
        XCTAssertEqual(
            PhotoResolutionMenuPolicy.moreRasters(mode: .portrait, position: .front),
            PhotoResolutionMenuPolicy.moreRasters(mode: .photo, position: .front)
        )
        assertMore(
            [
                (768, 1_024), (1_136, 2_016), (1_512, 2_016),
                (2_316, 3_088), (2_268, 4_032)
            ],
            mode: .portrait,
            position: .front
        )
    }

    func testFIX26VideoFoldsTheRequestedRastersOnly() {
        assertMore([(1_080, 1_440), (1_944, 2_592), (2_448, 3_264)], mode: .video, position: .back)
        assertPrimary([(1_920, 1_080), (1_920, 1_440), (3_840, 2_160), (4_032, 3_024)], mode: .video, position: .back)
        assertMore([(1_080, 1_440), (2_316, 3_088)], mode: .video, position: .front)
        assertPrimary([(1_920, 1_080), (1_944, 2_592), (3_840, 2_160), (4_032, 3_024)], mode: .video, position: .front)
    }

    func testRasterIsOrientationIndependent() {
        XCTAssertEqual(
            PhotoResolutionMenuPolicy.Raster(width: 1_024, height: 768),
            PhotoResolutionMenuPolicy.Raster(width: 768, height: 1_024)
        )
    }

    func testUnlistedAndDegenerateRastersStayPrimary() {
        // A raster the app has no rule for is not silently hidden.
        XCTAssertFalse(
            PhotoResolutionMenuPolicy.isMore(width: 6_000, height: 4_000, mode: .photo, position: .back)
        )
        XCTAssertFalse(
            PhotoResolutionMenuPolicy.isMore(width: 0, height: 0, mode: .photo, position: .back)
        )
    }
}
