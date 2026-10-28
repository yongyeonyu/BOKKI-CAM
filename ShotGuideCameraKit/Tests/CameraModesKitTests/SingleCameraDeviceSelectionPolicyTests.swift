import CameraContracts
import XCTest
@testable import CameraModesKit

/// LIBDEV1028A: the single-camera device rules, checked without a phone. The device sets
/// follow what iPhone 18 Pro Max reports (diagnostics of 2026-10-28).
final class SingleCameraDeviceSelectionPolicyTests: XCTestCase {
    private let back: [CameraDeviceCandidate] = [
        CameraDeviceCandidate(id: "triple", kind: .triple, isVirtual: true, displayZoomMultiplier: 0.5),
        CameraDeviceCandidate(id: "dualWide", kind: .dualWide, isVirtual: true, displayZoomMultiplier: 0.5),
        CameraDeviceCandidate(id: "ultraWide", kind: .ultraWide, isVirtual: false, displayZoomMultiplier: 0.5),
        CameraDeviceCandidate(id: "wide", kind: .wide, isVirtual: false, displayZoomMultiplier: 1),
        CameraDeviceCandidate(id: "tele", kind: .telephoto, isVirtual: false, displayZoomMultiplier: 4)
    ]
    private let front: [CameraDeviceCandidate] = [
        CameraDeviceCandidate(id: "trueDepth", kind: .trueDepth, isVirtual: true),
        CameraDeviceCandidate(id: "frontWide", kind: .wide, isVirtual: false),
        CameraDeviceCandidate(id: "frontUltraWide", kind: .ultraWide, isVirtual: false, displayZoomMultiplier: 0.5)
    ]

    private func decide(
        _ request: SingleCameraDeviceRequest,
        candidates: [CameraDeviceCandidate]? = nil,
        portraitLiDAR: String? = nil,
        lidar: String? = nil,
        lidarHasVideoFormat: Bool = true
    ) -> SingleCameraDeviceDecision {
        SingleCameraDeviceSelectionPolicy.decide(
            request,
            candidates: candidates ?? (request.isFront ? front : back),
            portraitLiDARWithVariableAperture: { portraitLiDAR },
            depthMonitorLiDAR: { exact in exact && !lidarHasVideoFormat ? nil : lidar }
        )
    }

    // MARK: Front Portrait (FIX26-1028: a saved front Ultra Wide had no depth)

    func testFrontPortraitIgnoresASavedUltraWideAndUsesTrueDepth() {
        let request = SingleCameraDeviceRequest(mode: .portrait, isFront: true, lensID: "frontUltraWide", zoomFactor: 1)
        XCTAssertEqual(decide(request), .device(id: "trueDepth", reason: .portraitFrontTrueDepth))
    }

    func testFrontPortraitWithoutTrueDepthFallsBackToTheFrontLens() {
        let request = SingleCameraDeviceRequest(mode: .portrait, isFront: true, lensID: nil, zoomFactor: 1)
        let noTrueDepth = front.filter { $0.kind != .trueDepth }
        XCTAssertEqual(decide(request, candidates: noTrueDepth), .device(id: "frontWide", reason: .frontDefault))
    }

    // MARK: Depth monitor (FIX26-1028: 2x stayed at 1x on the LiDAR camera)

    func testDepthMonitorUsesLiDARBelowTwoX() {
        let request = SingleCameraDeviceRequest(mode: .photo, isFront: false, lensID: "wide", zoomFactor: 1,
                                                depthMonitorEnabled: true)
        XCTAssertEqual(decide(request, lidar: "lidar"), .device(id: "lidar", reason: .depthMonitorLiDAR))
    }

    func testDepthMonitorAtTwoXLeavesLiDARForTheWideLens() {
        let request = SingleCameraDeviceRequest(mode: .photo, isFront: false, lensID: "wide", zoomFactor: 2,
                                                depthMonitorEnabled: true)
        XCTAssertEqual(decide(request, lidar: "lidar"), .device(id: "wide", reason: .selectedLens))
    }

    func testCrossingTwoXWithTheDepthMonitorSwapsTheDevice() {
        let request = SingleCameraDeviceRequest(mode: .photo, isFront: false, lensID: "wide", zoomFactor: 2,
                                                depthMonitorEnabled: true)
        XCTAssertTrue(SingleCameraDeviceSelectionPolicy.zoomChangeSwapsDepthMonitorDevice(from: 1, to: 2, request: request))
        XCTAssertTrue(SingleCameraDeviceSelectionPolicy.zoomChangeSwapsDepthMonitorDevice(from: 2, to: 1, request: request))
        XCTAssertFalse(SingleCameraDeviceSelectionPolicy.zoomChangeSwapsDepthMonitorDevice(from: 2, to: 8, request: request))
        var off = request
        off.depthMonitorEnabled = false
        XCTAssertFalse(SingleCameraDeviceSelectionPolicy.zoomChangeSwapsDepthMonitorDevice(from: 1, to: 2, request: off))
    }

