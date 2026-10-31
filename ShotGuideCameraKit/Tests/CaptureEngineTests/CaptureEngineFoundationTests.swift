import CoreVideo
import XCTest
import CameraModesKit
@testable import CaptureEngine

final class CaptureEngineSelectionTests: XCTestCase {
    func testARCHHW1031EngineV2OnlyWithTheLaunchArgument() {
        XCTAssertFalse(CaptureEngineSelection.usesEngineV2(arguments: ["ShotGuide"]))
        XCTAssertTrue(CaptureEngineSelection.usesEngineV2(arguments: ["ShotGuide", "-CaptureEngineV2"]))
    }
}

final class FrameBusTests: XCTestCase {
    func testARCHHW1031ReferenceConsumersNeedNoCopy() {
        var schedule = FrameBusSchedule()
        let demands = [
            FrameConsumerDemand(id: "preview", minimumIntervalSeconds: 0, retainsBeyondCallback: false),
            FrameConsumerDemand(id: "scopes", minimumIntervalSeconds: 0.125, retainsBeyondCallback: false)
        ]
        let deliveries = schedule.deliveries(for: demands, at: 1)
        XCTAssertEqual(deliveries.map(\.id), ["preview", "scopes"])
        XCTAssertEqual(FrameBusSchedule.copiesNeeded(deliveries), 0)
    }

    func testARCHHW1031RetainingConsumersShareOneCopy() {
        var schedule = FrameBusSchedule()
        let demands = [
            FrameConsumerDemand(id: "recorder", minimumIntervalSeconds: 0, retainsBeyondCallback: true),
            FrameConsumerDemand(id: "render", minimumIntervalSeconds: 0, retainsBeyondCallback: true),
            FrameConsumerDemand(id: "preview", minimumIntervalSeconds: 0, retainsBeyondCallback: false)
        ]
        XCTAssertEqual(FrameBusSchedule.copiesNeeded(schedule.deliveries(for: demands, at: 1)), 1)
    }

    func testARCHHW1031ScopesGetTheirOwnCadenceAtThirtyFramesPerSecond() {
        var schedule = FrameBusSchedule()
        let scopes = [FrameConsumerDemand(id: "scopes", minimumIntervalSeconds: 0.125, retainsBeyondCallback: false)]
        var delivered = 0
        for frame in 0..<30 where !schedule.deliveries(for: scopes, at: Double(frame) / 30).isEmpty {
            delivered += 1
        }
        // 1 s of 30 fps at an 8 Hz demand: frames 0, 4, 8, … → 8 deliveries, not 30.
        XCTAssertEqual(delivered, 8)
    }

    func testARCHHW1031TimestampGoingBackwardsRestartsTheCadence() {
        var schedule = FrameBusSchedule()
        let scopes = [FrameConsumerDemand(id: "scopes", minimumIntervalSeconds: 1, retainsBeyondCallback: false)]
        XCTAssertFalse(schedule.deliveries(for: scopes, at: 100).isEmpty)
        XCTAssertFalse(schedule.deliveries(for: scopes, at: 0.5).isEmpty, "A new session starts its clock again")
        XCTAssertTrue(schedule.deliveries(for: scopes, at: 0.9).isEmpty)
        XCTAssertTrue(schedule.deliveries(for: [], at: .nan).isEmpty)
    }

    func testARCHHW1031PlaneCopyUsesOneMemcpyWhenStridesMatch() throws {
        XCTAssertEqual(PixelBufferPlaneCopier.path(sourceBytesPerRow: 2_048, destinationBytesPerRow: 2_048), .wholePlane)
        XCTAssertEqual(PixelBufferPlaneCopier.path(sourceBytesPerRow: 2_048, destinationBytesPerRow: 2_112), .rowByRow)

        for format in [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA] {
            let source = try makeBuffer(width: 64, height: 48, format: format)
            fill(source)
            let destination = try makeBuffer(width: 64, height: 48, format: format)
            XCTAssertTrue(PixelBufferPlaneCopier.copy(source, to: destination))
            XCTAssertEqual(bytes(source), bytes(destination), "format \(format)")
        }
        let wrongSize = try makeBuffer(width: 32, height: 48, format: kCVPixelFormatType_32BGRA)
        XCTAssertFalse(PixelBufferPlaneCopier.copy(try makeBuffer(width: 64, height: 48, format: kCVPixelFormatType_32BGRA), to: wrongSize))
    }

    private func makeBuffer(width: Int, height: Int, format: OSType) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, attributes, &buffer), kCVReturnSuccess)
        return try XCTUnwrap(buffer)
    }

    private func planes(_ buffer: CVPixelBuffer) -> [(UnsafeMutableRawPointer, Int, Int, Int)] {
        let count = CVPixelBufferGetPlaneCount(buffer)
        if count == 0 {
            return [(CVPixelBufferGetBaseAddress(buffer)!, CVPixelBufferGetBytesPerRow(buffer),
                     CVPixelBufferGetHeight(buffer), CVPixelBufferGetWidth(buffer) * 4)]
        }
        return (0..<count).map { plane in
            let width = CVPixelBufferGetWidthOfPlane(buffer, plane) * (plane == 0 ? 1 : 2)
            return (CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!, CVPixelBufferGetBytesPerRowOfPlane(buffer, plane),
                    CVPixelBufferGetHeightOfPlane(buffer, plane), width)
        }
    }

    private func fill(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for (base, stride, height, _) in planes(buffer) {
            for index in 0..<(stride * height) {
                base.storeBytes(of: UInt8(truncatingIfNeeded: index &* 31 &+ 7), toByteOffset: index, as: UInt8.self)
            }
        }
    }

    /// The visible bytes of every row, ignoring row padding.
    private func bytes(_ buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        var result: [UInt8] = []
        for (base, stride, height, width) in planes(buffer) {
            for row in 0..<height {
                let start = base + row * stride
                result.append(contentsOf: UnsafeRawBufferPointer(start: start, count: width))
            }
        }
        return result
    }
}

