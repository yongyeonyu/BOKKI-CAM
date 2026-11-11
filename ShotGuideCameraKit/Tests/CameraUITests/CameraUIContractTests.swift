import CameraContracts
import CoreGraphics
import XCTest
@testable import CameraUI

final class CameraUIContractTests: XCTestCase {
    func testCameraUILayoutMetricsKeepCaptureRailGeometry() {
        XCTAssertEqual(CameraFramingOverlay.overlayPhotoOpacity, 0.5)
        XCTAssertEqual(CameraUIControlMetrics.captureRailGap, 2)
        XCTAssertEqual(CameraUIControlMetrics.modeItemWidth, 76)
        XCTAssertEqual(CameraUIControlMetrics.modeItemSpacing, 12)
        XCTAssertEqual(CameraUIControlMetrics.modeTextToShutterGap, 4)
        XCTAssertEqual(CameraUIControlMetrics.resolutionRulerHeight, 24)
        XCTAssertEqual(CameraUIControlMetrics.audioWidgetVisualMargin, 3)
        XCTAssertEqual(CameraUIControlMetrics.modePickerContentWidth(itemCount: 13), 1_132)
        XCTAssertEqual(CameraUIControlMetrics.photoShutterOuterDiameter, 82)
        XCTAssertEqual(CameraUIControlMetrics.photoShutterInnerDiameter, 68)
        XCTAssertEqual(CameraUIControlMetrics.videoShutterDiameter, 78)
        XCTAssertEqual(CameraUIControlMetrics.topBarHeight, 60)
        XCTAssertEqual(CameraUIControlMetrics.topBarContentHorizontalPadding, 8)
        XCTAssertEqual(CameraUIControlMetrics.topBarOuterMargin, 8)
        XCTAssertEqual(CameraUIControlMetrics.bottomControlsHeight, 218)
        // UIPAN1018A: 패널이 모드 행을 스크롤 없이 담도록 300→460, 100→160으로 커졌다.
        XCTAssertEqual(CameraUIControlMetrics.expandedPanelMaximumHeight, 460)
        XCTAssertEqual(CameraUIControlMetrics.expandedPanelLandscapeMaximumHeight, 160)
        XCTAssertEqual(CameraUIControlMetrics.expandedPanelBottomSpacing, 10)
        XCTAssertEqual(CameraUIControlMetrics.sideControlVerticalOffset, -41)
        XCTAssertEqual(CameraUIControlMetrics.shutterVerticalOffset, -22)
        XCTAssertEqual(CameraUIControlMetrics.modePickerVerticalOffset, -53)
        XCTAssertEqual(CameraUIControlMetrics.bottomControlsVerticalOffset, 57)
        XCTAssertEqual(CameraUIControlMetrics.expandedPanelHeight(availableHeight: 900), 460)
        XCTAssertEqual(CameraUIControlMetrics.expandedPanelHeight(availableHeight: 372), 84)
        XCTAssertEqual(CameraUIControlMetrics.expandedPanelHeight(availableHeight: 280), 0)
        XCTAssertEqual(
            CameraUIControlMetrics.expandedPanelHeight(
                availableWidth: 1_366,
                availableHeight: 1_024
            ),
            160
        )
    }

    func testCameraUILayoutSnapshotKeepsTopRegionsAboveCaptureControls() {
        let phone = CameraUILayoutSnapshot(
            size: CGSize(width: 393, height: 852),
            safeTop: 59,
            safeBottom: 34
        )
        XCTAssertEqual(phone.contextBarTop, 125)
        XCTAssertEqual(phone.previewTop, 177)
        XCTAssertEqual(phone.multiCameraBarTop, 147)
        XCTAssertLessThan(phone.previewTop, phone.bottomControlsTop)

        let multiCamera = CameraUILayoutSnapshot(
            size: CGSize(width: 393, height: 852),
            safeTop: 59,
            safeBottom: 34,
            bottomControlsHeight: 152
        )
        XCTAssertEqual(
            multiCamera.bottomControlsTop - phone.bottomControlsTop,
            CameraUIControlMetrics.bottomControlsHeight - 152
        )

        let compact = CameraUILayoutSnapshot(
            size: CGSize(width: 852, height: 393),
            safeTop: 0,
            safeBottom: 21,
            keyboardHeight: 120
        )
        XCTAssertEqual(compact.contextBarTop, 32)
        XCTAssertEqual(compact.previewTop, 82)
        XCTAssertEqual(compact.multiCameraBarTop, 32)
        XCTAssertEqual(compact.bottomControlsTop, 82)
    }

