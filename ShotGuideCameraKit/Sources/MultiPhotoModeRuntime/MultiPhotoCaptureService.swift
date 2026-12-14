#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CameraMediaProcessing
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import MultiPhotoModeKit
import simd

/// Public-API AVFoundation service for the multi-photo capability and capture
/// contract. UI, Photos persistence, and controller state remain outside this
/// service. Each plan phase is configured independently, so a sequential plan
/// can never be reported as one simultaneous shutter epoch.
public final class MultiPhotoCaptureService: NSObject, @unchecked Sendable {
    typealias OperationToken = MultiPhotoCaptureOperationState.Token

    typealias ConfiguredPhotoOutput = MultiPhotoConfiguredPhotoOutput

    struct CaptureInputConfiguration {
        let role: MultiCameraRole
        let deviceID: String
        let device: AVCaptureDevice
        let sustainableFormat: AVCaptureDevice.Format
        let requestedDimensionsOverride: MultiPhotoDimensions?
        let effectiveRequestedDimensions: MultiPhotoDimensions?
        let maximumPixelCountOverride: Int?
        let effectiveMaximumPixelCount: Int?
        let selectedPhotoDimensions: CMVideoDimensions?
    }

    struct ConfiguredPreviewInput {
        let role: MultiCameraRole
        let deviceID: String
        let device: AVCaptureDevice
        let input: AVCaptureDeviceInput
    }

    struct PreviewTransitionResult: Sendable {
        let preservedRoles: [MultiCameraRole]
        let exitingRoles: [MultiCameraRole]
        let enteringRoles: [MultiCameraRole]
        let preservedConnectionCount: Int
        let hardwareCost: Float
        let systemPressureCost: Float
        let configurationStartedUptime: UInt64
        let commitStartedUptime: UInt64
        let commitCompletedUptime: UInt64
    }

    private struct PreviewFrameStatistics {
        var firstUptime: UInt64
        var advancingFrameCount = 0
        var repeatedFrameCount = 0
        var regressedFrameCount = 0
        var droppedFrameCount = 0
        var lastReportedUptime: UInt64
    }

    struct PendingFocusRequest {
        let displayPoint: CGPoint
        let devicePoint: CGPoint
        let requestUptime: UInt64
        let locksWhenConverged: Bool
    }

    final class PreviewLayerReference {
        weak var layer: AVCaptureVideoPreviewLayer?

        init(_ layer: AVCaptureVideoPreviewLayer) {
            self.layer = layer
        }
    }

    typealias CaptureReadinessCheck = MultiPhotoCaptureGraphReadiness.Check

    public let session: AVCaptureMultiCamSession

    let queue = DispatchQueue(label: "com.taption.shotguide.multi-photo", qos: .userInitiated)
    let maxInMemoryBytes: Int
    /// RELFIX1126: runs one `capturePhoto` call and returns the Objective-C exception it raised, if any
    /// (a session stopped between the readiness check and the request). The app installs a guard that
    /// catches it; this package has no Objective-C target of its own.
    public var photoSubmissionGuard: @Sendable (() -> Void) -> Error? = { submit in submit(); return nil }
    var activeDelegates: [String: MultiPhotoDelegate] = [:]
    var captureTorchEnabled = false
    var captureTorchLastFailure: String?
    var configuredOutputs: [ConfiguredPhotoOutput] = []
    var configuredPreviewInputs: [ConfiguredPreviewInput] = []
    var previewConnections: [AVCaptureConnection] = []
    var previewDataOutputs: [MultiCameraRole: AVCaptureVideoDataOutput] = [:]
    var previewFrameDelegates: [MultiCameraRole: PreviewFrameDelegate] = [:]
    var previewFrameTimestamps: [MultiCameraRole: CaptureClock] = [:]
    var previewInitializedRoles = Set<MultiCameraRole>()
    private var previewFrameStatistics: [MultiCameraRole: PreviewFrameStatistics] = [:]
    var previewTransitionContinuity: [MultiCameraRole: MultiPhotoPTSContinuityTracker] = [:]
    private var previewLastEncodedUptime: [MultiCameraRole: UInt64] = [:]
    private var previewCompositionLastEncodedUptime: [MultiCameraRole: UInt64] = [:]
    private var previewJPEGFallbackRoles = Set<MultiCameraRole>()
    private var previewFrameSourceGeneration: UInt64 = 0
    var previewFrameSourceGenerations: [MultiCameraRole: UInt64] = [:]
    var previewLayers: [MultiCameraRole: PreviewLayerReference] = [:]
    var previewCyclePhases: [MultiPhotoCapturePhase] = []
    var previewCycleIndex = 0
    var previewCycleTimer: DispatchSourceTimer?
    var previewCycleGeneration: UInt64 = 0
    var previewBasePhase: MultiPhotoCapturePhase?
    var frontRefreshPhase: MultiPhotoCapturePhase?
    var previewPolicy: MultiPhotoPreviewPolicy = .balanced
    var previewMasterPlan: MultiPhotoPreviewPlan?
    var previewFallbackPlan: MultiPhotoPreviewPlan?
    var previewCadence = MultiPhotoPreviewCadenceController(tier: .milliseconds500)
    var previewLatencyEstimator = MultiPhotoPreviewLatencyEstimator()
    var previewNextPhaseDeadlineUptime: UInt64?
    var previewResourceThrottled = false
    var previewRequestedPhotoDimensions: MultiPhotoDimensions?
    var previewMaximumPhotoPixelCount: Int?
    /// MPFASTAF1016A: roles whose focus/exposure the user explicitly set (tap or lock). Touched on `queue`.
    var userFocusedRoles: Set<MultiCameraRole> = []
    static let automaticRoleCapSeconds: Double? = 0.5
    var requestedPhotoDimensionsByRole: [MultiCameraRole: MultiPhotoDimensions] = [:]
    var maximumPhotoPixelCountsByRole: [MultiCameraRole: Int] = [:]
    // Access is confined to `queue`. Rejections are scoped to the exact
    // capture graph inputs and photo geometry that produced the overage.
    var hardwareBudgetRejections = MultiPhotoHardwareBudgetRejectionCache()
    var videoRotationAngle: CGFloat = 90
    var physicalOrientation = CameraPhysicalOrientation.portrait
    var usesHorizonLevelRotation = true
    var fixedCanvasPreviewRotation: CGFloat?
    var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    var orientationEpoch: UInt64 = 0
    let sensorOrientationRegistry = SensorOrientationRegistry()
    var sensorOrientationSnapshots: [MultiCameraRole: SensorUprightSnapshot] = [:]
    var previewCycleTransitionActive = false
    let captureOperation = MultiPhotoCaptureOperationState()
    let eventLock = NSLock()
    /// DISTTABLE1112: lens values delivered in this run and each lens's correction state.
    let lensDistortionStore = LensDistortionLiveStore()
    var sessionNotificationObservers: [NSObjectProtocol] = []
    private var storedEventHandler: (@Sendable (String, [String: String]) -> Void)?
    /// FIX26-1028 (#13): depth frames from the LiDAR device standing in for the back wide role.
    var storedDepthDataHandler: (@Sendable (AVDepthData, CMTime) -> Void)?
    var depthDataOutput: AVCaptureDepthDataOutput?
    var depthDataDelegate: PreviewDepthDelegate?
    /// Set by the app before `preparePreview`; read on the session queue.
    public var depthMonitorEnabled: Bool {
        get { eventLock.withLock { storedDepthMonitorEnabled } }
        set { eventLock.withLock { storedDepthMonitorEnabled = newValue } }
    }
    private var storedDepthMonitorEnabled = false
    private var storedPreviewFrameHandler: (@Sendable (MultiCameraRole, Data, CaptureClock) -> Void)?
    private var storedPreviewCompositionFrameHandler: (@Sendable (MultiCameraRole, Data, CaptureClock, UInt64) -> Void)?
    private var storedPreviewPixelFrameHandler: (@Sendable (MultiCameraRole, MultiPhotoPreviewPixelFrame) -> Void)?
    private var compositionPreviewEnabled = false
    private var previewPlanSequence: UInt64 = 0
    private var storedPreviewPlanHandler: (@Sendable (MultiPhotoPreviewPlan, UInt64) -> Void)?
    var storedFocusStateHandler: (@Sendable (MultiPhotoFocusState) -> Void)?
    var pendingFocusRequests: [MultiCameraRole: PendingFocusRequest] = [:]
    var focusRequestGenerations: [MultiCameraRole: UInt64] = [:]
    var focusLatencySamplesMilliseconds: [MultiCameraRole: [Double]] = [:]
    var requestedLockedRole: MultiCameraRole?
    private let previewImageContext = CIContext(options: [.cacheIntermediates: false])
    private let previewColorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    public var eventHandler: (@Sendable (String, [String: String]) -> Void)? {
        get {
            eventLock.withLock { storedEventHandler }
        }
        set {
            eventLock.withLock { storedEventHandler = newValue }
        }
    }

