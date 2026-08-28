#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

@preconcurrency import AVFoundation
import CameraCore
import CoreImage
import Foundation
import ImagePipeline
import LUTKit

public enum MultiPhotoCaptureError: Error, LocalizedError, Sendable {
    case multiCamUnavailable
    case noSupportedPlan
    case deviceNotFound(String)
    case cannotAddInput(String)
    case cannotAddOutput(String)
    case hardwareBudgetExceeded(Float)
    case memoryLimitExceeded
    case operationInProgress
    case captureTimedOut
    case captureOutputNotReady(String)
    case previewLayerUnavailable(String)
    case videoPortUnavailable(String)
    case roleDeviceMismatch(role: String, deviceID: String)
    case noSupportedFormat(String)
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .multiCamUnavailable: return "MultiCam을 사용할 수 없습니다."
        case .noSupportedPlan: return "지원되는 멀티 사진 촬영 계획이 없습니다."
        case .deviceNotFound(let id): return "카메라를 찾을 수 없습니다: \(id)"
        case .cannotAddInput(let id): return "카메라 입력을 추가할 수 없습니다: \(id)"
        case .cannotAddOutput(let id): return "사진 출력을 추가할 수 없습니다: \(id)"
        case .hardwareBudgetExceeded(let cost): return "카메라 하드웨어 비용이 한도를 초과했습니다: \(cost)"
        case .memoryLimitExceeded: return "촬영 결과가 메모리 한도를 초과했습니다."
        case .operationInProgress: return "다른 멀티 카메라 작업이 진행 중입니다."
        case .captureTimedOut: return "멀티 사진 촬영 응답 시간이 초과되었습니다."
        case .captureOutputNotReady(let id): return "사진 출력이 촬영 준비 상태가 아닙니다: \(id)"
        case .previewLayerUnavailable(let role): return "미리보기 레이어가 없습니다: \(role)"
        case .videoPortUnavailable(let id): return "카메라 비디오 포트가 없습니다: \(id)"
        case .roleDeviceMismatch(let role, let id): return "카메라 역할과 센서가 일치하지 않습니다: \(role), \(id)"
        case .noSupportedFormat(let id): return "MultiCam 지원 포맷이 없습니다: \(id)"
        case .captureFailed(let message): return message
        }
    }
}

/// The encoded bytes remain in memory until the caller persists or discards
/// them. URLs in the CameraCore manifest use the memory scheme and are not
/// presented as Photos assets.
public struct MultiPhotoMemoryResult: Sendable {
    public let take: MultiPhotoTake
    public let manifest: MultiPhotoCaptureManifest
    public let dataByAssetID: [String: Data]
    public let dataByDerivedAssetID: [String: Data]

    public init(
        take: MultiPhotoTake,
        manifest: MultiPhotoCaptureManifest,
        dataByAssetID: [String: Data],
        dataByDerivedAssetID: [String: Data] = [:]
    ) {
        self.take = take
        self.manifest = manifest
        self.dataByAssetID = dataByAssetID
        self.dataByDerivedAssetID = dataByDerivedAssetID
    }
}

/// All native photo bytes captured into the bounded memory budget before any
/// derivative rendering or Photos persistence begins.
public struct MultiPhotoStagedResult: Sendable {
    public let take: MultiPhotoTake
    public let phaseTimings: [MultiPhotoPhaseTiming]
    public let dataByAssetID: [String: Data]

    public init(
        take: MultiPhotoTake,
        phaseTimings: [MultiPhotoPhaseTiming],
        dataByAssetID: [String: Data]
    ) {
        self.take = take
        self.phaseTimings = phaseTimings
        self.dataByAssetID = dataByAssetID
    }
}

public struct MultiPhotoProcessingProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let role: MultiCameraRole?

    public init(completed: Int, total: Int, role: MultiCameraRole?) {
        self.completed = max(0, completed)
        self.total = max(0, total)
        self.role = role
    }
}

public struct MultiPhotoPreviewPreparation: Equatable, Sendable {
    public let capturePlan: MultiPhotoCapturePlan
    public let previewPlan: MultiPhotoPreviewPlan

    public init(capturePlan: MultiPhotoCapturePlan, previewPlan: MultiPhotoPreviewPlan) {
        self.capturePlan = capturePlan
        self.previewPlan = previewPlan
    }
}

/// Public-API AVFoundation service for the multi-photo capability and capture
/// contract. UI, Photos persistence, and controller state remain outside this
/// service. Each plan phase is configured independently, so a sequential plan
/// can never be reported as one simultaneous shutter epoch.
public final class MultiPhotoCaptureService: NSObject, @unchecked Sendable {
    private struct OperationToken {
        let id: UUID
        let generation: UInt64
    }

    private struct ConfiguredPhotoOutput {
        let role: MultiCameraRole
        let deviceID: String
        let device: AVCaptureDevice
        let input: AVCaptureDeviceInput
        let output: AVCapturePhotoOutput
    }

    private struct ConfiguredPreviewInput {
        let role: MultiCameraRole
        let deviceID: String
        let device: AVCaptureDevice
        let input: AVCaptureDeviceInput
    }

    private struct PreviewTransitionResult: Sendable {
        let preservedRoles: [MultiCameraRole]
        let exitingRoles: [MultiCameraRole]
        let enteringRoles: [MultiCameraRole]
        let preservedConnectionCount: Int
        let hardwareCost: Float
        let systemPressureCost: Float
    }

    private final class PreviewLayerReference {
        weak var layer: AVCaptureVideoPreviewLayer?

        init(_ layer: AVCaptureVideoPreviewLayer) {
            self.layer = layer
        }
    }

    private enum CaptureReadinessCheck: Sendable {
        case ready
        case waiting(String)
        case failed(MultiPhotoCaptureError)
    }

    public let session: AVCaptureMultiCamSession

    private let queue = DispatchQueue(label: "com.taption.shotguide.multi-photo", qos: .userInitiated)
    private let maxInMemoryBytes: Int
    private var activeDelegates: [String: MultiPhotoDelegate] = [:]
    private var configuredOutputs: [ConfiguredPhotoOutput] = []
    private var configuredPreviewInputs: [ConfiguredPreviewInput] = []
    private var previewConnections: [AVCaptureConnection] = []
    private var previewDataOutputs: [MultiCameraRole: AVCaptureVideoDataOutput] = [:]
    private var previewFrameDelegates: [MultiCameraRole: PreviewFrameDelegate] = [:]
    private var previewFrameTimestamps: [MultiCameraRole: CaptureClock] = [:]
    private var previewLastEncodedUptime: [MultiCameraRole: UInt64] = [:]
    private var previewFrameSourceGeneration: UInt64 = 0
    private var previewFrameSourceGenerations: [MultiCameraRole: UInt64] = [:]
    private var previewLayers: [MultiCameraRole: PreviewLayerReference] = [:]
    private var previewCyclePhases: [MultiPhotoCapturePhase] = []
    private var previewCycleIndex = 0
    private var previewCycleTimer: DispatchSourceTimer?
    private var previewCycleGeneration: UInt64 = 0
    private var previewBasePhase: MultiPhotoCapturePhase?
    private var frontRefreshPhase: MultiPhotoCapturePhase?
    private var previewPolicy: MultiPhotoPreviewPolicy = .balanced
    private var previewMasterPlan: MultiPhotoPreviewPlan?
    private var previewFallbackPlan: MultiPhotoPreviewPlan?
    private var previewCadence = MultiPhotoPreviewCadenceController()
    private var previewRequestedPhotoDimensions: MultiPhotoDimensions?
    private var previewMaximumPhotoPixelCount: Int?
    private var videoRotationAngle: CGFloat = 90
    private var previewCycleTransitionActive = false
    private let operationLock = NSLock()
    private let eventLock = NSLock()
    private var activeOperationID: UUID?
    private var operationGeneration: UInt64 = 0
    private var activePhaseCoordinator: CapturePhaseCoordinator?
    private var storedEventHandler: (@Sendable (String, [String: String]) -> Void)?
    private var storedPreviewFrameHandler: (@Sendable (MultiCameraRole, Data, CaptureClock) -> Void)?
    private var previewPlanSequence: UInt64 = 0
    private var storedPreviewPlanHandler: (@Sendable (MultiPhotoPreviewPlan, UInt64) -> Void)?
    private let previewImageContext = CIContext(options: [.cacheIntermediates: false])

    public var eventHandler: (@Sendable (String, [String: String]) -> Void)? {
        get {
            eventLock.withLock { storedEventHandler }
        }
        set {
            eventLock.withLock { storedEventHandler = newValue }
        }
    }

    public var previewFrameHandler: (@Sendable (MultiCameraRole, Data, CaptureClock) -> Void)? {
        get {
            eventLock.withLock { storedPreviewFrameHandler }
        }
        set {
            eventLock.withLock { storedPreviewFrameHandler = newValue }
        }
    }

    public var previewPlanHandler: (@Sendable (MultiPhotoPreviewPlan, UInt64) -> Void)? {
        get {
            eventLock.withLock { storedPreviewPlanHandler }
        }
        set {
            eventLock.withLock { storedPreviewPlanHandler = newValue }
        }
    }

    public init(maxInMemoryBytes: Int = 128 * 1024 * 1024) {
        session = AVCaptureMultiCamSession()
        self.maxInMemoryBytes = max(1, maxInMemoryBytes)
        super.init()
    }

    /// Reads the current public AVFoundation discovery snapshot. Virtual
    /// dual/triple devices are omitted so they cannot be mistaken for physical
    /// constituent sensors.
    public func discoverCapability() -> MultiCameraCapability {
        let discovery = makeDiscoverySession()
        let physicalDevices = discovery.devices.compactMap { device -> MultiCameraDevice? in
            guard let role = role(for: device) else { return nil }
            return MultiCameraDevice(id: device.uniqueID, role: role)
        }
        let physicalIDs = Set(physicalDevices.map(\.id))
        let supportedSets = discovery.supportedMultiCamDeviceSets.compactMap { deviceSet -> [String]? in
            let ids = deviceSet.map(\.uniqueID)
            guard !ids.isEmpty, ids.allSatisfy(physicalIDs.contains) else { return nil }
            return ids
        }
        return MultiCameraCapability(devices: physicalDevices, supportedSimultaneousDeviceSets: supportedSets)
    }

    public func plan(for roles: [MultiCameraRole]) -> MultiPhotoCapturePlan {
        AdaptiveMultiPhotoCapturePlanner(capability: discoverAdaptiveCapability()).plan(for: roles)
    }

    public func previewPlan(for roles: [MultiCameraRole]) -> MultiPhotoPreviewPlan {
        MultiPhotoPreviewPlanner(capability: discoverAdaptiveCapability())
            .plan(for: roles, policy: .rollingOverlap)
    }

    private func discoverAdaptiveCapability() -> MultiPhotoCaptureCapability {
        let legacy = discoverCapability()
        return MultiPhotoCaptureCapability(
            devices: legacy.devices,
            supportedSets: legacy.supportedSimultaneousDeviceSets.map {
                MultiPhotoSupportedDeviceSet(deviceIDs: $0)
            }
        )
    }