    func testCameraUIAccessibilityContractKeepsStableIdentifiers() {
        XCTAssertEqual(CameraUIAccessibilityID.controls, "shotguide.camera.controls")
        XCTAssertEqual(CameraUIAccessibilityID.modePicker, "shotguide.camera.modePicker")
        XCTAssertEqual(CameraUIAccessibilityID.capture, "shotguide.capture")
        XCTAssertEqual(
            CameraUIAccessibilityID.expandedPanel,
            "shotguide.camera.expandedPanel"
        )
        XCTAssertEqual(
            CameraUIAccessibilityID.photoDuringRecording,
            "shotguide.capture.photoDuringRecording"
        )
        XCTAssertEqual(
            CameraUIAccessibilityID.modeButton(modeID: "photo"),
            "shotguide.camera.mode.photo"
        )
        XCTAssertEqual(
            CameraUIAccessibilityID.overlayGridPreview,
            "shotguide.camera.overlayGrid.preview"
        )
    }

    /// COMPGRID1112: the photographers' guides keep their geometry in any frame shape.
    func testCompositionGuidesKeepTheirGeometry() {
        func dot(_ a: (CGPoint, CGPoint), _ b: (CGPoint, CGPoint)) -> CGFloat {
            let u = CGPoint(x: a.1.x - a.0.x, y: a.1.y - a.0.y), v = CGPoint(x: b.1.x - b.0.x, y: b.1.y - b.0.y)
            return (u.x * v.x + u.y * v.y) / max(hypot(u.x, u.y) * hypot(v.x, v.y), 1e-9)
        }
        for size in [CGSize(width: 900, height: 1_600), CGSize(width: 1_600, height: 900)] {
            func inside(_ segments: [(CGPoint, CGPoint)]) -> Bool {
                segments.allSatisfy { [$0.0, $0.1].allSatisfy { $0.x >= -0.01 && $0.x <= size.width + 0.01
                    && $0.y >= -0.01 && $0.y <= size.height + 0.01 } }
            }
            for triangle in [CameraGridPreset.goldenTriangle, .goldenTriangleRising] {
                let lines = triangle.segments(in: size)
                XCTAssertEqual(lines.count, 3)
                XCTAssertEqual(dot(lines[0], lines[1]), 0, accuracy: 1e-6, "perpendicular to the diagonal")
                XCTAssertEqual(dot(lines[0], lines[2]), 0, accuracy: 1e-6)
                XCTAssertTrue(inside(lines))
            }
            XCTAssertLessThan(CameraGridPreset.goldenTriangle.segments(in: size)[0].1.y, size.height + 0.01)
            XCTAssertEqual(CameraGridPreset.goldenTriangle.segments(in: size)[0].0, .zero, "↘ starts top left")
            XCTAssertEqual(CameraGridPreset.goldenTriangleRising.segments(in: size)[0].0, CGPoint(x: 0, y: size.height))

            let diagonals = CameraGridPreset.diagonalMethod.segments(in: size)
            XCTAssertEqual(diagonals.count, 4)
            for line in diagonals {
                XCTAssertEqual(abs(line.1.x - line.0.x), abs(line.1.y - line.0.y), accuracy: 1e-6, "45°")
                XCTAssertEqual(abs(line.1.x - line.0.x), min(size.width, size.height), accuracy: 1e-6)
            }

            let armature = CameraGridPreset.dynamicSymmetry.segments(in: size)
            XCTAssertEqual(armature.count, 2 + 4 + 4)
            XCTAssertTrue(inside(armature))
            // tl's and br's reciprocals stand on the rising diagonal; tr's and bl's on the falling one.
            XCTAssertEqual(dot(armature[2], armature[1]), 0, accuracy: 1e-6)
            XCTAssertEqual(dot(armature[3], armature[1]), 0, accuracy: 1e-6)
            XCTAssertEqual(dot(armature[4], armature[0]), 0, accuracy: 1e-6)
            XCTAssertEqual(dot(armature[5], armature[0]), 0, accuracy: 1e-6)

            // The spiral's eye is where the smallest squares are: toward the chosen corner, held either way.
            for (preset, right, bottom) in [(CameraGridPreset.goldenRatio, true, true), (.goldenRatioLowerLeft, false, true),
                                            (.goldenRatioUpperRight, true, false), (.goldenRatioUpperLeft, false, false)] {
                let lines = preset.segments(in: size)
                XCTAssertTrue(inside(lines), "\(preset)")
                let last = lines.suffix(17)
                let eye = CGPoint(x: last.map(\.1.x).reduce(0, +) / CGFloat(last.count),
                                  y: last.map(\.1.y).reduce(0, +) / CGFloat(last.count))
                XCTAssertEqual(eye.x > size.width / 2, right, "\(preset) at \(size)")
                XCTAssertEqual(eye.y > size.height / 2, bottom, "\(preset) at \(size)")
            }
        }
        XCTAssertTrue(CameraGridPreset.diagonalMethod.drawsSolid)
        XCTAssertFalse(CameraGridPreset.thirds.drawsSolid)
    }