    public var depthDataHandler: (@Sendable (AVDepthData, CMTime) -> Void)? {
        get { eventLock.withLock { storedDepthDataHandler } }
        set { eventLock.withLock { storedDepthDataHandler = newValue } }
    }

    public var previewFrameHandler: (@Sendable (MultiCameraRole, Data, CaptureClock) -> Void)? {
        get {
            eventLock.withLock { storedPreviewFrameHandler }
        }
        set {
            eventLock.withLock { storedPreviewFrameHandler = newValue }
        }
    }

    public var previewCompositionFrameHandler: (@Sendable (MultiCameraRole, Data, CaptureClock, UInt64) -> Void)? {
        get {
            eventLock.withLock { storedPreviewCompositionFrameHandler }
        }
        set {
            eventLock.withLock { storedPreviewCompositionFrameHandler = newValue }
        }
    }

    public func setCompositionPreviewEnabled(_ enabled: Bool) {
        queue.async {
            self.compositionPreviewEnabled = enabled
            if !enabled {
                self.previewCompositionLastEncodedUptime.removeAll(keepingCapacity: true)
            }
        }
    }

    public var previewPixelFrameHandler: (@Sendable (MultiCameraRole, MultiPhotoPreviewPixelFrame) -> Void)? {
        get {
            eventLock.withLock { storedPreviewPixelFrameHandler }
        }
        set {
            eventLock.withLock { storedPreviewPixelFrameHandler = newValue }
        }
    }

    public func requestPreviewJPEGFallback(for role: MultiCameraRole) {
        queue.async {
            self.previewJPEGFallbackRoles.insert(role)
        }
    }

