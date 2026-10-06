import CameraUI
import SwiftUI
import UIKit
import XCTest

final class ApertureControlRenderTests: XCTestCase {
    @MainActor
    func testAPRDET1006DepthOfFieldIrisPixelsCloseAsFNumberIncreases() throws {
        try assertIrisPixels(range: 1.4...16, name: "depth-of-field")
    }

    @MainActor
    func testAPRDET1006HardwareRangeIrisPixelsCloseAsFNumberIncreases() throws {
        try assertIrisPixels(range: 1.48...4, name: "hardware-range")
    }

    @MainActor
    func testAPRDET1006FineEditorRendersRequestedAndAppliedValues() throws {
        let image = try XCTUnwrap(ImageRenderer(content:
            CameraApertureEditor(value: .constant(2.21), range: 1.48...4, appliedValue: 2.20,
                title: "Aperture", accessibilityPrefix: "test.aperture")
                .padding(16).frame(width: 328).background(.black)
        ).uiImage)
        XCTAssertEqual(image.size.width, 328)
        XCTAssertGreaterThan(image.size.height, 100)
        XCTAssertLessThan(image.size.height, 240)
        attach(image, name: "APRDET1006-fine-editor")
    }

    @MainActor
    private func assertIrisPixels(range: ClosedRange<Double>, name: String) throws {
        var litPixels: [Int] = []
        for (label, value) in [("open", range.lowerBound), ("middle", (range.lowerBound + range.upperBound) / 2),
                               ("closed", range.upperBound)] {
            let image = try XCTUnwrap(ImageRenderer(content:
                CameraApertureIris(value: value, range: range).foregroundStyle(.yellow)
                    .frame(width: 96, height: 96).background(.black)
            ).uiImage)
            let cgImage = try XCTUnwrap(image.cgImage)
            XCTAssertEqual(cgImage.width, 96)
            XCTAssertEqual(cgImage.height, 96)
            var bytes = [UInt8](repeating: 0, count: 96 * 96 * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 96, height: 96,
                    bitsPerComponent: 8, bytesPerRow: 96 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 96, height: 96))
            }
            litPixels.append(stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] > 20 }.count)
            attach(image, name: "APRDET1006-\(name)-\(label)")
        }
        XCTAssertGreaterThan(litPixels[1], litPixels[0] + 200)
        XCTAssertGreaterThan(litPixels[2], litPixels[1] + 50)
        let readback = XCTAttachment(string: "range=\(range);blade-lit-pixels=open/middle/closed:\(litPixels)")
        readback.name = "APRDET1006-\(name)-pixel-readback"
        readback.lifetime = .keepAlways
        add(readback)
    }

    private func attach(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