final class ResourceGovernorTests: XCTestCase {
    func testARCHHW1031NominalKeepsTodaysCadenceAndBuffers() {
        let plan = ResourceGovernor.plan(.init(heat: .nominal, cameraPressure: .nominal, lowPowerMode: false, memoryWarning: false))
        XCTAssertEqual(plan.retainedPreviewFrames, 6)
        XCTAssertEqual(plan.analysisIntervalSeconds, 1.0 / 8, accuracy: 1e-9)
        XCTAssertFalse(plan.pausesBackgroundProcessing)
        XCTAssertFalse(plan.stopsRecordingSafely)
    }

    func testARCHHW1031CameraPressureIsActedOnBeforeTheDeviceGetsHot() {
        let plan = ResourceGovernor.plan(.init(heat: .nominal, cameraPressure: .serious, lowPowerMode: false, memoryWarning: false))
        XCTAssertTrue(plan.pausesBackgroundProcessing)
        XCTAssertEqual(plan.analysisIntervalSeconds, 0.25, accuracy: 1e-9)
        XCTAssertFalse(plan.stopsRecordingSafely)
    }

    func testARCHHW1031OnlyCriticalStopsARecording() {
        for heat in EngineHeatLevel.allCases {
            for pressure in EngineCameraPressure.allCases {
                for lowPower in [false, true] {
                    for memory in [false, true] {
                        let plan = ResourceGovernor.plan(.init(heat: heat, cameraPressure: pressure, lowPowerMode: lowPower, memoryWarning: memory))
                        let critical = heat == .critical || pressure >= .critical
                        XCTAssertEqual(plan.stopsRecordingSafely, critical, "\(heat) \(pressure)")
                        XCTAssertGreaterThanOrEqual(plan.retainedPreviewFrames, 2)
                        XCTAssertLessThanOrEqual(plan.analysisIntervalSeconds, 0.5)
                    }
                }
            }
        }
    }
}

private final class FakeNightDevice: NightExposureDevice {
    final class Format {}
    var format = Format()
    var formatIdentity: ObjectIdentifier { ObjectIdentifier(format) }
    var maxExposureSeconds = 1.0 / 60
    var frameDurationSeconds = 1.0 / 30
    var formatMinimumExposureSeconds = 1.0 / 10_000
    var formatMaximumExposureSeconds = 1.0
}

final class NightExposureControllerTests: XCTestCase {
    func testARCHHW1031NightLengthensTheCeilingToTheFrameIntervalAndRestoresIt() {
        let device = FakeNightDevice()
        var controller = NightExposureController()
        controller.apply(eligible: true, sharpnessPriority: false, device: device)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 30, accuracy: 1e-12)
        controller.apply(eligible: false, sharpnessPriority: false, device: device)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 60, accuracy: 1e-12)
        XCTAssertFalse(controller.holdsLengthenedCeiling)
    }

    /// The single-camera service's cancel dropped the saved ceiling without writing it back.
    func testARCHHW1031CancelWhileNightRestoresTheDevice() {
        let device = FakeNightDevice()
        var controller = NightExposureController()
        controller.apply(eligible: true, sharpnessPriority: false, device: device)
        controller.restore(device: device)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 60, accuracy: 1e-12)
    }

    /// Same flaw on the sharpness-priority branch (Horizon Lock video turned on at night).
    func testARCHHW1031SharpnessPriorityRestoresTheShortCeiling() {
        let device = FakeNightDevice()
        var controller = NightExposureController()
        controller.apply(eligible: true, sharpnessPriority: false, device: device)
        controller.apply(eligible: true, sharpnessPriority: true, device: device)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 60, accuracy: 1e-12)
    }

    func testARCHHW1031FormatChangeDropsTheStaleBaselineWithoutWritingIt() {
        let device = FakeNightDevice()
        var controller = NightExposureController()
        controller.apply(eligible: true, sharpnessPriority: false, device: device)
        device.format = FakeNightDevice.Format()   // the new format resets the device itself
        device.maxExposureSeconds = 1.0 / 120
        controller.restore(device: device)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 120, accuracy: 1e-12)
    }

    func testARCHHW1031NeverShortensAnAlreadyLongCeiling() {
        let device = FakeNightDevice()
        device.maxExposureSeconds = 1.0 / 15
        var controller = NightExposureController()
        controller.apply(eligible: true, sharpnessPriority: false, device: device)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 15, accuracy: 1e-12)
        XCTAssertFalse(controller.holdsLengthenedCeiling)
    }
}
