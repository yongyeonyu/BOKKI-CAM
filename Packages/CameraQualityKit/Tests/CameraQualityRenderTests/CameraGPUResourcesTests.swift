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
}
