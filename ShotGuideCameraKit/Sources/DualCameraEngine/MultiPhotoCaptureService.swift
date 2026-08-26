#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

@preconcurrency import AVFoundation
import CameraCore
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

    public let session: AVCaptureMultiCamSession

    private let queue = DispatchQueue(label: "com.taption.shotguide.multi-photo", qos: .userInitiated)
    private let maxInMemoryBytes: Int
    private var activeDelegates: [String: MultiPhotoDelegate] = [:]
    private var configuredOutputs: [ConfiguredPhotoOutput] = []
    private var previewConnections: [AVCaptureConnection] = []
    private let operationLock = NSLock()
    private var activeOperationID: UUID?
    private var operationGeneration: UInt64 = 0
    private var activePhaseCoordinator: CapturePhaseCoordinator?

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
    public func preparePreview(roles: [MultiCameraRole]) async throws -> MultiPhotoCapturePlan {
        let operation = try beginOperation()
        defer { finishOperation(operation) }
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw MultiPhotoCaptureError.multiCamUnavailable
        }
        var plan = self.plan(for: roles)
        guard let phase = plan.phases.first else { throw MultiPhotoCaptureError.noSupportedPlan }
        try validate(operation)
        do {
            try await configure(phase: phase)
        } catch {
            guard shouldFallBackToSequential(error),
                  plan.strategy != .sequential,
                  let fallback = sequentialPlan(for: roles),
                  let fallbackPhase = fallback.phases.first else {
                throw error
            }
            plan = fallback
            try await configure(phase: fallbackPhase)
        }
        try validate(operation)
        try await startSession()
        try validate(operation)
        return plan
    }

    public func stop() async throws {
        invalidateActiveOperation()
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
                self.previewConnections.removeAll(keepingCapacity: false)
                self.activeDelegates.removeAll(keepingCapacity: false)
                continuation.resume()
            }
        }
    }

    public func attachPreviewLayers(
        _ layers: [MultiCameraRole: AVCaptureVideoPreviewLayer]
    ) async throws {
        try ensureCaptureIsIdle()
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.session.beginConfiguration()
                for connection in self.previewConnections where self.session.connections.contains(connection) {
                    self.session.removeConnection(connection)
                }
                self.previewConnections.removeAll(keepingCapacity: true)
                do {
                    guard self.session.isRunning, !self.configuredOutputs.isEmpty else {
                        self.session.commitConfiguration()
                        continuation.resume()
                        return
                    }
                    for configured in self.configuredOutputs {
                        guard let layer = layers[configured.role],
                              let port = configured.input.ports.first(where: { $0.mediaType == .video }) else {
                            continue
                        }
                        let connection = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
                        guard self.session.canAddConnection(connection) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(configured.deviceID)
                        }
                        self.session.addConnection(connection)
                        self.previewConnections.append(connection)
                    }
                    self.session.commitConfiguration()
                    continuation.resume()
                } catch {
                    self.session.commitConfiguration()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func capture(
        roles: [MultiCameraRole],
        lutConfiguration: MultiPhotoLUTConfiguration = .init(),
        lutLibrary: LUTLibrary = .init(),
        outputFormat: MultiPhotoOutputFormat = .heif
    ) async throws -> MultiPhotoMemoryResult {
        let operation = try beginOperation()
        defer { finishOperation(operation) }
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw MultiPhotoCaptureError.multiCamUnavailable
        }

        var plan = self.plan(for: roles)
        guard plan.kind != .unavailable else { throw MultiPhotoCaptureError.noSupportedPlan }

        let takeID = UUID().uuidString
        let commonStart = hostClock()
        var capturedPhotos: [CapturedPhoto] = []
        var phaseTimings: [MultiPhotoPhaseTiming] = []
        var retainedBytes = 0

        var didUseSequentialFallback = false
        while true {
            do {
                capturedPhotos.removeAll(keepingCapacity: true)
                phaseTimings.removeAll(keepingCapacity: true)
                retainedBytes = 0
                try validate(operation)
                try await stopSession()
                for (phaseIndex, phase) in plan.phases.enumerated() {
                    try validate(operation)
                    try await configure(phase: phase)
                    try validate(operation)
                    try await startSession()
                    let phaseStart = hostClock()
                    let captured = try await capturePhase(phase: phase, fallbackTimestamp: phaseStart)
                    try validate(operation)
                    try await stopSession()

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
                            phaseIndex: phaseIndex,
                            firstCaptureTimestamp: first,
                            lastCaptureTimestamp: last,
                            actualDurationNanoseconds: first.offset(to: last)
                        ))
                    }
                }
                break
            } catch {
                try? await stopSession()
                guard !didUseSequentialFallback,
                      shouldFallBackToSequential(error),
                      let fallback = sequentialPlan(for: roles) else {
                    throw error
                }
                didUseSequentialFallback = true
                plan = fallback
            }
        }

        guard let presentationStart = capturedPhotos.map(\.presentationTimestamp.nanoseconds).min()
            .map(CaptureClock.init(nanoseconds:)) else {
            throw MultiPhotoCaptureError.captureFailed("촬영 결과가 없습니다.")
        }
        var assets: [MultiPhotoAsset] = []
        var dataByAssetID: [String: Data] = [:]
        for item in capturedPhotos {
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
        let measuredPlan = measuredPlan(plan, assets: assets)
        let take = MultiPhotoTake(
            takeID: takeID,
            plan: measuredPlan,
            commonStart: commonStart,
            assets: assets
        )
        let derivativeResult = processDerivatives(
            assets: assets,
            dataByAssetID: dataByAssetID,
            lutConfiguration: lutConfiguration,
            lutLibrary: lutLibrary,
            outputFormat: outputFormat,
            takeID: takeID,
            retainedBytes: retainedBytes
        )
        let manifest = MultiPhotoCaptureManifest(
            takeID: takeID,
            plan: measuredPlan,
            commonStart: commonStart,
            phaseTimings: phaseTimings,
            assets: assets,
            lutConfiguration: lutConfiguration,
            derivedAssets: derivativeResult.derivedAssets,
            errors: derivativeResult.errors
        )
        return MultiPhotoMemoryResult(
            take: take,
            manifest: manifest,
            dataByAssetID: dataByAssetID,
            dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID
        )
    }

    private struct DerivativeResult {
        let derivedAssets: [MultiPhotoDerivedAsset]
        let errors: [MultiPhotoManifestError]
        let dataByDerivedAssetID: [String: Data]
    }

    /// Processes one original at a time. Originals remain in
    /// `dataByAssetID`, while derivative bytes are admitted only if the same
    /// bounded in-memory budget still has room.
    private func processDerivatives(
        assets: [MultiPhotoAsset],
        dataByAssetID: [String: Data],
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        takeID: String,
        retainedBytes: Int
    ) -> DerivativeResult {
        let processor = MultiPhotoImageProcessor()
        var derivedAssets: [MultiPhotoDerivedAsset] = []
        var errors: [MultiPhotoManifestError] = []
        var dataByDerivedAssetID: [String: Data] = [:]
        var totalBytes = retainedBytes
        for asset in assets {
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
                guard totalBytes <= maxInMemoryBytes - result.data.count else {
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

    private func shouldFallBackToSequential(_ error: Error) -> Bool {
        guard let captureError = error as? MultiPhotoCaptureError else { return false }
        switch captureError {
        case .hardwareBudgetExceeded, .cannotAddInput, .cannotAddOutput:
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

    private func configure(phase: MultiPhotoCapturePhase) async throws {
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
                    self.session.outputs.forEach(self.session.removeOutput)
                    self.session.inputs.forEach(self.session.removeInput)
                    self.configuredOutputs.removeAll(keepingCapacity: true)

                    for (role, deviceID) in zip(phase.roles, phase.deviceIDs) {
                        guard let device = self.device(withID: deviceID) else {
                            throw MultiPhotoCaptureError.deviceNotFound(deviceID)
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
                        guard self.session.canAddConnection(connection) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
                        }
                        self.session.addConnection(connection)
                        if let dimensions = self.preferredPhotoDimensions(
                            for: device,
                            preferLowestCost: false
                        ) {
                            output.maxPhotoDimensions = dimensions
                        }
                        self.configuredOutputs.append(ConfiguredPhotoOutput(
                            role: role,
                            deviceID: deviceID,
                            device: device,
                            input: input,
                            output: output
                        ))
                    }
                    self.session.commitConfiguration()
                    configurationOpen = false
                    if self.session.hardwareCost > 1 {
                        try self.reduceHardwareCost()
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

    private func stopSession() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if self.session.isRunning { self.session.stopRunning() }
                continuation.resume()
            }
        }
    }

    private func capturePhase(phase: MultiPhotoCapturePhase, fallbackTimestamp: CaptureClock) async throws -> [CapturedPhoto] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard phase.roles.count == phase.deviceIDs.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed("사진 역할과 장치 구성이 일치하지 않습니다."))
                        return
                    }
                    let outputs = self.configuredOutputs
                    guard outputs.count == phase.roles.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed("사진 출력 구성이 일치하지 않습니다."))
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
                            fallbackTimestamp: fallbackTimestamp
                        ) { result in
                            self.queue.async {
                                self.activeDelegates.removeValue(forKey: delegateID)
                            }
                            coordinator.receive(result)
                        }
                        self.activeDelegates[delegateID] = delegate
                        let settings = AVCapturePhotoSettings()
                        settings.maxPhotoDimensions = configured.output.maxPhotoDimensions
                        settings.photoQualityPrioritization = .quality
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

    private func validate(_ token: OperationToken) throws {
        try Task.checkCancellation()
        operationLock.lock()
        let valid = activeOperationID == token.id && operationGeneration == token.generation
        operationLock.unlock()
        if !valid { throw CancellationError() }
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

    private func measuredPlan(
        _ plan: MultiPhotoCapturePlan,
        assets: [MultiPhotoAsset]
    ) -> MultiPhotoCapturePlan {
        guard plan.isExactSimultaneous,
              let minimum = assets.map(\.presentationTimestampDeltaNanoseconds).min(),
              let maximum = assets.map(\.presentationTimestampDeltaNanoseconds).max() else {
            return plan
        }
        let measuredSpread = maximum - minimum
        guard measuredSpread > 50_000_000 else { return plan }
        return MultiPhotoCapturePlan(
            kind: plan.kind,
            phases: plan.phases,
            isExactSimultaneous: false,
            reason: "measured_pts_delta_exceeded_50ms",
            strategy: plan.strategy
        )
    }

    private func hostClock() -> CaptureClock {
        CaptureClock(nanoseconds: Int64(DispatchTime.now().uptimeNanoseconds))
    }

    private func memoryURL(takeID: String, role: MultiCameraRole) -> URL {
        URL(string: "memory://\(takeID)/\(role.rawValue)")!
    }

    private func memoryDerivativeURL(takeID: String, role: MultiCameraRole) -> URL {
        URL(string: "memory://\(takeID)/derived/\(role.rawValue)")!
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
        preferLowestCost: Bool
    ) -> CMVideoDimensions? {
        let dimensions = device.activeFormat.supportedMaxPhotoDimensions.sorted {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        }
        return preferLowestCost ? dimensions.first : dimensions.last
    }

    private func reduceHardwareCost() throws {
        session.beginConfiguration()
        do {
            for configured in configuredOutputs {
                try setSustainableFormat(on: configured.device, preferLowestCost: true)
                if let dimensions = preferredPhotoDimensions(
                    for: configured.device,
                    preferLowestCost: true
                ) {
                    configured.output.maxPhotoDimensions = dimensions
                }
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
    let data: Data
    let presentationTimestamp: CaptureClock
    let hostTimestamp: CaptureClock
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
    private let fallbackTimestamp: CaptureClock
    private let completion: (Result<CapturedPhoto, Error>) -> Void
    private var data: Data?
    private var timestamp: CaptureClock?
    private var hostTimestamp: CaptureClock?
    private var processingError: Error?
    private var didComplete = false

    init(role: MultiCameraRole, deviceID: String, fallbackTimestamp: CaptureClock, completion: @escaping (Result<CapturedPhoto, Error>) -> Void) {
        self.role = role
        self.deviceID = deviceID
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
            data: data,
            presentationTimestamp: timestamp ?? fallbackTimestamp,
            hostTimestamp: hostTimestamp ?? fallbackTimestamp
        )))
    }
}

#endif
