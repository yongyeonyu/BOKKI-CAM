@preconcurrency import AVFoundation
import XCTest
@testable import CameraHardwareKit

final class CameraHardwareKitTests: XCTestCase {
    func testMultiCameraDeviceTypeOrderIsStable() {
#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)
        XCTAssertEqual(
            CameraHardwareDiscovery.multiCameraVideoDeviceTypes,
            [
                .builtInTrueDepthCamera,
                .builtInWideAngleCamera,
                .builtInUltraWideCamera,
                .builtInTelephotoCamera,
                .builtInDualCamera,
                .builtInDualWideCamera,
                .builtInTripleCamera
            ]
        )
#else
        XCTAssertEqual(
            CameraHardwareDiscovery.multiCameraVideoDeviceTypes,
            [.builtInWideAngleCamera]
        )
#endif
    }

    func testAuthorizationMappingCoversPublicStates() {
        XCTAssertEqual(CameraHardwareDiscovery.authorizationState(.authorized), .authorized)
        XCTAssertEqual(CameraHardwareDiscovery.authorizationState(.notDetermined), .notDetermined)
        XCTAssertEqual(CameraHardwareDiscovery.authorizationState(.restricted), .restricted)
        XCTAssertEqual(CameraHardwareDiscovery.authorizationState(.denied), .denied)
    }

    func testUnavailableMicrophoneReportKeepsEveryPublicRoute() {
        let report = MicrophoneReadinessReport.make(
            authorization: .denied,
            inputPrepared: false,
            portCounts: [.front: 2]
        )

        XCTAssertEqual(report.overallReadiness, .unavailable)
        XCTAssertEqual(report.routes.map(\.role), MicrophoneRouteRole.allCases)
        XCTAssertTrue(report.routes.allSatisfy { $0.readiness == .unavailable })
    }

    func testAuthorizedInputWithoutPortsIsDegraded() {
        let report = MicrophoneReadinessReport.make(
            authorization: .authorized,
            inputPrepared: true,
            portCounts: [:]
        )

        XCTAssertEqual(report.overallReadiness, .degraded)
        XCTAssertTrue(report.readbackValue.contains("state=degraded"))
    }

    func testSensorKindMappingPreservesPhysicalLensRoles() {
        XCTAssertEqual(
            CameraHardwareDiscovery.sensorKind(for: .builtInWideAngleCamera),
            .wide
        )
#if os(iOS) || os(tvOS)
        XCTAssertEqual(
            CameraHardwareDiscovery.sensorKind(for: .builtInUltraWideCamera),
            .ultraWide
        )
        XCTAssertEqual(
            CameraHardwareDiscovery.sensorKind(for: .builtInTelephotoCamera),
            .telephoto
        )
#endif
    }
}
