import CoreImage
import CameraContracts
import CameraLUTCore
import XCTest
@testable import CameraMediaProcessing

final class CameraMaskCompositorTests: XCTestCase {
    func testBackgroundMaskSelectionReturnsNilWhenNoMaskIsAvailable() {
        XCTAssertNil(CameraMaskCompositor.selectBackgroundMask(
            depthMask: nil,
            portraitEffectsMatteMask: nil,
            visionMask: nil
        ))
    }

    func testBackgroundMaskSelectionPrefersDepthAndDoesNotRequestVision() {
        let depthMask = CIImage(color: .white)
        let matteMask = CIImage(color: .black)
        var visionRequested = false

        let resolved = CameraMaskCompositor.selectBackgroundMask(
            depthMask: depthMask,
            portraitEffectsMatteMask: matteMask,
            visionMask: {
                visionRequested = true
                return nil
            }()
        )

        XCTAssertEqual(resolved?.source, "avdepthdata")
        XCTAssertTrue(resolved?.mask === depthMask)
        XCTAssertFalse(visionRequested)
    }

    func testBackgroundMaskSelectionUsesPortraitThenVisionFallback() {
        let matteMask = CIImage(color: .black)
        let visionMask = CIImage(color: .white)
        var visionRequested = false

        let matteResolution = CameraMaskCompositor.selectBackgroundMask(
            depthMask: nil,
            portraitEffectsMatteMask: matteMask,
            visionMask: {
                visionRequested = true
                return visionMask
            }()
        )

        XCTAssertEqual(matteResolution?.source, "portrait_effects_matte")
        XCTAssertTrue(matteResolution?.mask === matteMask)
        XCTAssertFalse(visionRequested)

        let visionResolution = CameraMaskCompositor.selectBackgroundMask(
            depthMask: nil,
            portraitEffectsMatteMask: nil,
            visionMask: {
                visionRequested = true
                return visionMask
            }()
        )

        XCTAssertEqual(visionResolution?.source, "vision_person_segmentation")
        XCTAssertTrue(visionResolution?.mask === visionMask)
        XCTAssertTrue(visionRequested)
    }

