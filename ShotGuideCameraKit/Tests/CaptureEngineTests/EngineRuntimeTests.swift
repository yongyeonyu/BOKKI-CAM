import CoreVideo
import XCTest
import CameraModesKit
@testable import CaptureEngine

final class FrameBusRuntimeTests: XCTestCase {
    func testENGV2BUS01ReferenceConsumerGetsTheCameraBufferItself() throws {
        let bus = FrameBus()
        let source = try makeBuffer()
        let sourceID = ObjectIdentifier(source)
        let seen = Box<[Bool]>([])
        bus.register(FrameConsumerDemand(id: "preview", minimumIntervalSeconds: 0, retainsBeyondCallback: false)) { frame in
            seen.value.append(ObjectIdentifier(frame.pixelBuffer) == sourceID && !frame.isOwnedCopy)
        }
        bus.publish(source, timestampSeconds: 0)
        XCTAssertEqual(seen.value, [true])
        XCTAssertEqual(bus.statistics.copies, 0)
    }

    func testENGV2BUS01RetainingConsumersShareOneCopyPerFrame() throws {
        let bus = FrameBus()
        let source = try makeBuffer()
        let buffers = Box<[CVPixelBuffer]>([])
        for id in ["fifo", "render"] {
            bus.register(FrameConsumerDemand(id: id, minimumIntervalSeconds: 0, retainsBeyondCallback: true)) { frame in
                XCTAssertTrue(frame.isOwnedCopy)
                buffers.value.append(frame.pixelBuffer)
            }
        }
        bus.publish(source, timestampSeconds: 0)
        XCTAssertEqual(buffers.value.count, 2)
        XCTAssertTrue(buffers.value[0] === buffers.value[1])
        XCTAssertFalse(buffers.value[0] === source)
        XCTAssertNotNil(CVPixelBufferGetIOSurface(buffers.value[0]))
        XCTAssertEqual(bus.statistics.copies, 1)
    }

    func testENGV2BUS01PoolLimitDropsRetainingDeliveriesInsteadOfGrowing() throws {
        let bus = FrameBus(retainedFrameLimit: 2)
        let held = Box<[CVPixelBuffer]>([])
        bus.register(FrameConsumerDemand(id: "slow", minimumIntervalSeconds: 0, retainsBeyondCallback: true)) { frame in
            held.value.append(frame.pixelBuffer)   // never releases
        }
        let source = try makeBuffer()
        for index in 0..<6 { bus.publish(source, timestampSeconds: Double(index) / 30) }
        XCTAssertLessThanOrEqual(held.value.count, 3)
        XCTAssertGreaterThan(bus.statistics.poolExhaustedDrops, 0)
        XCTAssertEqual(bus.statistics.published, 6)
    }

    func testENGV2BUS01SamplingRateIsPerConsumer() throws {
        let bus = FrameBus()
        let counts = Box<[String: Int]>([:])
        for (id, interval) in [("preview", 0.0), ("scope", 0.125)] {
            bus.register(FrameConsumerDemand(id: id, minimumIntervalSeconds: interval, retainsBeyondCallback: false)) { _ in
                counts.value[id, default: 0] += 1
            }
        }
        let source = try makeBuffer()
        for index in 0..<30 { bus.publish(source, timestampSeconds: Double(index) / 30) }
        XCTAssertEqual(counts.value["preview"], 30)
        XCTAssertEqual(counts.value["scope"], 8)
        bus.unregister("scope")
        XCTAssertEqual(bus.consumerIDs, ["preview"])
    }

    private func makeBuffer() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attributes, &buffer), kCVReturnSuccess)
        return try XCTUnwrap(buffer)
    }
}

final class ResourceGovernorMonitorTests: XCTestCase {
    func testENGV2GOV01SubscribersHearOnlyPlanChanges() {
        let log = RecordingDiagnostics()
        let monitor = ResourceGovernorMonitor(
            inputs: EngineResourceInputs(heat: .nominal, cameraPressure: .nominal, lowPowerMode: false, memoryWarning: false),
            diagnostics: log
        )
        let plans = Box<[EngineResourcePlan]>([])
        monitor.subscribe { plan, _ in plans.value.append(plan) }
        XCTAssertEqual(plans.value.count, 1)
        monitor.update { $0.heat = .fair }            // same plan as nominal
        XCTAssertEqual(plans.value.count, 1)
        monitor.update { $0.cameraPressure = .serious }
        XCTAssertEqual(plans.value.count, 2)
        XCTAssertTrue(plans.value[1].pausesBackgroundProcessing)
        XCTAssertFalse(plans.value[1].stopsRecordingSafely)
        monitor.update { $0.cameraPressure = .nominal }
        XCTAssertEqual(plans.value.last, plans.value.first)
        XCTAssertEqual(log.events.map(\.0), ["engine_resource_plan_changed", "engine_resource_plan_changed"])
    }

    func testENGV2GOV01ThermalStateMapsOneToOne() {
        XCTAssertEqual(EngineHeatLevel(ProcessInfo.ThermalState.nominal), .nominal)
        XCTAssertEqual(EngineHeatLevel(ProcessInfo.ThermalState.fair), .fair)
        XCTAssertEqual(EngineHeatLevel(ProcessInfo.ThermalState.serious), .serious)
        XCTAssertEqual(EngineHeatLevel(ProcessInfo.ThermalState.critical), .critical)
    }
}

