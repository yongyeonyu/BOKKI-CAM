import CameraUI
import Foundation
import XCTest

final class HUDMetricRowLayoutTests: XCTestCase {
    func testHUDGAP1004FramesStayInsideWidgetAndKeepRequestedFractions() {
        let widget = CGRect(x: 20, y: 30, width: 300, height: 90)

        let frames = HUDMetricRowLayout.frames(in: widget)

        assertRect(frames.accent, x: 20, y: 30, width: 72, height: 2.7)
        assertRect(frames.title, x: 20, y: 37.2, width: 300, height: 21.6)
        assertRect(frames.valueRow, x: 20, y: 60.6, width: 300, height: 39.6)
        for frame in [frames.accent, frames.title, frames.valueRow] {
            XCTAssertGreaterThanOrEqual(frame.minX, widget.minX)
            XCTAssertLessThanOrEqual(frame.maxX, widget.maxX)
            XCTAssertGreaterThanOrEqual(frame.minY, widget.minY)
            XCTAssertLessThanOrEqual(frame.maxY, widget.maxY)
        }
        XCTAssertEqual(frames.valueRow.maxY, widget.minY + widget.height * 0.78, accuracy: 1e-10)
    }

    func testHUDGAP1004TextPairSharesBaselineAndPreservesFittedSizes() {
        let row = CGRect(x: 10, y: 20, width: 180, height: 48)
        let valueSize = CGSize(width: 70, height: 32)
        let unitSize = CGSize(width: 18, height: 20)
        let valueAscender: CGFloat = 24
        let unitAscender: CGFloat = 15

        let leading = HUDMetricRowLayout.textFrames(
            in: row,
            valueSize: valueSize,
            valueAscender: valueAscender,
            unitSize: unitSize,
            unitAscender: unitAscender,
            alignment: .leading,
            gap: 5
        )
        let trailing = HUDMetricRowLayout.textFrames(
            in: row,
            valueSize: valueSize,
            valueAscender: valueAscender,
            unitSize: unitSize,
            unitAscender: unitAscender,
            alignment: .trailing,
            gap: 5
        )

        XCTAssertEqual(leading.value.size, valueSize)
        XCTAssertEqual(leading.unit.size, unitSize)
        XCTAssertEqual(leading.value.minX, row.minX)
        XCTAssertEqual(leading.unit.minX, leading.value.maxX + 5)
        XCTAssertEqual(leading.value.minY + valueAscender, leading.unit.minY + unitAscender, accuracy: 1e-10)
        XCTAssertLessThanOrEqual(leading.value.maxX, leading.unit.minX)
        XCTAssertEqual(trailing.unit.maxX, row.maxX)
        XCTAssertEqual(trailing.value.maxX, trailing.unit.minX - 5)
        XCTAssertEqual(trailing.value.minY + valueAscender, trailing.unit.minY + unitAscender, accuracy: 1e-10)
        XCTAssertGreaterThanOrEqual(leading.value.minX, row.minX)
        XCTAssertLessThanOrEqual(leading.unit.maxX, row.maxX)
        XCTAssertGreaterThanOrEqual(trailing.value.minX, row.minX)
        XCTAssertLessThanOrEqual(trailing.unit.maxX, row.maxX)
    }

    func testHUDGAP1004GapIsClampedAndPairStaysInsideRow() {
        let row = CGRect(x: 5, y: 7, width: 100, height: 40)
        let valueSize = CGSize(width: 60, height: 20)
        let unitSize = CGSize(width: 35, height: 18)

        let negativeGap = HUDMetricRowLayout.textFrames(
            in: row,
            valueSize: valueSize,
            valueAscender: 15,
            unitSize: unitSize,
            unitAscender: 13,
            alignment: .leading,
            gap: -9
        )
        let oversizedGap = HUDMetricRowLayout.textFrames(
            in: row,
            valueSize: valueSize,
            valueAscender: 15,
            unitSize: unitSize,
            unitAscender: 13,
            alignment: .trailing,
            gap: 200
        )

        XCTAssertEqual(negativeGap.unit.minX, negativeGap.value.maxX)
        XCTAssertLessThanOrEqual(negativeGap.unit.maxX, row.maxX)
        XCTAssertEqual(oversizedGap.unit.maxX, row.maxX)
        XCTAssertEqual(oversizedGap.unit.minX - oversizedGap.value.maxX, 5)
        XCTAssertGreaterThanOrEqual(oversizedGap.unit.minX, oversizedGap.value.maxX)
        XCTAssertLessThanOrEqual(oversizedGap.unit.minX - oversizedGap.value.maxX, row.width - valueSize.width - unitSize.width)
        XCTAssertTrue(isFinite(negativeGap.value))
        XCTAssertTrue(isFinite(negativeGap.unit))
        XCTAssertTrue(isFinite(oversizedGap.value))
        XCTAssertTrue(isFinite(oversizedGap.unit))
    }