    @discardableResult
    public func preparePreview(
        roles: [MultiCameraRole],
        previewCyclingEnabled: Bool = true,
        requestedPhotoDimensions: MultiPhotoDimensions? = nil,
        maximumPhotoPixelCount: Int? = nil
    ) async throws -> MultiPhotoPreviewPreparation {
        let operation = try beginOperation()
        defer { finishOperation(operation) }
        await pausePreviewCycling(clearPhases: false)
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw MultiPhotoCaptureError.multiCamUnavailable
        }
        var capturePlan = self.plan(for: roles)
        var previewPlan = self.previewPlan(for: roles)
        var phases = previewPhases(from: previewPlan)
        guard let phase = phases.first else { throw MultiPhotoCaptureError.noSupportedPlan }
        previewRequestedPhotoDimensions = requestedPhotoDimensions
        previewMaximumPhotoPixelCount = maximumPhotoPixelCount
        try validate(operation)
        do {
            try await configurePreview(
                phase: phase,
                maximumPhotoPixelCount: maximumPhotoPixelCount,
                capturesPreviewFrames: true
            )
        } catch {
            guard shouldFallBackToSequential(error),
                  capturePlan.strategy != .sequential,
                  let fallback = sequentialPlan(for: roles),
                  let fallbackPhase = fallback.phases.first else {
                throw error
            }
            capturePlan = fallback
            previewPlan = sequentialPreviewPlan(for: roles)
            phases = previewPhases(from: previewPlan)
            try await configurePreview(
                phase: fallbackPhase,
                maximumPhotoPixelCount: maximumPhotoPixelCount,
                capturesPreviewFrames: true
            )
        }
        try validate(operation)
        try await startSession()
        try validate(operation)
        publishPreviewPlan(previewPlan)
        if previewCyclingEnabled {
            await startPreviewCycling(plan: previewPlan)
        }
        emit("preview_started", [
            "exact_all_live": String(previewPlan.isExactAllLive),
            "live_roles": previewPlan.liveRoles.map(\.rawValue).joined(separator: ","),
            "cached_roles": previewPlan.cachedRoles.map(\.rawValue).joined(separator: ","),
            "rotating_roles": previewPlan.rotatingRoles.map(\.rawValue).joined(separator: ","),
            "pinned_roles": previewPlan.pinnedRoles.map(\.rawValue).joined(separator: ","),
            "preview_policy": previewPlan.policy.rawValue,
            "preview_cycling_enabled": String(previewCyclingEnabled),
            "phase_count": String(phases.count)
        ])
        return MultiPhotoPreviewPreparation(capturePlan: capturePlan, previewPlan: previewPlan)
    }

    public func stop() async throws {
        invalidateActiveOperation()
        await pausePreviewCycling(clearPhases: true)
        try await waitForDelegatesToDrain(timeout: .seconds(4))
        await detachAllPreviewLayers()
        try await stopSession()
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.session.beginConfiguration()
                for connection in self.session.connections {
                    self.session.removeConnection(connection)
                }
                self.session.outputs.forEach(self.session.removeOutput)
                self.session.inputs.forEach(self.session.removeInput)
                self.session.commitConfiguration()
                self.configuredOutputs.removeAll(keepingCapacity: false)
                self.configuredPreviewInputs.removeAll(keepingCapacity: false)
                self.previewConnections.removeAll(keepingCapacity: false)
                self.previewDataOutputs.values.forEach { $0.setSampleBufferDelegate(nil, queue: nil) }
                self.previewDataOutputs.removeAll(keepingCapacity: false)
                self.previewFrameDelegates.removeAll(keepingCapacity: false)
                self.previewFrameTimestamps.removeAll(keepingCapacity: false)
                self.previewLastEncodedUptime.removeAll(keepingCapacity: false)
                self.previewFrameSourceGenerations.removeAll(keepingCapacity: false)
                self.previewLayers.removeAll(keepingCapacity: false)
                self.activeDelegates.removeAll(keepingCapacity: false)
                continuation.resume()
            }
        }
    }

    public func attachPreviewLayers(
        _ layers: [MultiCameraRole: AVCaptureVideoPreviewLayer]
    ) async throws {
        let operation = try beginOperation()
        defer { finishOperation(operation) }
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var configurationOpen = false
                do {
                    try self.validate(operation)
                    self.session.beginConfiguration()
                    configurationOpen = true
                    for connection in self.previewConnections where self.session.connections.contains(connection) {
                        self.session.removeConnection(connection)
                    }
                    self.previewConnections.removeAll(keepingCapacity: true)
                    self.previewLayers = layers.mapValues(PreviewLayerReference.init)
                    guard !self.configuredPreviewInputs.isEmpty else {
                        self.session.commitConfiguration()
                        configurationOpen = false
                        continuation.resume()
                        return
                    }
                    try self.connectRegisteredPreviewLayers()
                    self.session.commitConfiguration()
                    configurationOpen = false
                    if self.session.hardwareCost > 1 {
                        try self.reducePreviewHardwareCost()
                    }
                    guard self.session.hardwareCost <= 1 else {
                        throw MultiPhotoCaptureError.hardwareBudgetExceeded(self.session.hardwareCost)
                    }
                    continuation.resume()
                } catch {
                    if configurationOpen { self.session.commitConfiguration() }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func setVideoRotationAngle(_ angle: CGFloat) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.videoRotationAngle = angle
                for connection in self.previewConnections {
                    self.applyVideoRotation(to: connection)
                }
                for configured in self.configuredOutputs {
                    if let connection = configured.output.connection(with: .video) {
                        self.applyVideoRotation(to: connection)
                    }
                }
                continuation.resume()
            }
        }
    }

    public func latestPreviewFrameTimestamp(for role: MultiCameraRole) async -> CaptureClock? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.previewFrameTimestamps[role])
            }
        }
    }

    public func waitForAdvancingPreviewFrame(
        for role: MultiCameraRole,
        after timestamp: CaptureClock? = nil,
        timeout: Duration = .seconds(3)
    ) async throws -> CaptureClock {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if let current = await latestPreviewFrameTimestamp(for: role) {
                let isAdvancing = timestamp.map {
                    current.nanoseconds > $0.nanoseconds
                } ?? true
                if isAdvancing { return current }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw MultiPhotoCaptureError.captureOutputNotReady(
            role.rawValue + ":preview_frame_not_advancing"
        )
    }

    private func recordPreviewFrameOnQueue(
        role: MultiCameraRole,
        sourceGeneration: UInt64,
        sampleBuffer: CMSampleBuffer
    ) {
        guard previewFrameSourceGenerations[role] == sourceGeneration else { return }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard timestamp.isValid else { return }
        let seconds = timestamp.seconds
        guard seconds.isFinite else { return }
        let clock = CaptureClock(seconds: seconds)
        if previewFrameTimestamps[role]?.nanoseconds ?? Int64.min < clock.nanoseconds {
            previewFrameTimestamps[role] = clock
        }
        let now = DispatchTime.now().uptimeNanoseconds
        guard now - (previewLastEncodedUptime[role] ?? 0) >= 500_000_000,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let data = previewImageContext.jpegRepresentation(
            of: image,
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            options: [:]
        ) else { return }
        previewLastEncodedUptime[role] = now
        let handler = eventLock.withLock { storedPreviewFrameHandler }
        handler?(role, data, clock)
    }

    /// Removes explicit preview connections before UIKit releases their
    /// layers. Keeping this operation on the session queue prevents preview
    /// layer deallocation from synchronously rebuilding the MultiCam graph on
    /// the main thread.
    public func detachPreviewLayers(
        _ layers: [AVCaptureVideoPreviewLayer]
    ) async {
        guard !layers.isEmpty else { return }
        await withCheckedContinuation { continuation in
            queue.async {
                self.detachPreviewLayersOnQueue(layers)
                continuation.resume()
            }
        }
    }

    private func detachAllPreviewLayers() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.detachPreviewLayersOnQueue(
                    self.previewLayers.values.compactMap(\.layer)
                )
                continuation.resume()
            }
        }
    }

    private func detachPreviewLayersOnQueue(
        _ layers: [AVCaptureVideoPreviewLayer]
    ) {
        guard !layers.isEmpty else { return }
        let layerIDs = Set(layers.map(ObjectIdentifier.init))
        let connections = previewConnections.filter { connection in
            guard let layer = connection.videoPreviewLayer else { return false }
            return layerIDs.contains(ObjectIdentifier(layer))
        }
        if !connections.isEmpty {
            session.beginConfiguration()
            for connection in connections where session.connections.contains(connection) {
                session.removeConnection(connection)
            }
            previewConnections.removeAll { candidate in
                connections.contains { $0 === candidate }
            }
            session.commitConfiguration()
        }
        previewLayers = previewLayers.filter { _, reference in
            guard let registered = reference.layer else { return false }
            return !layerIDs.contains(ObjectIdentifier(registered))
        }

        // `AVCaptureVideoPreviewLayer.session = nil` performs an internal
        // session configuration. Keep that mutation inside this queue's
        // transaction so it cannot overlap `stopRunning()` on teardown.
        for layer in layers where layer.session === session {
            layer.session = nil
        }
    }

    public func capture(
        roles: [MultiCameraRole],
        lutConfiguration: MultiPhotoLUTConfiguration = .init(),
        lutLibrary: LUTLibrary = .init(),
        outputFormat: MultiPhotoOutputFormat = .heif,
        requestedPhotoDimensions: MultiPhotoDimensions? = nil,
        maximumPhotoPixelCount: Int? = nil
    ) async throws -> MultiPhotoMemoryResult {
        let staged = try await captureOriginals(
            roles: roles,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount
        )
        return await processStagedOriginals(
            staged,
            lutConfiguration: lutConfiguration,
            lutLibrary: lutLibrary,
            outputFormat: outputFormat
        )
    }

    /// Captures every requested sensor into memory first. This method returns
    /// before any LUT derivative or Photos write is started, allowing callers
    /// to restore the live preview immediately after the final photo delegate.
    public func captureOriginals(
        roles: [MultiCameraRole],
        requestedPhotoDimensions: MultiPhotoDimensions? = nil,
        maximumPhotoPixelCount: Int? = nil
    ) async throws -> MultiPhotoStagedResult {
        let operation = try beginOperation()
        defer { finishOperation(operation) }
        let operationStartedAt = hostClock()
        await pausePreviewCycling(clearPhases: false)
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw MultiPhotoCaptureError.multiCamUnavailable
        }
        previewRequestedPhotoDimensions = requestedPhotoDimensions
        previewMaximumPhotoPixelCount = maximumPhotoPixelCount

        var plan = self.plan(for: roles)
        let originalPlan = plan
        guard plan.kind != .unavailable else { throw MultiPhotoCaptureError.noSupportedPlan }
        emit("capture_originals_begin", [
            "operation_id": operation.id.uuidString,
            "roles": roles.map(\.rawValue).joined(separator: ","),
            "strategy": plan.strategy?.rawValue ?? "unknown",
            "phase_count": String(plan.phases.count)
        ])

        let takeID = UUID().uuidString
        let commonStart = hostClock()
        var capturedPhotos: [CapturedPhoto] = []
        var completedPhases: [MultiPhotoCapturePhase] = []
        var phaseTimings: [MultiPhotoPhaseTiming] = []
        var retainedBytes = 0

        var didUseSequentialFallback = false
        while true {
            do {
                try validate(operation)
                let phaseIndexBase = phaseTimings.count
                var canReusePreparedFirstPhase = false
                if let firstPhase = plan.phases.first {
                    canReusePreparedFirstPhase = await preparedCaptureGraphMatches(
                        phase: firstPhase,
                        maximumPhotoPixelCount: maximumPhotoPixelCount
                    )
                }
                if canReusePreparedFirstPhase {
                    emit("warm_capture_graph_reused", [
                        "operation_id": operation.id.uuidString,
                        "roles": plan.phases[0].roles.map(\.rawValue).joined(separator: ",")
                    ])
                } else {
                    try await stopSession()
                }
                for (phaseIndex, phase) in plan.phases.enumerated() {
                    let manifestPhaseIndex = phaseIndexBase + phaseIndex
                    emit("phase_prepare_begin", [
                        "operation_id": operation.id.uuidString,
                        "phase": String(manifestPhaseIndex),
                        "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                        "devices": phase.deviceIDs.joined(separator: ",")
                    ])
                    try validate(operation)
                    if phaseIndex != 0 || !canReusePreparedFirstPhase {
                        try await configure(
                            phase: phase,
                            maximumPhotoPixelCount: maximumPhotoPixelCount
                        )
                        try validate(operation)
                        try await startSession()
                    }
                    try await waitUntilCaptureReady(phase: phase, operation: operation)
                    emit("phase_prepare_ready", [
                        "operation_id": operation.id.uuidString,
                        "phase": String(manifestPhaseIndex),
                        "output_count": String(phase.roles.count),
                        "warm_graph": String(phaseIndex == 0 && canReusePreparedFirstPhase),
                        "elapsed_ms": String(
                            Double(operationStartedAt.offset(to: hostClock())) / 1_000_000
                        )
                    ])
                    let phaseStart = hostClock()
                    let captured = try await capturePhase(
                        phase: phase,
                        fallbackTimestamp: phaseStart,
                        operation: operation
                    )
                    try validate(operation)
                    try await stopSession()
                    canReusePreparedFirstPhase = false

                    for item in captured {
                        retainedBytes += item.data.count
                        guard retainedBytes <= maxInMemoryBytes else {
                            throw MultiPhotoCaptureError.memoryLimitExceeded
                        }
                        capturedPhotos.append(item)
                    }
                    if let first = captured.map(\.presentationTimestamp).min(by: {
                        $0.nanoseconds < $1.nanoseconds
                    }), let last = captured.map(\.presentationTimestamp).max(by: {
                        $0.nanoseconds < $1.nanoseconds
                    }) {
                        phaseTimings.append(MultiPhotoPhaseTiming(
                            phaseIndex: manifestPhaseIndex,
                            firstCaptureTimestamp: first,
                            lastCaptureTimestamp: last,
                            actualDurationNanoseconds: first.offset(to: last)
                        ))
                    }
                    completedPhases.append(phase)
                }
                break
            } catch {
                try? await stopSession()
                try? await waitForDelegatesToDrain(timeout: .seconds(4))
                let completedRoles = Set(capturedPhotos.map(\.role))
                let remainingRoles = roles.filter { !completedRoles.contains($0) }
                guard !didUseSequentialFallback,
                      shouldFallBackToSequential(error),
                      !remainingRoles.isEmpty else {
                    emit("capture_originals_failed", [
                        "operation_id": operation.id.uuidString,
                        "error": error.localizedDescription
                    ])
                    throw error
                }
                didUseSequentialFallback = true
                previewMaximumPhotoPixelCount = maximumPhotoPixelCount
                emit("capture_sequential_fallback", [
                    "operation_id": operation.id.uuidString,
                    "error": error.localizedDescription,
                    "remaining_roles": remainingRoles.map(\.rawValue).joined(separator: ",")
                ])
                plan = remainingRoles.count == roles.count
                    ? (sequentialPlan(for: remainingRoles) ?? MultiPhotoCapturePlan(
                        kind: .unavailable,
                        isExactSimultaneous: false,
                        reason: "requested_roles_not_supported"
                    ))
                    : self.plan(for: remainingRoles)
                guard plan.kind != .unavailable else {
                    throw MultiPhotoCaptureError.noSupportedPlan
                }
            }
        }

        let orderedCapturedPhotos = capturedPhotos.sorted {
            (MultiCameraRole.allCases.firstIndex(of: $0.role) ?? .max)
                < (MultiCameraRole.allCases.firstIndex(of: $1.role) ?? .max)
        }
        guard let presentationStart = orderedCapturedPhotos.map(\.presentationTimestamp.nanoseconds).min()
            .map(CaptureClock.init(nanoseconds:)) else {
            throw MultiPhotoCaptureError.captureFailed("촬영 결과가 없습니다.")
        }
        var assets: [MultiPhotoAsset] = []
        var dataByAssetID: [String: Data] = [:]
        for item in orderedCapturedPhotos {
            let assetID = "\(takeID)-\(item.role.rawValue)"
            assets.append(MultiPhotoAsset(
                id: assetID,
                role: item.role,
                deviceID: item.deviceID,
                url: memoryURL(takeID: takeID, role: item.role),
                captureTimestamp: item.presentationTimestamp,
                hostTimestamp: item.hostTimestamp,
                presentationTimestampDeltaNanoseconds: presentationStart.offset(to: item.presentationTimestamp),
                hostTimestampDeltaNanoseconds: commonStart.offset(to: item.hostTimestamp)
            ))
            dataByAssetID[assetID] = item.data
        }
        let appliedDimensions = Dictionary(uniqueKeysWithValues: capturedPhotos.map {
            ($0.role, $0.appliedPhotoDimensions)
        })
        let adjustmentReasons: [MultiCameraRole: String] = Dictionary(uniqueKeysWithValues: capturedPhotos.compactMap { photo in
            guard let requested = requestedPhotoDimensions else { return nil }
            let applied = photo.appliedPhotoDimensions
            guard applied != requested else { return nil }
            return (photo.role, "requested_dimensions_not_supported_by_sensor")
        })
        let resolution = MultiPhotoResolutionConfiguration(
            requested: requestedPhotoDimensions,
            appliedByRole: appliedDimensions,
            adjustmentReasons: adjustmentReasons
        )
        let finalPlan = planWithCompletedPhases(
            completedPhases,
            fallbackPlan: plan,
            originalPlan: originalPlan
        )
        let measuredPlan = measuredPlan(finalPlan, assets: assets, resolution: resolution)
        let take = MultiPhotoTake(
            takeID: takeID,
            plan: measuredPlan,
            commonStart: commonStart,
            assets: assets
        )
        let staged = MultiPhotoStagedResult(
            take: take,
            phaseTimings: phaseTimings,
            dataByAssetID: dataByAssetID
        )
        emit("capture_originals_complete", [
            "operation_id": operation.id.uuidString,
            "take_id": takeID,
            "asset_count": String(assets.count),
            "bytes": String(dataByAssetID.values.reduce(0) { $0 + $1.count })
        ])
        return staged
    }

    /// Runs bounded, sequential derivative processing away from the caller's
    /// executor. Originals are always retained even when one derivative fails.
    public func processStagedOriginals(
        _ staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration = .init(),
        lutLibrary: LUTLibrary = .init(),
        outputFormat: MultiPhotoOutputFormat = .heif,
        progress: (@Sendable (MultiPhotoProcessingProgress) -> Void)? = nil
    ) async -> MultiPhotoMemoryResult {
        let maximumBytes = maxInMemoryBytes
        return await Task.detached(priority: .userInitiated) {
            let derivativeResult = Self.processDerivatives(
                assets: staged.take.assets,
                dataByAssetID: staged.dataByAssetID,
                lutConfiguration: lutConfiguration,
                lutLibrary: lutLibrary,
                outputFormat: outputFormat,
                takeID: staged.take.takeID,
                retainedBytes: staged.dataByAssetID.values.reduce(0) { $0 + $1.count },
                maximumBytes: maximumBytes,
                progress: progress
            )
            let manifest = MultiPhotoCaptureManifest(
                takeID: staged.take.takeID,
                plan: staged.take.plan,
                commonStart: staged.take.commonStart,
                phaseTimings: staged.phaseTimings,
                assets: staged.take.assets,
                lutConfiguration: lutConfiguration,
                derivedAssets: derivativeResult.derivedAssets,
                errors: derivativeResult.errors
            )
            return MultiPhotoMemoryResult(
                take: staged.take,
                manifest: manifest,
                dataByAssetID: staged.dataByAssetID,
                dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID
            )
        }.value
    }

    private struct DerivativeResult {
        let derivedAssets: [MultiPhotoDerivedAsset]
        let errors: [MultiPhotoManifestError]
        let dataByDerivedAssetID: [String: Data]
    }

    /// Processes one original at a time. Originals remain in
    /// `dataByAssetID`, while derivative bytes are admitted only if the same
    /// bounded in-memory budget still has room.
    private static func processDerivatives(
        assets: [MultiPhotoAsset],
        dataByAssetID: [String: Data],
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        takeID: String,
        retainedBytes: Int,
        maximumBytes: Int,
        progress: (@Sendable (MultiPhotoProcessingProgress) -> Void)?
    ) -> DerivativeResult {
        let processor = MultiPhotoImageProcessor()
        var derivedAssets: [MultiPhotoDerivedAsset] = []
        var errors: [MultiPhotoManifestError] = []
        var dataByDerivedAssetID: [String: Data] = [:]
        var totalBytes = retainedBytes
        progress?(MultiPhotoProcessingProgress(completed: 0, total: assets.count, role: nil))
        for (index, asset) in assets.enumerated() {
            defer {
                progress?(MultiPhotoProcessingProgress(
                    completed: index + 1,
                    total: assets.count,
                    role: asset.role
                ))
            }
            guard let selection = lutConfiguration.selection(for: asset.role) else { continue }
            guard let identifier = selection.identifier, !identifier.isEmpty else {
                errors.append(MultiPhotoManifestError(
                    assetID: asset.id,
                    role: asset.role,
                    stage: "lut_derivative",
                    message: MultiPhotoImageProcessingError.missingLUTIdentifier.localizedDescription
                ))
                continue
            }
            guard let original = dataByAssetID[asset.id] else {
                errors.append(MultiPhotoManifestError(
                    assetID: asset.id,
                    role: asset.role,
                    stage: "lut_derivative",
                    message: "원본 데이터가 없습니다."
                ))
                continue
            }
            do {
                let result = try processor.process(
                    originalData: original,
                    selection: selection,
                    library: lutLibrary,
                    outputFormat: outputFormat
                )
                guard totalBytes <= maximumBytes - result.data.count else {
                    throw MultiPhotoCaptureError.memoryLimitExceeded
                }
                let derivativeID = takeID + "-" + asset.role.rawValue + "-lut"
                dataByDerivedAssetID[derivativeID] = result.data
                totalBytes += result.data.count
                derivedAssets.append(MultiPhotoDerivedAsset(
                    id: derivativeID,
                    originalAssetID: asset.id,
                    role: asset.role,
                    url: memoryDerivativeURL(takeID: takeID, role: asset.role),
                    lutIdentifier: identifier,
                    lutIntensity: selection.intensity,
                    byteCount: result.data.count
                ))
            } catch {
                // A derivative failure never removes or replaces its original.
                errors.append(MultiPhotoManifestError(
                    assetID: asset.id,
                    role: asset.role,
                    stage: "lut_derivative",
                    message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                ))
            }
        }
        return DerivativeResult(
            derivedAssets: derivedAssets,
            errors: errors,
            dataByDerivedAssetID: dataByDerivedAssetID
        )
    }

    private func sequentialPlan(for roles: [MultiCameraRole]) -> MultiPhotoCapturePlan? {
        let capability = discoverCapability()
        let ordered = MultiCameraRole.allCases.filter { roles.contains($0) }
        guard ordered.count == roles.count else { return nil }
        let phases = ordered.compactMap { role -> MultiPhotoCapturePhase? in
            guard let deviceID = capability.deviceID(for: role) else { return nil }
            return MultiPhotoCapturePhase(roles: [role], deviceIDs: [deviceID])
        }
        guard phases.count == ordered.count else { return nil }
        return MultiPhotoCapturePlan(
            kind: .sequential,
            phases: phases,
            isExactSimultaneous: false,
            reason: "resource_budget_sequential_fallback",
            strategy: .sequential
        )
    }

    private func previewPhases(from plan: MultiPhotoPreviewPlan) -> [MultiPhotoCapturePhase] {
        let deviceIDByRole = Dictionary(uniqueKeysWithValues: plan.feeds.map { ($0.role, $0.deviceID) })
        var phaseRoles: [[MultiCameraRole]] = []
        if !plan.liveRoles.isEmpty { phaseRoles.append(plan.liveRoles) }
        phaseRoles.append(contentsOf: plan.rotationPhases)
        return phaseRoles.compactMap { roles in
            let deviceIDs = roles.compactMap { deviceIDByRole[$0] }
            guard !roles.isEmpty, roles.count == deviceIDs.count else { return nil }
            return MultiPhotoCapturePhase(roles: roles, deviceIDs: deviceIDs)
        }
    }

    private func sequentialPreviewPlan(for roles: [MultiCameraRole]) -> MultiPhotoPreviewPlan {
        let capability = discoverAdaptiveCapability()
        let available = roles.compactMap { role -> (MultiCameraRole, String)? in
            guard let deviceID = capability.deviceID(for: role) else { return nil }
            return (role, deviceID)
        }
        let liveRole = available.first(where: { $0.0 != .front })?.0 ?? available.first?.0
        let feeds = available.map { item in
            MultiPhotoPreviewFeed(
                role: item.0,
                deviceID: item.1,
                mode: item.0 == liveRole
                    ? .live
                    : (item.0 == .front ? .rotating : .cached),
                rotationPhaseIndex: item.0 == .front && item.0 != liveRole ? 0 : nil
            )
        }
        let rotationPhases = available.contains(where: { $0.0 == .front && $0.0 != liveRole })
            ? [[MultiCameraRole.front]]
            : []
        return MultiPhotoPreviewPlan(
            requestedRoles: roles,
            feeds: feeds,
            rotationPhases: rotationPhases,
            unavailableRoles: roles.filter { role in !available.contains(where: { $0.0 == role }) },
            isExactAllLive: false,
            reason: "resource_budget_sequential_preview_fallback",
            policy: .rearPinned,
            pinnedRoles: available.filter { $0.0 != .front }.map(\.0)
        )
    }

    private func shouldFallBackToSequential(_ error: Error) -> Bool {
        guard let captureError = error as? MultiPhotoCaptureError else { return false }
        switch captureError {
        case .hardwareBudgetExceeded, .cannotAddInput, .cannotAddOutput,
             .captureOutputNotReady, .noSupportedFormat:
            return true
        default:
            return false
        }
    }

    private func makeDiscoverySession() -> AVCaptureDevice.DiscoverySession {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [
                .builtInTrueDepthCamera,
                .builtInWideAngleCamera,
                .builtInUltraWideCamera,
                .builtInTelephotoCamera,
                .builtInDualCamera,
                .builtInDualWideCamera,
                .builtInTripleCamera
            ],
            mediaType: .video,
            position: .unspecified
        )
    }

    private func role(for device: AVCaptureDevice) -> MultiCameraRole? {
        if device.position == .front { return .front }
        switch device.deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInWideAngleCamera: return .backWide
        case .builtInTelephotoCamera: return .backTelephoto
        case .builtInTrueDepthCamera: return .front
        default: return nil
        }
    }

    private func device(withID id: String) -> AVCaptureDevice? {
        makeDiscoverySession().devices.first(where: { $0.uniqueID == id })
    }

    private func configurePreview(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int? = nil,
        capturesPreviewFrames: Bool = false,
        expectedPreviewGeneration: UInt64? = nil
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    if let expectedPreviewGeneration,
                       self.previewCycleGeneration != expectedPreviewGeneration {
                        throw CancellationError()
                    }
                    try self.configurePreviewOnQueue(
                        phase: phase,
                        maximumPhotoPixelCount: maximumPhotoPixelCount,
                        capturesPreviewFrames: capturesPreviewFrames
                    )
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configurePreviewOnQueue(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int? = nil,
        capturesPreviewFrames: Bool = false
    ) throws {
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw MultiPhotoCaptureError.multiCamUnavailable
        }
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        var configurationOpen = true
        do {
            for connection in session.connections {
                session.removeConnection(connection)
            }
            previewConnections.removeAll(keepingCapacity: false)
            previewDataOutputs.values.forEach { $0.setSampleBufferDelegate(nil, queue: nil) }
            previewDataOutputs.removeAll(keepingCapacity: false)
            previewFrameDelegates.removeAll(keepingCapacity: false)
            previewFrameSourceGenerations.removeAll(keepingCapacity: false)
            session.outputs.forEach(session.removeOutput)
            session.inputs.forEach(session.removeInput)
            configuredOutputs.removeAll(keepingCapacity: false)
            configuredPreviewInputs.removeAll(keepingCapacity: true)

            for (role, deviceID) in zip(phase.roles, phase.deviceIDs) {
                try addPreviewRoleOnQueue(
                    role: role,
                    deviceID: deviceID,
                    maximumPhotoPixelCount: maximumPhotoPixelCount,
                    capturesPreviewFrames: capturesPreviewFrames
                )
            }
            try connectRegisteredPreviewLayers()
            session.commitConfiguration()
            configurationOpen = false
            if session.hardwareCost > 1 {
                try reducePreviewHardwareCost()
            }
            guard session.hardwareCost <= 1 else {
                throw MultiPhotoCaptureError.hardwareBudgetExceeded(session.hardwareCost)
            }
            emit("preview_phase_configured", [
                "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                "hardware_cost": String(session.hardwareCost),
                "system_pressure_cost": String(session.systemPressureCost),
                "photo_outputs_prepared": String(configuredOutputs.count)
            ])
        } catch {
            if configurationOpen { session.commitConfiguration() }
            configuredPreviewInputs.removeAll(keepingCapacity: false)
            throw error
        }
    }

    private func addPreviewRoleOnQueue(
        role: MultiCameraRole,
        deviceID: String,
        maximumPhotoPixelCount: Int?,
        capturesPreviewFrames: Bool
    ) throws {
        guard let device = device(withID: deviceID) else {
            throw MultiPhotoCaptureError.deviceNotFound(deviceID)
        }
        guard self.role(for: device) == role else {
            throw MultiPhotoCaptureError.roleDeviceMismatch(
                role: role.rawValue,
                deviceID: deviceID
            )
        }
        try setPreviewFormat(on: device, preferLowestCost: false)
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
        }
        session.addInputWithNoConnections(input)
        let configuredInput = ConfiguredPreviewInput(
            role: role,
            deviceID: deviceID,
            device: device,
            input: input
        )
        configuredPreviewInputs.append(configuredInput)

        let output = AVCapturePhotoOutput()
        guard session.canAddOutput(output) else {
            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
        }
        session.addOutputWithNoConnections(output)
        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
            throw MultiPhotoCaptureError.videoPortUnavailable(deviceID)
        }
        let photoConnection = AVCaptureConnection(inputPorts: [port], output: output)
        applyVideoRotation(to: photoConnection)
        guard session.canAddConnection(photoConnection) else {
            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
        }
        session.addConnection(photoConnection)
        configureFastPhotoCapture(on: output)
        if let dimensions = preferredPhotoDimensions(
            for: device,
            preferLowestCost: false,
            requested: previewRequestedPhotoDimensions,
            maximumPixelCount: maximumPhotoPixelCount
        ) {
            output.maxPhotoDimensions = dimensions
        }
        let configuredOutput = ConfiguredPhotoOutput(
            role: role,
            deviceID: deviceID,
            device: device,
            input: input,
            output: output
        )
        configuredOutputs.append(configuredOutput)
        preparePhotoSettings(for: configuredOutput)

        if capturesPreviewFrames {
            let dataOutput = AVCaptureVideoDataOutput()
            dataOutput.alwaysDiscardsLateVideoFrames = true
            guard session.canAddOutput(dataOutput) else {
                throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
            }
            session.addOutputWithNoConnections(dataOutput)
            let dataConnection = AVCaptureConnection(inputPorts: [port], output: dataOutput)
            applyVideoRotation(to: dataConnection)
            guard session.canAddConnection(dataConnection) else {
                throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
            }
            session.addConnection(dataConnection)
            previewFrameSourceGeneration &+= 1
            let sourceGeneration = previewFrameSourceGeneration
            previewFrameSourceGenerations[role] = sourceGeneration
            let delegate = PreviewFrameDelegate(role: role) { [weak self] role, sampleBuffer in
                self?.recordPreviewFrameOnQueue(
                    role: role,
                    sourceGeneration: sourceGeneration,
                    sampleBuffer: sampleBuffer
                )
            }
            dataOutput.setSampleBufferDelegate(delegate, queue: queue)
            previewDataOutputs[role] = dataOutput
            previewFrameDelegates[role] = delegate
        }
    }

    private func transitionPreview(
        to phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?,
        expectedPreviewGeneration: UInt64
    ) async throws -> PreviewTransitionResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    guard self.previewCycleGeneration == expectedPreviewGeneration,
                          !self.captureOperationIsActive else {
                        throw CancellationError()
                    }
                    continuation.resume(returning: try self.transitionPreviewOnQueue(
                        to: phase,
                        maximumPhotoPixelCount: maximumPhotoPixelCount
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func transitionPreviewOnQueue(
        to phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?
    ) throws -> PreviewTransitionResult {
        guard phase.roles.count == phase.deviceIDs.count,
              Set(phase.roles).count == phase.roles.count else {
            throw MultiPhotoCaptureError.noSupportedPlan
        }
        let targetDeviceIDByRole = Dictionary(uniqueKeysWithValues: zip(phase.roles, phase.deviceIDs))
        let currentDeviceIDByRole = Dictionary(
            uniqueKeysWithValues: configuredPreviewInputs.map { ($0.role, $0.deviceID) }
        )
        let preservedRoles = phase.roles.filter {
            currentDeviceIDByRole[$0] == targetDeviceIDByRole[$0]
        }
        let exitingRoles = configuredPreviewInputs.map(\.role).filter {
            !preservedRoles.contains($0)
        }
        let enteringRoles = phase.roles.filter { !preservedRoles.contains($0) }
        let preservedInputByRole = Dictionary(
            uniqueKeysWithValues: configuredPreviewInputs.compactMap { configured in
                preservedRoles.contains(configured.role) ? (configured.role, configured.input) : nil
            }
        )
        let preservedPhotoOutputByRole = Dictionary(
            uniqueKeysWithValues: configuredOutputs.compactMap { configured in
                preservedRoles.contains(configured.role) ? (configured.role, configured.output) : nil
            }
        )
        let preservedDataOutputByRole = Dictionary(
            uniqueKeysWithValues: previewDataOutputs.compactMap { role, output in
                preservedRoles.contains(role) ? (role, output) : nil
            }
        )
        let preservedPortIDs = Set(preservedInputByRole.values.flatMap(\.ports).map(ObjectIdentifier.init))
        let preservedConnectionIDs = Set(session.connections.compactMap { connection in
            connection.inputPorts.contains { preservedPortIDs.contains(ObjectIdentifier($0)) }
                ? ObjectIdentifier(connection)
                : nil
        })

        session.beginConfiguration()
        var configurationOpen = true
        do {
            for role in exitingRoles {
                removePreviewRoleOnQueue(role)
            }
            for role in enteringRoles {
                guard let deviceID = targetDeviceIDByRole[role] else {
                    throw MultiPhotoCaptureError.noSupportedPlan
                }
                try addPreviewRoleOnQueue(
                    role: role,
                    deviceID: deviceID,
                    maximumPhotoPixelCount: maximumPhotoPixelCount,
                    capturesPreviewFrames: true
                )
                if previewLayers[role]?.layer != nil,
                   let configured = configuredPreviewInputs.first(where: { $0.role == role }) {
                    try connectRegisteredPreviewLayer(for: configured)
                }
            }

            let inputByRole = Dictionary(
                uniqueKeysWithValues: configuredPreviewInputs.map { ($0.role, $0) }
            )
            let outputByRole = Dictionary(
                uniqueKeysWithValues: configuredOutputs.map { ($0.role, $0) }
            )
            configuredPreviewInputs = phase.roles.compactMap { inputByRole[$0] }
            configuredOutputs = phase.roles.compactMap { outputByRole[$0] }
            guard configuredPreviewInputs.count == phase.roles.count,
                  configuredOutputs.count == phase.roles.count else {
                throw MultiPhotoCaptureError.captureFailed(
                    "미리보기 delta 전환 뒤 역할 구성이 일치하지 않습니다."
                )
            }
            let currentInputByRole = Dictionary(
                uniqueKeysWithValues: configuredPreviewInputs.map { ($0.role, $0.input) }
            )
            let currentPhotoOutputByRole = Dictionary(
                uniqueKeysWithValues: configuredOutputs.map { ($0.role, $0.output) }
            )
            let currentConnectionIDs = Set(session.connections.map(ObjectIdentifier.init))
            guard preservedRoles.allSatisfy({ role in
                currentInputByRole[role] === preservedInputByRole[role]
                    && currentPhotoOutputByRole[role] === preservedPhotoOutputByRole[role]
                    && previewDataOutputs[role] === preservedDataOutputByRole[role]
            }), preservedConnectionIDs.isSubset(of: currentConnectionIDs) else {
                throw MultiPhotoCaptureError.captureFailed(
                    "미리보기 delta 전환이 공통 역할 객체를 보존하지 못했습니다."
                )
            }

            session.commitConfiguration()
            configurationOpen = false
            if session.hardwareCost > 1 {
                try reducePreviewHardwareCost()
            }
            guard session.hardwareCost <= 1, session.systemPressureCost <= 1 else {
                throw MultiPhotoCaptureError.hardwareBudgetExceeded(session.hardwareCost)
            }
            let result = PreviewTransitionResult(
                preservedRoles: preservedRoles,
                exitingRoles: exitingRoles,
                enteringRoles: enteringRoles,
                preservedConnectionCount: preservedConnectionIDs.count,
                hardwareCost: session.hardwareCost,
                systemPressureCost: session.systemPressureCost
            )
            emit("preview_delta_configured", [
                "preserved_roles": preservedRoles.map(\.rawValue).joined(separator: ","),
                "exiting_roles": exitingRoles.map(\.rawValue).joined(separator: ","),
                "entering_roles": enteringRoles.map(\.rawValue).joined(separator: ","),
                "preserved_count": String(preservedRoles.count),
                "preserved_connection_count": String(result.preservedConnectionCount),
                "input_count": String(session.inputs.count),
                "output_count": String(session.outputs.count),
                "connection_count": String(session.connections.count),
                "hardware_cost": String(result.hardwareCost),
                "system_pressure_cost": String(result.systemPressureCost),
                "generation": String(previewCycleGeneration)
            ])
            return result
        } catch {
            if configurationOpen { session.commitConfiguration() }
            throw error
        }
    }

    private func removePreviewRoleOnQueue(_ role: MultiCameraRole) {
        guard let configuredInput = configuredPreviewInputs.first(where: { $0.role == role }) else {
            return
        }
        let portIDs = Set(configuredInput.input.ports.map(ObjectIdentifier.init))
        let connections = session.connections.filter { connection in
            connection.inputPorts.contains { portIDs.contains(ObjectIdentifier($0)) }
        }
        for connection in connections where session.connections.contains(connection) {
            session.removeConnection(connection)
        }
        previewConnections.removeAll { candidate in
            connections.contains { $0 === candidate }
        }

        if let dataOutput = previewDataOutputs.removeValue(forKey: role) {
            dataOutput.setSampleBufferDelegate(nil, queue: nil)
            if session.outputs.contains(where: { $0 === dataOutput }) {
                session.removeOutput(dataOutput)
            }
        }
        previewFrameDelegates.removeValue(forKey: role)
        previewFrameSourceGenerations.removeValue(forKey: role)

        if let photoOutput = configuredOutputs.first(where: { $0.role == role })?.output,
           session.outputs.contains(where: { $0 === photoOutput }) {
            session.removeOutput(photoOutput)
        }
        if session.inputs.contains(where: { $0 === configuredInput.input }) {
            session.removeInput(configuredInput.input)
        }
        configuredOutputs.removeAll { $0.role == role }
        configuredPreviewInputs.removeAll { $0.role == role }
    }

    private func connectRegisteredPreviewLayers() throws {
        previewLayers = previewLayers.filter { $0.value.layer != nil }
        for configured in configuredPreviewInputs {
            if previewLayers[configured.role]?.layer == nil { continue }
            try connectRegisteredPreviewLayer(for: configured)
        }
    }

    private func connectRegisteredPreviewLayer(
        for configured: ConfiguredPreviewInput
    ) throws {
        guard let layer = previewLayers[configured.role]?.layer else {
            throw MultiPhotoCaptureError.previewLayerUnavailable(configured.role.rawValue)
        }
        let portIDs = Set(configured.input.ports.map(ObjectIdentifier.init))
        if previewConnections.contains(where: { connection in
            connection.videoPreviewLayer === layer
                && connection.inputPorts.contains { portIDs.contains(ObjectIdentifier($0)) }
        }) {
            return
        }
        guard let port = configured.input.ports.first(where: { $0.mediaType == .video }) else {
            throw MultiPhotoCaptureError.videoPortUnavailable(configured.deviceID)
        }
        let connection = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
        applyVideoRotation(to: connection)
        guard session.canAddConnection(connection) else {
            throw MultiPhotoCaptureError.cannotAddOutput(configured.deviceID)
        }
        session.addConnection(connection)
        previewConnections.append(connection)
    }

    private func applyVideoRotation(to connection: AVCaptureConnection) {
        if connection.isVideoRotationAngleSupported(videoRotationAngle) {
            connection.videoRotationAngle = videoRotationAngle
        }
    }

    private func pausePreviewCycling(clearPhases: Bool) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.invalidatePreviewCycleOnQueue(clearPhases: clearPhases)
                continuation.resume()
            }
        }
        while await isPreviewCycleTransitionActive() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func invalidatePreviewCycleOnQueue(clearPhases: Bool) {
        previewCycleGeneration &+= 1
        previewCycleTimer?.setEventHandler {}
        previewCycleTimer?.cancel()
        previewCycleTimer = nil
        if clearPhases {
            previewCyclePhases.removeAll(keepingCapacity: false)
            previewCycleIndex = 0
            previewBasePhase = nil
            frontRefreshPhase = nil
            previewPolicy = .balanced
            previewMasterPlan = nil
            previewFallbackPlan = nil
            previewCadence = MultiPhotoPreviewCadenceController()
        }
    }

    private func startPreviewCycling(plan: MultiPhotoPreviewPlan) async {
        let phases = previewPhases(from: plan)
        let fallbackPlan: MultiPhotoPreviewPlan? = if plan.isRollingOverlap {
            MultiPhotoPreviewPlanner(capability: discoverAdaptiveCapability())
                .plan(for: plan.requestedRoles, policy: .rearPinned)
        } else if plan.isRearPinned {
            plan
        } else {
            nil
        }
        let fallbackPhases = fallbackPlan.map(previewPhases(from:)) ?? []
        await withCheckedContinuation { continuation in
            queue.async {
                self.invalidatePreviewCycleOnQueue(clearPhases: false)
                self.previewCyclePhases = phases
                self.previewCycleIndex = 0
                self.previewBasePhase = fallbackPhases.first ?? phases.first
                self.frontRefreshPhase = fallbackPhases.dropFirst().first { $0.roles == [.front] }
                    ?? phases.dropFirst().first { $0.roles == [.front] }
                self.previewPolicy = plan.policy
                self.previewMasterPlan = plan
                self.previewFallbackPlan = fallbackPlan
                self.previewCadence = MultiPhotoPreviewCadenceController()
                let generation = self.previewCycleGeneration
                guard phases.count > 1 else {
                    continuation.resume()
                    return
                }
                self.scheduleNextPreviewCycleOnQueue(generation: generation)
                continuation.resume()
            }
        }
    }

    private func scheduleNextPreviewCycleOnQueue(generation: UInt64) {
        guard previewCycleGeneration == generation,
              previewCyclePhases.count > 1,
              previewCycleTimer == nil else { return }
        let dwellMilliseconds: Int
        switch previewPolicy {
        case .rollingOverlap:
            dwellMilliseconds = previewCadence.tier.dwellMilliseconds
        case .rearPinned:
            dwellMilliseconds = 1_000
        case .balanced:
            dwellMilliseconds = 1_500
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + .milliseconds(dwellMilliseconds),
            leeway: .milliseconds(min(120, max(20, dwellMilliseconds / 5)))
        )
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.previewCycleTimer?.setEventHandler {}
            self.previewCycleTimer?.cancel()
            self.previewCycleTimer = nil
            guard self.previewCycleGeneration == generation else { return }
            if self.captureOperationIsActive {
                self.scheduleNextPreviewCycleOnQueue(generation: generation)
                return
            }
            if self.previewPolicy == .rearPinned
                || (self.previewPolicy == .rollingOverlap
                    && self.previewCadence.tier == .rearPinnedFrontRefresh) {
                self.refreshFrontPreviewOnQueue(generation: generation)
            } else if self.previewPolicy == .rollingOverlap {
                self.beginRollingPreviewTransitionOnQueue(generation: generation)
            } else {
                self.advancePreviewCycleOnQueue(generation: generation)
            }
        }
        previewCycleTimer = timer
        timer.resume()
    }

    private func beginRollingPreviewTransitionOnQueue(generation: UInt64) {
        guard previewCycleGeneration == generation,
              previewCyclePhases.count > 1,
              !captureOperationIsActive,
              !previewCycleTransitionActive else { return }

        let currentPhase = MultiPhotoCapturePhase(
            roles: configuredPreviewInputs.map(\.role),
            deviceIDs: configuredPreviewInputs.map(\.deviceID)
        )
        let matchingIndex = previewCyclePhases.firstIndex {
            $0.roles == currentPhase.roles && $0.deviceIDs == currentPhase.deviceIDs
        }
        let nextIndex = matchingIndex.map { ($0 + 1) % previewCyclePhases.count } ?? 0
        let nextPhase = previewCyclePhases[nextIndex]
        let preservedRoles = nextPhase.roles.filter { role in
            guard let currentIndex = currentPhase.roles.firstIndex(of: role),
                  let nextRoleIndex = nextPhase.roles.firstIndex(of: role) else { return false }
            return currentPhase.deviceIDs[currentIndex] == nextPhase.deviceIDs[nextRoleIndex]
        }
        let exitingRoles = currentPhase.roles.filter { !preservedRoles.contains($0) }
        let enteringRoles = nextPhase.roles.filter { !preservedRoles.contains($0) }
        if matchingIndex != nil,
           (preservedRoles.count != 2 || exitingRoles.count != 1 || enteringRoles.count != 1) {
            emit("preview_phase_failed", [
                "error": "rolling_transition_contract_mismatch",
                "preserved_count": String(preservedRoles.count),
                "exiting_count": String(exitingRoles.count),
                "entering_count": String(enteringRoles.count),
                "generation": String(generation)
            ])
            invalidatePreviewCycleOnQueue(clearPhases: false)
            return
        }
        guard let enteringRole = enteringRoles.first else {
            emit("preview_phase_failed", [
                "error": "rolling_transition_has_no_entering_role",
                "generation": String(generation)
            ])
            invalidatePreviewCycleOnQueue(clearPhases: false)
            return
        }

        previewCycleTransitionActive = true
        let baseline = previewFrameTimestamps[enteringRole]
        let cachedFrameTimestamp = exitingRoles.compactMap { previewFrameTimestamps[$0] }
            .max(by: { $0.nanoseconds < $1.nanoseconds })
        let startedAt = DispatchTime.now().uptimeNanoseconds
        if let plan = previewMasterPlan {
            publishPreviewPlan(plan.runtimePlan(
                activeRoles: preservedRoles,
                refreshingRole: enteringRole,
                reason: "rolling_transition"
            ))
        }
        emit("preview_transition_started", [
            "phase": String(nextIndex),
            "preserved_roles": preservedRoles.map(\.rawValue).joined(separator: ","),
            "exiting_roles": exitingRoles.map(\.rawValue).joined(separator: ","),
            "entering_roles": enteringRoles.map(\.rawValue).joined(separator: ","),
            "requested_cadence_ms": "250",
            "applied_cadence_ms": String(previewCadence.tier.dwellMilliseconds),
            "actual_live_count": String(preservedRoles.count),
            "generation": String(generation)
        ])
        let safeFallbackPhase = previewBasePhase
        Task { [weak self] in
            guard let self else { return }
            await self.performRollingPreviewTransition(
                generation: generation,
                previousPhase: currentPhase,
                nextPhase: nextPhase,
                nextIndex: nextIndex,
                enteringRole: enteringRole,
                baseline: baseline,
                cachedFrameTimestamp: cachedFrameTimestamp,
                startedAt: startedAt,
                safeFallbackPhase: safeFallbackPhase
            )
        }
    }

    private func performRollingPreviewTransition(
        generation: UInt64,
        previousPhase: MultiPhotoCapturePhase,
        nextPhase: MultiPhotoCapturePhase,
        nextIndex: Int,
        enteringRole: MultiCameraRole,
        baseline: CaptureClock?,
        cachedFrameTimestamp: CaptureClock?,
        startedAt: UInt64,
        safeFallbackPhase: MultiPhotoCapturePhase?
    ) async {
        do {
            let result = try await transitionPreview(
                to: nextPhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                expectedPreviewGeneration: generation
            )
            try await startSession()
            let frame = try await waitForAdvancingPreviewFrame(
                for: enteringRole,
                after: baseline
            )
            guard await isPreviewCycleGenerationValid(generation),
                  !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            let finishedAt = DispatchTime.now().uptimeNanoseconds
            await withCheckedContinuation { continuation in
                queue.async {
                    guard self.previewCycleGeneration == generation,
                          !self.captureOperationIsActive else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    self.previewCycleIndex = nextIndex
                    let appliedCadence = self.previewCadence.tier
                    let firstPTSLatencyMilliseconds = Int((finishedAt - startedAt) / 1_000_000)
                    let thermalState = ProcessInfo.processInfo.thermalState
                    let stable = result.hardwareCost <= 0.9
                        && result.systemPressureCost <= 0.9
                        && thermalState != .serious
                        && thermalState != .critical
                        && firstPTSLatencyMilliseconds <= appliedCadence.dwellMilliseconds * 2
                    let nextCadence = stable
                        ? self.previewCadence.recordStableTransition()
                        : self.previewCadence.recordFailure()
                    if let plan = self.previewMasterPlan {
                        self.publishPreviewPlan(plan.runtimePlan(
                            activeRoles: nextPhase.roles,
                            reason: "rolling_live"
                        ))
                    }
                    let cacheAgeMilliseconds = cachedFrameTimestamp.map {
                        max(0, frame.nanoseconds - $0.nanoseconds) / 1_000_000
                    }
                    self.emit("preview_phase_advanced", [
                        "phase": String(nextIndex),
                        "roles": nextPhase.roles.map(\.rawValue).joined(separator: ","),
                        "preserved_roles": result.preservedRoles.map(\.rawValue).joined(separator: ","),
                        "exiting_roles": result.exitingRoles.map(\.rawValue).joined(separator: ","),
                        "entering_roles": result.enteringRoles.map(\.rawValue).joined(separator: ","),
                        "preserved_connection_count": String(result.preservedConnectionCount),
                        "first_pts_latency_ms": String(firstPTSLatencyMilliseconds),
                        "cache_age_ms": cacheAgeMilliseconds.map(String.init) ?? "unknown",
                        "requested_cadence_ms": "250",
                        "applied_cadence_ms": String(appliedCadence.dwellMilliseconds),
                        "next_cadence": nextCadence.rawValue,
                        "actual_live_count": String(nextPhase.roles.count),
                        "hardware_cost": String(result.hardwareCost),
                        "system_pressure_cost": String(result.systemPressureCost),
                        "thermal": Self.thermalStateName(thermalState),
                        "stable": String(stable),
                        "generation": String(generation)
                    ])
                    self.previewCycleTransitionActive = false
                    self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    continuation.resume()
                }
            }
        } catch {
            guard await isPreviewCycleGenerationValid(generation),
                  !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            var rollback = "failed"
            do {
                try await configurePreview(
                    phase: previousPhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                    capturesPreviewFrames: true,
                    expectedPreviewGeneration: generation
                )
                try await startSession()
                rollback = "restored"
            } catch {
                rollback = "failed"
            }
            if rollback == "failed",
               let safeFallbackPhase,
               safeFallbackPhase.roles != previousPhase.roles
                || safeFallbackPhase.deviceIDs != previousPhase.deviceIDs {
                do {
                    try await configurePreview(
                        phase: safeFallbackPhase,
                        maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                        capturesPreviewFrames: true,
                        expectedPreviewGeneration: generation
                    )
                    try await startSession()
                    rollback = "safe_fallback"
                } catch {
                    rollback = "failed"
                }
            }
            let rollbackResult = rollback
            let failureDescription = error.localizedDescription
            await withCheckedContinuation { continuation in
                queue.async {
                    guard self.previewCycleGeneration == generation else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    self.previewCycleTransitionActive = false
                    if rollbackResult == "restored" || rollbackResult == "safe_fallback" {
                        let activeRoles: [MultiCameraRole]
                        let plan: MultiPhotoPreviewPlan?
                        let nextCadence: MultiPhotoPreviewCadenceTier
                        if rollbackResult == "safe_fallback", let safeFallbackPhase {
                            self.previewCadence = MultiPhotoPreviewCadenceController(
                                tier: .rearPinnedFrontRefresh
                            )
                            activeRoles = safeFallbackPhase.roles
                            plan = self.previewFallbackPlan ?? self.previewMasterPlan
                            nextCadence = .rearPinnedFrontRefresh
                            if let fallbackIndex = self.previewCyclePhases.firstIndex(where: {
                                $0.roles == safeFallbackPhase.roles
                                    && $0.deviceIDs == safeFallbackPhase.deviceIDs
                            }) {
                                self.previewCycleIndex = fallbackIndex
                            }
                        } else {
                            activeRoles = previousPhase.roles
                            plan = self.previewMasterPlan
                            nextCadence = self.previewCadence.recordFailure()
                        }
                        if let plan {
                            self.publishPreviewPlan(plan.runtimePlan(
                                activeRoles: activeRoles,
                                reason: "rolling_rollback"
                            ))
                        }
                        self.emit("preview_rolling_transition_failed", [
                            "phase": String(nextIndex),
                            "roles": nextPhase.roles.map(\.rawValue).joined(separator: ","),
                            "error": failureDescription,
                            "rollback": rollbackResult,
                            "next_cadence": nextCadence.rawValue,
                            "generation": String(generation)
                        ])
                        self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    } else {
                        self.emit("preview_phase_failed", [
                            "phase": String(nextIndex),
                            "roles": nextPhase.roles.map(\.rawValue).joined(separator: ","),
                            "error": failureDescription,
                            "rollback": rollbackResult,
                            "generation": String(generation)
                        ])
                        self.invalidatePreviewCycleOnQueue(clearPhases: false)
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func refreshFrontPreviewOnQueue(generation: UInt64) {
        guard previewCycleGeneration == generation,
              !captureOperationIsActive,
              !previewCycleTransitionActive,
              let basePhase = previewBasePhase,
              let frontPhase = frontRefreshPhase else { return }
        previewCycleTransitionActive = true
        Task { [weak self] in
            await self?.performFrontPreviewRefresh(
                generation: generation,
                basePhase: basePhase,
                frontPhase: frontPhase
            )
        }
    }

    private func performFrontPreviewRefresh(
        generation: UInt64,
        basePhase: MultiPhotoCapturePhase,
        frontPhase: MultiPhotoCapturePhase
    ) async {
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let baseline = await latestPreviewFrameTimestamp(for: .front)
        do {
            guard await isPreviewCycleGenerationValid(generation), !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            await publishFallbackRuntimePlan(
                generation: generation,
                activeRoles: [],
                refreshingRole: .front,
                reason: "front_refresh"
            )
            try await configurePreview(
                phase: frontPhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                capturesPreviewFrames: true,
                expectedPreviewGeneration: generation
            )
            try await startSession()
            let frame = try await waitForAdvancingPreviewFrame(
                for: .front,
                after: baseline
            )
            guard await isPreviewCycleGenerationValid(generation), !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            try await configurePreview(
                phase: basePhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                capturesPreviewFrames: true,
                expectedPreviewGeneration: generation
            )
            try await startSession()
            let finishedAt = DispatchTime.now().uptimeNanoseconds
            await withCheckedContinuation { continuation in
                queue.async {
                    guard self.previewCycleGeneration == generation else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    if let plan = self.previewFallbackPlan ?? self.previewMasterPlan {
                        self.publishPreviewPlan(plan.runtimePlan(
                            activeRoles: basePhase.roles,
                            reason: "front_refresh_restored"
                        ))
                    }
                    let appliedCadence = self.previewCadence.tier
                    let durationMilliseconds = Int((finishedAt - startedAt) / 1_000_000)
                    let thermalState = ProcessInfo.processInfo.thermalState
                    let stable = self.session.hardwareCost <= 0.9
                        && self.session.systemPressureCost <= 0.9
                        && thermalState != .serious
                        && thermalState != .critical
                        && durationMilliseconds <= 3_000
                    let nextCadence = self.previewPolicy == .rollingOverlap
                        ? (stable
                            ? self.previewCadence.recordStableTransition()
                            : self.previewCadence.recordFailure())
                        : self.previewCadence.tier
                    if let matchingIndex = self.previewCyclePhases.firstIndex(where: {
                        $0.roles == basePhase.roles && $0.deviceIDs == basePhase.deviceIDs
                    }) {
                        self.previewCycleIndex = matchingIndex
                    }
                    self.emit("preview_front_refresh_restored", [
                        "refresh_frame_pts": String(frame.nanoseconds),
                        "refresh_duration_ms": String(durationMilliseconds),
                        "next_cadence": nextCadence.rawValue,
                        "hardware_cost": String(self.session.hardwareCost),
                        "system_pressure_cost": String(self.session.systemPressureCost),
                        "thermal": Self.thermalStateName(thermalState),
                        "generation": String(generation)
                    ])
                    self.previewCycleTransitionActive = false
                    self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    continuation.resume()
                }
            }
        } catch is CancellationError {
            await setPreviewCycleTransitionActive(false)
        } catch {
            guard await isPreviewCycleGenerationValid(generation),
                  !captureOperationIsActive else {
                await setPreviewCycleTransitionActive(false)
                return
            }
            var rollback = "failed"
            do {
                try await configurePreview(
                    phase: basePhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                    capturesPreviewFrames: true,
                    expectedPreviewGeneration: generation
                )
                try await startSession()
                rollback = "restored"
            } catch {
                rollback = "failed"
            }
            await withCheckedContinuation { continuation in
                queue.async {
                    guard self.previewCycleGeneration == generation else {
                        self.previewCycleTransitionActive = false
                        continuation.resume()
                        return
                    }
                    self.previewCycleTransitionActive = false
                    if rollback == "restored" {
                        if self.previewPolicy == .rollingOverlap {
                            _ = self.previewCadence.recordFailure()
                        }
                        if let plan = self.previewFallbackPlan ?? self.previewMasterPlan {
                            self.publishPreviewPlan(plan.runtimePlan(
                                activeRoles: basePhase.roles,
                                reason: "front_refresh_rollback"
                            ))
                        }
                        self.emit("preview_front_refresh_retry", [
                            "error": error.localizedDescription,
                            "rollback": rollback,
                            "next_cadence": self.previewCadence.tier.rawValue,
                            "generation": String(generation)
                        ])
                        self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    } else {
                        self.emit("preview_front_refresh_failed", [
                            "error": error.localizedDescription,
                            "rollback": rollback,
                            "generation": String(generation)
                        ])
                        self.invalidatePreviewCycleOnQueue(clearPhases: false)
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func publishFallbackRuntimePlan(
        generation: UInt64,
        activeRoles: [MultiCameraRole],
        refreshingRole: MultiCameraRole?,
        reason: String
    ) async {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.previewCycleGeneration == generation else {
                    continuation.resume()
                    return
                }
                if let plan = self.previewFallbackPlan ?? self.previewMasterPlan {
                    self.publishPreviewPlan(plan.runtimePlan(
                        activeRoles: activeRoles,
                        refreshingRole: refreshingRole,
                        reason: reason
                    ))
                }
                continuation.resume()
            }
        }
    }

    private func isPreviewCycleGenerationValid(_ generation: UInt64) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.previewCycleGeneration == generation)
            }
        }
    }

    private func setPreviewCycleTransitionActive(_ active: Bool) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.previewCycleTransitionActive = active
                continuation.resume()
            }
        }
    }

    private func isPreviewCycleTransitionActive() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.previewCycleTransitionActive)
            }
        }
    }

    /// Refreshes the front preview briefly, then restores the pinned rear
    /// graph.  The rear panes are intentionally cached during this interval;
    /// they must not be described as live while their connections are absent.
    public func refreshFrontPreview() async throws {
        let operation = try beginOperation()
        defer { finishOperation(operation) }
        await pausePreviewCycling(clearPhases: false)
        let phases = await previewRefreshPhases()
        guard phases.policy == .rearPinned,
              let basePhase = phases.base,
              let refreshPhase = phases.front else {
            throw MultiPhotoCaptureError.noSupportedPlan
        }
        try validate(operation)
        emit("preview_front_refresh_started", [
            "pinned_roles": basePhase.roles.map(\.rawValue).joined(separator: ","),
            "refresh_roles": refreshPhase.roles.map(\.rawValue).joined(separator: ",")
        ])
        do {
            let baseline = await latestPreviewFrameTimestamp(for: .front)
            try await configurePreview(
                phase: refreshPhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                capturesPreviewFrames: true
            )
            try validate(operation)
            try await startSession()
            try validate(operation)
            let frame = try await waitForAdvancingPreviewFrame(
                for: .front,
                after: baseline
            )
            try validate(operation)
            try await configurePreview(
                phase: basePhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                capturesPreviewFrames: true
            )
            try validate(operation)
            try await startSession()
            emit("preview_front_refresh_restored", [
                "pinned_roles": basePhase.roles.map(\.rawValue).joined(separator: ","),
                "refresh_frame_pts": String(frame.nanoseconds),
                "refresh_duration_ms": "pts"
            ])
        } catch {
            if isOperationValid(operation) {
                try? await configurePreview(
                    phase: basePhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                    capturesPreviewFrames: true
                )
                try? await startSession()
            }
            emit("preview_front_refresh_failed", [
                "error": error.localizedDescription,
                "rollback": isOperationValid(operation) ? "attempted" : "superseded"
            ])
            throw error
        }
    }

    private func previewRefreshPhases() async -> (
        policy: MultiPhotoPreviewPolicy,
        base: MultiPhotoCapturePhase?,
        front: MultiPhotoCapturePhase?
    ) {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: (
                    self.previewPolicy,
                    self.previewBasePhase,
                    self.frontRefreshPhase
                ))
            }
        }
    }

    private func advancePreviewCycleOnQueue(generation: UInt64) {
        guard previewCycleGeneration == generation,
              previewCyclePhases.count > 1,
              !captureOperationIsActive else { return }
        let nextIndex = (previewCycleIndex + 1) % previewCyclePhases.count
        let phase = previewCyclePhases[nextIndex]
        do {
            try configurePreviewOnQueue(
                phase: phase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount
            )
            if !session.isRunning { session.startRunning() }
            previewCycleIndex = nextIndex
            emit("preview_phase_advanced", [
                "phase": String(nextIndex),
                "roles": phase.roles.map(\.rawValue).joined(separator: ",")
            ])
            scheduleNextPreviewCycleOnQueue(generation: generation)
        } catch {
            let previousPhase = previewCyclePhases[previewCycleIndex]
            var rollback = "not_attempted"
            do {
                try configurePreviewOnQueue(
                    phase: previousPhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount
                )
                if !session.isRunning { session.startRunning() }
                rollback = "restored"
            } catch {
                rollback = "failed"
            }
            invalidatePreviewCycleOnQueue(clearPhases: false)
            emit("preview_phase_failed", [
                "phase": String(nextIndex),
                "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                "error": error.localizedDescription,
                "rollback": rollback
            ])
        }
    }

    private static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    private var captureOperationIsActive: Bool {
        operationLock.withLock { activeOperationID != nil }
    }

    private func configure(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var configurationOpen = false
                do {
                    guard AVCaptureMultiCamSession.isMultiCamSupported else {
                        throw MultiPhotoCaptureError.multiCamUnavailable
                    }
                    self.session.beginConfiguration()
                    configurationOpen = true
                    for connection in self.session.connections {
                        self.session.removeConnection(connection)
                    }
                    self.previewConnections.removeAll(keepingCapacity: false)
                    self.previewDataOutputs.values.forEach {
                        $0.setSampleBufferDelegate(nil, queue: nil)
                    }
                    self.previewDataOutputs.removeAll(keepingCapacity: false)
                    self.previewFrameDelegates.removeAll(keepingCapacity: false)
                    self.previewFrameSourceGenerations.removeAll(keepingCapacity: false)
                    self.session.outputs.forEach(self.session.removeOutput)
                    self.session.inputs.forEach(self.session.removeInput)
                    self.configuredOutputs.removeAll(keepingCapacity: true)
                    self.configuredPreviewInputs.removeAll(keepingCapacity: false)

                    for (role, deviceID) in zip(phase.roles, phase.deviceIDs) {
                        guard let device = self.device(withID: deviceID) else {
                            throw MultiPhotoCaptureError.deviceNotFound(deviceID)
                        }
                        guard self.role(for: device) == role else {
                            throw MultiPhotoCaptureError.roleDeviceMismatch(
                                role: role.rawValue,
                                deviceID: deviceID
                            )
                        }
                        try self.setSustainableFormat(on: device, preferLowestCost: false)
                        let input = try AVCaptureDeviceInput(device: device)
                        guard self.session.canAddInput(input) else {
                            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
                        }
                        self.session.addInputWithNoConnections(input)

                        let output = AVCapturePhotoOutput()
                        guard self.session.canAddOutput(output) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
                        }
                        self.session.addOutputWithNoConnections(output)
                        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
                            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
                        }
                        let connection = AVCaptureConnection(inputPorts: [port], output: output)
                        self.applyVideoRotation(to: connection)
                        guard self.session.canAddConnection(connection) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
                        }
                        self.session.addConnection(connection)
                        self.configureFastPhotoCapture(on: output)
                        if let dimensions = self.preferredPhotoDimensions(
                            for: device,
                            preferLowestCost: false,
                            requested: self.previewRequestedPhotoDimensions,
                            maximumPixelCount: maximumPhotoPixelCount
                        ) {
                            output.maxPhotoDimensions = dimensions
                        }
                        let configuredOutput = ConfiguredPhotoOutput(
                            role: role,
                            deviceID: deviceID,
                            device: device,
                            input: input,
                            output: output
                        )
                        self.configuredOutputs.append(configuredOutput)
                        self.preparePhotoSettings(for: configuredOutput)
                    }
                    self.session.commitConfiguration()
                    configurationOpen = false
                    if self.session.hardwareCost > 1 {
                        try self.reduceHardwareCost(maximumPhotoPixelCount: maximumPhotoPixelCount)
                    }
                    guard self.session.hardwareCost <= 1 else {
                        throw MultiPhotoCaptureError.hardwareBudgetExceeded(self.session.hardwareCost)
                    }
                    continuation.resume()
                } catch {
                    if configurationOpen { self.session.commitConfiguration() }
                    self.configuredOutputs.removeAll(keepingCapacity: false)
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func startSession() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if !self.session.isRunning { self.session.startRunning() }
                continuation.resume()
            }
        }
    }

    private func preparedCaptureGraphMatches(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.session.isRunning,
                      self.activeDelegates.isEmpty,
                      phase.roles.count == phase.deviceIDs.count,
                      self.configuredOutputs.count == phase.roles.count else {
                    continuation.resume(returning: false)
                    return
                }
                let matches = zip(self.configuredOutputs.indices, self.configuredOutputs).allSatisfy {
                    index, configured in
                    guard configured.role == phase.roles[index],
                          configured.deviceID == phase.deviceIDs[index],
                          self.session.inputs.contains(where: { $0 === configured.input }),
                          self.session.outputs.contains(where: { $0 === configured.output }),
                          let connection = configured.output.connection(with: .video),
                          connection.isEnabled,
                          connection.isActive,
                          let expected = self.preferredPhotoDimensions(
                              for: configured.device,
                              preferLowestCost: false,
                              requested: self.previewRequestedPhotoDimensions,
                              maximumPixelCount: maximumPhotoPixelCount
                          ) else { return false }
                    let applied = configured.output.maxPhotoDimensions
                    return applied.width == expected.width && applied.height == expected.height
                }
                continuation.resume(returning: matches)
            }
        }
    }

    private func configureFastPhotoCapture(on output: AVCapturePhotoOutput) {
        output.maxPhotoQualityPrioritization = .balanced
        if output.isZeroShutterLagSupported {
            output.isZeroShutterLagEnabled = true
        }
        if output.isResponsiveCaptureSupported {
            output.isResponsiveCaptureEnabled = true
        }
        if output.isFastCapturePrioritizationSupported {
            output.isFastCapturePrioritizationEnabled = true
        }
    }

    private func preparePhotoSettings(for configured: ConfiguredPhotoOutput) {
        let settings = AVCapturePhotoSettings()
        settings.maxPhotoDimensions = configured.output.maxPhotoDimensions
        settings.photoQualityPrioritization = configured.output.maxPhotoQualityPrioritization
        let role = configured.role.rawValue
        let dimensions = configured.output.maxPhotoDimensions
        configured.output.setPreparedPhotoSettingsArray([settings]) { [weak self] prepared, error in
            self?.emit("photo_settings_prepared", [
                "role": role,
                "width": String(dimensions.width),
                "height": String(dimensions.height),
                "prepared": String(prepared),
                "error": error?.localizedDescription ?? ""
            ])
        }
    }

    private func stopSession() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if self.session.isRunning { self.session.stopRunning() }
                continuation.resume()
            }
        }
    }

    private func waitUntilCaptureReady(
        phase: MultiPhotoCapturePhase,
        operation: OperationToken
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        var lastReason = "session_not_ready"
        while clock.now < deadline {
            try validate(operation)
            let check = await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(returning: self.captureReadinessCheck(for: phase))
                }
            }
            switch check {
            case .ready:
                return
            case .waiting(let reason):
                lastReason = reason
                try await Task.sleep(for: .milliseconds(40))
            case .failed(let error):
                throw error
            }
        }
        throw MultiPhotoCaptureError.captureOutputNotReady(lastReason)
    }

    private func captureReadinessCheck(for phase: MultiPhotoCapturePhase) -> CaptureReadinessCheck {
        guard session.isRunning else { return .waiting("session_not_running") }
        guard phase.roles.count == phase.deviceIDs.count,
              configuredOutputs.count == phase.roles.count else {
            return .failed(.captureFailed("사진 역할과 출력 구성이 일치하지 않습니다."))
        }
        guard activeDelegates.isEmpty else { return .waiting("previous_delegate_active") }
        for (index, configured) in configuredOutputs.enumerated() {
            let expectedRole = phase.roles[index]
            let expectedDeviceID = phase.deviceIDs[index]
            guard configured.role == expectedRole,
                  configured.deviceID == expectedDeviceID,
                  role(for: configured.device) == expectedRole else {
                return .failed(.roleDeviceMismatch(
                    role: expectedRole.rawValue,
                    deviceID: expectedDeviceID
                ))
            }
            guard session.inputs.contains(where: { $0 === configured.input }),
                  session.outputs.contains(where: { $0 === configured.output }),
                  let connection = configured.output.connection(with: .video),
                  connection.isEnabled,
                  connection.isActive else {
                return .waiting(configured.deviceID + ":connection_not_active")
            }
            let dimensions = configured.output.maxPhotoDimensions
            guard dimensions.width > 0, dimensions.height > 0 else {
                return .failed(.captureOutputNotReady(configured.deviceID + ":invalid_dimensions"))
            }
            guard configured.output.captureReadiness == .ready else {
                return .waiting(
                    configured.deviceID + ":readiness_" + String(configured.output.captureReadiness.rawValue)
                )
            }
        }
        return .ready
    }

    private func capturePhase(
        phase: MultiPhotoCapturePhase,
        fallbackTimestamp: CaptureClock,
        operation: OperationToken
    ) async throws -> [CapturedPhoto] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard self.isOperationValid(operation) else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    guard phase.roles.count == phase.deviceIDs.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed("사진 역할과 장치 구성이 일치하지 않습니다."))
                        return
                    }
                    let outputs = self.configuredOutputs
                    guard outputs.count == phase.roles.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed(
                            "사진 출력 구성이 일치하지 않습니다."
                        ))
                        return
                    }
                    switch self.captureReadinessCheck(for: phase) {
                    case .ready:
                        break
                    case .waiting(let reason):
                        continuation.resume(throwing: MultiPhotoCaptureError.captureOutputNotReady(reason))
                        return
                    case .failed(let error):
                        continuation.resume(throwing: error)
                        return
                    }
                    var coordinator: CapturePhaseCoordinator!
                    coordinator = CapturePhaseCoordinator(
                        expectedCount: outputs.count,
                        maxBytes: self.maxInMemoryBytes
                    ) { result in
                        self.clearActivePhaseCoordinator(coordinator)
                        continuation.resume(with: result)
                    }
                    self.setActivePhaseCoordinator(coordinator)
                    self.queue.asyncAfter(deadline: .now() + 15) {
                        coordinator.cancel(with: MultiPhotoCaptureError.captureTimedOut)
                    }
                    for configured in outputs {
                        let delegateID = UUID().uuidString
                        let delegate = MultiPhotoDelegate(
                            role: configured.role,
                            deviceID: configured.deviceID,
                            appliedPhotoDimensions: MultiPhotoDimensions(
                                width: Int(configured.output.maxPhotoDimensions.width),
                                height: Int(configured.output.maxPhotoDimensions.height)
                            ),
                            fallbackTimestamp: fallbackTimestamp
                        ) { result in
                            self.queue.async {
                                self.activeDelegates.removeValue(forKey: delegateID)
                                switch result {
                                case .success(let photo):
                                    self.emit("photo_delegate_complete", [
                                        "operation_id": operation.id.uuidString,
                                        "role": photo.role.rawValue,
                                        "device": photo.deviceID,
                                        "bytes": String(photo.data.count)
                                    ])
                                case .failure(let error):
                                    self.emit("photo_delegate_failed", [
                                        "operation_id": operation.id.uuidString,
                                        "role": configured.role.rawValue,
                                        "device": configured.deviceID,
                                        "error": error.localizedDescription
                                    ])
                                }
                                coordinator.receive(result)
                            }
                        }
                        self.activeDelegates[delegateID] = delegate
                        let settings = AVCapturePhotoSettings()
                        settings.maxPhotoDimensions = configured.output.maxPhotoDimensions
                        settings.photoQualityPrioritization = configured.output.maxPhotoQualityPrioritization
                        self.emit("photo_request_begin", [
                            "operation_id": operation.id.uuidString,
                            "role": configured.role.rawValue,
                            "device": configured.deviceID,
                            "width": String(settings.maxPhotoDimensions.width),
                            "height": String(settings.maxPhotoDimensions.height),
                            "quality": String(settings.photoQualityPrioritization.rawValue),
                            "readiness": String(configured.output.captureReadiness.rawValue),
                            "zero_shutter_lag": String(configured.output.isZeroShutterLagEnabled),
                            "responsive_capture": String(configured.output.isResponsiveCaptureEnabled),
                            "fast_capture": String(configured.output.isFastCapturePrioritizationEnabled)
                        ])
                        configured.output.capturePhoto(with: settings, delegate: delegate)
                    }
                }
            }
        } onCancel: {
            self.cancelActivePhaseCoordinator(with: CancellationError())
        }
    }

    private func beginOperation() throws -> OperationToken {
        operationLock.lock()
        defer { operationLock.unlock() }
        guard activeOperationID == nil else {
            throw MultiPhotoCaptureError.operationInProgress
        }
        operationGeneration &+= 1
        let token = OperationToken(id: UUID(), generation: operationGeneration)
        activeOperationID = token.id
        return token
    }

    private func finishOperation(_ token: OperationToken) {
        operationLock.lock()
        if activeOperationID == token.id { activeOperationID = nil }
        operationLock.unlock()
    }

    private func emit(_ event: String, _ fields: [String: String] = [:]) {
        let handler = eventLock.withLock { storedEventHandler }
        handler?(event, fields)
    }

    private func publishPreviewPlan(_ plan: MultiPhotoPreviewPlan) {
        let update = eventLock.withLock { () -> (
            (@Sendable (MultiPhotoPreviewPlan, UInt64) -> Void)?,
            UInt64
        ) in
            previewPlanSequence &+= 1
            return (storedPreviewPlanHandler, previewPlanSequence)
        }
        update.0?(plan, update.1)
    }

    private func validate(_ token: OperationToken) throws {
        try Task.checkCancellation()
        if !isOperationValid(token) { throw CancellationError() }
    }

    private func isOperationValid(_ token: OperationToken) -> Bool {
        operationLock.lock()
        let valid = activeOperationID == token.id && operationGeneration == token.generation
        operationLock.unlock()
        return valid
    }

    private func ensureCaptureIsIdle() throws {
        operationLock.lock()
        let busy = activeOperationID != nil
        operationLock.unlock()
        if busy { throw MultiPhotoCaptureError.operationInProgress }
    }

    private func invalidateActiveOperation() {
        operationLock.lock()
        operationGeneration &+= 1
        let coordinator = activePhaseCoordinator
        operationLock.unlock()
        coordinator?.cancel(with: CancellationError())
    }

    private func setActivePhaseCoordinator(_ coordinator: CapturePhaseCoordinator) {
        operationLock.lock()
        activePhaseCoordinator = coordinator
        operationLock.unlock()
    }

    private func clearActivePhaseCoordinator(_ coordinator: CapturePhaseCoordinator) {
        operationLock.lock()
        if activePhaseCoordinator === coordinator { activePhaseCoordinator = nil }
        operationLock.unlock()
    }

    private func cancelActivePhaseCoordinator(with error: Error) {
        operationLock.lock()
        let coordinator = activePhaseCoordinator
        operationLock.unlock()
        coordinator?.cancel(with: error)
    }

    private func waitForDelegatesToDrain(timeout: Duration) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            let isEmpty = await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(returning: self.activeDelegates.isEmpty)
                }
            }
            if isEmpty { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw MultiPhotoCaptureError.captureTimedOut
    }

    private func planWithCompletedPhases(
        _ completedPhases: [MultiPhotoCapturePhase],
        fallbackPlan: MultiPhotoCapturePlan,
        originalPlan: MultiPhotoCapturePlan
    ) -> MultiPhotoCapturePlan {
        guard !completedPhases.isEmpty else { return fallbackPlan }
        guard completedPhases != originalPlan.phases else { return originalPlan }

        let strategy = strategy(for: completedPhases)
        return MultiPhotoCapturePlan(
            kind: .sequential,
            phases: completedPhases,
            isExactSimultaneous: false,
            reason: "phase_replanned_after_failure",
            strategy: strategy
        )
    }

    private func strategy(for phases: [MultiPhotoCapturePhase]) -> MultiPhotoCaptureStrategy {
        switch phases.map({ $0.roles.count }).sorted(by: >) {
        case [4]: return .fourSimultaneous
        case [3, 1]: return .threePlusOne
        case [2, 2]: return .twoPlusTwo
        case [2, 1, 1]: return .twoPlusOnePlusOne
        case [1, 1, 1, 1]: return .sequential
        default: return .unavailable
        }
    }

    private func measuredPlan(
        _ plan: MultiPhotoCapturePlan,
        assets: [MultiPhotoAsset],
        resolution: MultiPhotoResolutionConfiguration? = nil
    ) -> MultiPhotoCapturePlan {
        var isExactSimultaneous = plan.isExactSimultaneous
        var reason = plan.reason
        if plan.isExactSimultaneous,
           let minimum = assets.map(\.presentationTimestampDeltaNanoseconds).min(),
           let maximum = assets.map(\.presentationTimestampDeltaNanoseconds).max(),
           maximum - minimum > 50_000_000 {
            isExactSimultaneous = false
            reason = "measured_pts_delta_exceeded_50ms"
        }
        guard isExactSimultaneous != plan.isExactSimultaneous || resolution != nil else {
            return plan
        }
        return MultiPhotoCapturePlan(
            kind: plan.kind,
            phases: plan.phases,
            isExactSimultaneous: isExactSimultaneous,
            reason: reason,
            strategy: plan.strategy,
            resolution: resolution ?? plan.resolution
        )
    }

    private func hostClock() -> CaptureClock {
        CaptureClock(nanoseconds: Int64(DispatchTime.now().uptimeNanoseconds))
    }

    private func memoryURL(takeID: String, role: MultiCameraRole) -> URL {
        URL(string: "memory://\(takeID)/\(role.rawValue)")!
    }

    private static func memoryDerivativeURL(takeID: String, role: MultiCameraRole) -> URL {
        URL(string: "memory://\(takeID)/derived/\(role.rawValue)")!
    }

    private func setPreviewFormat(
        on device: AVCaptureDevice,
        preferLowestCost: Bool
    ) throws {
        let candidates = device.formats.filter { format in
            format.isMultiCamSupported
                && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 15 }
        }.sorted { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            return Int64(left.width) * Int64(left.height) < Int64(right.width) * Int64(right.height)
        }
        guard !candidates.isEmpty else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let target: AVCaptureDevice.Format
        if preferLowestCost {
            target = candidates[0]
        } else {
            target = candidates.last(where: {
                let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height) <= 1_280 * 720
            }) ?? candidates[0]
        }
        guard let range = target.videoSupportedFrameRateRanges
            .filter({ $0.maxFrameRate >= 15 })
            .max(by: { $0.maxFrameRate < $1.maxFrameRate }) else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let requestedRate = preferLowestCost ? 15.0 : 24.0
        let frameRate = min(max(requestedRate, range.minFrameRate), range.maxFrameRate)
        let timescale = CMTimeScale(max(1, Int32(frameRate.rounded(.down))))
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = target
        let duration = CMTime(value: 1, timescale: timescale)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    private func reducePreviewHardwareCost() throws {
        session.beginConfiguration()
        do {
            for configured in configuredPreviewInputs {
                try setPreviewFormat(on: configured.device, preferLowestCost: true)
            }
            for configured in configuredOutputs {
                if let dimensions = preferredPhotoDimensions(
                    for: configured.device,
                    preferLowestCost: false,
                    requested: previewRequestedPhotoDimensions,
                    maximumPixelCount: previewMaximumPhotoPixelCount
                ) {
                    configured.output.maxPhotoDimensions = dimensions
                }
                preparePhotoSettings(for: configured)
            }
            session.commitConfiguration()
        } catch {
            session.commitConfiguration()
            throw error
        }
    }

    private func setSustainableFormat(
        on device: AVCaptureDevice,
        preferLowestCost: Bool
    ) throws {
        let candidates = device.formats.filter { format in
            format.isMultiCamSupported
                && format.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 30 && $0.maxFrameRate >= 30
                }
        }.sorted { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            return Int64(left.width) * Int64(left.height) < Int64(right.width) * Int64(right.height)
        }
        guard !candidates.isEmpty else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let target: AVCaptureDevice.Format
        if preferLowestCost {
            target = candidates[0]
        } else {
            target = candidates.last(where: {
                let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height) <= 1_920 * 1_080
            }) ?? candidates[0]
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = target
        let duration = CMTime(value: 1, timescale: 30)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    private func preferredPhotoDimensions(
        for device: AVCaptureDevice,
        preferLowestCost: Bool,
        requested: MultiPhotoDimensions? = nil,
        maximumPixelCount: Int? = nil
    ) -> CMVideoDimensions? {
        let dimensions = device.activeFormat.supportedMaxPhotoDimensions.sorted {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        }
        if preferLowestCost { return dimensions.first }
        if let requested,
           let exact = dimensions.first(where: {
               Int($0.width) == requested.width && Int($0.height) == requested.height
           }) {
            return exact
        }
        guard let maximumPixelCount else { return dimensions.last }
        return dimensions.last(where: {
            Int64($0.width) * Int64($0.height) <= Int64(maximumPixelCount)
        }) ?? dimensions.first
    }

    private func reduceHardwareCost(maximumPhotoPixelCount: Int?) throws {
        session.beginConfiguration()
        do {
            for configured in configuredOutputs {
                try setSustainableFormat(on: configured.device, preferLowestCost: true)
                if let dimensions = preferredPhotoDimensions(
                    for: configured.device,
                    preferLowestCost: true,
                    requested: previewRequestedPhotoDimensions,
                    maximumPixelCount: maximumPhotoPixelCount
                ) {
                    configured.output.maxPhotoDimensions = dimensions
                }
                preparePhotoSettings(for: configured)
            }
            session.commitConfiguration()
        } catch {
            session.commitConfiguration()
            throw error
        }
    }
}

