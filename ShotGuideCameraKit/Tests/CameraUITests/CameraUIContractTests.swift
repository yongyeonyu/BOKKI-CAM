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
