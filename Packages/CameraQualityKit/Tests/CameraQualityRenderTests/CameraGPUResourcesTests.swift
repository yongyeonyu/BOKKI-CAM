import CoreVideo
import Metal
import XCTest
@testable import CameraQualityRender

final class CameraGPUResourcesTests: XCTestCase {
    func testARCHHW1031SharedResourcesAreOneInstanceOnOneDevice() throws {
        let shared = try XCTUnwrap(CameraGPUResources.shared, "Metal unavailable on this host")
        XCTAssertTrue(CameraGPUResources.shared === shared)
        let a = try XCTUnwrap(shared.makeCommandQueue(label: "a"))
        let b = try XCTUnwrap(shared.makeCommandQueue(label: "b"))
        // Each feature gets its own queue, all on the shared device.
        XCTAssertFalse(a === b)
        XCTAssertEqual(a.device.registryID, shared.device.registryID)
        XCTAssertEqual(b.label, "b")
    }

    func testARCHHW1031WarmUpCompilesEveryKernelOnce() throws {
        let resources = try XCTUnwrap(CameraGPUResources(), "Metal unavailable on this host")
        XCTAssertEqual(try resources.warmUpKernels(), CameraMetalImageFunction.allCases.count)
        // A second warm-up reuses the cached pipelines and still succeeds.
        let start = Date()
        XCTAssertEqual(try resources.warmUpKernels(), CameraMetalImageFunction.allCases.count)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }

    func testARCHHW1031NoDeviceMeansNoResources() {
        XCTAssertNil(CameraGPUResources(device: nil))
    }

    func testENGV2GPU01EachRoleIsOneSharedContext() throws {
        let shared = try XCTUnwrap(CameraGPUResources.shared, "Metal unavailable on this host")
        XCTAssertTrue(shared.ciContext(.realtime) === shared.ciContext)
        var seen: [ObjectIdentifier] = []
        for role in CameraCIContextRole.allCases {
            let context = shared.ciContext(role)
            XCTAssertTrue(CameraGPUResources.context(role) === context, "\(role)")
            XCTAssertTrue(shared.ciContext(role) === context, "\(role) must not be rebuilt per call")
            seen.append(ObjectIdentifier(context))
        }
        XCTAssertEqual(Set(seen).count, CameraCIContextRole.allCases.count)
    }

    func testENGV2GPU01TextureFromBiplanarBufferUsesPlaneSize() throws {
        let resources = try XCTUnwrap(CameraGPUResources(), "Metal unavailable on this host")
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]]
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                           attributes as CFDictionary, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        let luma = try XCTUnwrap(resources.makeTexture(from: pixels, pixelFormat: .r8Unorm, planeIndex: 0))
        let chroma = try XCTUnwrap(resources.makeTexture(from: pixels, pixelFormat: .rg8Unorm, planeIndex: 1))
        XCTAssertEqual([luma.texture.width, luma.texture.height], [64, 48])
        XCTAssertEqual([chroma.texture.width, chroma.texture.height], [32, 24])
        resources.flushTextureCache()
    }

    func testENGV2GPU01BackgroundWarmUpRunsOnce() throws {
        let resources = try XCTUnwrap(CameraGPUResources(), "Metal unavailable on this host")
        let done = expectation(description: "warm-up")
        resources.warmUpKernelsInBackground { result in
            XCTAssertEqual(try? result.get(), CameraMetalImageFunction.allCases.count)
            done.fulfill()
        }
        resources.warmUpKernelsInBackground { _ in XCTFail("second warm-up must not run") }
        wait(for: [done], timeout: 30)
    }
}