private struct CapturedPhoto: Sendable {
    let role: MultiCameraRole
    let deviceID: String
    let appliedPhotoDimensions: MultiPhotoDimensions
    let data: Data
    let presentationTimestamp: CaptureClock
    let hostTimestamp: CaptureClock
}

private final class PreviewFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let role: MultiCameraRole
    private let onFrame: (MultiCameraRole, CMSampleBuffer) -> Void

    init(role: MultiCameraRole, onFrame: @escaping (MultiCameraRole, CMSampleBuffer) -> Void) {
        self.role = role
        self.onFrame = onFrame
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        onFrame(role, sampleBuffer)
    }
}

private final class CapturePhaseCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private let expectedCount: Int
    private let maxBytes: Int
    private let completion: (Result<[CapturedPhoto], Error>) -> Void
    private var results: [CapturedPhoto] = []
    private var totalBytes = 0
    private var isComplete = false

    init(expectedCount: Int, maxBytes: Int, completion: @escaping (Result<[CapturedPhoto], Error>) -> Void) {
        self.expectedCount = expectedCount
        self.maxBytes = maxBytes
        self.completion = completion
    }

    func receive(_ result: Result<CapturedPhoto, Error>) {
        lock.lock()
        guard !isComplete else {
            lock.unlock()
            return
        }
        switch result {
        case .failure(let error):
            isComplete = true
            lock.unlock()
            completion(.failure(error))
        case .success(let photo):
            totalBytes += photo.data.count
            guard totalBytes <= maxBytes else {
                isComplete = true
                lock.unlock()
                completion(.failure(MultiPhotoCaptureError.memoryLimitExceeded))
                return
            }
            results.append(photo)
            if results.count == expectedCount {
                isComplete = true
                let completed = results
                lock.unlock()
                completion(.success(completed))
            } else {
                lock.unlock()
            }
        }
    }

    func cancel(with error: Error) {
        lock.lock()
        guard !isComplete else {
            lock.unlock()
            return
        }
        isComplete = true
        lock.unlock()
        completion(.failure(error))
    }
}

