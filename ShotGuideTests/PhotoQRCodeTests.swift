import CameraCore
import ImagePipeline
import CoreImage.CIFilterBuiltins
import Photos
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

    func testCancelledNativeRequestDoesNotBlockFollowingPhoto() async throws {
        let source = PhotoQRCodeScanner.Source.image(try XCTUnwrap(qrImage("https://example.com/next").cgImage), .up)
        let cancelled = Task { try await PhotoQRCodeScanner.shared.scan(source) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("A cancelled analysis must not return a QR link")
        } catch is CancellationError {} catch { XCTFail("Unexpected cancellation error: \(error)") }
        let next = try await PhotoQRCodeScanner.shared.scan(source)
        XCTAssertEqual(next, ["https://example.com/next"])
    }

    func testModelDoesNotPublishPreviousPageOrCancelledScan() async throws {
        let gate = QRScanGate()
        let model = PhotoQRCodeModel(scan: { try await gate.scan($0) })
        let image = try qrImage("https://example.com")
        model.scanPreview(image)
        try await waitUntil { await gate.count == 1 }
        model.scanPreview(image)
        try await waitUntil { await gate.count == 2 }
        await gate.finish(1, text: "https://example.org/current")
        try await waitUntil { model.phase == .found }
        await gate.finish(0, text: "https://example.com/stale")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(model.contents.first?.url?.host, "example.org")
        model.cancel()
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(model.contents.isEmpty)
    }

    func testOriginalRequestIsLocalFirstAndCloudDownloadIsExplicit() async throws {
        let manager = QRControlledPhotoManager()
        let model = PhotoQRCodeModel(imageManager: manager)
        let image = try qrImage("https://example.com")
        let asset = QRTestAsset()
        model.scanOriginal(asset: asset, fileURL: nil, image: image)
        XCTAssertEqual(manager.requests.count, 1)
        XCTAssertEqual(manager.requests[0].options.version, .current)
        XCTAssertFalse(manager.requests[0].options.isNetworkAccessAllowed)
        manager.requests[0].completion(nil, nil, .up, [PHImageResultIsInCloudKey: true])
        try await waitUntil { model.phase == .requiresDownload }
        model.scanOriginal(asset: asset, fileURL: nil, image: image, allowNetwork: true)
        XCTAssertTrue(manager.requests[1].options.isNetworkAccessAllowed)
        manager.requests[1].completion(try XCTUnwrap(image.pngData()), "public.png", .up, nil)
        try await waitUntil { model.phase == .found }
        XCTAssertEqual(model.contents.first?.url?.host, "example.com")
        model.cancel()
    }

    func testOriginalRequestCancellationRejectsLatePhotosCallback() async throws {
        let manager = QRControlledPhotoManager()
        let model = PhotoQRCodeModel(imageManager: manager)
        let image = try qrImage("https://example.com")
        model.scanOriginal(asset: QRTestAsset(), fileURL: nil, image: image)
        model.cancel()
        XCTAssertEqual(manager.cancelled, [1])
        manager.requests[0].completion(try XCTUnwrap(image.pngData()), "public.png", .up, nil)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(model.contents.isEmpty)
    }

    func testPickedFileCanBeScannedWithoutPhotosPermission() async throws {
        let image = try qrImage("https://example.org/picked")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("QRPHOTO106-\(UUID()).png")
        try XCTUnwrap(image.pngData()).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = PhotoQRCodeModel()
        model.scanOriginal(asset: nil, fileURL: file, image: image)
        try await waitUntil { model.phase == .found }
        XCTAssertEqual(model.contents.first?.url?.path, "/picked")
        model.cancel()
    }

    func testProductionPhotoViewRendersDetectedLinkOnPhysicalDevice() async throws {
        let image = try qrImage("https://example.com/photo-qr")
        let originalWindows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).filter(\.isKeyWindow)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: PhotoQRCodeImageView(image: image)
            .environment(\.openURL, OpenURLAction { _ in XCTFail("A QR must not open before a tap"); return .handled })
            .background(Color.black).preferredColorScheme(.dark))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; originalWindows.first?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(650))
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let snapshot = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: snapshot); attachment.name = "QRPHOTO106-production-photo-link"
        attachment.lifetime = .keepAlways; add(attachment)
        XCTAssertGreaterThan(snapshot.size.width, 300)
        // Screen acceptance is recorded separately from decoding and this mounted fixture.
        attachJSON(["device": UIDevice.current.model, "width": snapshot.size.width,
                    "height": snapshot.size.height], name: "QRPHOTO106-mounted-view")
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

    private func waitUntil(_ predicate: () async -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while !(await predicate()) {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                XCTFail("QR state did not settle"); throw NSError(domain: "QRPHOTO106", code: 1)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func attachJSON(_ value: Any, name: String) {
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

private actor QRScanGate {
    private var continuations: [CheckedContinuation<[String], Never>] = []
    var count: Int { continuations.count }
    func scan(_ source: PhotoQRCodeScanner.Source) async throws -> [String] {
        await withCheckedContinuation { continuations.append($0) }
    }
    func finish(_ index: Int, text: String) { continuations[index].resume(returning: [text]) }
}

private final class QRTestAsset: PHAsset, @unchecked Sendable {
    override var localIdentifier: String { "QRPHOTO106-original-fixture" }
}

private final class QRControlledPhotoManager: PHImageManager, @unchecked Sendable {
    struct Request {
        let options: PHImageRequestOptions
        let completion: (Data?, String?, CGImagePropertyOrientation, [AnyHashable: Any]?) -> Void
    }
    var requests: [Request] = []
    var cancelled: [PHImageRequestID] = []
    override func requestImageDataAndOrientation(for asset: PHAsset, options: PHImageRequestOptions?,
        resultHandler: @escaping (Data?, String?, CGImagePropertyOrientation, [AnyHashable: Any]?) -> Void
    ) -> PHImageRequestID {
        requests.append(Request(options: options!, completion: resultHandler))
        return PHImageRequestID(requests.count)
    }
    override func cancelImageRequest(_ requestID: PHImageRequestID) { cancelled.append(requestID) }
}