    func testHUDGAP1004InvalidGeometryReturnsFiniteEmptyFrames() {
        let invalidWidgets = [
            CGRect.zero,
            CGRect(x: 1, y: 2, width: CGFloat.infinity, height: 10),
            CGRect(x: CGFloat.nan, y: 2, width: 10, height: 10),
            CGRect(x: 1, y: 2, width: 10, height: 0)
        ]
        for widget in invalidWidgets {
            let frames = HUDMetricRowLayout.frames(in: widget)
            XCTAssertEqual(frames.accent, .zero)
            XCTAssertEqual(frames.title, .zero)
            XCTAssertEqual(frames.valueRow, .zero)
            XCTAssertTrue(isFinite(frames.accent))
            XCTAssertTrue(isFinite(frames.title))
            XCTAssertTrue(isFinite(frames.valueRow))
        }

        let invalidRows = [
            CGRect.zero,
            CGRect(x: 0, y: 0, width: 20, height: CGFloat.infinity),
            CGRect(x: CGFloat.nan, y: 0, width: 20, height: 20)
        ]
        for row in invalidRows {
            let text = HUDMetricRowLayout.textFrames(
                in: row,
                valueSize: CGSize(width: 10, height: 10),
                valueAscender: 7,
                unitSize: CGSize(width: 5, height: 8),
                unitAscender: 6,
                alignment: .leading,
                gap: 2
            )
            XCTAssertEqual(text.value, .zero)
            XCTAssertEqual(text.unit, .zero)
            XCTAssertTrue(isFinite(text.value))
            XCTAssertTrue(isFinite(text.unit))
        }

        let invalidMetrics = HUDMetricRowLayout.textFrames(
            in: CGRect(x: 0, y: 0, width: 100, height: 30),
            valueSize: CGSize(width: CGFloat.nan, height: 10),
            valueAscender: 7,
            unitSize: CGSize(width: 5, height: 8),
            unitAscender: 6,
            alignment: .leading,
            gap: 2
        )
        XCTAssertEqual(invalidMetrics.value, .zero)
        XCTAssertEqual(invalidMetrics.unit, .zero)
        XCTAssertTrue(isFinite(invalidMetrics.value))
        XCTAssertTrue(isFinite(invalidMetrics.unit))

        let oversizedText = HUDMetricRowLayout.textFrames(
            in: CGRect(x: 0, y: 0, width: 30, height: 20),
            valueSize: CGSize(width: 25, height: 10),
            valueAscender: 7,
            unitSize: CGSize(width: 10, height: 8),
            unitAscender: 6,
            alignment: .trailing,
            gap: 2
        )
        XCTAssertEqual(oversizedText.value, .zero)
        XCTAssertEqual(oversizedText.unit, .zero)
    }

    private func assertRect(
        _ rect: CGRect,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(rect.minX, x, accuracy: 1e-10, file: file, line: line)
        XCTAssertEqual(rect.minY, y, accuracy: 1e-10, file: file, line: line)
        XCTAssertEqual(rect.width, width, accuracy: 1e-10, file: file, line: line)
        XCTAssertEqual(rect.height, height, accuracy: 1e-10, file: file, line: line)
    }

    private func isFinite(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite &&
            rect.width.isFinite && rect.height.isFinite &&
            rect.minX.isFinite && rect.maxX.isFinite &&
            rect.minY.isFinite && rect.maxY.isFinite
    }
}