private final class MultiPhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let role: MultiCameraRole
    private let deviceID: String
    private let appliedPhotoDimensions: MultiPhotoDimensions
    private let fallbackTimestamp: CaptureClock
    private let completion: (Result<CapturedPhoto, Error>) -> Void
    private var data: Data?
    private var timestamp: CaptureClock?
    private var hostTimestamp: CaptureClock?
    private var processingError: Error?
    private var didComplete = false

    init(
        role: MultiCameraRole,
        deviceID: String,
        appliedPhotoDimensions: MultiPhotoDimensions,
        fallbackTimestamp: CaptureClock,
        completion: @escaping (Result<CapturedPhoto, Error>) -> Void
    ) {
        self.role = role
        self.deviceID = deviceID
        self.appliedPhotoDimensions = appliedPhotoDimensions
        self.fallbackTimestamp = fallbackTimestamp
        self.completion = completion
        super.init()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            processingError = error
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            processingError = MultiPhotoCaptureError.captureFailed("사진 데이터가 없습니다.")
            return
        }
        self.data = data
        let seconds = photo.timestamp.seconds
        if photo.timestamp.isValid, seconds.isFinite {
            timestamp = CaptureClock(seconds: seconds)
        }
        hostTimestamp = CaptureClock(nanoseconds: Int64(DispatchTime.now().uptimeNanoseconds))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard !didComplete else { return }
        didComplete = true
        if let error = error ?? processingError {
            completion(.failure(MultiPhotoCaptureError.captureFailed(error.localizedDescription)))
            return
        }
        guard let data else {
            completion(.failure(MultiPhotoCaptureError.captureFailed("사진 데이터가 없습니다.")))
            return
        }
        completion(.success(CapturedPhoto(
            role: role,
            deviceID: deviceID,
            appliedPhotoDimensions: appliedPhotoDimensions,
            data: data,
            presentationTimestamp: timestamp ?? fallbackTimestamp,
            hostTimestamp: hostTimestamp ?? fallbackTimestamp
        )))
    }
}

#endif