    public func clearPreviewJPEGFallback(for role: MultiCameraRole) {
        queue.async {
            self.previewJPEGFallbackRoles.remove(role)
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

    public var focusStateHandler: (@Sendable (MultiPhotoFocusState) -> Void)? {
        get {
            eventLock.withLock { storedFocusStateHandler }
        }
        set {
            eventLock.withLock { storedFocusStateHandler = newValue }
        }
    }

    /// Releases every app-owned callback when the owning controller is torn
    /// down. Normal stop/start cycles keep these handlers so preview can resume.
    public func clearHandlers() {
        eventLock.withLock {
            storedEventHandler = nil
            storedDepthDataHandler = nil
            storedPreviewFrameHandler = nil
            storedPreviewCompositionFrameHandler = nil
            storedPreviewPixelFrameHandler = nil
            storedPreviewPlanHandler = nil
            storedFocusStateHandler = nil
        }
    }

    public init(maxInMemoryBytes: Int = 128 * 1024 * 1024) {
        session = AVCaptureMultiCamSession()
        self.maxInMemoryBytes = max(1, maxInMemoryBytes)
        super.init()
        observeSessionNotifications()
    }

    deinit {
        sessionNotificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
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

    public func supportedPhotoDimensions(for role: MultiCameraRole) -> [MultiPhotoDimensions] {
        var dimensions: [MultiPhotoDimensions] = []
        for device in makeDiscoverySession().devices where self.role(for: device) == role {
            for format in sustainableFormats(for: device) {
                for dimension in format.supportedMaxPhotoDimensions
                    where dimension.width > 0 && dimension.height > 0 {
                    dimensions.append(MultiPhotoDimensions(
                        width: Int(dimension.width),
                        height: Int(dimension.height)
                    ))
                }
            }
        }
        return Self.photoOutputDimensions(native: dimensions)
    }

    /// Uses the capture format policy without changing the running preview format.
    public func plannedPhotoDimensions(
        for role: MultiCameraRole,
        requested: MultiPhotoDimensions,
        maximumPixelCount: Int?
    ) -> MultiPhotoDimensions? {
        guard let device = makeDiscoverySession().devices.first(where: { self.role(for: $0) == role }),
              let format = try? preferredSustainableFormat(
                for: device, preferLowestCost: false, requested: requested
              ),
              let dimensions = Self.selectPhotoDimensions(
                format.supportedMaxPhotoDimensions, requested: requested,
                preferLowestCost: false, maximumPixelCount: maximumPixelCount
              ) else { return nil }
        return MultiPhotoDimensions(width: Int(dimensions.width), height: Int(dimensions.height))
    }

    /// Builds a calibration snapshot from public AVFoundation format/FOV data.
    /// A profile is unavailable unless all three physical rear lenses are
    /// present, so callers never silently substitute the generic baseline for
    /// a device-specific composition.
    public func compositionCalibrationProfile() -> MultiPhotoCalibrationProfile? {
        let devicesByRole = Dictionary(
            grouping: makeDiscoverySession().devices.compactMap { device -> (MultiCameraRole, AVCaptureDevice)? in
                guard device.constituentDevices.isEmpty, let role = role(for: device) else { return nil }
                return (role, device)
            },
            by: \.0
        ).compactMapValues { $0.first?.1 }
        let requiredRoles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        guard requiredRoles.allSatisfy({ devicesByRole[$0] != nil }),
              let wide = devicesByRole[.backWide] else { return nil }
        let wideFOV = Double(wide.activeFormat.videoFieldOfView)
        guard wideFOV.isFinite, wideFOV > 1 else { return nil }

        var calibrations: [MultiCameraRole: MultiPhotoLensCalibration] = [:]
        for requiredRole in requiredRoles {
            guard let device = devicesByRole[requiredRole] else { return nil }
            let fov = Double(device.activeFormat.videoFieldOfView)
            guard fov.isFinite, fov > 1 else { return nil }
            let zoomFactor = tan(wideFOV * .pi / 360) / tan(fov * .pi / 360)
            guard zoomFactor.isFinite, zoomFactor > 0 else { return nil }
            calibrations[requiredRole] = MultiPhotoLensCalibration(
                zoomFactor: min(max(zoomFactor, 0.1), 8)
            )
        }
        // DISTTABLE1112: distortion per lens, when the table or the device has values for it.
        lensDistortionStore.setImageStates(devicesByRole.mapValues(LensDistortionImageState.init(device:)))
        return lensDistortionStore.applying(to: MultiPhotoCalibrationProfile(
            version: "avfoundation-fov-v1",
            modelIdentifier: wide.modelID,
            lenses: calibrations
        ))
    }

    /// DISTTABLE1112: `profile` with the lens values delivered since it was built.
    public func applyingLiveLensDistortion(to profile: MultiPhotoCalibrationProfile) -> MultiPhotoCalibrationProfile {
        // UWGDC1119: the correction state is read now, not when the profile was built: the profile can be
        // older than the graph start that applies the user's setting (11/19: an uncorrected ultra-wide was
        // straightened with the table for corrected pictures).
        let states = Dictionary(
            makeDiscoverySession().devices.compactMap { device -> (MultiCameraRole, LensDistortionImageState)? in
                guard device.constituentDevices.isEmpty, let role = role(for: device) else { return nil }
                return (role, LensDistortionImageState(device: device))
            },
            uniquingKeysWith: { first, _ in first }
        )
        if !states.isEmpty { lensDistortionStore.setImageStates(states) }
        return lensDistortionStore.applying(to: profile)
    }

    /// DISTTABLE1112 probe: what Multi Photo's own graph can say about each rear lens, without a capture.
    public func lensCalibrationFacts() async -> [LensDistortionProbeLens] {
        await withCheckedContinuation { continuation in
            queue.async {
                let model = LensDistortionDeviceModel.current
                let outputs = self.configuredOutputs
                var facts: [LensDistortionProbeLens] = []
                for device in self.makeDiscoverySession().devices where device.constituentDevices.isEmpty {
                    guard let role = self.role(for: device), role != .front else { continue }
                    var lens = LensDistortionProbeLens(
                        deviceModel: model, role: role.rawValue, deviceType: device.deviceType.rawValue
                    )
                    lens.multiPhotoGeometricCorrectionSupported = device.isGeometricDistortionCorrectionSupported
                    lens.multiPhotoGeometricCorrectionEnabled = device.isGeometricDistortionCorrectionEnabled
                    if let configured = outputs.first(where: { $0.role == role }) {
                        let supported = configured.output.isCameraCalibrationDataDeliverySupported
                        lens.multiPhotoDeliverySupported = supported
                        // One physical lens per output: there are no constituent devices to select.
                        lens.multiPhotoDeliveryEnabled = LensCalibrationDeliveryPolicy.decision(
                            outputSupportsDelivery: supported, constituentDeviceCount: 0
                        ).isEnabled
                    } else {
                        lens.missing.append("multi_photo_photo_output_not_configured")
                    }
                    facts.append(lens)
                }
                continuation.resume(returning: facts)
            }
        }
    }

    public func plan(for roles: [MultiCameraRole], preferredCaptureRole: MultiCameraRole? = nil) -> MultiPhotoCapturePlan {
        MultiPhotoCapturePriorityPolicy.prioritizing(
            AdaptiveMultiPhotoCapturePlanner(capability: discoverAdaptiveCapability()).plan(for: roles),
            preferredRole: preferredCaptureRole
        )
    }

    public func previewPlan(for roles: [MultiCameraRole]) -> MultiPhotoPreviewPlan {
        MultiPhotoPreviewPlanner(capability: discoverAdaptiveCapability())
            .plan(for: roles, policy: .rollingOverlap)
    }

    func discoverAdaptiveCapability() -> MultiPhotoCaptureCapability {
        let legacy = discoverCapability()
        return MultiPhotoCaptureCapability(
            devices: legacy.devices,
            supportedSets: legacy.supportedSimultaneousDeviceSets.map {
                MultiPhotoSupportedDeviceSet(deviceIDs: $0)
            }
        )
    }

    // APRAUT1007: use the existing graph queue and primary available preview input.
    public func primaryApertureReading() async -> CameraDeviceApertureReading? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.session.isRunning else { continuation.resume(returning: nil); return }
                let input = self.configuredPreviewInputs.first { $0.role == .backWide }
                    ?? self.configuredPreviewInputs.first
                continuation.resume(returning: input.flatMap { CameraDeviceApertureReading(device: $0.device) })
            }
        }
    }

