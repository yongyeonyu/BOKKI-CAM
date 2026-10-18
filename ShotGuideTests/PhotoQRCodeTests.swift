import CameraCore
import ImagePipeline
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import XCTest
@testable import ShotGuide

/// QRPHOTO106: real Vision decoding on the device; generated images do not
/// create/delete Photos items or open an external website during testing.
@MainActor
final class PhotoQRCodeTests: XCTestCase {
    func testVisionReadsQRCodeInEveryImageOrientation() async throws {
        let image = try qrImage("https://example.com/qr?photo=1#result")
        let scanner = PhotoQRCodeScanner.shared
        var durations: [String: Double] = [:]
        for orientation in [CGImagePropertyOrientation.up, .down, .left, .right,
                            .upMirrored, .downMirrored, .leftMirrored, .rightMirrored] {
            let started = ProcessInfo.processInfo.systemUptime
            let contents = try await scanner.scan(.image(try XCTUnwrap(image.cgImage), orientation))
            durations[String(orientation.rawValue)] = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            XCTAssertEqual(contents, ["https://example.com/qr?photo=1#result"], "orientation \(orientation.rawValue)")
        }
        attachJSON(durations, name: "QRPHOTO106-orientation-timing-ms")
    }

    func testVisionReadsEncodedPhotoAndMultipleCodesWithoutDuplicates() async throws {
        let first = try qrImage("https://example.com/first")
        let second = try qrImage("https://example.org/second")
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 1_400, height: 900), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 1_400, height: 900))
            first.draw(in: CGRect(x: 70, y: 200, width: 480, height: 480))
            second.draw(in: CGRect(x: 800, y: 200, width: 480, height: 480))
        }
        let source = PhotoQRCodeScanner.Source.data(try XCTUnwrap(photo.jpegData(compressionQuality: 0.85)), .up)
        let codes = try await PhotoQRCodeScanner.shared.scan(source)
        XCTAssertEqual(Set(codes), Set(["https://example.com/first", "https://example.org/second"]))
        let attachment = XCTAttachment(image: photo); attachment.name = "QRPHOTO106-multiple-QR-photo"
        attachment.lifetime = .keepAlways; add(attachment)
    }

    func testNoQRCodeAndNonLinkContentsAreDistinguished() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 480)).image { context in
            UIColor.gray.setFill(); context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        }
        let empty = try await PhotoQRCodeScanner.shared.scan(.image(try XCTUnwrap(image.cgImage), .up))
        XCTAssertTrue(empty.isEmpty)
        let text = "WIFI:T:WPA;S:local-network;P:sample;;"
        let codes = try await PhotoQRCodeScanner.shared.scan(.image(try XCTUnwrap(qrImage(text).cgImage), .up))
        let items = PhotoQRCodePayload.unique(codes)
        XCTAssertEqual(items.first?.text, text)
        XCTAssertNil(items.first?.url)
    }

    private func qrImage(_ text: String) throws -> UIImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8); filter.correctionLevel = "M"
        let output = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let cg = try XCTUnwrap(CIContext().createCGImage(output, from: output.extent))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 700, height: 700), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 700, height: 700))
            context.cgContext.interpolationQuality = .none
            UIImage(cgImage: cg).draw(in: CGRect(x: 70, y: 70, width: 560, height: 560))
        }
    }

    private func attachJSON(_ value: Any, name: String) {
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