final class SceneMonitorTests: XCTestCase {
    func testENGV2SCN01NightLiftsBiasAndCeilingAndLeavingRestoresBoth() {
        let device = FakeSceneDevice()
        var monitor = SceneMonitor(userBias: 0.2)
        device.ev100 = 1
        var events: [SceneMonitorEvent] = []
        for _ in 0..<NightScenePolicy.requiredConsecutiveSamples {
            if let event = monitor.sample(device: device, enabled: true, sharpnessPriority: false) { events.append(event) }
        }
        XCTAssertEqual(events.count, 1)
        guard case .enteredNight(let ev100)? = events.first else { return XCTFail("\(events)") }
        XCTAssertEqual(ev100, 1, accuracy: 1e-9)
        XCTAssertEqual(device.exposureBias, 0.5, accuracy: 1e-9)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 30, accuracy: 1e-12)

        device.ev100 = 4
        for _ in 0..<NightScenePolicy.requiredConsecutiveSamples {
            monitor.sample(device: device, enabled: true, sharpnessPriority: false)
        }
        XCTAssertFalse(monitor.isNight)
        XCTAssertEqual(device.exposureBias, 0.2, accuracy: 1e-9)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 60, accuracy: 1e-12)
        XCTAssertFalse(monitor.holdsDeviceChanges)
    }

    /// The defect: the single-camera service cancelled the watch at night and left the
    /// lengthened ceiling and the lifted bias on the device.
    func testENGV2SCN01CancelAtNightRestoresTheDevice() {
        let device = FakeSceneDevice()
        device.ev100 = 0
        var monitor = SceneMonitor(userBias: 0)
        for _ in 0..<NightScenePolicy.requiredConsecutiveSamples {
            monitor.sample(device: device, enabled: true, sharpnessPriority: false)
        }
        XCTAssertTrue(monitor.isNight)
        monitor.cancel(device: device)
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 60, accuracy: 1e-12)
        XCTAssertEqual(device.exposureBias, 0, accuracy: 1e-9)
        XCTAssertFalse(monitor.isNight)
    }

    func testENGV2SCN01DisablingTheWatchRestoresLikeCancel() {
        let device = FakeSceneDevice()
        device.ev100 = 0
        var monitor = SceneMonitor()
        for _ in 0..<NightScenePolicy.requiredConsecutiveSamples {
            monitor.sample(device: device, enabled: true, sharpnessPriority: false)
        }
        XCTAssertNil(monitor.sample(device: device, enabled: false, sharpnessPriority: false))
        XCTAssertEqual(device.maxExposureSeconds, 1.0 / 60, accuracy: 1e-12)
        XCTAssertEqual(device.exposureBias, 0, accuracy: 1e-9)
    }

    func testENGV2SCN01BiasStaysInsideTheDeviceRange() {
        let device = FakeSceneDevice()
        device.maximumExposureBias = 0.4
        device.ev100 = 0
        var monitor = SceneMonitor(userBias: 0.3)
        for _ in 0..<NightScenePolicy.requiredConsecutiveSamples {
            monitor.sample(device: device, enabled: true, sharpnessPriority: false)
        }
        XCTAssertEqual(device.exposureBias, 0.4, accuracy: 1e-9)
    }

    func testENGV2SCN01NoMeasurementKeepsTheState() {
        let device = FakeSceneDevice()
        device.ev100 = nil
        var monitor = SceneMonitor()
        for _ in 0..<5 { XCTAssertNil(monitor.sample(device: device, enabled: true, sharpnessPriority: false)) }
        XCTAssertFalse(monitor.isNight)
        XCTAssertEqual(device.biasWrites, 0)
    }
}

#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
final class EngineTestHooksTests: XCTestCase {
    func testENGV2HOOK01LaunchArgumentsArmTheHooks() {
        let hooks = EngineTestHooks()
        hooks.configure(arguments: ["-CaptureEngineV2", "-CaptureEngineV2FailCommit", "2", "-CaptureEngineV2Pressure", "serious"])
        XCTAssertTrue(hooks.consumeGraphCommitFailure())
        XCTAssertTrue(hooks.consumeGraphCommitFailure())
        XCTAssertFalse(hooks.consumeGraphCommitFailure())
        XCTAssertEqual(hooks.cameraPressure(overriding: .nominal), .serious)
        hooks.forceCameraPressure(nil)
        XCTAssertEqual(hooks.cameraPressure(overriding: .fair), .fair)
    }
}
#endif

final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

final class RecordingDiagnostics: EngineDiagnostics, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(String, [String: String])] = []
    var events: [(String, [String: String])] { lock.withLock { stored } }
    func record(_ event: String, fields: [String: String]) {
        lock.withLock { stored.append((event, fields)) }
    }
}

private final class FakeSceneDevice: SceneMonitorDevice {
    final class Format {}
    let format = Format()
    var formatIdentity: ObjectIdentifier { ObjectIdentifier(format) }
    var maxExposureSeconds = 1.0 / 60
    var frameDurationSeconds = 1.0 / 30
    var formatMinimumExposureSeconds = 1.0 / 10_000
    var formatMaximumExposureSeconds = 1.0
    var exposureBias = 0.0
    var minimumExposureBias = -8.0
    var maximumExposureBias = 8.0
    var biasWrites = 0
    /// Scene brightness to report; nil means no auto-exposure result yet.
    var ev100: Double? = 5

    func setExposureBias(_ bias: Double) {
        exposureBias = bias
        biasWrites += 1
    }

    func sceneMeasurement() -> NightSceneMeasurement? {
        guard let ev100 else { return nil }
        // f/1, ISO 100, and t chosen so log2(1 / t) == ev100, plus the applied bias removed.
        let t = pow(2, -(ev100 - exposureBias))
        return NightSceneMeasurement(iso: 100, exposureDurationSeconds: t, lensAperture: 1, appliedExposureBias: exposureBias)
    }
}
