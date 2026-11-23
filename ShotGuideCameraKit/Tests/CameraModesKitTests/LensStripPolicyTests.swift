import CameraContracts
import XCTest
@testable import CameraModesKit

/// LIBDEV1028B: the zoom strip rules, checked without a phone. The back lenses follow what
/// iPhone 18 Pro Max reports (0.5 / 1 / 4 switch-over, 8x maximum on the telephoto).
final class LensStripPolicyTests: XCTestCase {
    private let back: [LensStripLens] = [
        LensStripLens(id: "triple", kind: .triple, isVirtual: true, minimumZoom: 0.5, maximumZoom: 15),
        LensStripLens(id: "ultraWide", kind: .ultraWide, isVirtual: false, minimumZoom: 0.5, maximumZoom: 1),
        LensStripLens(id: "wide", kind: .wide, isVirtual: false, minimumZoom: 1, maximumZoom: 4),
        LensStripLens(id: "tele", kind: .telephoto, isVirtual: false, minimumZoom: 4, maximumZoom: 8)
    ]

    private func presets(_ mode: CameraMode, isFront: Bool = false, active: [Double],
                         side: [LensStripLens]? = nil, fallback: [LensStripLens] = []) -> [Double] {
        LensStripPolicy.presets(mode: mode, isFront: isFront, zoomFactor: 1, activePresets: active,
                                sideLenses: side ?? back, fallbackLenses: fallback)
    }

    // MARK: Numbers (FIX26-1028: the strip changed with every tap)

    func testStripStaysTheSameWhicheverLensIsActive() {
        let onWide = presets(.photo, active: [1, 2])
        let onTele = presets(.photo, active: [4, 8])
        XCTAssertEqual(onWide, [0.5, 1, 2, 4, 8])
        XCTAssertEqual(onTele, onWide)
        XCTAssertEqual(presets(.video, active: [1]), onWide)
    }

    func testCropsStopAtTheBestLensMaximum() {
        let short = back.filter { $0.kind != .telephoto && !$0.isVirtual }
        XCTAssertEqual(presets(.photo, active: [], side: short), [0.5, 1, 2, 4])
    }

    func testOtherModesKeepTheActiveDevicePresets() {
        XCTAssertEqual(presets(.cinematic, active: [1, 2, 3]), [1, 2, 3])
        // FRPORT1029: front Portrait no longer keeps the device presets; see the test below.
        XCTAssertEqual(presets(.portrait, isFront: true, active: [1, 2]), [1])
        XCTAssertEqual(presets(.slowMotion, active: []), [1], "no presets falls back to the current zoom")
    }

    func testWithoutPhysicalSideLensesTheFallbackMergesSystemFactors() {
        let virtualOnly = back.filter(\.isVirtual)
        let fallback = [
            LensStripLens(id: "ultra", kind: .ultraWide, isVirtual: false, minimumZoom: 0.6),
            LensStripLens(id: "wide", kind: .wide, isVirtual: false, minimumZoom: 1)
        ]
        XCTAssertEqual(presets(.photo, active: [0.5, 0.6, 1, 2, 4], side: virtualOnly, fallback: fallback),
                       [0.6, 1, 2, 4])
    }

    func testHZLENS0001OnlySystemZoomFactorsAreShown() {
        for system in [0.5, 0.6] {
            let lenses = [
                LensStripLens(id: "ultra", kind: .ultraWide, isVirtual: false, minimumZoom: system),
                LensStripLens(id: "wide", kind: .wide, isVirtual: false, minimumZoom: 1)
            ]
            XCTAssertEqual(LensStripPolicy.mergingPhysicalLenses([0.5, 0.6, 1, 2, 4], lenses: lenses),
                           [system, 1, 2, 4])
        }
    }

    // MARK: Lens for a tap

    func testTapPicksTheLensThatCoversThePreset() {
        let expected: [(Double, String)] = [(0.5, "ultraWide"), (1, "wide"), (2, "wide"), (4, "tele"), (8, "tele")]
        for (preset, lens) in expected {
            XCTAssertEqual(LensStripPolicy.lensID(forPreset: preset, mode: .photo, isFront: false, lenses: back),
                           lens, "preset \(preset)")
        }
    }

