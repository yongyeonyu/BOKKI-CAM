import CameraCore
import Foundation
import MultiCameraModeRuntime
@testable import ShotGuide
import XCTest

// RFC0081006: conversion fixtures preserve selected values without starting a graph.
final class DualCaptureConfigurationMappingTests: XCTestCase {
    func testAppRoundtripPreservesIndependentRoleGeometryFPSAndQuality() {
        for (index, codec) in CaptureVideoCodec.allCases.enumerated() {
            for mode in MultiCamProcessingMode.allCases {
                let configuration = DualCaptureVideoConfiguration(
                    resolution: .automatic, frameRate: 59.94,
                    frontResolution: CaptureVideoResolution(width: 1920, height: 1440),
                    frontFrameRate: 23.976, backResolution: .uhd4K, backFrameRate: 29.97,
                    codec: codec, hdrEnabled: index.isMultiple(of: 2),
                    performancePolicy: VideoPerformancePolicy.allCases[index % VideoPerformancePolicy.allCases.count],
                    encodingQuality: VideoEncodingQualityFloor.allCases[index % VideoEncodingQualityFloor.allCases.count],
                    encoderTopology: DualEncoderTopology.allCases[index % DualEncoderTopology.allCases.count],
                    processingMode: mode, mainPane: .front)
                XCTAssertEqual(configuration.multiCameraRuntimeValue.dualCaptureValue, configuration)
            }
        }
    }

    func testRuntimeRoundtripPreservesEverySelectedField() {
        let configuration = MultiCameraCaptureConfiguration(
            resolution: MultiCameraCaptureResolution(width: 4032, height: 3024),
            frameRate: 59.94,
            frontResolution: .hd1080, frontFrameRate: 23.976,
            backResolution: .uhd4K, backFrameRate: 29.97,
            codec: .av1Experimental, hdrEnabled: true,
            performancePolicy: .manual, encodingQuality: .economy,
            encoderTopology: .softwareHardware, processingMode: .softwareAndHardware,
            mainPane: .front)
        XCTAssertEqual(configuration.dualCaptureValue.multiCameraRuntimeValue, configuration)
    }

    func testNilOverridesAndExplicitAutomaticSelectionsStayDistinct() {
        let inherited = DualCaptureVideoConfiguration.default1080p30.multiCameraRuntimeValue.dualCaptureValue
        XCTAssertNil(inherited.frontResolution)
        XCTAssertNil(inherited.frontFrameRate)
        XCTAssertNil(inherited.backResolution)
        XCTAssertNil(inherited.backFrameRate)
        XCTAssertEqual(inherited.processingMode, .hardwareOnly)

        let automatic = DualCaptureVideoConfiguration(resolution: .hd1080, frameRate: 30,
            frontResolution: .automatic, frontFrameRate: 0,
            backResolution: .automatic, backFrameRate: 0, codec: .hevc)
        let restored = automatic.multiCameraRuntimeValue.dualCaptureValue
        XCTAssertEqual(restored, automatic)
        XCTAssertNotEqual(restored, inherited)
        XCTAssertEqual(restored.frontResolution, .automatic)
        XCTAssertEqual(restored.frontFrameRate, 0)
    }

    func testVideoOptionsKeepNativeRasterAndFractionalFrameRate() {
        let option = DualCaptureVideoOption(resolution: .uhd4K, frameRate: 23.976,
            width: 4032, height: 3024)
        XCTAssertEqual(option.multiCameraRuntimeValue.dualCaptureValue, option)
        let runtime = MultiCameraVideoOption(resolution: .automatic, frameRate: 59.94,
            width: 1920, height: 1440)
        XCTAssertEqual(runtime.dualCaptureValue.multiCameraRuntimeValue, runtime)
    }

    func testUnknownPersistedProcessingModeFailsInsteadOfResettingTheSelection() throws {
        let configuration = DualCaptureVideoConfiguration(resolution: .uhd4K, frameRate: 59.94,
            codec: .hevc, processingMode: .softwareAndHardware)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(configuration)) as? [String: Any])
        object["processingMode"] = "future_mode"
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(DualCaptureVideoConfiguration.self, from: data))
        XCTAssertThrowsError(try JSONDecoder().decode(MultiCameraCaptureConfiguration.self, from: data))
        object["processingMode"] = nil
        object["mainPane"] = nil
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let app = try JSONDecoder().decode(DualCaptureVideoConfiguration.self, from: legacy)
        let runtime = try JSONDecoder().decode(MultiCameraCaptureConfiguration.self, from: legacy)
        XCTAssertEqual(app.processingMode, .hardwareOnly)
        XCTAssertEqual(runtime.processingMode, .hardwareOnly)
        XCTAssertEqual(app.mainPane, .back)
        XCTAssertEqual(runtime.mainPane, .back)
    }
}