    func testDepthMaskCompositesOnlyTheFarBackgroundForDepthAndDisparity() throws {
        let extent = CGRect(x: 0, y: 0, width: 64, height: 8)
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: extent)
        let filtered = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: extent)

        for isDisparity in [false, true] {
            let nearValue: CGFloat = isDisparity ? 0.75 : 0.25
            let farValue: CGFloat = isDisparity ? 0.25 : 0.75
            let near = CIImage(color: CIColor(red: nearValue, green: nearValue, blue: nearValue))
                .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 8))
            let far = CIImage(color: CIColor(red: farValue, green: farValue, blue: farValue))
                .cropped(to: CGRect(x: 32, y: 0, width: 32, height: 8))
            let depth = near.composited(over: far)
            let mask = try XCTUnwrap(CameraMaskCompositor.depthBackgroundMask(
                depth,
                threshold: 0.5,
                isDisparity: isDisparity,
                to: extent
            ))
            let result = try XCTUnwrap(CameraMaskCompositor.blendedImage(
                source: source,
                filtered: filtered,
                backgroundMask: mask
            ))
            let nearPixel = try pixel(from: result, at: CGPoint(x: 8, y: 4))
            let farPixel = try pixel(from: result, at: CGPoint(x: 56, y: 4))
            XCTAssertGreaterThan(Int(nearPixel[0]), Int(nearPixel[2]) + 50)
            XCTAssertGreaterThan(Int(farPixel[2]), Int(farPixel[0]) + 50)
        }
    }

    func testNormalizedMaskMovesAndScalesToSourceExtent() throws {
        let sourceExtent = CGRect(x: 10, y: 20, width: 8, height: 4)
        let input = CIImage(color: .white).cropped(to: CGRect(x: 40, y: 50, width: 2, height: 2))
        let mask = CameraMaskCompositor.normalizedMask(input, to: sourceExtent)
        XCTAssertEqual(mask.extent, sourceExtent)
        let center = try pixel(from: mask, at: CGPoint(x: 13, y: 21))
        XCTAssertGreaterThan(center[0], 240)
        XCTAssertGreaterThan(center[1], 240)
        XCTAssertGreaterThan(center[2], 240)
    }

    func testDepthMaskRejectsInvalidThreshold() {
        let depth = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        XCTAssertNil(CameraMaskCompositor.depthBackgroundMask(
            depth,
            threshold: .nan,
            isDisparity: false,
            to: depth.extent
        ))
    }

    func testPORMAT1003PortraitOutlineUsesSemanticMaskWithoutDepthIslands() throws {
        let extent = CGRect(x: 0, y: 0, width: 128, height: 64)
        let semantic = CIImage(color: .white).cropped(to: CGRect(x: 64, y: 0, width: 64, height: 64))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        // A missing/falsely-near depth patch in the background is not a person.
        let far = CIImage(color: CIColor(red: 0.9, green: 0.9, blue: 0.9)).cropped(to: extent)
        let hole = CIImage(color: .black).cropped(to: CGRect(x: 80, y: 8, width: 32, height: 48))
        let invalidDepth = hole.composited(over: far)
        let legacy = try XCTUnwrap(CameraMaskCompositor.depthBackgroundMask(invalidDepth,
            threshold: 0.5, isDisparity: false, to: extent))
        let resolved = try XCTUnwrap(CameraMaskCompositor.selectPortraitBackgroundMask(
            portraitEffectsMatteMask: nil, visionMask: semantic))
        XCTAssertEqual(resolved.source, .personSegmentation)
        XCTAssertGreaterThan(try pixel(from: resolved.mask, at: CGPoint(x: 96, y: 32))[0], 240)
        XCTAssertLessThan(try pixel(from: resolved.mask, at: CGPoint(x: 32, y: 32))[0], 15)
        XCTAssertGreaterThan(try pixel(from: resolved.mask, at: CGPoint(x: 96, y: 32))[0],
            try pixel(from: legacy, at: CGPoint(x: 96, y: 32))[0] + 200)
        var invoked = false
        let matte = CameraMaskCompositor.selectPortraitBackgroundMask(portraitEffectsMatteMask: semantic,
            visionMask: { invoked = true; return nil }())
        XCTAssertEqual(matte?.source, .portraitEffectsMatte)
        XCTAssertFalse(invoked, "A native person matte should avoid an unnecessary Vision request")
        XCTAssertNil(CameraMaskCompositor.selectPortraitBackgroundMask(portraitEffectsMatteMask: nil, visionMask: nil))
    }

    func testRegionalRendererAppliesPersonAndBackgroundLooksSeparately() throws {
        let personCube = try solidCube(identifier: "person-blue", red: 0, green: 0, blue: 1)
        let backgroundCube = try solidCube(identifier: "background-green", red: 0, green: 1, blue: 0)
        let extent = CGRect(x: 0, y: 0, width: 64, height: 8)
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: extent)
        let personMask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 8))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 32, y: 0, width: 32, height: 8)))

        let result = try XCTUnwrap(CameraRegionalLUTRenderer.render(
            source: source,
            snapshot: RegionLUTSnapshot(
                person: personCube,
                personIntensity: 1,
                background: backgroundCube,
                backgroundIntensity: 1
            ),
            personMask: personMask,
            colorContract: .displayP3SDR
        ))

        let personPixel = try pixel(from: result, at: CGPoint(x: 8, y: 4))
        let backgroundPixel = try pixel(from: result, at: CGPoint(x: 56, y: 4))
        XCTAssertGreaterThan(Int(personPixel[2]), Int(personPixel[1]) + 60)
        XCTAssertGreaterThan(Int(backgroundPixel[1]), Int(backgroundPixel[2]) + 60)
    }

    func testRegionalRendererUsesBackgroundLookForEmptyPersonMask() throws {
        let personCube = try solidCube(identifier: "person-blue", red: 0, green: 0, blue: 1)
        let backgroundCube = try solidCube(identifier: "background-green", red: 0, green: 1, blue: 0)
        let extent = CGRect(x: 0, y: 0, width: 32, height: 8)
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: extent)
        let emptyPersonMask = CIImage(color: .black).cropped(to: extent)

        let result = try XCTUnwrap(CameraRegionalLUTRenderer.render(
            source: source,
            snapshot: RegionLUTSnapshot(
                person: personCube,
                personIntensity: 1,
                background: backgroundCube,
                backgroundIntensity: 1
            ),
            personMask: emptyPersonMask,
            colorContract: .displayP3SDR
        ))

        let pixel = try pixel(from: result, at: CGPoint(x: 16, y: 4))
        XCTAssertGreaterThan(Int(pixel[1]), Int(pixel[2]) + 60)
    }

    private func solidCube(
        identifier: String,
        red: Double,
        green: Double,
        blue: Double
    ) throws -> CubeLUT {
        let row = "\(red) \(green) \(blue)"
        return try CubeLUTParser().parse(
            "LUT_3D_SIZE 2\n" + Array(repeating: row, count: 8).joined(separator: "\n"),
            identifier: identifier
        )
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
