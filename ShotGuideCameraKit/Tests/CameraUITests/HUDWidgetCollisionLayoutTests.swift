import Foundation
import CoreGraphics
import XCTest
@testable import CameraUI

final class HUDWidgetCollisionLayoutTests: XCTestCase {
    func testHUDLAN1009FullWidthFractionalSidebarDoesNotBuildAnInvertedRange() throws {
        let bounds = CGRect(x: 7.82, y: 2.64, width: 265.88, height: 434.72)
        let frame = CGRect(x: 120, y: 25, width: bounds.width, height: 40)
        let placed = try XCTUnwrap(HUDWidgetCollisionLayout.nearest(frame, avoiding: [], in: bounds, spacing: 2))
        XCTAssertEqual(placed.minX, bounds.minX, accuracy: 1e-9)
        XCTAssertEqual(placed.width, frame.width)
        XCTAssertLessThanOrEqual(placed.maxX, bounds.maxX + 1e-9)
    }

    func testValidPlacementsStayUnchangedAndClusteredCardsKeepTheirSizes() throws {
        let bounds = CGRect(x: 0, y: 0, width: 590, height: 1048)
        let valid = [CGRect(x: 8, y: 70, width: 220, height: 72), CGRect(x: 340, y: 200, width: 230, height: 87)]
        XCTAssertEqual(HUDWidgetCollisionLayout.resolve(valid, in: bounds, spacing: 6), valid)
        let cluster = (0..<7).map { CGRect(x: 8, y: 300 + $0 * 35, width: 240, height: 87) }
        let result = try XCTUnwrap(HUDWidgetCollisionLayout.resolve(cluster, in: bounds, spacing: 6))
        assertSeparated(result, bounds: bounds)
        XCTAssertEqual(result.map(\.size), cluster.map(\.size))
        XCTAssertEqual(result, HUDWidgetCollisionLayout.resolve(cluster, in: bounds, spacing: 6))
        let untouched = CGRect(x: 345, y: 70, width: 200, height: 87)
        let mixed = try XCTUnwrap(HUDWidgetCollisionLayout.resolve(cluster + [untouched], in: bounds, spacing: 6))
        XCTAssertEqual(mixed.last, untouched)
        assertSeparated(mixed, bounds: bounds)
    }

    func testDraggingOrGrowingOneCardLeavesObstaclesFixed() throws {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 700)
        let obstacle = CGRect(x: 10, y: 280, width: 180, height: 85)
        let desired = CGRect(x: 15, y: 290, width: 230, height: 115)
        let result = try XCTUnwrap(HUDWidgetCollisionLayout.nearest(desired, avoiding: [obstacle], in: bounds, spacing: 8))
        XCTAssertEqual(result.size, desired.size)
        XCTAssertFalse(result.intersects(obstacle)); XCTAssertTrue(bounds.contains(result))
        XCTAssertEqual(result.minY, obstacle.maxY + 8)
    }

    func testAllMaximumSizeCardsFitPortraitLandscapeAndSmallCanvases() throws {
        for size in [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080), CGSize(width: 320, height: 180)] {
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.01, dy: size.height * 0.006)
            let widths = [0.385, 0.385, 0.385, 0.385, 0.423, 0.436, 0.385]
            let frames = widths.enumerated().map { index, width in
                CGRect(x: size.width * 0.1, y: size.height * 0.4,
                       width: size.width * width * 1.6, height: size.height * (index == 0 ? 0.069 : 0.083) * 1.6)
            }
            let result = try XCTUnwrap(HUDWidgetCollisionLayout.resolve(frames, in: bounds, spacing: size.height * 0.006))
            assertSeparated(result, bounds: bounds)
            XCTAssertEqual(result.map(\.size), frames.map(\.size))
        }
    }

    func testImpossibleOrInvalidPlacementIsRejected() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertNil(HUDWidgetCollisionLayout.nearest(CGRect(x: 0, y: 0, width: 101, height: 50), avoiding: [], in: bounds, spacing: 4))
        XCTAssertNil(HUDWidgetCollisionLayout.resolve([CGRect(x: 0, y: 0, width: 100, height: 100), bounds], in: bounds, spacing: 4))
        XCTAssertNil(HUDWidgetCollisionLayout.resolve([.zero], in: bounds, spacing: 4))
    }

    private func assertSeparated(_ frames: [CGRect], bounds: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        for (index, frame) in frames.enumerated() {
            XCTAssertTrue(bounds.insetBy(dx: -0.001, dy: -0.001).contains(frame), file: file, line: line)
            for other in frames.dropFirst(index + 1) { XCTAssertFalse(frame.intersects(other), file: file, line: line) }
        }
    }
}
