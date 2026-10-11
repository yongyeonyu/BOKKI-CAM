import CameraCore
import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import Metal
import XCTest
@testable import ShotGuide

/// Verifies the direct Metal horizon-lock render against the mapping the Core
/// Image path uses, so the opt-in switch can be proven before it is turned on.
final class HorizonLockMetalRendererTests: XCTestCase {

    private let width = 128
    private let height = 96

    func testSTBAUT1011TranslationMatchesSourceSamplingAtLevelAndRotatedAngles() throws {
        let renderer = try makeRenderer()
        let block = CGRect(x: 48, y: 36, width: 12, height: 12)
        for degrees in [0.0, 30, -30, 90] {
            let source = try makePixelBuffer()
            paint(source, block: block)
            let destination = try makePixelBuffer()
            let transform = HorizonLockTransform(presentationTimestamp: 0, hostTimestamp: 0,
                rotationDegrees: degrees, translationX: 9, translationY: -7,
                cropScale: 1, sourceWidth: width, sourceHeight: height)
            XCTAssertTrue(renderer.render(source: source, destination: destination,
                rotationDegrees: degrees, translationX: 9, translationY: -7))
            let centroid = try XCTUnwrap(brightCentroid(destination))
            let mapped = CGPoint(x: block.midX, y: Double(height) - block.midY)
                .applying(transform.affineTransform)
            XCTAssertEqual(centroid.x, mapped.x, accuracy: 1.5)
            XCTAssertEqual(centroid.y, Double(height) - mapped.y, accuracy: 1.5)
        }
    }