    func testDepthMonitorKeepsAnExplicitUltraWideOrTelephoto() {
        for lens in ["ultraWide", "tele"] {
            let request = SingleCameraDeviceRequest(mode: .photo, isFront: false, lensID: lens, zoomFactor: 0.5,
                                                    depthMonitorEnabled: true)
            XCTAssertEqual(decide(request, lidar: "lidar"), .device(id: lens, reason: .selectedLens), lens)
        }
    }

    func testDepthMonitorVideoNeedsTheRequestedFormatOnLiDAR() {
        let request = SingleCameraDeviceRequest(mode: .video, isFront: false, lensID: nil, zoomFactor: 1,
                                                depthMonitorEnabled: true, singleCameraModeIsVideo: true)
        XCTAssertEqual(decide(request, lidar: "lidar"), .device(id: "lidar", reason: .depthMonitorLiDAR))
        XCTAssertEqual(decide(request, lidar: "lidar", lidarHasVideoFormat: false),
                       .automaticVideo(defaultID: "triple", reason: .backDefault))
    }

    func testDepthMonitorNeverAppliesToModesWithTheirOwnDevice() {
        for mode in [CameraMode.cinematic, .spatialVideo, .slowMotion, .pano, .portrait] {
            let request = SingleCameraDeviceRequest(mode: mode, isFront: false, lensID: nil, zoomFactor: 1,
                                                    depthMonitorEnabled: true)
            XCTAssertFalse(SingleCameraDeviceSelectionPolicy.depthMonitorSubstitutionApplies(request, candidates: back),
                           mode.rawValue)
        }
        let frontRequest = SingleCameraDeviceRequest(mode: .photo, isFront: true, lensID: nil, zoomFactor: 1,
                                                     depthMonitorEnabled: true)
        XCTAssertFalse(SingleCameraDeviceSelectionPolicy.depthMonitorSubstitutionApplies(frontRequest, candidates: front))
    }

    // MARK: Back Portrait

    func testBackPortraitUsesLiDARForItsApertureOnlyAtTheWideFraming() {
        let wide = SingleCameraDeviceRequest(mode: .portrait, isFront: false, lensID: nil, zoomFactor: 1)
        XCTAssertEqual(decide(wide, portraitLiDAR: "lidar"), .device(id: "lidar", reason: .portraitBackLiDARAperture))
        let tele = SingleCameraDeviceRequest(mode: .portrait, isFront: false, lensID: "tele", zoomFactor: 4)
        XCTAssertEqual(decide(tele, portraitLiDAR: "lidar"), .device(id: "tele", reason: .selectedLens))
        XCTAssertEqual(decide(wide), .device(id: "triple", reason: .backDefault))
    }

    // MARK: Back Photo lens by zoom

    func testBackPhotoWithoutALensPicksThePhysicalLensForTheZoom() {
        let expected: [(Double, String)] = [(0.5, "ultraWide"), (1, "wide"), (2, "wide"), (4, "tele"), (8, "tele")]
        for (zoom, lens) in expected {
            let request = SingleCameraDeviceRequest(mode: .photo, isFront: false, lensID: nil, zoomFactor: zoom)
            XCTAssertEqual(decide(request), .device(id: lens, reason: .photoBackLensForZoom), "zoom \(zoom)")
        }
    }

    func testBackPhotoOnAVirtualLensAlsoPicksByZoom() {
        let request = SingleCameraDeviceRequest(mode: .photo, isFront: false, lensID: "triple", zoomFactor: 4)
        XCTAssertEqual(decide(request), .device(id: "tele", reason: .photoBackLensForZoom))
    }

    // MARK: Selected lens and defaults

    func testASelectedPhysicalLensIsKept() {
        let request = SingleCameraDeviceRequest(mode: .video, isFront: false, lensID: "ultraWide", zoomFactor: 0.5,
                                                singleCameraModeIsVideo: true)
        XCTAssertEqual(decide(request), .device(id: "ultraWide", reason: .selectedLens))
    }

    func testDefaultsPreferTheVirtualBackAndTheTrueDepthFront() {
        let backVideo = SingleCameraDeviceRequest(mode: .video, isFront: false, lensID: nil, zoomFactor: 1,
                                                  singleCameraModeIsVideo: true)
        XCTAssertEqual(decide(backVideo), .automaticVideo(defaultID: "triple", reason: .backDefault))
        let frontPhoto = SingleCameraDeviceRequest(mode: .photo, isFront: true, lensID: nil, zoomFactor: 1)
        XCTAssertEqual(decide(frontPhoto), .device(id: "trueDepth", reason: .frontDefault))
        let unknownLens = SingleCameraDeviceRequest(mode: .timeLapse, isFront: false, lensID: "gone", zoomFactor: 1)
        XCTAssertEqual(decide(unknownLens), .device(id: "triple", reason: .backDefault))
    }

    func testNoDevicesMeansNoDecision() {
        let request = SingleCameraDeviceRequest(mode: .photo, isFront: false, lensID: nil, zoomFactor: 1)
        XCTAssertEqual(decide(request, candidates: []), .none)
    }
}
