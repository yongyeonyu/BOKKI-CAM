import XCTest
@testable import CameraHardwareKit

final class CameraDeviceFormatSnapshotTests: XCTestCase {
    func testBuilderPreservesNativeFormatAndFrameRangeOrder() {
        var builder = makeBuilder()
        builder.append(makeFacts(
            order: 2,
            width: 3_840,
            height: 2_160,
            frameRateRanges: [
                .init(minimumFrameRate: 30, maximumFrameRate: 60),
                .init(minimumFrameRate: 24, maximumFrameRate: 30)
            ],
            photoDimensions: [.init(width: 4_032, height: 3_024)],
            supportsHDR: true
        ))
        builder.append(makeFacts(
            order: 5,
            width: 1_920,
            height: 1_080,
            frameRateRanges: [.init(minimumFrameRate: 15, maximumFrameRate: 30)],
            photoDimensions: [.init(width: 6_048, height: 4_032)],
            supportsMultiCam: true
        ))

        let snapshot = builder.build()

        XCTAssertEqual(snapshot.formats.map(\.deviceOrder), [2, 5])
        XCTAssertEqual(
            snapshot.formats[0].frameRateRanges.map(\.minimumFrameRate),
            [30, 24]
        )
        XCTAssertEqual(
            snapshot.sensorRegistryDescriptor.formats.map(\.id),
            ["format-2-3840x2160-60.0", "format-5-1920x1080-30.0"]
        )
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.formats[0].minimumFrameRate, 24)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.formats[0].maximumFrameRate, 60)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.minimumFrameRate, 15)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumFrameRate, 60)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumWidth, 3_840)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumHeight, 2_160)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumPhotoWidth, 6_048)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumPhotoHeight, 4_032)
        XCTAssertTrue(snapshot.sensorRegistryDescriptor.supportsHDR)
        XCTAssertTrue(snapshot.sensorRegistryDescriptor.supportsMultiCam)
        XCTAssertEqual(
            snapshot.supportedPhotoDimensions,
            [.init(width: 4_032, height: 3_024), .init(width: 6_048, height: 4_032)]
        )
    }

    func testFormatsWithoutFrameRangesStillContributePhotoAndDeviceCapabilities() {
        var builder = makeBuilder()
        builder.append(makeFacts(
            order: 0,
            width: 4_000,
            height: 3_000,
            photoDimensions: [
                .init(width: 8_000, height: 6_000),
                .init(width: 6_000, height: 8_000),
                .init(width: 0, height: 4_000)
            ],
            supportsHDR: true,
            supportsDepth: true,
            supportsMultiCam: true,
            supportsHighPhotoQuality: true
        ))

        let snapshot = builder.build()

        XCTAssertTrue(snapshot.sensorRegistryDescriptor.formats.isEmpty)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.minimumFrameRate, 0)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumFrameRate, 0)
        XCTAssertTrue(snapshot.sensorRegistryDescriptor.supportsHDR)
        XCTAssertTrue(snapshot.sensorRegistryDescriptor.supportsDepth)
        XCTAssertTrue(snapshot.sensorRegistryDescriptor.supportsMultiCam)
        XCTAssertTrue(snapshot.supportsHighPhotoQuality)
        XCTAssertEqual(snapshot.maximumPhotoDimensions, .init(width: 8_000, height: 6_000))
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumPhotoWidth, 8_000)
        XCTAssertEqual(snapshot.sensorRegistryDescriptor.maximumPhotoHeight, 8_000)
        XCTAssertEqual(snapshot.supportedPhotoDimensions.count, 3)
    }

    private func makeBuilder() -> CameraDeviceFormatSnapshotBuilder {
        CameraDeviceFormatSnapshotBuilder(
            deviceID: "back-wide",
            position: "back",
            sensorKind: "wide",
            deviceType: "wide-angle",
            isVirtualDevice: false
        )
    }

    private func makeFacts(
        order: Int,
        width: Int,
        height: Int,
        frameRateRanges: [CameraDeviceFrameRateRange] = [],
        photoDimensions: [CameraDevicePhotoDimensions] = [],
        pixelFormatType: UInt32 = 0,
        supportsHDR: Bool = false,
        supportsDepth: Bool = false,
        supportsMultiCam: Bool = false,
        supportsHighPhotoQuality: Bool = false,
        supportsCinematicVideo: Bool = false,
        supportsSpatialVideo: Bool = false,
        minimumSimulatedAperture: Float = 0,
        maximumSimulatedAperture: Float = 0,
        defaultSimulatedAperture: Float = 0,
        minimumCinematicZoomFactor: Double = 0,
        maximumCinematicZoomFactor: Double = 0,
        cinematicFrameRateRange: CameraDeviceFrameRateRange? = nil
    ) -> CameraDeviceFormatFacts {
        CameraDeviceFormatFacts(
            deviceOrder: order,
            width: width,
            height: height,
            frameRateRanges: frameRateRanges,
            photoDimensions: photoDimensions,
            pixelFormatType: pixelFormatType,
            supportsHDR: supportsHDR,
            supportsDepth: supportsDepth,
            supportsMultiCam: supportsMultiCam,
            supportsHighPhotoQuality: supportsHighPhotoQuality,
            supportsCinematicVideo: supportsCinematicVideo,
            supportsSpatialVideo: supportsSpatialVideo,
            minimumSimulatedAperture: minimumSimulatedAperture,
            maximumSimulatedAperture: maximumSimulatedAperture,
            defaultSimulatedAperture: defaultSimulatedAperture,
            minimumCinematicZoomFactor: minimumCinematicZoomFactor,
            maximumCinematicZoomFactor: maximumCinematicZoomFactor,
            cinematicFrameRateRange: cinematicFrameRateRange
        )
    }
}