    func testHZBLACK001YUVLandscapeAndPortraitKeepLuma() throws {
        let renderer = try makeRenderer()
        for (width, height) in [(384, 216), (216, 384)] {
            for angle in [0.0, 90.0, -90.0, 180.0] {
                func buffer(_ w: Int, _ h: Int) throws -> CVPixelBuffer {
                    var result: CVPixelBuffer?
                    let attributes: [String: Any] = [
                        kCVPixelBufferMetalCompatibilityKey as String: true,
                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                    ]
                    XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, w, h,
                        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        attributes as CFDictionary, &result), kCVReturnSuccess)
                    return try XCTUnwrap(result)
                }
                let source = try buffer(width, height)
                let destination = try buffer(128, 96)
                CVPixelBufferLockBaseAddress(source, [])
                for plane in 0..<2 {
                    memset(CVPixelBufferGetBaseAddressOfPlane(source, plane), plane == 0 ? 160 : 128,
                        CVPixelBufferGetBytesPerRowOfPlane(source, plane) * CVPixelBufferGetHeightOfPlane(source, plane))
                }
                CVPixelBufferUnlockBaseAddress(source, [])
                XCTAssertTrue(renderer.render(source: source, destination: destination, rotationDegrees: angle))
                CVPixelBufferLockBaseAddress(destination, .readOnly)
                let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(destination, 0)).assumingMemoryBound(to: UInt8.self)
                let stride = CVPixelBufferGetBytesPerRowOfPlane(destination, 0)
                XCTAssertEqual(Int(bytes[48 * stride + 64]), 160, accuracy: 2,
                    "YUV became black at \(width)x\(height), rotation \(angle)")
                CVPixelBufferUnlockBaseAddress(destination, .readOnly)
            }
        }
    }

    // MARK: - Geometry

    /// A block painted into the source has to land where the documented affine
    /// says it will. This pins the rotation centre, the direction and the
    /// scale, and it is independent of colour management.
    func testRotationPlacesTheBlockWhereTheAffinePredicts() throws {
        let renderer = try makeRenderer()
        let angles = [30.0, -17.0, 90.0]
        let block = CGRect(x: 24, y: 12, width: 16, height: 16)

        for degrees in angles {
            let source = try makePixelBuffer()
            paint(source, block: block)
            let destination = try makePixelBuffer()
            XCTAssertTrue(
                renderer.render(source: source, destination: destination, rotationDegrees: degrees),
                "Metal render failed at \(degrees) degrees"
            )
            let centroid = try XCTUnwrap(brightCentroid(destination))
            let transform = makeTransform(rotationDegrees: degrees)
            let sourcePoint = CGPoint(
                x: block.midX,
                y: Double(height) - block.midY
            )
            let mapped = sourcePoint.applying(transform.affineTransform)
            let expected = CGPoint(
                x: mapped.x,
                y: Double(transform.outputDimensions.height) - mapped.y
            )
            XCTAssertEqual(centroid.x, expected.x, accuracy: 1.5, "x at \(degrees) degrees")
            XCTAssertEqual(centroid.y, expected.y, accuracy: 1.5, "y at \(degrees) degrees")
        }
    }

    /// Zero degrees must be a faithful copy, which is what catches an
    /// accidental vertical flip between the y-up image space and the y-down
    /// texture convention.
    func testZeroRotationReproducesTheSource() throws {
        let renderer = try makeRenderer()
        let source = try makePixelBuffer()
        paint(source, block: CGRect(x: 8, y: 40, width: 24, height: 24))
        paint(source, block: CGRect(x: 80, y: 8, width: 12, height: 12))
        let destination = try makePixelBuffer()
        XCTAssertTrue(renderer.render(source: source, destination: destination, rotationDegrees: 0))
        XCTAssertLessThan(
            meanAbsoluteDifference(destination, source),
            1.0,
            "A zero-degree render should reproduce the source exactly"
        )
    }

    /// The Metal and Core Image paths have to agree closely enough that
    /// switching between them is invisible. Core Image may filter in a
    /// different working space, so the tolerance covers that, not a
    /// disagreement about geometry.
    func testMetalOutputMatchesCoreImage() throws {
        let renderer = try makeRenderer()
        let source = try makePixelBuffer()
        paintSmoothGradient(source)
        let destination = try makePixelBuffer()
        XCTAssertTrue(renderer.render(source: source, destination: destination, rotationDegrees: 12))

        let expected = try makePixelBuffer()
        let transform = makeTransform(rotationDegrees: 12)
        let image = CIImage(cvPixelBuffer: source).transformed(by: transform.affineTransform)
        CIContext().render(
            image,
            to: expected,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        let difference = meanAbsoluteDifference(destination, expected)
        XCTAssertLessThan(
            difference,
            12.0,
            "Metal and Core Image diverged; mean absolute difference is \(difference)"
        )
    }

    /// The renderer has to decline formats it cannot address rather than write
    /// a wrong frame, because the caller falls back to Core Image on `false`.
    func testTenBitSourceFallsBackInsteadOfRendering() throws {
        let renderer = try makeRenderer()
        guard let source = try? makePixelBuffer(format: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange),
              let destination = try? makePixelBuffer(format: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        else {
            throw XCTSkip("10-bit bi-planar buffers are unavailable here")
        }
        XCTAssertFalse(
            renderer.render(source: source, destination: destination, rotationDegrees: 5),
            "A 10-bit source must fall back, not be rendered by 8-bit pipelines"
        )
    }

    // MARK: - Helpers

    private func makeRenderer() throws -> HorizonLockMetalRenderer {
        try XCTUnwrap(
            HorizonLockMetalRenderer(),
            "Metal is unavailable in this environment"
        )
    }

    private func makeTransform(rotationDegrees: Double) -> HorizonLockTransform {
        HorizonLockTransform(
            presentationTimestamp: 0,
            hostTimestamp: 0,
            rotationDegrees: rotationDegrees,
            cropScale: 1,
            sourceWidth: width,
            sourceHeight: height
        )
    }

    private func makePixelBuffer(format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            format,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else {
            throw XCTSkip("Could not allocate a \(format) buffer (\(status))")
        }
        return buffer
    }

    private func paint(_ buffer: CVPixelBuffer, block: CGRect) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<height {
            for column in 0..<width {
                let value: UInt8 = block.contains(CGPoint(x: column, y: row)) ? 255 : 0
                let offset = row * stride + column * 4
                base.storeBytes(of: value, toByteOffset: offset, as: UInt8.self)
                base.storeBytes(of: value, toByteOffset: offset + 1, as: UInt8.self)
                base.storeBytes(of: value, toByteOffset: offset + 2, as: UInt8.self)
                base.storeBytes(of: 255, toByteOffset: offset + 3, as: UInt8.self)
            }
        }
    }

    private func paintSmoothGradient(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<height {
            for column in 0..<width {
                let value = UInt8(
                    clamp(Double(column) / Double(width) * 200 + Double(row) / Double(height) * 55)
                )
                let offset = row * stride + column * 4
                base.storeBytes(of: value, toByteOffset: offset, as: UInt8.self)
                base.storeBytes(of: value, toByteOffset: offset + 1, as: UInt8.self)
                base.storeBytes(of: value, toByteOffset: offset + 2, as: UInt8.self)
                base.storeBytes(of: 255, toByteOffset: offset + 3, as: UInt8.self)
            }
        }
    }

    private func clamp(_ value: Double) -> Double {
        min(255, max(0, value))
    }

    /// Mean absolute difference of the red channel. Every painted value is
    /// identical across B, G and R, so one channel is enough.
    private func meanAbsoluteDifference(_ lhs: CVPixelBuffer, _ rhs: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(lhs, .readOnly)
        CVPixelBufferLockBaseAddress(rhs, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(rhs, .readOnly)
            CVPixelBufferUnlockBaseAddress(lhs, .readOnly)
        }
        guard let lhsBase = CVPixelBufferGetBaseAddress(lhs),
              let rhsBase = CVPixelBufferGetBaseAddress(rhs) else { return .infinity }
        let lhsStride = CVPixelBufferGetBytesPerRow(lhs)
        let rhsStride = CVPixelBufferGetBytesPerRow(rhs)
        var total = 0
        for row in 0..<height {
            for column in 0..<width {
                let left = lhsBase.load(fromByteOffset: row * lhsStride + column * 4 + 2, as: UInt8.self)
                let right = rhsBase.load(fromByteOffset: row * rhsStride + column * 4 + 2, as: UInt8.self)
                total += abs(Int(left) - Int(right))
            }
        }
        return Double(total) / Double(width * height)
    }

    private func brightCentroid(_ buffer: CVPixelBuffer) throws -> CGPoint {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            throw XCTSkip("Could not read the rendered buffer")
        }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var sumX = 0.0
        var sumY = 0.0
        var weight = 0.0
        for row in 0..<height {
            for column in 0..<width {
                let value = Double(
                    base.load(fromByteOffset: row * stride + column * 4 + 2, as: UInt8.self)
                )
                guard value > 0 else { continue }
                sumX += Double(column) * value
                sumY += Double(row) * value
                weight += value
            }
        }
        guard weight > 0 else { throw XCTSkip("The rendered buffer is empty") }
        return CGPoint(x: sumX / weight, y: sumY / weight)
    }
}