    // MACROF1007: include rotating selected sensors, not only the current phase.
    public func configureAutomaticMacro() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let roles = Set(self.previewMasterPlan?.requestedRoles
                        ?? self.configuredPreviewInputs.map(\.role))
                    let supported = self.makeDiscoverySession().devices.contains { device in
                        guard let role = self.role(for: device), roles.contains(role) else { return false }
                        return CameraMacroFocusControl.supportsControl(for: device)
                    }
                    var seen = Set<String>()
                    for device in self.configuredPreviewInputs.map(\.device) + self.configuredOutputs.map(\.device) {
                        guard seen.insert(device.uniqueID).inserted else { continue }
                        try device.lockForConfiguration()
                        CameraMacroFocusControl.applyToLockedDevice(device)
                        device.unlockForConfiguration()
                    }
                    continuation.resume(returning: supported)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    @discardableResult
    public func preparePreview(
        roles: [MultiCameraRole],
        previewCyclingEnabled: Bool = true,
        requestedPhotoDimensions: MultiPhotoDimensions? = nil,
        maximumPhotoPixelCount: Int? = nil
    ) async throws -> MultiPhotoPreviewPreparation {
        let operation = try captureOperation.beginOperation()
        defer { captureOperation.finishOperation(operation) }
        await pausePreviewCycling(clearPhases: false)
        await resetPreviewInitializationTracking()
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
            emit("preview_simultaneous_configuration_failed", [
                "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                "error": error.localizedDescription
            ])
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

    public func setPreviewResourceThrottled(
        _ throttled: Bool,
        reason: String
    ) async {
        let alreadyApplied = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.previewResourceThrottled == throttled)
            }
        }
        guard !alreadyApplied else { return }

        if throttled {
            await pausePreviewCycling(clearPhases: false)
        }
        await withCheckedContinuation { continuation in
            queue.async {
                self.previewResourceThrottled = throttled
                for (role, output) in self.previewDataOutputs {
                    if throttled {
                        output.setSampleBufferDelegate(nil, queue: nil)
                    } else if let delegate = self.previewFrameDelegates[role] {
                        output.setSampleBufferDelegate(delegate, queue: self.queue)
                    }
                }
                self.emit("preview_resource_policy_changed", [
                    "throttled": String(throttled),
                    "reason": reason,
                    "roles": self.configuredPreviewInputs.map(\.role.rawValue).joined(separator: ",")
                ])
                continuation.resume()
            }
        }
        if !throttled {
            await resumePreviewCyclingAfterManualRefresh()
        }
    }

    public func stop() async throws {
        captureOperation.invalidateActiveOperation()
        await pausePreviewCycling(clearPhases: true)
        var delegateDrainError: Error?
        do {
            try await waitForDelegatesToDrain(timeout: .seconds(4))
        } catch {
            delegateDrainError = error
            emit("photo_delegate_drain_timeout", [
                "timeout_ms": "4000"
            ])
        }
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
                _ = try? runCatchingObjCException { self.session.commitConfiguration() }
                self.configuredOutputs.removeAll(keepingCapacity: false)
                self.configuredPreviewInputs.removeAll(keepingCapacity: false)
                self.previewConnections.removeAll(keepingCapacity: false)
                self.previewDataOutputs.values.forEach { $0.setSampleBufferDelegate(nil, queue: nil) }
                self.previewDataOutputs.removeAll(keepingCapacity: false)
                self.previewFrameDelegates.removeAll(keepingCapacity: false)
                self.previewFrameTimestamps.removeAll(keepingCapacity: false)
                self.previewFrameStatistics.removeAll(keepingCapacity: false)
                self.previewLastEncodedUptime.removeAll(keepingCapacity: false)
                self.previewJPEGFallbackRoles.removeAll(keepingCapacity: false)
                self.previewFrameSourceGenerations.removeAll(keepingCapacity: false)
                self.previewTransitionContinuity.removeAll(keepingCapacity: false)
                self.previewResourceThrottled = false
                self.sensorOrientationSnapshots.removeAll(keepingCapacity: false)
                self.previewLayers.removeAll(keepingCapacity: false)
                self.pendingFocusRequests.removeAll(keepingCapacity: false)
                self.focusRequestGenerations.removeAll(keepingCapacity: false)
                self.focusLatencySamplesMilliseconds.removeAll(keepingCapacity: false)
                self.requestedLockedRole = nil
                self.activeDelegates.removeAll(keepingCapacity: false)
                continuation.resume()
            }
        }
        if let delegateDrainError {
            throw delegateDrainError
        }
    }

    public func setVideoRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        usesHorizonLevelRotation: Bool = true,
        fixedCanvasPreviewRotation: CGFloat? = nil,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    ) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.videoRotationAngle = angle
                self.physicalOrientation = physicalOrientation
                self.usesHorizonLevelRotation = usesHorizonLevelRotation
                self.fixedCanvasPreviewRotation = fixedCanvasPreviewRotation
                self.sensorRotationOverrides = sensorRotationOverrides
                self.orientationEpoch &+= 1
                for configured in self.configuredPreviewInputs {
                    let layer = self.previewLayers[configured.role]?.layer
                    let orientation = self.sensorOrientationRegistry.snapshot(
                        device: configured.device,
                        role: configured.role,
                        previewLayer: layer,
                        orientationEpoch: self.orientationEpoch,
                        supportsMirroring: configured.role == .front,
                        mirrorsByDefault: configured.role == .front
                    )
                    self.sensorOrientationSnapshots[configured.role] = orientation
                    if let connection = self.previewConnections.first(where: {
                        $0.videoPreviewLayer === layer
                    }) {
                        self.applyPreviewVideoTransform(
                            to: connection,
                            role: configured.role
                        )
                    }
                }
                for output in self.previewDataOutputs.values {
                    if let connection = output.connection(with: .video) {
                        self.applyRawPreviewVideoTransform(to: connection)
                    }
                }
                for configured in self.configuredOutputs {
                    if let connection = configured.output.connection(with: .video) {
                        let captureAngle = self.captureRotationAngle(for: configured.role)
                        self.applyVideoRotation(to: connection, angle: captureAngle)
                    }
                }
                self.emit("orientation_resolution_applied", [
                    "physical_orientation": physicalOrientation.rawValue,
                    "epoch": String(self.orientationEpoch),
                    "roles": self.sensorOrientationSnapshots.keys
                        .map(\.rawValue)
                        .sorted()
                        .joined(separator: ","),
                    "preview_target_by_role": self.orientationReadback(
                        value: { Double(self.previewRotationAngle(for: $0)) }
                    ),
                    "preview_buffer_applied_by_role": self.orientationReadback(
                        value: { self.previewDataOutputRotationAngle(for: $0) }
                    ),
                    "preview_residual_by_role": self.orientationReadback(
                        value: { self.previewRotationResidualAngle(for: $0) }
                    )
                ])
                continuation.resume()
            }
        }
    }

    public func setPhotoResolutionOverrides(
        _ requestedDimensions: [MultiCameraRole: MultiPhotoDimensions],
        maximumPhotoPixelCounts: [MultiCameraRole: Int]
    ) async {
        await withCheckedContinuation { continuation in
            queue.async {
                let supportedByRole = Dictionary(uniqueKeysWithValues: MultiCameraRole.allCases.map { role in
                    (role, Set(self.supportedPhotoDimensions(for: role)))
                })
                self.requestedPhotoDimensionsByRole = requestedDimensions.filter { role, dimensions in
                    guard let supported = supportedByRole[role], !supported.isEmpty else { return false }
                    return supported.contains(dimensions)
                }
                self.maximumPhotoPixelCountsByRole = maximumPhotoPixelCounts.filter { role, _ in
                    self.requestedPhotoDimensionsByRole[role] != nil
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

    static func startupInitializationOrder(
        rearRoles: [MultiCameraRole],
        frontAvailable: Bool
    ) -> [MultiCameraRole] {
        let requestedRearRoles = Set(rearRoles.filter { $0 != .front })
        var order = MultiCameraRole.allCases.filter {
            $0 != .front && requestedRearRoles.contains($0)
        }
        if frontAvailable { order.append(.front) }
        return order
    }

    public func focusAndExpose(
        role: MultiCameraRole,
        atDisplayPoint displayPoint: CGPoint
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    try self.updateFocusRequestOnQueue(
                        role: role,
                        displayPoint: displayPoint,
                        locksWhenConverged: self.requestedLockedRole == role
                    )
                    self.userFocusedRoles.insert(role)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    @discardableResult
    public func toggleFocusExposureLock(
        role: MultiCameraRole,
        atDisplayPoint displayPoint: CGPoint
    ) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    if self.requestedLockedRole == role {
                        try self.unlockFocusExposureOnQueue(role: role)
                        self.requestedLockedRole = nil
                        self.pendingFocusRequests.removeValue(forKey: role)
                        self.publishFocusState(
                            role: role,
                            phase: .converged,
                            displayPoint: displayPoint,
                            devicePoint: self.deviceFocusPoint(
                                fromDisplayPoint: displayPoint,
                                role: role
                            ),
                            hardwareLocked: false
                        )
                        self.reschedulePreviewCycleForFocusChangeOnQueue()
                        continuation.resume(returning: false)
                        return
                    }

                    if let previousRole = self.requestedLockedRole {
                        try self.unlockFocusExposureOnQueue(role: previousRole)
                        let previousRequest = self.pendingFocusRequests[previousRole]
                        self.pendingFocusRequests.removeValue(forKey: previousRole)
                        self.publishFocusState(
                            role: previousRole,
                            phase: .converged,
                            displayPoint: previousRequest?.displayPoint ?? CGPoint(x: 0.5, y: 0.5),
                            devicePoint: previousRequest?.devicePoint ?? CGPoint(x: 0.5, y: 0.5),
                            hardwareLocked: false
                        )
                    }
                    self.requestedLockedRole = role
                    self.userFocusedRoles.insert(role)
                    self.reschedulePreviewCycleForFocusChangeOnQueue()
                    try self.updateFocusRequestOnQueue(
                        role: role,
                        displayPoint: displayPoint,
                        locksWhenConverged: true
                    )
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - DEVCAL1113: what this phone itself reports about its lenses

    /// A feed's intrinsic matrix is read this often; the focal length only moves with focus.
    static let lensGeometryReadIntervalNanoseconds: UInt64 = 250_000_000
    let lensGeometryLock = NSLock()
    /// Guarded by `lensGeometryLock`, so the controller reads it without waiting for the session queue.
    var lensGeometry = DeviceLensGeometrySnapshot()
    var lensGeometryLastReadUptime: [MultiCameraRole: UInt64] = [:]
    var lensExtrinsicsRead = false
    // Stored here because extensions cannot hold stored properties; used by emitCalibrationProbe.
    var calibrationProbeLoggedRoles: Set<MultiCameraRole> = []

    private func recordPreviewFrameOnQueue(
        role: MultiCameraRole,
        sourceGeneration: UInt64,
        sampleBuffer: CMSampleBuffer
    ) {
        guard previewFrameSourceGenerations[role] == sourceGeneration else { return }
        if Self.calibrationProbeEnabled, !calibrationProbeLoggedRoles.contains(role) {
            calibrationProbeLoggedRoles.insert(role)
            emitCalibrationProbe(role: role, sampleBuffer: sampleBuffer)
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard timestamp.isValid else { return }
        let seconds = timestamp.seconds
        guard seconds.isFinite else { return }
        let clock = CaptureClock(seconds: seconds)
        let now = DispatchTime.now().uptimeNanoseconds
        recordLensGeometryOnQueue(role: role, sampleBuffer: sampleBuffer, now: now)
        var statistics = previewFrameStatistics[role] ?? PreviewFrameStatistics(
            firstUptime: now,
            lastReportedUptime: now
        )
        if let previous = previewFrameTimestamps[role] {
            if clock.nanoseconds == previous.nanoseconds {
                statistics.repeatedFrameCount += 1
                previewFrameStatistics[role] = statistics
                return
            }
            if clock.nanoseconds < previous.nanoseconds {
                statistics.regressedFrameCount += 1
                previewFrameStatistics[role] = statistics
                emit("preview_pts_regressed", [
                    "role": role.rawValue,
                    "previous_pts_ns": String(previous.nanoseconds),
                    "candidate_pts_ns": String(clock.nanoseconds),
                    "generation": String(sourceGeneration)
                ])
                return
            }
        }
        previewFrameTimestamps[role] = clock
        previewInitializedRoles.insert(role)
        if var continuity = previewTransitionContinuity[role] {
            continuity.record(presentationTimestampNanoseconds: clock.nanoseconds)
            previewTransitionContinuity[role] = continuity
        }
        statistics.advancingFrameCount += 1

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            previewFrameStatistics[role] = statistics
            emit("preview_empty_pixel_buffer", [
                "role": role.rawValue,
                "generation": String(sourceGeneration)
            ])
            return
        }
        let frameOrientationResolution = orientationResolution(for: role)
        let pixelHandler = eventLock.withLock { storedPreviewPixelFrameHandler }
        pixelHandler?(
            role,
            MultiPhotoPreviewPixelFrame(
                pixelBuffer: pixelBuffer,
                presentationTimestamp: clock,
                sourceGeneration: sourceGeneration,
                receivedUptimeNanoseconds: now,
                orientationResolution: frameOrientationResolution
            )
        )

        if now - statistics.lastReportedUptime >= 1_000_000_000 {
            let elapsed = max(1, now - statistics.firstUptime)
            let actualFPS = Double(statistics.advancingFrameCount) * 1_000_000_000 / Double(elapsed)
            emit("preview_role_frame_metrics", [
                "role": role.rawValue,
                "pts_ns": String(clock.nanoseconds),
                "actual_fps": String(format: "%.2f", actualFPS),
                "advancing_frames": String(statistics.advancingFrameCount),
                "repeated_frames": String(statistics.repeatedFrameCount),
                "regressed_frames": String(statistics.regressedFrameCount),
                "dropped_frames": String(statistics.droppedFrameCount),
                "generation": String(sourceGeneration)
            ])
            statistics = PreviewFrameStatistics(firstUptime: now, lastReportedUptime: now)
        }
        previewFrameStatistics[role] = statistics

        let previewHandlers = eventLock.withLock {
            (
                storedPreviewFrameHandler,
                storedPreviewPixelFrameHandler,
                storedPreviewCompositionFrameHandler
            )
        }
        if compositionPreviewEnabled,
           let compositionHandler = previewHandlers.2,
           now - (previewCompositionLastEncodedUptime[role] ?? 0) >= 200_000_000,
           ProcessInfo.processInfo.thermalState != .critical,
           let previewData = makeCompositionPreviewData(
               from: pixelBuffer,
               orientationResolution: frameOrientationResolution
           ) {
            previewCompositionLastEncodedUptime[role] = now
            compositionHandler(role, previewData, clock, sourceGeneration)
        }
        let shouldUseJPEGFallback = previewHandlers.1 == nil
            || previewJPEGFallbackRoles.contains(role)
        guard now - (previewLastEncodedUptime[role] ?? 0) >= 500_000_000,
              let handler = previewHandlers.0,
              shouldUseJPEGFallback else { return }
        let image = orientedPreviewImage(
            from: pixelBuffer,
            orientationResolution: frameOrientationResolution
        )
        guard let data = previewImageContext.jpegRepresentation(
            of: image,
            colorSpace: previewColorSpace,
            options: [:]
        ) else { return }
        previewLastEncodedUptime[role] = now
        handler(role, data, clock)
    }

    private func makeCompositionPreviewData(
        from pixelBuffer: CVPixelBuffer,
        orientationResolution: CameraOrientationResolution
    ) -> Data? {
        let image = orientedPreviewImage(
            from: pixelBuffer,
            orientationResolution: orientationResolution
        )
        let extent = image.extent.integral
        guard !extent.isEmpty else { return nil }
        let scale = min(1, 640 / max(extent.width, extent.height))
        let preview = scale < 1
            ? image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : image
        return previewImageContext.jpegRepresentation(
            of: preview,
            colorSpace: previewColorSpace,
            options: [:]
        )
    }

    private func orientedPreviewImage(
        from pixelBuffer: CVPixelBuffer,
        orientationResolution: CameraOrientationResolution
    ) -> CIImage {
        Self.applying(
            orientationResolution.previewTransform,
            to: CIImage(cvPixelBuffer: pixelBuffer)
        )
    }

    private static func applying(
        _ transform: CameraSourceToDisplayTransform,
        to image: CIImage
    ) -> CIImage {
        // A CVPixelBuffer-backed CIImage uses the source coordinate space, so
        // apply the forward source-to-display rotation directly.
        var result = image.transformed(by: CGAffineTransform(
            rotationAngle: CGFloat(transform.rotationDegrees * .pi / 180)
        ))
        result = result.transformed(by: CGAffineTransform(
            translationX: -result.extent.minX,
            y: -result.extent.minY
        ))
        if transform.mirrorsHorizontally {
            result = result.oriented(.upMirrored)
            result = result.transformed(by: CGAffineTransform(
                translationX: -result.extent.minX,
                y: -result.extent.minY
            ))
        }
        return result
    }

    private func recordDroppedPreviewFrameOnQueue(
        role: MultiCameraRole,
        sourceGeneration: UInt64
    ) {
        guard previewFrameSourceGenerations[role] == sourceGeneration else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        var statistics = previewFrameStatistics[role] ?? PreviewFrameStatistics(
            firstUptime: now,
            lastReportedUptime: now
        )
        statistics.droppedFrameCount += 1
        previewFrameStatistics[role] = statistics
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
            _ = try? runCatchingObjCException { session.commitConfiguration() }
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

    func sequentialPlan(for roles: [MultiCameraRole]) -> MultiPhotoCapturePlan? {
        let capability = discoverCapability()
        let ordered = roles
        guard !ordered.isEmpty, Set(ordered).count == ordered.count else { return nil }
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

    func previewPhases(from plan: MultiPhotoPreviewPlan) -> [MultiPhotoCapturePhase] {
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

    func shouldFallBackToSequential(_ error: Error) -> Bool {
        guard let captureError = error as? MultiPhotoCaptureError else { return false }
        switch captureError {
        case .hardwareBudgetExceeded, .cannotAddInput, .cannotAddOutput,
             .captureOutputNotReady, .noSupportedFormat:
            return true
        default:
            return false
        }
    }

    func isSingleRoleHardwareBudgetFailure(
        _ error: Error,
        phase: MultiPhotoCapturePhase?
    ) -> Bool {
        isHardwareBudgetOverage(error) && phase?.roles.count == 1
    }

    func isHardwareBudgetOverage(_ error: Error) -> Bool {
        guard let captureError = error as? MultiPhotoCaptureError,
              case .hardwareBudgetExceeded(let cost) = captureError else { return false }
        return cost > 1
    }

    func makeDiscoverySession() -> AVCaptureDevice.DiscoverySession {
        CameraHardwareDiscovery.discoverySession(
            position: .unspecified,
            deviceTypes: CameraHardwareDiscovery.multiCameraVideoDeviceTypes
        )
    }

    func role(for device: AVCaptureDevice) -> MultiCameraRole? {
        if device.position == .front { return .front }
        switch device.deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInWideAngleCamera: return .backWide
        case .builtInTelephotoCamera: return .backTelephoto
        case .builtInTrueDepthCamera: return .front
        default: return nil
        }
    }

    func device(withID id: String) -> AVCaptureDevice? {
        makeDiscoverySession().devices.first(where: { $0.uniqueID == id })
    }

    func configurePreview(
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

    func configurePreviewOnQueue(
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
                depthDataOutput?.setDelegate(nil, callbackQueue: nil)
                depthDataOutput = nil
                depthDataDelegate = nil
                previewFrameDelegates.removeAll(keepingCapacity: false)
                previewFrameTimestamps.removeAll(keepingCapacity: false)
                previewFrameStatistics.removeAll(keepingCapacity: false)
                previewTransitionContinuity.removeAll(keepingCapacity: false)
                previewLastEncodedUptime.removeAll(keepingCapacity: false)
                previewJPEGFallbackRoles.removeAll(keepingCapacity: false)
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
            configurationOpen = false
            try runCatchingObjCException { session.commitConfiguration() }
            if session.hardwareCost > 1 {
                try reducePreviewHardwareCost()
            }
            guard session.hardwareCost <= 1 else {
                throw MultiPhotoCaptureError.hardwareBudgetExceeded(session.hardwareCost)
            }
            applyPendingFocusRequestsForLiveRolesOnQueue()
            emit("preview_phase_configured", [
                "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                "hardware_cost": String(session.hardwareCost),
                "system_pressure_cost": String(session.systemPressureCost),
                "video_outputs": String(previewDataOutputs.count)
            ])
        } catch {
            if configurationOpen { _ = try? runCatchingObjCException { session.commitConfiguration() } }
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
        guard let requestedDevice = device(withID: deviceID) else {
            throw MultiPhotoCaptureError.deviceNotFound(deviceID)
        }
        guard self.role(for: requestedDevice) == role else {
            throw MultiPhotoCaptureError.roleDeviceMismatch(
                role: role.rawValue,
                deviceID: deviceID
            )
        }
        // FIX26-1028 (#13): with the depth monitor on, the back wide role runs on the LiDAR
        // depth camera (the same wide sensor plus depth) so the monitor gets frames here too.
        let device = depthSubstituteDevice(for: role, replacing: requestedDevice) ?? requestedDevice
        if role == .backWide {
            emit("depth_substitute_evaluated", [
                "enabled": String(depthMonitorEnabled),
                "captures_preview_frames": String(capturesPreviewFrames),
                "requested_type": requestedDevice.deviceType.rawValue,
                "substituted": String(device !== requestedDevice)
            ])
        }
        try setPreviewFormat(on: device, preferLowestCost: false)
        try configureContinuousPreviewFocus(on: device)
        let orientation = sensorOrientationRegistry.register(
            device: device,
            role: role,
            previewLayer: previewLayers[role]?.layer,
            orientationEpoch: orientationEpoch,
            supportsMirroring: role == .front,
            mirrorsByDefault: role == .front
        )
        sensorOrientationSnapshots[role] = orientation
        emit("sensor_orientation_registered", [
            "role": role.rawValue,
            "position": orientation.position.rawValue,
            "device_type": orientation.deviceType,
            "preview_angle": String(orientation.previewAngle),
            "capture_angle": String(orientation.captureAngle),
            "source_dimensions": "\(orientation.sourceWidth ?? 0)x\(orientation.sourceHeight ?? 0)",
            "epoch": String(orientation.orientationEpoch),
            "revision": String(orientation.revision),
            "source": orientation.source.rawValue
        ])
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
        }
        session.addInputWithNoConnections(input)
        applyUltraWideGeometricCorrection(to: device, role: role)
        input.videoMinFrameDurationOverride = CMTime(value: 1, timescale: 15)
        let configuredInput = ConfiguredPreviewInput(
            role: role,
            deviceID: deviceID,
            device: device,
            input: input
        )
        configuredPreviewInputs.append(configuredInput)

        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
            throw MultiPhotoCaptureError.videoPortUnavailable(deviceID)
        }

        if capturesPreviewFrames {
            let dataOutput = AVCaptureVideoDataOutput()
            dataOutput.alwaysDiscardsLateVideoFrames = true
            dataOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            guard session.canAddOutput(dataOutput) else {
                throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
            }
            session.addOutputWithNoConnections(dataOutput)
            let dataConnection = AVCaptureConnection(inputPorts: [port], output: dataOutput)
            applyRawPreviewVideoTransform(to: dataConnection)
            guard session.canAddConnection(dataConnection) else {
                throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
            }
            session.addConnection(dataConnection)
            // DEVCAL1113: every preview feed is asked for this phone's own intrinsic matrix (focal length
            // and optical centre). It arrives as an attachment on frames that are delivered anyway.
            if dataConnection.isCameraIntrinsicMatrixDeliverySupported {
                dataConnection.isCameraIntrinsicMatrixDeliveryEnabled = true
            }
            resetLensGeometryOnQueue(role: role)
            calibrationProbeLoggedRoles.remove(role)
            previewFrameSourceGeneration &+= 1
            let sourceGeneration = previewFrameSourceGeneration
            previewFrameTimestamps.removeValue(forKey: role)
            previewFrameStatistics.removeValue(forKey: role)
            previewTransitionContinuity.removeValue(forKey: role)
            previewFrameSourceGenerations[role] = sourceGeneration
            let delegate = PreviewFrameDelegate(
                role: role,
                onFrame: { [weak self] role, sampleBuffer in
                    self?.recordPreviewFrameOnQueue(
                        role: role,
                        sourceGeneration: sourceGeneration,
                        sampleBuffer: sampleBuffer
                    )
                },
                onDrop: { [weak self] role in
                    self?.recordDroppedPreviewFrameOnQueue(
                        role: role,
                        sourceGeneration: sourceGeneration
                    )
                }
            )
            dataOutput.setSampleBufferDelegate(
                previewResourceThrottled ? nil : delegate,
                queue: previewResourceThrottled ? nil : queue
            )
            previewDataOutputs[role] = dataOutput
            previewFrameDelegates[role] = delegate
            if device !== requestedDevice {
                attachDepthOutputOnQueue(device: device, input: input, role: role)
            }
        }
    }

    func transitionPreview(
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

        let configurationStartedUptime = DispatchTime.now().uptimeNanoseconds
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
            configuredPreviewInputs = phase.roles.compactMap { inputByRole[$0] }
            guard configuredPreviewInputs.count == phase.roles.count,
                  phase.roles.allSatisfy({ previewDataOutputs[$0] != nil }) else {
                throw MultiPhotoCaptureError.captureFailed(
                    "The role configuration does not match after the preview delta transition."
                )
            }
            let currentInputByRole = Dictionary(
                uniqueKeysWithValues: configuredPreviewInputs.map { ($0.role, $0.input) }
            )
            let currentConnectionIDs = Set(session.connections.map(ObjectIdentifier.init))
            guard preservedRoles.allSatisfy({ role in
                currentInputByRole[role] === preservedInputByRole[role]
                    && previewDataOutputs[role] === preservedDataOutputByRole[role]
            }), preservedConnectionIDs.isSubset(of: currentConnectionIDs) else {
                throw MultiPhotoCaptureError.captureFailed(
                    "The preview delta transition did not preserve the common role objects."
                )
            }
            let commitStartedUptime = DispatchTime.now().uptimeNanoseconds
            configurationOpen = false
            try runCatchingObjCException { session.commitConfiguration() }
            let commitCompletedUptime = DispatchTime.now().uptimeNanoseconds
            if session.hardwareCost > 1 {
                try reducePreviewHardwareCost()
            }
            guard session.hardwareCost <= 1, session.systemPressureCost <= 1 else {
                throw MultiPhotoCaptureError.hardwareBudgetExceeded(session.hardwareCost)
            }
            applyPendingFocusRequestsForLiveRolesOnQueue()
            let result = PreviewTransitionResult(
                preservedRoles: preservedRoles,
                exitingRoles: exitingRoles,
                enteringRoles: enteringRoles,
                preservedConnectionCount: preservedConnectionIDs.count,
                hardwareCost: session.hardwareCost,
                systemPressureCost: session.systemPressureCost,
                configurationStartedUptime: configurationStartedUptime,
                commitStartedUptime: commitStartedUptime,
                commitCompletedUptime: commitCompletedUptime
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
                "commit_duration_ms": String(
                    Double(result.commitCompletedUptime - result.commitStartedUptime) / 1_000_000
                ),
                "generation": String(previewCycleGeneration)
            ])
            return result
        } catch {
            if configurationOpen { _ = try? runCatchingObjCException { session.commitConfiguration() } }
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
        previewFrameTimestamps.removeValue(forKey: role)
        previewFrameStatistics.removeValue(forKey: role)
        previewTransitionContinuity.removeValue(forKey: role)
        previewLastEncodedUptime.removeValue(forKey: role)
        previewJPEGFallbackRoles.remove(role)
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

    static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    var captureOperationIsActive: Bool {
        captureOperation.captureOperationIsActive
    }

    /// UWGDC1119: puts the ultra-wide lens at the user's distortion-correction setting and logs the result.
    func applyUltraWideGeometricCorrection(to device: AVCaptureDevice, role: MultiCameraRole) {
        guard UltraWideGeometricCorrection.containsUltraWide(device) else { return }
        UltraWideGeometricCorrection.apply(to: device)
        var fields = UltraWideGeometricCorrection.diagnosticFields(for: device)
        fields["role"] = role.rawValue
        fields["graph"] = "multi_photo"
        emit("ultrawide_geometric_correction", fields)
    }

    func emit(_ event: String, _ fields: [String: String] = [:]) {
        let handler = eventLock.withLock { storedEventHandler }
        handler?(event, fields)
    }

    func publishPreviewPlan(_ plan: MultiPhotoPreviewPlan) {
        let update = eventLock.withLock { () -> (
            (@Sendable (MultiPhotoPreviewPlan, UInt64) -> Void)?,
            UInt64
        ) in
            previewPlanSequence &+= 1
            return (storedPreviewPlanHandler, previewPlanSequence)
        }
        update.0?(plan, update.1)
    }

    func validate(_ token: OperationToken) throws {
        try Task.checkCancellation()
        if !captureOperation.isOperationValid(token) { throw CancellationError() }
    }

    func waitForDelegatesToDrain(timeout: Duration) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            let isEmpty = await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(returning: self.activeDelegates.isEmpty)
                }
            }
            if isEmpty { return }
            // Cleanup must finish even when the caller's capture task was
            // cancelled. A cancellable sleep would return immediately and
            // allow the next graph to be configured while AVFoundation still
            // owns a photo delegate from the previous capture.
            await withCheckedContinuation { continuation in
                queue.asyncAfter(deadline: .now() + .milliseconds(50)) {
                    continuation.resume()
                }
            }
        }
        throw MultiPhotoCaptureError.captureTimedOut
    }

    func planWithCompletedPhases(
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

    func strategy(for phases: [MultiPhotoCapturePhase]) -> MultiPhotoCaptureStrategy {
        switch phases.map({ $0.roles.count }).sorted(by: >) {
        case [4]: return .fourSimultaneous
        case [3]: return .threeSimultaneous
        case [2, 1]: return .twoPlusOne
        case [3, 1]: return .threePlusOne
        case [2, 2]: return .twoPlusTwo
        case [2, 1, 1]: return .twoPlusOnePlusOne
        case [1, 1, 1], [1, 1, 1, 1]: return .sequential
        default: return .unavailable
        }
    }

    func measuredPlan(
        _ plan: MultiPhotoCapturePlan,
        assets: [MultiPhotoAsset],
        resolution: MultiPhotoResolutionConfiguration? = nil,
        nativeCaptureTimestamps: [Int64?]
    ) -> MultiPhotoCapturePlan {
        var isExactSimultaneous = plan.isExactSimultaneous
        var reason = plan.reason
        if let unavailableReason = MultiPhotoCaptureTimingPolicy.unavailableReason(
            plannedSimultaneous: plan.isExactSimultaneous,
            nativeCaptureTimestamps: nativeCaptureTimestamps
        ) {
            isExactSimultaneous = false
            reason = unavailableReason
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

    func hostClock() -> CaptureClock {
        CaptureClock(nanoseconds: Int64(DispatchTime.now().uptimeNanoseconds))
    }

    func memoryURL(takeID: String, role: MultiCameraRole) -> URL {
        URL(string: "memory://\(takeID)/\(role.rawValue)")!
    }

    func preferredPhotoDimensions(
        for device: AVCaptureDevice,
        role: MultiCameraRole? = nil,
        preferLowestCost: Bool,
        requested: MultiPhotoDimensions? = nil,
        maximumPixelCount: Int? = nil
    ) -> CMVideoDimensions? {
        Self.selectPhotoDimensions(
            device.activeFormat.supportedMaxPhotoDimensions,
            requested: role.flatMap { requestedPhotoDimensionsByRole[$0] } ?? requested,
            preferLowestCost: preferLowestCost,
            maximumPixelCount: role.flatMap { maximumPhotoPixelCountsByRole[$0] } ?? maximumPixelCount
        )
    }

    static func selectPhotoDimensions(
        _ candidates: [CMVideoDimensions], requested: MultiPhotoDimensions?,
        preferLowestCost: Bool, maximumPixelCount: Int?
    ) -> CMVideoDimensions? {
        let dimensions = candidates.sorted {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        }
        if let requested, let exact = dimensions.first(where: {
            Int($0.width) == requested.width && Int($0.height) == requested.height
        }) { return exact }
        if let requested, let larger = dimensions.first(where: {
            Int($0.width) >= requested.width && Int($0.height) >= requested.height
                && Self.photoAspectMatches($0, requested: requested)
        }) { return larger }
        if preferLowestCost { return dimensions.first }
        guard let maximumPixelCount else { return dimensions.last }
        return dimensions.last(where: {
            Int64($0.width) * Int64($0.height) <= Int64(maximumPixelCount)
        }) ?? dimensions.first
    }

    static func photoAspectMatches(
        _ dimensions: CMVideoDimensions,
        requested: MultiPhotoDimensions
    ) -> Bool {
        guard dimensions.width > 0, dimensions.height > 0,
              requested.width > 0, requested.height > 0 else { return false }
        let actual = Double(dimensions.width) / Double(dimensions.height)
        let target = Double(requested.width) / Double(requested.height)
        return abs(actual - target) < 0.01
    }

}

/// FIX26-1028 (#13).
final class PreviewDepthDelegate: NSObject, AVCaptureDepthDataOutputDelegate {
    private let onDepth: (AVDepthData, CMTime) -> Void

    init(onDepth: @escaping (AVDepthData, CMTime) -> Void) {
        self.onDepth = onDepth
        super.init()
    }

    func depthDataOutput(
        _ output: AVCaptureDepthDataOutput,
        didOutput depthData: AVDepthData,
        timestamp: CMTime,
        connection: AVCaptureConnection
    ) {
        onDepth(depthData, timestamp)
    }
}

final class PreviewFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let role: MultiCameraRole
    private let onFrame: (MultiCameraRole, CMSampleBuffer) -> Void
    private let onDrop: (MultiCameraRole) -> Void

    init(
        role: MultiCameraRole,
        onFrame: @escaping (MultiCameraRole, CMSampleBuffer) -> Void,
        onDrop: @escaping (MultiCameraRole) -> Void
    ) {
        self.role = role
        self.onFrame = onFrame
        self.onDrop = onDrop
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        onFrame(role, sampleBuffer)
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        onDrop(role)
    }
}

#endif