    func testGridPresetProjectsIntoVisibleBounds() {
        let thirds = CameraGridPreset.thirds.segments(in: CGSize(width: 300, height: 600))
        XCTAssertEqual(thirds.count, 4)
        XCTAssertEqual(thirds[0].0, CGPoint(x: 100, y: 0))
        XCTAssertEqual(thirds[0].1, CGPoint(x: 100, y: 600))

        let square = CameraGridPreset.square.segments(in: CGSize(width: 300, height: 600))
        XCTAssertEqual(square.first?.0, CGPoint(x: 0, y: 150))
        XCTAssertEqual(square.first?.1, CGPoint(x: 300, y: 150))

        let landscapeSize = CGSize(width: 1_600, height: 900)
        let landscapeGoldenRatio = CameraGridPreset.goldenRatio.segments(in: landscapeSize)
        XCTAssertEqual(landscapeGoldenRatio.count, 153)
        XCTAssertTrue(landscapeGoldenRatio.allSatisfy {
            [$0.0, $0.1].allSatisfy { point in
                point.x >= 0 && point.x <= landscapeSize.width
                    && point.y >= 0 && point.y <= landscapeSize.height
            }
        })

        let portraitSize = CGSize(width: 900, height: 1_600)
        let portraitGoldenRatio = CameraGridPreset.goldenRatio.segments(in: portraitSize)
        XCTAssertEqual(portraitGoldenRatio.count, landscapeGoldenRatio.count)
        XCTAssertTrue(portraitGoldenRatio.allSatisfy {
            [$0.0, $0.1].allSatisfy { point in
                point.x >= 0 && point.x <= portraitSize.width
                    && point.y >= 0 && point.y <= portraitSize.height
            }
        })
        XCTAssertEqual(
            CameraGridLayer(preset: .goldenRatio).strokeStyle,
            .goldenRatioGuide
        )
    }

    func testGridSelectionMigrationPreservesAdditiveSelection() {
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: 3,
                presetRawValue: CameraGridPreset.fourByFour.rawValue,
                legacyEnabled: true
            ),
            CameraGridSelectionState(preset: .fourByFour, overlaySlot: .three)
        )
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: nil,
                presetRawValue: CameraGridPreset.fourByFour.rawValue,
                legacyEnabled: false
            ),
            CameraGridSelectionState(preset: .fourByFour, overlaySlot: nil)
        )
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: 3,
                presetRawValue: CameraGridPreset.fourByFour.rawValue,
                legacyEnabled: true,
                nByNDimension: 100
            ),
            CameraGridSelectionState(
                preset: .off,
                overlaySlot: .three,
                nByNDimension: CameraGridLayerKind.maximumDimension
            )
        )
    }

    func testGridLayersSupportClampedDynamicDimensions() {
        let fiveByFive = CameraGridLayer.nByN(5, id: "five")
        XCTAssertEqual(fiveByFive.resolvedDimension, 5)
        XCTAssertEqual(fiveByFive.segments(in: CGSize(width: 300, height: 600)).count, 8)

        let belowMinimum = CameraGridLayer(id: "minimum", dimension: 1)
        XCTAssertEqual(belowMinimum.resolvedDimension, CameraGridLayerKind.minimumDimension)

        let aboveMaximum = CameraGridLayer(id: "maximum", dimension: 100)
        XCTAssertEqual(aboveMaximum.resolvedDimension, CameraGridLayerKind.maximumDimension)
        XCTAssertEqual(
            aboveMaximum.segments(in: CGSize(width: 300, height: 600)).count,
            (CameraGridLayerKind.maximumDimension - 1) * 2
        )
    }

    func testGridAndPathStylesRoundTripAsAdditiveUIConfiguration() throws {
        let style = CameraOverlayStrokeStyle(
            color: CameraOverlayColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 0.7),
            lineWidth: 3.5,
            dash: [7, 2]
        )
        let layers = [
            CameraGridLayer(id: "thirds", preset: .thirds, strokeStyle: style),
            CameraGridLayer(id: "dynamic", dimension: 6, strokeStyle: .defaultGrid)
        ]
        let encoded = try JSONEncoder().encode(layers)
        let decoded = try JSONDecoder().decode([CameraGridLayer].self, from: encoded)

        XCTAssertEqual(decoded, layers)
        XCTAssertEqual(style.dash, [7, 2])
        XCTAssertEqual(style.lineWidth, 3.5)

        let vectorStyle = CameraOverlayStrokeStyle(vectorPath: OverlayVectorPath(
            points: [.init(x: 0, y: 0), .init(x: 1, y: 1)],
            closed: true,
            lineWidth: 4,
            kind: .line,
            strokeColor: .cyan,
            dashPattern: [2, 4]
        ))
        XCTAssertEqual(vectorStyle.color, CameraOverlayColor(red: 0.16, green: 0.86, blue: 1))
        XCTAssertEqual(vectorStyle.lineWidth, 4)
        XCTAssertEqual(vectorStyle.dash, [2, 4])
    }
}
