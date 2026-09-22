import CoreImage
import CoreVideo
import XCTest
import CameraMediaProcessing

final class PortraitLightingRendererTests: XCTestCase {
    func testEffectsUseDepthAndZeroIntensityPreservesSource() throws {
        let left = CIImage(color: CIColor(red: 0.75, green: 0.16, blue: 0.10))
            .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        let right = CIImage(color: CIColor(red: 0.10, green: 0.20, blue: 0.75))
            .cropped(to: CGRect(x: 32, y: 0, width: 32, height: 32))
        let source = right.composited(over: left)
        let depth = try makeDepthBuffer(width: 64, height: 32)

        let zero = PortraitLightingRenderer.render(
            image: source,
            effect: .stage,
            intensity: 0,
            depthPixelBuffer: depth
        )
        XCTAssertFalse(zero.status.applied)
        XCTAssertEqual(try pixel(from: zero.image, at: CGPoint(x: 8, y: 8)),
                       try pixel(from: source, at: CGPoint(x: 8, y: 8)))

        for effect in PortraitLightingEffect.allCases.dropFirst() {
            let result = PortraitLightingRenderer.render(
                image: source,
                effect: effect,
                intensity: 1,
                depthPixelBuffer: depth
            )
            XCTAssertTrue(result.status.applied, effect.rawValue)
            XCTAssertEqual(result.status.maskSource, .depth)
            XCTAssertNil(result.status.unavailableReason)
            XCTAssertNotEqual(
                try pixel(from: result.image, at: CGPoint(x: 8, y: 8)),
                try pixel(from: source, at: CGPoint(x: 8, y: 8)),
                effect.rawValue
            )
        }
    }

    func testPreviewMaskMatchesDepthPathWithoutRunningVision() throws {
        let source = CIImage(color: CIColor(red: 0.6, green: 0.3, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 32))
        let depth = try makeDepthBuffer(width: 64, height: 32)
        let background = try XCTUnwrap(CameraMaskCompositor.depthBackgroundMask(
            CIImage(cvPixelBuffer: depth),
            threshold: 0.5,
            isDisparity: false,
            to: source.extent
        ))

        for effect in PortraitLightingEffect.allCases {
            let saved = PortraitLightingRenderer.render(
                image: source,
                effect: effect,
                intensity: 0.7,
                depthPixelBuffer: depth
            )
            let preview = PortraitLightingRenderer.render(
                image: source,
                effect: effect,
                intensity: 0.7,
                personMask: background.applyingFilter("CIColorInvert")
            )
            for x in [8, 30, 34, 56] {
                XCTAssertEqual(
                    try pixel(from: saved.image, at: CGPoint(x: x, y: 16)),
                    try pixel(from: preview.image, at: CGPoint(x: x, y: 16)),
                    effect.rawValue
                )
            }
        }
    }

    func testInvalidImageReportsUnavailableReason() {
        let result = PortraitLightingRenderer.render(
            image: CIImage.empty(),
            effect: .studio,
            intensity: 1
        )

        XCTAssertFalse(result.status.applied)
        XCTAssertEqual(result.status.unavailableReason, .invalidSource)
    }

    private func makeDepthBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_OneComponent8,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
            .assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                base[y * bytesPerRow + x] = x < width / 2 ? 0 : 255
            }
        }
        return buffer
    }

    private func pixel(from image: CIImage, at point: CGPoint) throws -> [UInt8] {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.cacheIntermediates: false]).render(
            image,
            toBitmap: &bytes,
            rowBytes: 4,
            bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return bytes
    }
}