    func testTapKeepsTheLensInFrontPortraitAndOtherModes() {
        XCTAssertNil(LensStripPolicy.lensID(forPreset: 1, mode: .portrait, isFront: true, lenses: back))
        XCTAssertNil(LensStripPolicy.lensID(forPreset: 1, mode: .cinematic, isFront: false, lenses: back))
        XCTAssertEqual(LensStripPolicy.lensID(forPreset: 1, mode: .portrait, isFront: false, lenses: back), "wide")
    }

    // MARK: Recording lock and selection

    func testRecordingLocksOnlyPresetsThatSwitchLens() {
        func locked(_ preset: Double) -> Bool {
            LensStripPolicy.presetIsLockedWhileRecording(preset, mode: .video, currentLensID: "wide", lenses: back)
        }
        XCTAssertTrue(locked(0.5))
        XCTAssertFalse(locked(1))
        XCTAssertFalse(locked(2))
        XCTAssertTrue(locked(4))
        XCTAssertFalse(LensStripPolicy.presetIsLockedWhileRecording(4, mode: .cinematic, currentLensID: "wide",
                                                                   lenses: back))
    }

    func testALensChosenInTheSensorMenuLightsItsOwnNumber() {
        for lens in back where !lens.isVirtual {
            let zoom = LensStripPolicy.zoom(forLens: lens)
            let strip = presets(.video, active: [])
            XCTAssertTrue(strip.contains { LensStripPolicy.isSelected($0, zoomFactor: zoom) }, lens.id)
            XCTAssertEqual(LensStripPolicy.lensID(forPreset: zoom, mode: .video, isFront: false, lenses: back),
                           lens.id, "tapping the lit number keeps \(lens.id)")
        }
    }

    func testSelectionTolerance() {
        XCTAssertTrue(LensStripPolicy.isSelected(2, zoomFactor: 2.05))
        XCTAssertFalse(LensStripPolicy.isSelected(2, zoomFactor: 2.1))
    }

    // FRPORT1029: the TrueDepth device reports 1/2/4/8, but front Portrait shows 1x only.
    func testFrontPortraitStripShowsOneXOnly() {
        let presets = LensStripPolicy.presets(mode: .portrait, isFront: true, zoomFactor: 1,
                                              activePresets: [1, 2, 4, 8], sideLenses: [], fallbackLenses: [])
        XCTAssertEqual(presets, [1])
        let photo = LensStripPolicy.presets(mode: .photo, isFront: true, zoomFactor: 1,
                                            activePresets: [1, 2, 4, 8], sideLenses: [], fallbackLenses: [])
        XCTAssertEqual(photo, [1, 2, 4, 8])
    }

    // NIGHT1123: iPhone 11 Pro back Portrait reaches 2x (depth caps the zoom); 4x and 8x did nothing.
    func testBackPortraitStripStopsAtTheActiveCameraReach() {
        let lenses = [
            LensStripLens(id: "ultraWide", kind: .ultraWide, isVirtual: false, minimumZoom: 0.5, maximumZoom: 1),
            LensStripLens(id: "wide", kind: .wide, isVirtual: false, minimumZoom: 1, maximumZoom: 10),
            LensStripLens(id: "tele", kind: .telephoto, isVirtual: false, minimumZoom: 2, maximumZoom: 10)
        ]
        let portrait = LensStripPolicy.presets(mode: .portrait, isFront: false, zoomFactor: 1,
                                               activePresets: [1, 2], sideLenses: lenses, fallbackLenses: [])
        XCTAssertEqual(portrait, [1, 2])
        let photo = LensStripPolicy.presets(mode: .photo, isFront: false, zoomFactor: 1,
                                            activePresets: [1, 2], sideLenses: lenses, fallbackLenses: [])
        XCTAssertTrue(photo.contains(8))
        // No readback yet: the strip is left as it was.
        let unknown = LensStripPolicy.presets(mode: .portrait, isFront: false, zoomFactor: 1,
                                              activePresets: [], sideLenses: lenses, fallbackLenses: [])
        XCTAssertTrue(unknown.contains(8))
    }
}
