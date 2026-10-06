import CameraUI
import CameraContracts
import CameraOverlayCore
import Foundation
import XCTest

final class DualPreviewTilingGeometryTests: XCTestCase {
    func testCRTDUA1005PromptAndBothCamerasPartitionAvailableSpace() {
        let canvas = CGSize(width: 375, height: 812)
        // Include the reduced editing area above the keyboard and both rotated reader poses.
        for availableHeight in [0.66, 0.32] {
            let available = NormalizedRect(x: 0.02, y: 0.16, width: 0.96, height: availableHeight)
            for layout in CreatorPromptLayout.allCases {
                for pose in [CameraPhysicalOrientation.portrait, .landscapeLeft, .landscapeRight] {
                    let angle: Double = pose == .landscapeLeft ? 90 : (pose == .landscapeRight ? 270 : 0)
                    let geometry = CreatorPromptLayoutEngine().geometry(
                        for: layout, in: available, physicalOrientation: pose,
                        contentRotationDegrees: angle, promptFraction: 0.55
                    )
                    let prompt = rect(geometry.prompt, canvas: canvas)
                    let camera = rect(geometry.camera, canvas: canvas)
                    for fraction in [CGFloat(0.5), 0.7] {
                        let frames = DualPreviewTilingGeometry.frames(in: camera, mainFraction: fraction)
                        assertTiles(frames, bounds: camera, gap: 0)
                        XCTAssertLessThanOrEqual(intersectionArea(prompt, frames.main), 0.00001)
                        XCTAssertLessThanOrEqual(intersectionArea(prompt, frames.secondary), 0.00001)
                        XCTAssertEqual(area(prompt) + area(frames.main) + area(frames.secondary),
                                       area(rect(available, canvas: canvas)), accuracy: 0.00001)
                    }
                }
            }
        }
    }

    func testCRTDUA1005WideTallAndTinyOffsetBoundsFillWithoutOverlap() {
        for bounds in [CGRect(x: 17, y: 41, width: 540, height: 180),
                       CGRect(x: 29, y: 83, width: 180, height: 540),
                       CGRect(x: 0.2, y: 0.4, width: 0.8, height: 0.6)] {
            for fraction in [CGFloat(0.5), 0.7] {
                for spacing in [CGFloat(0), 1, 100] {
                    let frames = DualPreviewTilingGeometry.frames(in: bounds, mainFraction: fraction, spacing: spacing)
                    let gap = min(spacing, min(bounds.width, bounds.height) / 8)
                    assertTiles(frames, bounds: bounds, gap: gap)
                    XCTAssertEqual(area(frames.main) / (area(frames.main) + area(frames.secondary)),
                                   fraction, accuracy: 0.00001)
                }
            }
        }
    }

    func testCRTDUA1005InvalidValuesCannotCreateOverlappingOrNonfinitePanes() {
        for bounds in [CGRect.zero, CGRect(x: 0, y: 0, width: 0, height: 50),
                       CGRect(x: CGFloat.nan, y: 0, width: 50, height: 50),
                       CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 50)] {
            let frames = DualPreviewTilingGeometry.frames(in: bounds)
            XCTAssertEqual(frames.main, .zero)
            XCTAssertEqual(frames.secondary, .zero)
        }
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        for fraction in [CGFloat(-1), 2, .nan, .infinity] {
            for spacing in [CGFloat(-100), .nan, .infinity] {
                assertTiles(DualPreviewTilingGeometry.frames(in: bounds, mainFraction: fraction, spacing: spacing),
                            bounds: bounds, gap: 0)
            }
        }
    }

    private func assertTiles(_ frames: DualPreviewTilingGeometry.Frames, bounds: CGRect, gap: CGFloat,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(area(frames.main), 0, file: file, line: line)
        XCTAssertGreaterThan(area(frames.secondary), 0, file: file, line: line)
        XCTAssertLessThanOrEqual(intersectionArea(frames.main, frames.secondary), 0.00001, file: file, line: line)
        let union = frames.main.union(frames.secondary)
        for (a, b) in [(union.minX, bounds.minX), (union.minY, bounds.minY),
                       (union.maxX, bounds.maxX), (union.maxY, bounds.maxY)] {
            XCTAssertEqual(a, b, accuracy: 0.00001, file: file, line: line)
        }
        let gapArea = gap * (bounds.width >= bounds.height ? bounds.height : bounds.width)
        XCTAssertEqual(area(frames.main) + area(frames.secondary) + gapArea, area(bounds),
                       accuracy: 0.00001, file: file, line: line)
    }

    private func rect(_ value: NormalizedRect, canvas: CGSize) -> CGRect {
        CGRect(x: value.x * canvas.width, y: value.y * canvas.height,
               width: value.width * canvas.width, height: value.height * canvas.height)
    }

    private func area(_ value: CGRect) -> CGFloat { max(0, value.width) * max(0, value.height) }
    private func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let value = a.intersection(b)
        return value.isNull ? 0 : area(value)
    }
}
