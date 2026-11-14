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
    private typealias OperationToken = MultiPhotoCaptureOperationState.Token

    private typealias ConfiguredPhotoOutput = MultiPhotoConfiguredPhotoOutput

    private struct CaptureInputConfiguration {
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

    private struct PendingFocusRequest {
        let displayPoint: CGPoint
        let devicePoint: CGPoint
        let requestUptime: UInt64
        let locksWhenConverged: Bool
    }

    // These strong references cross only the service's serial graph queue and
    // keep preview layers alive until the queued connection mutation completes.
    private struct PreviewLayerAttachmentBatch: @unchecked Sendable {
        let layersByRole: [MultiCameraRole: AVCaptureVideoPreviewLayer]
    }

    private struct PreviewLayerDetachmentBatch: @unchecked Sendable {
        let layers: [AVCaptureVideoPreviewLayer]
    }

    private final class PreviewLayerReference {
        weak var layer: AVCaptureVideoPreviewLayer?

        init(_ layer: AVCaptureVideoPreviewLayer) {
            self.layer = layer
        }
    }

    private typealias CaptureReadinessCheck = MultiPhotoCaptureGraphReadiness.Check

    public let session: AVCaptureMultiCamSession

    private let queue = DispatchQueue(label: "com.taption.shotguide.multi-photo", qos: .userInitiated)
    private let maxInMemoryBytes: Int
    private var activeDelegates: [String: MultiPhotoDelegate] = [:]
    private var captureTorchEnabled = false
    private var captureTorchLastFailure: String?
    private var configuredOutputs: [ConfiguredPhotoOutput] = []
    private var configuredPreviewInputs: [ConfiguredPreviewInput] = []
    private var previewConnections: [AVCaptureConnection] = []
    private var previewDataOutputs: [MultiCameraRole: AVCaptureVideoDataOutput] = [:]
    private var previewFrameDelegates: [MultiCameraRole: PreviewFrameDelegate] = [:]
    private var previewFrameTimestamps: [MultiCameraRole: CaptureClock] = [:]
    private var previewInitializedRoles = Set<MultiCameraRole>()
    private var previewFrameStatistics: [MultiCameraRole: PreviewFrameStatistics] = [:]
    private var previewTransitionContinuity: [MultiCameraRole: MultiPhotoPTSContinuityTracker] = [:]
    private var previewLastEncodedUptime: [MultiCameraRole: UInt64] = [:]
    private var previewCompositionLastEncodedUptime: [MultiCameraRole: UInt64] = [:]
    private var previewJPEGFallbackRoles = Set<MultiCameraRole>()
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
    private var previewCadence = MultiPhotoPreviewCadenceController(tier: .milliseconds500)
    private var previewLatencyEstimator = MultiPhotoPreviewLatencyEstimator()
    private var previewNextPhaseDeadlineUptime: UInt64?
    private var previewResourceThrottled = false
    private var previewRequestedPhotoDimensions: MultiPhotoDimensions?
    private var previewMaximumPhotoPixelCount: Int?
    /// MPFASTAF1016A: roles whose focus/exposure the user explicitly set (tap or lock). Touched on `queue`.
    private var userFocusedRoles: Set<MultiCameraRole> = []
    private static let automaticRoleCapSeconds: Double? = 0.5
    private var requestedPhotoDimensionsByRole: [MultiCameraRole: MultiPhotoDimensions] = [:]
    private var maximumPhotoPixelCountsByRole: [MultiCameraRole: Int] = [:]
    // Access is confined to `queue`. Rejections are scoped to the exact
    // capture graph inputs and photo geometry that produced the overage.
    private var hardwareBudgetRejections = MultiPhotoHardwareBudgetRejectionCache()
    private var videoRotationAngle: CGFloat = 90
    private var physicalOrientation = CameraPhysicalOrientation.portrait
    private var usesHorizonLevelRotation = true
    private var fixedCanvasPreviewRotation: CGFloat?
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    private var orientationEpoch: UInt64 = 0
    private let sensorOrientationRegistry = SensorOrientationRegistry()
    private var sensorOrientationSnapshots: [MultiCameraRole: SensorUprightSnapshot] = [:]
    private var previewCycleTransitionActive = false
    private let captureOperation = MultiPhotoCaptureOperationState()
    private let eventLock = NSLock()
    /// DISTTABLE1112: lens values delivered in this run and each lens's correction state.
    private let lensDistortionStore = LensDistortionLiveStore()
    private var sessionNotificationObservers: [NSObjectProtocol] = []
    private var storedEventHandler: (@Sendable (String, [String: String]) -> Void)?
    /// FIX26-1028 (#13): depth frames from the LiDAR device standing in for the back wide role.
    private var storedDepthDataHandler: (@Sendable (AVDepthData, CMTime) -> Void)?
    private var depthDataOutput: AVCaptureDepthDataOutput?
    private var depthDataDelegate: PreviewDepthDelegate?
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
    private var storedFocusStateHandler: (@Sendable (MultiPhotoFocusState) -> Void)?
    private var pendingFocusRequests: [MultiCameraRole: PendingFocusRequest] = [:]
    private var focusRequestGenerations: [MultiCameraRole: UInt64] = [:]
    private var focusLatencySamplesMilliseconds: [MultiCameraRole: [Double]] = [:]
    private var requestedLockedRole: MultiCameraRole?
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

    static func photoOutputDimensions(native dimensions: [MultiPhotoDimensions]) -> [MultiPhotoDimensions] {
        var options = Set(dimensions)
        for source in dimensions {
            let longest = max(source.width, source.height)
            for edge in [1280, 1920, 2560] where edge < longest {
                let scale = Double(edge) / Double(longest)
                options.insert(MultiPhotoDimensions(width: Int((Double(source.width) * scale).rounded()),
                    height: Int((Double(source.height) * scale).rounded())))
            }
        }
        return options.sorted {
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount < $1.pixelCount }
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }

    /// Apply roll leveling to one sensor's encoded image when a shutter roll was
    /// captured. Falls back to the original bytes if no roll or leveling fails.
    ///
    /// MERGEHZ1113: the levelled bytes and what was done to them (`nil` = left as captured, also when
    /// levelling failed), which the wide + ultra-wide merge needs to place and straighten the pair.
    static func horizonLevelledPhoto(
        _ data: Data, rollRadians: Double?, fixedCropRadians: Double? = nil, isHEIF: Bool
    ) -> (data: Data, leveling: MultiPhotoHorizonLeveling?) {
        // LEVELFIX1030: one fixed size for every shot; the corrected tilt stops at the fixed angle.
        guard let roll = HorizonLeveling.appliedRoll(
            rollRadians: rollRadians, fixedCropRadians: fixedCropRadians
        ), let levelled = HorizonLeveling.level(
            data, rollRadians: roll, fixedCropRadians: fixedCropRadians, outputFormat: isHEIF ? .heic : .jpeg
        ) else { return (data, nil) }
        // The stored raster's own size, as `HorizonLeveling.level` read it.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return (levelled, nil) }
        return (levelled, MultiPhotoHorizonLeveling(rollRadians: roll, sourceWidth: width, sourceHeight: height))
    }

    static func resizedPhotoData(_ data: Data, requested: MultiPhotoDimensions?) throws
        -> (data: Data, dimensions: MultiPhotoDimensions) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              var metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = metadata[kCGImagePropertyPixelWidth as String] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight as String] as? Int else {
            throw MultiPhotoCaptureError.captureFailed("Invalid photo data")
        }
        let actual = MultiPhotoDimensions(width: width, height: height)
        let targetSize = PhotoRasterGeometry.resizedSize(
            source: CGSize(width: width, height: height),
            requested: requested.map { CGSize(width: $0.width, height: $0.height) }
        )
        guard targetSize != CGSize(width: width, height: height),
              let type = CGImageSourceGetType(source),
              ["public.jpeg", "public.heic", "public.heif"].contains(type as String) else {
            return (data, actual)
        }
        let targetWidth = Int(targetSize.width)
        let targetHeight = Int(targetSize.height)
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceThumbnailMaxPixelSize: max(targetWidth, targetHeight)
        ] as CFDictionary)
        guard let sourceImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MultiPhotoCaptureError.captureFailed("Photo resize failed")
        }
        let drawable = thumbnail.flatMap {
            $0.width >= targetWidth && $0.height >= targetHeight ? $0 : nil
        } ?? sourceImage
        guard let colorSpace = CGColorSpaceCreateDeviceRGB() as CGColorSpace?,
              let context = CGContext(
                data: nil,
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { throw MultiPhotoCaptureError.captureFailed("Photo resize failed") }
        context.interpolationQuality = .high
        context.draw(drawable, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let image = context.makeImage() else {
            throw MultiPhotoCaptureError.captureFailed("Photo resize failed")
        }
        metadata[kCGImagePropertyPixelWidth as String] = targetWidth
        metadata[kCGImagePropertyPixelHeight as String] = targetHeight
        if var exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = targetWidth
            exif[kCGImagePropertyExifPixelYDimension as String] = targetHeight
            metadata[kCGImagePropertyExifDictionary as String] = exif
        }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, type, 1, nil) else {
            throw MultiPhotoCaptureError.captureFailed("Photo encoder unavailable")
        }
        metadata[kCGImageDestinationLossyCompressionQuality as String] = 1.0  // PHOTOQ1101 (user: no compression)
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MultiPhotoCaptureError.captureFailed("Photo encoding failed")
        }
        return (encoded as Data, MultiPhotoDimensions(width: targetWidth, height: targetHeight))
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
        lensDistortionStore.applying(to: profile)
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

    private func discoverAdaptiveCapability() -> MultiPhotoCaptureCapability {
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
                self.session.commitConfiguration()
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

    public func attachPreviewLayers(
        _ layers: [MultiCameraRole: AVCaptureVideoPreviewLayer]
    ) async throws {
        let operation = try captureOperation.beginOperation()
        let batch = PreviewLayerAttachmentBatch(layersByRole: layers)
        defer { captureOperation.finishOperation(operation) }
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
                    self.previewLayers = batch.layersByRole.mapValues(PreviewLayerReference.init)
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

    /// Waits for each requested rear sensor's first frame, starts the front
    /// sensor once, and restores the rear preview phase.
    public func prewarmFrontPreviewAfterRearInitialization(
        rearRoles: [MultiCameraRole],
        timeout: Duration = .seconds(3)
    ) async throws {
        let capability = discoverAdaptiveCapability()
        let order = Self.startupInitializationOrder(
            rearRoles: rearRoles,
            frontAvailable: capability.deviceID(for: .front) != nil
        )
        let orderedRearRoles = order.filter { $0 != .front }
        guard !orderedRearRoles.isEmpty else {
            throw MultiPhotoCaptureError.noSupportedPlan
        }

        let operation = try captureOperation.beginOperation()
        defer { captureOperation.finishOperation(operation) }
        await pausePreviewCycling(clearPhases: false)
        try validate(operation)
        let restorePhase = await startupRestorePhase()
        guard let restorePhase else {
            await resumePreviewCyclingAfterManualRefresh()
            throw MultiPhotoCaptureError.noSupportedPlan
        }
        let startupBeganAt = DispatchTime.now().uptimeNanoseconds

        do {
            let activeRearRoles = restorePhase.roles.filter(orderedRearRoles.contains)
            if !activeRearRoles.isEmpty {
                try await waitForPreviewInitialization(of: activeRearRoles, timeout: timeout)
            }
            for role in orderedRearRoles {
                try validate(operation)
                let roleInitialized = await previewRoleIsInitialized(role)
                guard !roleInitialized else { continue }
                guard let deviceID = capability.deviceID(for: role) else {
                    throw MultiPhotoCaptureError.deviceNotFound(role.rawValue)
                }
                try await configurePreview(
                    phase: MultiPhotoCapturePhase(roles: [role], deviceIDs: [deviceID]),
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                    capturesPreviewFrames: true
                )
                try await startSession()
                _ = try await waitForAdvancingPreviewFrame(for: role, timeout: timeout)
            }
            let rearReadyAt = DispatchTime.now().uptimeNanoseconds
            emit("startup_rear_cameras_initialized", [
                "roles": orderedRearRoles.map(\.rawValue).joined(separator: ","),
                "elapsed_ms": String((rearReadyAt - startupBeganAt) / 1_000_000)
            ])

            guard order.last == .front,
                  let frontDeviceID = capability.deviceID(for: .front) else {
                try await restoreStartupPreviewPhase(
                    restorePhase,
                    operation: operation,
                    timeout: timeout
                )
                emit("startup_front_camera_unavailable")
                return
            }
            let frontPhase = MultiPhotoCapturePhase(
                roles: [.front],
                deviceIDs: [frontDeviceID]
            )
            let frontBeganAt = DispatchTime.now().uptimeNanoseconds
            emit("startup_front_camera_initialization_started", [
                "rear_roles": orderedRearRoles.map(\.rawValue).joined(separator: ","),
                "front_device": frontDeviceID
            ])
            try await configurePreview(
                phase: frontPhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                capturesPreviewFrames: true
            )
            try validate(operation)
            try await startSession()
            _ = try await waitForAdvancingPreviewFrame(for: .front, timeout: timeout)
            try validate(operation)
            try await restoreStartupPreviewPhase(
                restorePhase,
                operation: operation,
                timeout: timeout
            )
            let finishedAt = DispatchTime.now().uptimeNanoseconds
            emit("startup_front_camera_initialized", [
                "front_device": frontDeviceID,
                "front_and_restore_ms": String((finishedAt - frontBeganAt) / 1_000_000),
                "total_ms": String((finishedAt - startupBeganAt) / 1_000_000),
                "restored_roles": restorePhase.roles.map(\.rawValue).joined(separator: ",")
            ])
        } catch {
            if captureOperation.isOperationValid(operation) {
                try? await restoreStartupPreviewPhase(
                    restorePhase,
                    operation: operation,
                    timeout: timeout
                )
            }
            emit("startup_front_camera_initialization_failed", [
                "front_device": capability.deviceID(for: .front) ?? "unavailable",
                "error": error.localizedDescription,
                "rear_restore": captureOperation.isOperationValid(operation) ? "attempted" : "superseded"
            ])
            throw error
        }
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
    private static let lensGeometryReadIntervalNanoseconds: UInt64 = 250_000_000
    private let lensGeometryLock = NSLock()
    /// Guarded by `lensGeometryLock`, so the controller reads it without waiting for the session queue.
    private var lensGeometry = DeviceLensGeometrySnapshot()
    private var lensGeometryLastReadUptime: [MultiCameraRole: UInt64] = [:]
    private var lensExtrinsicsRead = false

    /// The latest intrinsic values of each running rear preview feed and the fixed angles and distances
    /// between the lenses. Readings carry `ProcessInfo.systemUptime`; an old one means the feed stopped.
    public func lensGeometrySnapshot() -> DeviceLensGeometrySnapshot {
        lensGeometryLock.withLock { lensGeometry }
    }

    /// Per preview frame this is one dictionary lookup and a compare; the attachment is read four times
    /// a second per lens.
    private func recordLensGeometryOnQueue(role: MultiCameraRole, sampleBuffer: CMSampleBuffer, now: UInt64) {
        if let last = lensGeometryLastReadUptime[role],
           now &- last < Self.lensGeometryReadIntervalNanoseconds { return }
        guard role != .front else { return }
        lensGeometryLastReadUptime[role] = now
        // matrix_float3x3, column-major: (fx, 0, 0), (0, fy, 0), (cx, cy, 1).
        guard let data = CMGetAttachment(
            sampleBuffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix, attachmentModeOut: nil
        ) as? Data,
            data.count >= MemoryLayout<matrix_float3x3>.size,
            let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let matrix = data.withUnsafeBytes { $0.loadUnaligned(as: matrix_float3x3.self) }
        let device = configuredPreviewInputs.first(where: { $0.role == role })?.device
        let reading = LensIntrinsicsReading(
            focalLengthX: Double(matrix.columns.0.x),
            focalLengthY: Double(matrix.columns.1.y),
            principalPointX: Double(matrix.columns.2.x),
            principalPointY: Double(matrix.columns.2.y),
            frameWidth: CVPixelBufferGetWidth(buffer),
            frameHeight: CVPixelBufferGetHeight(buffer),
            lensPosition: device.map { Double($0.lensPosition) },
            uptimeSeconds: ProcessInfo.processInfo.systemUptime
        )
        // The factory angles and distances do not change; they are read once per session graph.
        var extrinsics: (ultraWide: LensExtrinsics?, telephoto: LensExtrinsics?)?
        if !lensExtrinsicsRead {
            lensExtrinsicsRead = true
            extrinsics = readLensExtrinsics()
        }
        lensGeometryLock.withLock {
            lensGeometry.setIntrinsics(reading, for: role)
            if let extrinsics {
                lensGeometry.ultraWideToWide = extrinsics.ultraWide
                lensGeometry.telephotoToWide = extrinsics.telephoto
            }
        }
    }

    private func readLensExtrinsics() -> (ultraWide: LensExtrinsics?, telephoto: LensExtrinsics?) {
        var devices: [MultiCameraRole: AVCaptureDevice] = [:]
        for device in makeDiscoverySession().devices where device.constituentDevices.isEmpty {
            guard let role = role(for: device), devices[role] == nil else { continue }
            devices[role] = device
        }
        guard let wide = devices[.backWide] else { return (nil, nil) }
        // matrix_float4x3, column-major: three rotation columns, then the translation in millimetres;
        // X_to = R * X_from + t.
        func extrinsics(from role: MultiCameraRole) -> LensExtrinsics? {
            guard let device = devices[role],
                  let data = AVCaptureDevice.extrinsicMatrix(from: device, to: wide),
                  data.count >= MemoryLayout<matrix_float4x3>.size else { return nil }
            let columns = data.withUnsafeBytes { $0.loadUnaligned(as: matrix_float4x3.self) }.columns
            return LensExtrinsics(columnMajor: [
                columns.0.x, columns.0.y, columns.0.z,
                columns.1.x, columns.1.y, columns.1.z,
                columns.2.x, columns.2.y, columns.2.z,
                columns.3.x, columns.3.y, columns.3.z
            ].map(Double.init))
        }
        return (extrinsics(from: .backUltraWide), extrinsics(from: .backTelephoto))
    }

    /// A preview feed is being (re)built: its old reading no longer describes it.
    private func resetLensGeometryOnQueue(role: MultiCameraRole) {
        lensGeometryLastReadUptime.removeValue(forKey: role)
        lensExtrinsicsRead = false
        lensGeometryLock.withLock { lensGeometry.setIntrinsics(nil, for: role) }
    }

    // `-camera.multiPhoto.calibrationProbe YES`: one `lens_calibration_probe` line per feed per preview
    // configuration, with the raw numbers.
    private static let calibrationProbeEnabled = UserDefaults.standard.bool(forKey: "camera.multiPhoto.calibrationProbe")
    private var calibrationProbeLoggedRoles: Set<MultiCameraRole> = []

    private func emitCalibrationProbe(role: MultiCameraRole, sampleBuffer: CMSampleBuffer) {
        func floats(_ data: Data?) -> [Float] {
            guard let data else { return [] }
            return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        func text(_ values: [Float]) -> String { values.map { String(format: "%.5f", $0) }.joined(separator: ",") }
        let devices = Dictionary(
            makeDiscoverySession().devices.compactMap { device -> (MultiCameraRole, AVCaptureDevice)? in
                guard device.constituentDevices.isEmpty, let role = self.role(for: device) else { return nil }
                return (role, device)
            },
            uniquingKeysWith: { first, _ in first }
        )
        var fields: [String: String] = ["role": role.rawValue]
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            fields["buffer"] = "\(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer))"
        }
        // 3x3, column-major, columns padded to four floats: fx 0 0 _ | 0 fy 0 _ | cx cy 1 _
        let intrinsic = floats(CMGetAttachment(
            sampleBuffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix, attachmentModeOut: nil
        ) as? Data)
        fields["intrinsic_raw"] = intrinsic.isEmpty ? "none" : text(intrinsic)
        if intrinsic.count >= 10 {
            fields["fx"] = String(format: "%.3f", intrinsic[0])
            fields["fy"] = String(format: "%.3f", intrinsic[5])
            fields["cx"] = String(format: "%.3f", intrinsic[8])
            fields["cy"] = String(format: "%.3f", intrinsic[9])
        }
        if let device = devices[role] {
            let format = device.activeFormat
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            fields["format"] = "\(dimensions.width)x\(dimensions.height)"
            fields["fov"] = String(format: "%.3f", format.videoFieldOfView)
            fields["fov_corrected"] = String(format: "%.3f", format.geometricDistortionCorrectedVideoFieldOfView)
            fields["correction_supported"] = String(device.isGeometricDistortionCorrectionSupported)
            fields["correction_enabled"] = String(device.isGeometricDistortionCorrectionEnabled)
            fields["lens_position"] = String(format: "%.4f", device.lensPosition)
            // 4x3, column-major: rotation columns, then translation in millimetres, from this lens to the wide.
            if role != .backWide, let wide = devices[.backWide] {
                let extrinsic = floats(AVCaptureDevice.extrinsicMatrix(from: device, to: wide))
                fields["extrinsic_to_wide"] = extrinsic.isEmpty ? "none" : text(extrinsic)
            }
        }
        emit("lens_calibration_probe", fields)
    }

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

    /// Removes explicit preview connections before UIKit releases their
    /// layers. Keeping this operation on the session queue prevents preview
    /// layer deallocation from synchronously rebuilding the MultiCam graph on
    /// the main thread.
    public func detachPreviewLayers(
        _ layers: [AVCaptureVideoPreviewLayer]
    ) async {
        guard !layers.isEmpty else { return }
        let batch = PreviewLayerDetachmentBatch(layers: layers)
        await withCheckedContinuation { continuation in
            queue.async {
                self.detachPreviewLayersOnQueue(batch.layers)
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
        maximumPhotoPixelCount: Int? = nil,
        compositionRequest: MultiPhotoCompositionRequest? = nil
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
            outputFormat: outputFormat,
            compositionRequest: compositionRequest
        )
    }

    /// Captures every requested sensor into memory first. This method returns
    /// before any LUT derivative or Photos write is started, allowing callers
    /// to restore the live preview immediately after the final photo delegate.
    /// MPTORCH1108 (user): Multi Photo fires three lenses in a row, so the light stays on until all are taken.
    /// `true` only arms the light: it is lit once each lens group's session is running (lit earlier it
    /// blinks when the take restarts the session). `false` turns it off and returns the first failure
    /// seen while the take ran, or nil when every application succeeded.
    @discardableResult
    public func setCaptureTorch(_ enabled: Bool) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            queue.async { [self] in
                captureTorchEnabled = enabled
                if enabled {
                    captureTorchLastFailure = nil
                    continuation.resume(returning: nil)
                } else {
                    let offFailure = applyCaptureTorchOnQueue()
                    continuation.resume(returning: captureTorchLastFailure ?? offFailure)
                }
            }
        }
    }

    /// The take stops and restarts the session between lens groups, which drops the torch.
    private func reapplyCaptureTorch() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if captureTorchEnabled, let failure = applyCaptureTorchOnQueue(), captureTorchLastFailure == nil {
                    captureTorchLastFailure = failure
                }
                continuation.resume()
            }
        }
    }

    private func applyCaptureTorchOnQueue() -> String? {
        let devices = session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }.filter(\.hasTorch)
        guard let device = devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? devices.first else {
            return "no_torch_device"
        }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if captureTorchEnabled { try device.setTorchModeOn(level: 1) } else { device.torchMode = .off }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func captureOriginals(
        roles: [MultiCameraRole],
        preferredCaptureRole: MultiCameraRole? = nil,
        requestedPhotoDimensions: MultiPhotoDimensions? = nil,
        maximumPhotoPixelCount: Int? = nil,
        horizonRollRadians: Double? = nil,
        horizonFixedCropRadians: Double? = nil,
        horizonOutputIsHEIF: Bool = true
    ) async throws -> MultiPhotoStagedResult {
        let operation = try captureOperation.beginOperation()
        defer { captureOperation.finishOperation(operation) }
        let operationStartedAt = hostClock()
        await pausePreviewCycling(clearPhases: false)
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw MultiPhotoCaptureError.multiCamUnavailable
        }
        previewRequestedPhotoDimensions = requestedPhotoDimensions
        previewMaximumPhotoPixelCount = maximumPhotoPixelCount

        let originalPlan = self.plan(for: roles, preferredCaptureRole: preferredCaptureRole)
        var plan = await avoidingKnownHardwareBudgetRejections(
            in: originalPlan,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount,
            operationID: operation.id
        )
        plan = MultiPhotoCapturePriorityPolicy.prioritizing(plan, preferredRole: preferredCaptureRole)
        guard plan.kind != .unavailable else { throw MultiPhotoCaptureError.noSupportedPlan }
        emit("capture_originals_begin", [
            "operation_id": operation.id.uuidString,
            "roles": roles.map(\.rawValue).joined(separator: ","),
            "preferred_capture_role": preferredCaptureRole?.rawValue ?? "none",
            "strategy": plan.strategy?.rawValue ?? "unknown",
            "phase_count": String(plan.phases.count),
            "planned_phases": capturePlanDescription(plan),
            "plan_reason": plan.reason ?? "none"
        ])

        let takeID = UUID().uuidString
        let commonStart = hostClock()
        var capturedPhotos: [CapturedPhoto] = []
        var completedPhases: [MultiPhotoCapturePhase] = []
        var phaseTimings: [MultiPhotoPhaseTiming] = []
        var retainedBytes = 0

        var didUseSequentialFallback = false
        var currentPhase: MultiPhotoCapturePhase?
        // AUDIT1113 (A4/D4): lenses that failed in this take, and whether the one reset retry was used.
        var roleFailures: [MultiPhotoRoleFailure] = []
        var didRetryAfterMediaServicesReset = false
        captureLoop: while true {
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
                    currentPhase = phase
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
                            maximumPhotoPixelCount: maximumPhotoPixelCount,
                            requestedPhotoDimensions: requestedPhotoDimensions,
                            operationID: operation.id,
                            phaseIndex: manifestPhaseIndex
                        )
                        try validate(operation)
                        try await startSession()
                    }
                    await reapplyCaptureTorch()
                    try await waitUntilCaptureReady(phase: phase, operation: operation)
                    let focusedRoles = queue.sync { self.userFocusedRoles }
                    try await MultiPhotoCaptureFocusReadiness.waitUntilSettled(
                        on: queue,
                        operationID: operation.id,
                        isPreparedGraph: phaseIndex == 0 && canReusePreparedFirstPhase,
                        userFocusedRoles: focusedRoles,
                        automaticRoleCapSeconds: Self.automaticRoleCapSeconds,
                        outputs: {
                            try self.validate(operation)
                            return self.configuredOutputs
                        },
                        record: { self.emit($0, $1) }
                    )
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
                    let outcome = try await capturePhase(
                        phase: phase,
                        preferredCaptureRole: preferredCaptureRole,
                        fallbackTimestamp: phaseStart,
                        operation: operation,
                        maximumAdditionalBytes: maxInMemoryBytes - retainedBytes
                    )
                    try validate(operation)
                    try await stopSession()
                    canReusePreparedFirstPhase = false

                    var captured: [CapturedPhoto] = []
                    for item in outcome.photos {
                        // AUDIT1113: a photo over the byte cap costs that lens only.
                        guard retainedBytes + item.data.count <= maxInMemoryBytes else {
                            roleFailures.append(MultiPhotoRoleFailure(role: item.role, error: .memoryLimitExceeded))
                            continue
                        }
                        retainedBytes += item.data.count
                        captured.append(item)
                        capturedPhotos.append(item)
                    }
                    roleFailures.append(contentsOf: outcome.failures)
                    for failure in outcome.failures {
                        emit("photo_lens_failed_take_continues", [
                            "audit": "AUDIT1113",
                            "operation_id": operation.id.uuidString,
                            "role": failure.role.rawValue,
                            "error": failure.error.localizedDescription,
                            "error_domain": failure.error.underlyingDomain ?? "none",
                            "error_code": failure.error.underlyingCode.map { String($0) } ?? "none",
                            "kept_photo_count": String(capturedPhotos.count)
                        ])
                    }
                    if outcome.failures.contains(where: { if case .captureTimedOut = $0.error { return true }; return false }) {
                        // A lens that never answered still owns its delegate; let it drain before the next phase.
                        try? await waitForDelegatesToDrain(timeout: .seconds(4))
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
                    currentPhase = nil
                }
                // AUDIT1113 (D4): lenses that failed with a media-services reset (-11819) are taken ONCE
                // more; the loop restarts the session for them (stop → configure → start → ready).
                let retryRoles = MediaServicesResetPolicy.rolesToRetry(
                    failures: roleFailures.map { ($0.role, $0.error.isMediaServicesReset) },
                    alreadyRetried: didRetryAfterMediaServicesReset
                ).filter { role in !capturedPhotos.contains { $0.role == role } }
                if !retryRoles.isEmpty {
                    didRetryAfterMediaServicesReset = true
                    roleFailures.removeAll { retryRoles.contains($0.role) }
                    let retryPlan = MultiPhotoCapturePriorityPolicy.prioritizing(
                        self.plan(for: retryRoles), preferredRole: preferredCaptureRole)
                    emit("multi_photo_media_services_reset_retry", [
                        "audit": "AUDIT1113",
                        "operation_id": operation.id.uuidString,
                        "roles": retryRoles.map(\.rawValue).joined(separator: ","),
                        "kept_photo_count": String(capturedPhotos.count),
                        "actual_plan": capturePlanDescription(retryPlan)
                    ])
                    if retryPlan.kind != .unavailable {
                        // Give the media server a moment to come back before the session restarts.
                        try await Task.sleep(for: .milliseconds(500))
                        plan = retryPlan
                        continue captureLoop
                    }
                    roleFailures.append(contentsOf: retryRoles.map {
                        MultiPhotoRoleFailure(role: $0, error: .noSupportedPlan)
                    })
                }
                break
            } catch let captureError {
                try? await stopSession()
                var delegatesDrained = true
                do {
                    try await waitForDelegatesToDrain(timeout: .seconds(4))
                } catch let drainError {
                    delegatesDrained = false
                    emit("photo_delegate_drain_timeout", [
                        "timeout_ms": "4000",
                        "operation_id": operation.id.uuidString,
                        "capture_error": captureError.localizedDescription,
                        "drain_error": drainError.localizedDescription
                    ])
                }
                // AUDIT1113: a lens that already failed in this take is not taken again by the fallback.
                let completedRoles = Set(capturedPhotos.map(\.role)).union(roleFailures.map(\.role))
                let remainingRoles = roles.filter { !completedRoles.contains($0) }
                let canFallback = shouldFallBackToSequential(captureError)
                    && !isSingleRoleHardwareBudgetFailure(captureError, phase: currentPhase)
                let canRefineConcurrency = isHardwareBudgetOverage(captureError)
                    && (currentPhase?.roles.count ?? 0) > 1
                guard delegatesDrained,
                      (!didUseSequentialFallback || canRefineConcurrency),
                      canFallback,
                      !remainingRoles.isEmpty else {
                    emit("capture_originals_failed", [
                        "operation_id": operation.id.uuidString,
                        "error": captureError.localizedDescription,
                        "failed_phase": currentPhase.map { $0.roles.map(\.rawValue).joined(separator: ",") } ?? "unknown",
                        "actual_plan": capturePlanDescription(plan),
                        "exact_simultaneous": String(plan.isExactSimultaneous),
                        "unsupported_single_role_hardware_cost": String(
                            isSingleRoleHardwareBudgetFailure(captureError, phase: currentPhase)
                        ),
                        "kept_photo_count": String(capturedPhotos.count)
                    ])
                    // AUDIT1113 (A4): photos already received are saved; the lenses still to come are
                    // reported missing. A cancelled take (mode left) keeps nothing, as before.
                    guard !capturedPhotos.isEmpty, !(captureError is CancellationError),
                          captureOperation.isOperationValid(operation) else {
                        throw captureError
                    }
                    let failure = MultiPhotoCaptureError.lensFailure(
                        role: remainingRoles.first ?? currentPhase?.roles.first ?? .backWide, error: captureError)
                    roleFailures.append(contentsOf: remainingRoles.map { MultiPhotoRoleFailure(role: $0, error: failure) })
                    break captureLoop
                }
                didUseSequentialFallback = true
                previewMaximumPhotoPixelCount = maximumPhotoPixelCount
                let fallbackPlan: MultiPhotoCapturePlan
                if canRefineConcurrency, let failedPhase = currentPhase,
                   let refined = MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: failedPhase) {
                    let retryPhases = plan.phases.flatMap { phase -> [MultiPhotoCapturePhase] in
                        let candidates = phase == failedPhase ? refined : [phase]
                        return candidates.compactMap { candidate in
                            let pairs = zip(candidate.roles, candidate.deviceIDs).filter { !completedRoles.contains($0.0) }
                            guard !pairs.isEmpty else { return nil }
                            return MultiPhotoCapturePhase(roles: pairs.map(\.0), deviceIDs: pairs.map(\.1))
                        }
                    }
                    fallbackPlan = MultiPhotoCapturePlan(kind: .sequential, phases: retryPhases,
                        isExactSimultaneous: false, reason: "hardware_budget_smaller_concurrent_group",
                        strategy: self.strategy(for: retryPhases))
                } else if remainingRoles.count == roles.count {
                    fallbackPlan = sequentialPlan(for: remainingRoles) ?? MultiPhotoCapturePlan(
                        kind: .unavailable,
                        isExactSimultaneous: false,
                        reason: "requested_roles_not_supported"
                    )
                } else {
                    fallbackPlan = self.plan(for: remainingRoles)
                }
                let retryPlan = MultiPhotoCapturePriorityPolicy.prioritizing(
                    fallbackPlan, preferredRole: preferredCaptureRole
                )
                emit("capture_sequential_fallback", [
                    "operation_id": operation.id.uuidString,
                    "error": captureError.localizedDescription,
                    "remaining_roles": remainingRoles.map(\.rawValue).joined(separator: ","),
                    "plan_reason": retryPlan.reason ?? "none",
                    "actual_plan": capturePlanDescription(retryPlan),
                    "exact_simultaneous": String(retryPlan.isExactSimultaneous)
                ])
                plan = retryPlan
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
            // AUDIT1113 (D4): every lens failed; report the first lens error with its domain/code.
            throw roleFailures.first?.error ?? MultiPhotoCaptureError.captureFailed("There is no capture result.")
        }
        var assets: [MultiPhotoAsset] = []
        var dataByAssetID: [String: Data] = [:]
        var appliedDimensions: [MultiCameraRole: MultiPhotoDimensions] = [:]
        for item in orderedCapturedPhotos {
            let assetID = "\(takeID)-\(item.role.rawValue)"
            var leveling: MultiPhotoHorizonLeveling?
            defer {
                // MERGEHZ1113: what Horizon did to this picture travels with its asset.
                if let leveling, let index = assets.lastIndex(where: { $0.id == assetID }) {
                    assets[index] = assets[index].withHorizonLeveling(leveling)
                }
            }
            assets.append(MultiPhotoAsset(
                id: assetID,
                role: item.role,
                deviceID: item.deviceID,
                url: memoryURL(takeID: takeID, role: item.role),
                captureTimestamp: item.presentationTimestamp,
                hostTimestamp: item.hostTimestamp,
                presentationTimestampDeltaNanoseconds: presentationStart.offset(to: item.presentationTimestamp),
                hostTimestampDeltaNanoseconds: commonStart.offset(to: item.hostTimestamp),
                orientationResolution: item.orientationResolution
            ))
            let requested = requestedPhotoDimensionsByRole[item.role] ?? requestedPhotoDimensions
            do {
                let output = try Self.resizedPhotoData(item.data, requested: requested)
                let levelled = Self.horizonLevelledPhoto(
                    output.data, rollRadians: horizonRollRadians, fixedCropRadians: horizonFixedCropRadians, isHEIF: horizonOutputIsHEIF
                )
                dataByAssetID[assetID] = levelled.data
                leveling = levelled.leveling
                appliedDimensions[item.role] = output.dimensions
            } catch {
                // Preserve the captured image if encoding the smaller copy fails.
                let levelled = Self.horizonLevelledPhoto(
                    item.data, rollRadians: horizonRollRadians, fixedCropRadians: horizonFixedCropRadians, isHEIF: horizonOutputIsHEIF
                )
                dataByAssetID[assetID] = levelled.data
                leveling = levelled.leveling
                appliedDimensions[item.role] = item.appliedPhotoDimensions
                emit("photo_resize_failed", ["role": item.role.rawValue, "error": error.localizedDescription])
            }
        }
        let adjustmentReasons: [MultiCameraRole: String] = Dictionary(uniqueKeysWithValues: capturedPhotos.compactMap { photo in
            let requested = self.requestedPhotoDimensionsByRole[photo.role] ?? requestedPhotoDimensions
            guard let requested else { return nil }
            let applied = appliedDimensions[photo.role] ?? photo.appliedPhotoDimensions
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
        let measuredPlan = measuredPlan(finalPlan, assets: assets, resolution: resolution,
            nativeCaptureTimestamps: capturedPhotos.map {
                $0.hasNativeCaptureTimestamp ? $0.presentationTimestamp.nanoseconds : nil
            })
        // AUDIT1113 (A4): the take carries which lens is missing and why; it travels with the deferred job.
        let captureFailures = roleFailures.map { failure in
            MultiPhotoManifestError(
                assetID: "\(takeID)-\(failure.role.rawValue)", role: failure.role, stage: "capture",
                message: failure.error.localizedDescription
                    + (failure.error.underlyingCode.map { " (\(failure.error.underlyingDomain ?? "") \($0))" } ?? "")
            )
        }
        let take = MultiPhotoTake(
            takeID: takeID,
            plan: measuredPlan,
            commonStart: commonStart,
            assets: assets,
            captureFailures: captureFailures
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
            "missing_roles": roleFailures.map(\.role.rawValue).joined(separator: ","),
            "reset_retry_used": String(didRetryAfterMediaServicesReset),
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
        compositionRequest: MultiPhotoCompositionRequest? = nil,
        progress: (@Sendable (MultiPhotoProcessingProgress) -> Void)? = nil
    ) async -> MultiPhotoMemoryResult {
        let maximumBytes = maxInMemoryBytes
        // WIDEBIG1112: the detached work has no instance; it reports through this.
        let emitEvent: @Sendable (String, [String: String]) -> Void = { [weak self] event, fields in
            self?.emit(event, fields)
        }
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
            let compositionInputDataByAssetID = Self.compositionInputDataByAssetID(
                originals: staged.dataByAssetID,
                derivedAssets: derivativeResult.derivedAssets,
                derivatives: derivativeResult.dataByDerivedAssetID
            )
            // AUDIT1113 (A4): a lens that delivered no photo is reported in the manifest by role.
            var errors = staged.take.captureFailures + derivativeResult.errors
            var compositionAssets: [MultiPhotoCompositionAsset] = []
            var dataByCompositionAssetID: [String: Data] = [:]
            var fusionProvenance: RearUltraWideFusionProvenance?
            var compositionProvenance: MultiPhotoFusionProvenance?
            if let compositionRequest, compositionRequest.targetFOV == .wideExtended {
                // WIDEBIG1112: wide + ultra-wide merge; no three-role or 50 ms rule.
                let outcome = Self.processWideExtendedComposition(
                    staged: staged,
                    request: compositionRequest,
                    requiresLUTInputs: lutConfiguration.identifier?.isEmpty == false,
                    derivativeResult: derivativeResult,
                    inputDataByAssetID: compositionInputDataByAssetID,
                    outputFormat: outputFormat,
                    maximumBytes: maximumBytes
                )
                emitEvent(outcome.event, outcome.fields)
                // DEVCAL1113: the phone's own prediction next to the measurement.
                if let check = outcome.deviceCheckFields {
                    emitEvent("wide_extended_device_check", check)
                }
                if let asset = outcome.asset, let data = outcome.data {
                    compositionAssets.append(asset)
                    dataByCompositionAssetID[asset.id] = data
                }
                if let error = outcome.error { errors.append(error) }
                compositionProvenance = outcome.provenance
            } else if let compositionRequest {
                let requiredRoleOrder = MultiPhotoProductionResultPolicy.allowedRoles
                let requiredRoles = Set(requiredRoleOrder)
                let capturedRoles = staged.take.assets.map(\.role)
                if !MultiPhotoProductionResultPolicy.accepts(
                    requestedRoles: requiredRoleOrder,
                    capturedRoles: capturedRoles
                ) || !staged.take.plan.isExactSimultaneous {
                    let missing = staged.take.missingRoles
                    errors.append(MultiPhotoManifestError(
                        assetID: staged.take.takeID,
                        role: missing.first ?? .backWide,
                        stage: "composition",
                        message: missing.isEmpty
                            ? "The rear three-camera result was not an exact simultaneous capture, so it was not composited."
                            // AUDIT1113: name the lens instead of blaming the timing.
                            : "Composite skipped: the \(missing.map(\.rawValue).joined(separator: ", ")) photo was not captured. The other photos were saved."
                    ))
                } else if lutConfiguration.identifier?.isEmpty == false,
                          !Self.hasCompleteCompositionLUTInputs(
                              assets: staged.take.assets,
                              derivedAssets: derivativeResult.derivedAssets,
                              derivatives: derivativeResult.dataByDerivedAssetID,
                              requiredRoles: requiredRoles
                          ) {
                    errors.append(MultiPhotoManifestError(
                        assetID: staged.take.takeID,
                        role: .backWide,
                        stage: "composition",
                        message: "The LUT-processed version was missing, so compositing was skipped instead of mixing with the original."
                    ))
                } else {
                    let capturedCompositionAssets = staged.take.assets.filter {
                        requiredRoles.contains($0.role)
                    }
                    guard capturedCompositionAssets.count == requiredRoles.count,
                          Set(capturedCompositionAssets.map(\.role)).count == requiredRoles.count,
                          Set(capturedCompositionAssets.map(\.id)).count == requiredRoles.count,
                          capturedCompositionAssets.allSatisfy({ staged.dataByAssetID[$0.id] != nil }) else {
                        errors.append(MultiPhotoManifestError(
                            assetID: staged.take.takeID,
                            role: .backWide,
                            stage: "composition",
                            message: "The composite input camera roles or original data are duplicated or missing."
                        ))
                        return MultiPhotoMemoryResult(
                            take: staged.take,
                            manifest: MultiPhotoCaptureManifest(
                                takeID: staged.take.takeID,
                                plan: staged.take.plan,
                                commonStart: staged.take.commonStart,
                                phaseTimings: staged.phaseTimings,
                                assets: staged.take.assets,
                                lutConfiguration: lutConfiguration,
                                derivedAssets: derivativeResult.derivedAssets,
                                errors: errors
                            ),
                            dataByAssetID: staged.dataByAssetID,
                            dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID
                        )
                    }
                    // baseline-v1 retains the established processor contract;
                    // measured fusion/expansion requires a real calibration profile.
                    if compositionRequest.targetFOV == .telephoto,
                       compositionRequest.calibration.version != "baseline-v1" {
                        do {
                            let expansion = try TelephotoPanoramaExpansionCore().process(
                                take: staged.take,
                                dataByAssetID: compositionInputDataByAssetID,
                                calibration: compositionRequest.calibration,
                                outputFormat: outputFormat
                            )
                            compositionProvenance = expansion.provenance.manifestRecord
                            guard expansion.isDerived, let asset = expansion.asset else {
                                errors.append(MultiPhotoManifestError(
                                    assetID: staged.take.takeID,
                                    role: .backTelephoto,
                                    stage: "composition",
                                    message: "Telephoto reference-only fallback: \(expansion.fallbackReason ?? "expansion_unavailable")"
                                ))
                                return MultiPhotoMemoryResult(
                                    take: staged.take,
                                    manifest: MultiPhotoCaptureManifest(
                                        takeID: staged.take.takeID,
                                        plan: staged.take.plan,
                                        commonStart: staged.take.commonStart,
                                        phaseTimings: staged.phaseTimings,
                                        assets: staged.take.assets,
                                        lutConfiguration: lutConfiguration,
                                        derivedAssets: derivativeResult.derivedAssets,
                                        errors: errors,
                                        fusionProvenance: compositionProvenance
                                    ),
                                    dataByAssetID: staged.dataByAssetID,
                                    dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID
                                )
                            }
                            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
                            guard retainedBytes <= maximumBytes,
                                  expansion.data.count <= maximumBytes - retainedBytes else {
                                throw MultiPhotoCompositionError.memoryLimitExceeded
                            }
                            compositionAssets.append(asset)
                            dataByCompositionAssetID[asset.id] = expansion.data
                        } catch {
                            errors.append(MultiPhotoManifestError(
                                assetID: staged.take.takeID,
                                role: .backTelephoto,
                                stage: "composition",
                                message: error.localizedDescription
                            ))
                        }
                    } else if compositionRequest.targetFOV == .ultraWide,
                       compositionRequest.calibration.version != "baseline-v1" {
                        do {
                            let fusion = try RearUltraWideDetailFusionCore().process(
                                take: staged.take,
                                dataByAssetID: compositionInputDataByAssetID,
                                calibration: compositionRequest.calibration,
                                outputFormat: outputFormat
                            )
                            fusionProvenance = fusion.provenance
                            compositionProvenance = fusion.provenance.manifestRecord
                            guard fusion.isDerived, let asset = fusion.asset else {
                                errors.append(MultiPhotoManifestError(
                                    assetID: staged.take.takeID,
                                    role: .backUltraWide,
                                    stage: "composition",
                                    message: "Ultra-wide reference-only fallback: \(fusion.fallbackReason ?? "fusion_unavailable")"
                                ))
                                return MultiPhotoMemoryResult(
                                    take: staged.take,
                                    manifest: MultiPhotoCaptureManifest(
                                        takeID: staged.take.takeID,
                                        plan: staged.take.plan,
                                        commonStart: staged.take.commonStart,
                                        phaseTimings: staged.phaseTimings,
                                        assets: staged.take.assets,
                                        lutConfiguration: lutConfiguration,
                                        derivedAssets: derivativeResult.derivedAssets,
                                        errors: errors,
                                        fusionProvenance: compositionProvenance
                                    ),
                                    dataByAssetID: staged.dataByAssetID,
                                    dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID,
                                    fusionProvenance: fusionProvenance
                                )
                            }
                            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
                            guard retainedBytes <= maximumBytes,
                                  fusion.data.count <= maximumBytes - retainedBytes else {
                                throw MultiPhotoCompositionError.memoryLimitExceeded
                            }
                            compositionAssets.append(asset)
                            dataByCompositionAssetID[asset.id] = fusion.data
                        } catch {
                            errors.append(MultiPhotoManifestError(
                                assetID: staged.take.takeID,
                                role: .backWide,
                                stage: "composition",
                                message: error.localizedDescription
                            ))
                        }
                    } else {
                        let dataByRole = Dictionary(
                            uniqueKeysWithValues: capturedCompositionAssets.compactMap { asset -> (MultiCameraRole, Data)? in
                                guard let data = compositionInputDataByAssetID[asset.id] else { return nil }
                                return (asset.role, data)
                            }
                        )
                        let assetIDsByRole = Dictionary(
                            uniqueKeysWithValues: capturedCompositionAssets.map { ($0.role, $0.id) }
                        )
                        do {
                            let composition = try MultiPhotoCompositionProcessor.shared.process(
                                originalDataByRole: dataByRole,
                                assetIDsByRole: assetIDsByRole,
                                request: compositionRequest,
                                outputFormat: outputFormat
                            )
                            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
                            guard retainedBytes <= maximumBytes,
                                  composition.data.count <= maximumBytes - retainedBytes else {
                                throw MultiPhotoCompositionError.memoryLimitExceeded
                            }
                            compositionAssets.append(composition.asset)
                            dataByCompositionAssetID[composition.asset.id] = composition.data
                        } catch {
                            errors.append(MultiPhotoManifestError(
                                assetID: staged.take.takeID,
                                role: .backWide,
                                stage: "composition",
                                message: error.localizedDescription
                            ))
                        }
                    }
                }
            }
            let manifest = MultiPhotoCaptureManifest(
                takeID: staged.take.takeID,
                plan: staged.take.plan,
                commonStart: staged.take.commonStart,
                phaseTimings: staged.phaseTimings,
                assets: staged.take.assets,
                lutConfiguration: lutConfiguration,
                derivedAssets: derivativeResult.derivedAssets,
                compositionAssets: compositionAssets.isEmpty ? nil : compositionAssets,
                errors: errors,
                fusionProvenance: compositionProvenance
            )
            return MultiPhotoMemoryResult(
                take: staged.take,
                manifest: manifest,
                dataByAssetID: staged.dataByAssetID,
                dataByDerivedAssetID: derivativeResult.dataByDerivedAssetID,
                dataByCompositionAssetID: dataByCompositionAssetID,
                fusionProvenance: fusionProvenance
            )
        }.value
    }

    static func compositionInputDataByAssetID(
        originals: [String: Data],
        derivedAssets: [MultiPhotoDerivedAsset],
        derivatives: [String: Data]
    ) -> [String: Data] {
        var result = originals
        for asset in derivedAssets {
            guard let data = derivatives[asset.id] else { continue }
            result[asset.originalAssetID] = data
        }
        return result
    }

    static func hasCompleteCompositionLUTInputs(
        assets: [MultiPhotoAsset],
        derivedAssets: [MultiPhotoDerivedAsset],
        derivatives: [String: Data],
        requiredRoles: Set<MultiCameraRole>
    ) -> Bool {
        let requiredAssetIDs = Set(
            assets.filter { requiredRoles.contains($0.role) }.map(\.id)
        )
        let derivedOriginalIDs = Set(
            derivedAssets.compactMap { asset in
                derivatives[asset.id] == nil ? nil : asset.originalAssetID
            }
        )
        return requiredAssetIDs.count == requiredRoles.count
            && requiredAssetIDs.isSubset(of: derivedOriginalIDs)
    }

    private struct DerivativeResult {
        let derivedAssets: [MultiPhotoDerivedAsset]
        let errors: [MultiPhotoManifestError]
        let dataByDerivedAssetID: [String: Data]
    }

    private struct WideExtendedOutcome {
        var asset: MultiPhotoCompositionAsset?
        var data: Data?
        var error: MultiPhotoManifestError?
        var provenance: MultiPhotoFusionProvenance?
        var event = "wide_extended_composition_failed"
        var fields: [String: String] = [:]
        var deviceCheckFields: [String: String]?
    }

    /// WIDEBIG1112: the same merge the deferred queue runs, for takes processed in memory.
    private static func processWideExtendedComposition(
        staged: MultiPhotoStagedResult,
        request: MultiPhotoCompositionRequest,
        requiresLUTInputs: Bool,
        derivativeResult: DerivativeResult,
        inputDataByAssetID: [String: Data],
        outputFormat: MultiPhotoOutputFormat,
        maximumBytes: Int
    ) -> WideExtendedOutcome {
        var outcome = WideExtendedOutcome(fields: ["take_id": staged.take.takeID])
        func fail(_ message: String) -> WideExtendedOutcome {
            outcome.error = MultiPhotoManifestError(
                assetID: staged.take.takeID, role: .backWide, stage: "composition", message: message
            )
            outcome.fields["reason"] = message
            return outcome
        }
        // AUDIT1113 (A4): a Merge take that lost one of its two lenses keeps the lens it has and
        // skips only the merge, with a reason that names the missing lens.
        let missingMergeRoles = WideExtendedCompositionPolicy.requiredRoles.filter { role in
            !staged.take.assets.contains { $0.role == role }
        }
        if !missingMergeRoles.isEmpty {
            outcome.event = "wide_extended_composition_blocked"
            outcome.fields["missing_roles"] = missingMergeRoles.map(\.rawValue).joined(separator: ",")
            return fail("Merge skipped: the \(missingMergeRoles.map(\.rawValue).joined(separator: ", ")) photo was not captured. The other photo was saved.")
        }
        if let reason = WideExtendedCompositionPolicy.blockReason(for: staged.take) {
            outcome.event = "wide_extended_composition_blocked"
            return fail(reason)
        }
        if requiresLUTInputs, !hasCompleteCompositionLUTInputs(
            assets: staged.take.assets,
            derivedAssets: derivativeResult.derivedAssets,
            derivatives: derivativeResult.dataByDerivedAssetID,
            requiredRoles: Set(WideExtendedCompositionPolicy.requiredRoles)
        ) {
            return fail("The LUT-processed version was missing, so compositing was skipped instead of mixing with the original.")
        }
        do {
            let result = try WideExtendedCompositionCore().process(
                take: staged.take,
                dataByAssetID: inputDataByAssetID,
                calibration: request.calibration,
                outputFormat: outputFormat
            )
            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
            guard retainedBytes <= maximumBytes, result.data.count <= maximumBytes - retainedBytes else {
                throw MultiPhotoCompositionError.memoryLimitExceeded
            }
            let diagnostics = result.diagnostics
            outcome.asset = result.asset
            outcome.data = result.data
            outcome.event = "wide_extended_composition_completed"
            outcome.fields.merge(diagnostics.fields) { current, _ in current }
            outcome.fields["bytes"] = String(result.data.count)
            outcome.deviceCheckFields = diagnostics.deviceCheckFields?
                .merging(["take_id": staged.take.takeID]) { current, _ in current }
            outcome.provenance = MultiPhotoFusionProvenance(
                algorithmVersion: WideExtendedCompositionCore.algorithmVersion,
                appliedOutcome: diagnostics.usedRegistration ? "merged" : "merged_unregistered",
                targetFOV: .wideExtended,
                referenceRole: .backWide,
                sourceAssetIDs: result.asset.sourceAssetIDs,
                transferredRoles: [.backUltraWide],
                rejectedRoles: [],
                transfers: [MultiPhotoFusionTransferProvenance(
                    role: .backUltraWide,
                    sourceAssetID: result.asset.sourceAssetIDs.last,
                    disposition: "transferred",
                    confidence: diagnostics.confidence,
                    transferWeight: 0.78,
                    sourceRegion: "surround",
                    registrationOffsetX: diagnostics.shiftX / Double(max(diagnostics.canvasWidth, 1)),
                    registrationOffsetY: diagnostics.shiftY / Double(max(diagnostics.canvasHeight, 1))
                )],
                calibrationVersion: result.asset.calibrationVersion,
                referenceDimensions: MultiPhotoDimensions(
                    width: diagnostics.wideWidth, height: diagnostics.wideHeight
                ),
                outputDimensions: result.asset.dimensions,
                outputScale: diagnostics.appliedScale,
                originalAssetsPreserved: true,
                sourceMaskPolicy: "wide:native-centre;ultraWide:stretched-surround;feather=\(Int(diagnostics.featherPixels))px"
            )
            return outcome
        } catch {
            return fail(error.localizedDescription)
        }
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
                    message: "There is no original data."
                ))
                continue
            }
            do {
                let result = try autoreleasepool {
                    try processor.process(
                        originalData: original,
                        selection: selection,
                        library: lutLibrary,
                        outputFormat: outputFormat
                    )
                }
                guard totalBytes <= maximumBytes,
                      result.data.count <= maximumBytes - totalBytes else {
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

    private func isSingleRoleHardwareBudgetFailure(
        _ error: Error,
        phase: MultiPhotoCapturePhase?
    ) -> Bool {
        isHardwareBudgetOverage(error) && phase?.roles.count == 1
    }

    private func isHardwareBudgetOverage(_ error: Error) -> Bool {
        guard let captureError = error as? MultiPhotoCaptureError,
              case .hardwareBudgetExceeded(let cost) = captureError else { return false }
        return cost > 1
    }

    private func makeDiscoverySession() -> AVCaptureDevice.DiscoverySession {
        CameraHardwareDiscovery.discoverySession(
            position: .unspecified,
            deviceTypes: CameraHardwareDiscovery.multiCameraVideoDeviceTypes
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
            session.commitConfiguration()
            configurationOpen = false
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

    // MARK: - FIX26-1028 (#13) depth monitor on the multi-photo session

    private func depthSubstituteDevice(
        for role: MultiCameraRole, replacing device: AVCaptureDevice
    ) -> AVCaptureDevice? {
        guard role == .backWide, depthMonitorEnabled,
              device.deviceType == .builtInWideAngleCamera,
              let lidar = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back),
              lidar.formats.contains(where: { !$0.supportedDepthDataFormats.isEmpty })
        else { return nil }
        return lidar
    }

    private func attachDepthOutputOnQueue(device: AVCaptureDevice, input: AVCaptureDeviceInput, role: MultiCameraRole) {
        func unavailable(_ reason: String) {
            emit("depth_output_unavailable", ["role": role.rawValue, "reason": reason])
        }
        guard let depthPort = input.ports.first(where: { $0.mediaType == .depthData }) else {
            return unavailable("no_depth_port")
        }
        let depthFormats = device.activeFormat.supportedDepthDataFormats.filter {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat16
                || CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
        }
        guard let depthFormat = depthFormats.max(by: {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width
                < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
        }) else { return unavailable("no_depth_format_for_active_format") }
        let output = AVCaptureDepthDataOutput()
        output.alwaysDiscardsLateDepthData = true
        output.isFilteringEnabled = true
        guard session.canAddOutput(output) else { return unavailable("cannot_add_output") }
        session.addOutputWithNoConnections(output)
        let connection = AVCaptureConnection(inputPorts: [depthPort], output: output)
        guard session.canAddConnection(connection) else {
            session.removeOutput(output)
            return unavailable("cannot_add_connection")
        }
        session.addConnection(connection)
        do {
            try device.lockForConfiguration()
            device.activeDepthDataFormat = depthFormat
            device.unlockForConfiguration()
        } catch {
            unavailable("depth_format_lock_failed")
        }
        let delegate = PreviewDepthDelegate { [weak self] depth, timestamp in
            guard let self else { return }
            let handler = self.eventLock.withLock { self.storedDepthDataHandler }
            handler?(depth, timestamp)
        }
        output.setDelegate(delegate, callbackQueue: queue)
        depthDataOutput = output
        depthDataDelegate = delegate
        let dimensions = CMVideoFormatDescriptionGetDimensions(depthFormat.formatDescription)
        emit("depth_output_configured", [
            "role": role.rawValue,
            "device_type": device.deviceType.rawValue,
            "width": String(dimensions.width),
            "height": String(dimensions.height)
        ])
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
            session.commitConfiguration()
            let commitCompletedUptime = DispatchTime.now().uptimeNanoseconds
            configurationOpen = false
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
        let orientation = sensorOrientationRegistry.register(
            device: configured.device,
            role: configured.role,
            previewLayer: layer,
            orientationEpoch: orientationEpoch,
            supportsMirroring: configured.role == .front,
            mirrorsByDefault: configured.role == .front
        )
        sensorOrientationSnapshots[configured.role] = orientation
        applyPreviewVideoTransform(
            to: connection,
            role: configured.role
        )
        emit("sensor_orientation_snapshot", [
            "role": configured.role.rawValue,
            "preview_angle": String(orientation.previewAngle),
            "capture_angle": String(orientation.captureAngle),
            "epoch": String(orientation.orientationEpoch),
            "revision": String(orientation.revision),
            "source": orientation.source.rawValue
        ])
        guard session.canAddConnection(connection) else {
            throw MultiPhotoCaptureError.cannotAddOutput(configured.deviceID)
        }
        session.addConnection(connection)
        previewConnections.append(connection)
    }

    private func applyVideoRotation(
        to connection: AVCaptureConnection,
        angle: CGFloat? = nil
    ) {
        let resolvedAngle = angle ?? videoRotationAngle
        if connection.isVideoRotationAngleSupported(resolvedAngle) {
            connection.videoRotationAngle = resolvedAngle
        }
    }

    private func applyPreviewVideoTransform(
        to connection: AVCaptureConnection,
        role: MultiCameraRole
    ) {
        let resolvedAngle = previewRotationAngle(for: role)
        applyVideoRotation(to: connection, angle: resolvedAngle)
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = role == .front
        }
    }

    private func applyRawPreviewVideoTransform(to connection: AVCaptureConnection) {
        if connection.isVideoRotationAngleSupported(0) {
            connection.videoRotationAngle = 0
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func sensorCaptureRotationAngle(_ angle: CGFloat, for role: MultiCameraRole) -> CGFloat {
        guard let device = configuredPreviewInputs.first(where: { $0.role == role })?.device else { return angle }
        return CGFloat(sensorOrientationRegistry.captureRotationAngle(
            for: device, deviceOrientationAngle: Double(angle)
        ))
    }

    private func previewRotationAngle(for role: MultiCameraRole) -> CGFloat {
        let isLandscape = physicalOrientation == .landscapeLeft
            || physicalOrientation == .landscapeRight
        let sensorAngle: CGFloat
        if let override = sensorRotationOverrides[role] {
            return CGFloat(override)
        } else if isLandscape {
            // Keep the last valid handset direction, then resolve the selected
            // sensor's mounting angle. Front and rear need not share that angle.
            sensorAngle = sensorCaptureRotationAngle(videoRotationAngle, for: role)
        } else if usesHorizonLevelRotation {
            sensorAngle = CGFloat(
                sensorOrientationSnapshots[role]?.previewAngle ?? Double(videoRotationAngle)
            )
        } else {
            sensorAngle = sensorCaptureRotationAngle(videoRotationAngle, for: role)
        }
        return Self.previewRotationAngle(
            sensorAngle: sensorAngle,
            physicalOrientation: physicalOrientation,
            mirrored: role == .front,
            fixedCanvasRotation: fixedCanvasPreviewRotation.map { sensorCaptureRotationAngle($0, for: role) }
        )
    }

    private func previewDataOutputRotationAngle(for role: MultiCameraRole) -> Double {
        previewDataOutputs[role]?
            .connection(with: .video)
            .map { Double($0.videoRotationAngle) } ?? 0
    }

    private func previewRotationResidualAngle(for role: MultiCameraRole) -> Double {
        Self.rotationDifference(
            target: Double(previewRotationAngle(for: role)),
            applied: previewDataOutputRotationAngle(for: role)
        )
    }

    private func orientationReadback(
        value: (MultiCameraRole) -> Double
    ) -> String {
        sensorOrientationSnapshots.keys
            .sorted { $0.rawValue < $1.rawValue }
            .map { "\($0.rawValue)=\(String(format: "%.1f", value($0)))" }
            .joined(separator: ",")
    }

    static func previewRotationAngle(
        sensorAngle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation,
        mirrored: Bool,
        fixedCanvasRotation: CGFloat? = nil
    ) -> CGFloat {
        // The phone canvas turns with the handset; capture keeps its own basis.
        if let fixedCanvasRotation { return fixedCanvasRotation }
        guard physicalOrientation == .portrait || physicalOrientation == .portraitUpsideDown else {
            return sensorAngle
        }
        // Mirroring follows rotation, so its input angle must turn the other way
        // to produce the same clockwise quarter-turn on the displayed preview.
        return CGFloat(CameraSourceToDisplayTransform(
            rotationDegrees: Double(sensorAngle) + (mirrored ? -90 : 90),
            mirrorsHorizontally: mirrored
        ).rotationDegrees)
    }

    private func captureRotationAngle(for role: MultiCameraRole) -> CGFloat {
        if let override = sensorRotationOverrides[role] { return CGFloat(override) }
        guard usesHorizonLevelRotation else { return sensorCaptureRotationAngle(videoRotationAngle, for: role) }
        return CGFloat(sensorOrientationSnapshots[role]?.captureAngle ?? Double(videoRotationAngle))
    }

    private func orientationResolution(for role: MultiCameraRole) -> CameraOrientationResolution {
        let position: CameraPosition = role == .front ? .front : .back
        let previewTargetRotationDegrees = previewRotationAngle(for: role)
        let appliedPreviewRotationDegrees = previewDataOutputs[role]?
            .connection(with: .video)
            .map { Double($0.videoRotationAngle) } ?? 0
        let appliedCaptureRotationDegrees = configuredOutputs
            .first(where: { $0.role == role })?
            .output
            .connection(with: .video)
            .map { Double($0.videoRotationAngle) }
        let sensor = sensorOrientationSnapshots[role] ?? SensorUprightSnapshot(
            role: role,
            position: position,
            deviceType: "unavailable",
            previewAngle: Double(videoRotationAngle),
            captureAngle: Double(videoRotationAngle),
            supportsMirroring: role == .front,
            mirrorsByDefault: role == .front,
            orientationEpoch: orientationEpoch,
            source: .unavailable
        )
        return CameraOrientationResolution(
            sensor: sensor,
            canvas: .followDevice,
            mirror: sensor.supportsMirroring && sensor.mirrorsByDefault,
            physicalOrientation: physicalOrientation,
            // Video-data buffers can already carry an AVFoundation rotation.
            // The preview renderer receives only the remaining source-to-screen
            // rotation, so a frame is never rotated twice.
            previewRotationDegrees: Self.rotationDifference(
                target: Double(previewTargetRotationDegrees),
                applied: appliedPreviewRotationDegrees
            ),
            captureRotationDegrees: appliedCaptureRotationDegrees
                ?? Double(captureRotationAngle(for: role)),
            orientationEpoch: orientationEpoch
        )
    }

    private static func rotationDifference(target: Double, applied: Double) -> Double {
        CameraSourceToDisplayTransform(
            rotationDegrees: target - applied,
            mirrorsHorizontally: false
        ).rotationDegrees
    }

    private func appliedPreviewFrameDurationNanosecondsOnQueue(
        for role: MultiCameraRole
    ) -> Int64? {
        guard let device = configuredPreviewInputs.first(where: { $0.role == role })?.device else {
            return nil
        }
        let seconds = device.activeVideoMinFrameDuration.seconds
        guard seconds.isFinite, seconds > 0 else { return nil }
        return max(1, Int64((seconds * 1_000_000_000).rounded()))
    }

    private func configureContinuousPreviewFocus(on device: AVCaptureDevice) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = false }
        CameraMacroFocusControl.applyToLockedDevice(device)
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
        }
        device.isSubjectAreaChangeMonitoringEnabled = true
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        } else if device.isExposureModeSupported(.autoExpose) {
            device.exposureMode = .autoExpose
        }
    }

    private func updateFocusRequestOnQueue(
        role: MultiCameraRole,
        displayPoint: CGPoint,
        locksWhenConverged: Bool
    ) throws {
        let normalizedDisplayPoint = CGPoint(
            x: min(max(displayPoint.x, 0), 1),
            y: min(max(displayPoint.y, 0), 1)
        )
        let devicePoint = deviceFocusPoint(
            fromDisplayPoint: normalizedDisplayPoint,
            role: role
        )
        let now = DispatchTime.now().uptimeNanoseconds
        let request = PendingFocusRequest(
            displayPoint: normalizedDisplayPoint,
            devicePoint: devicePoint,
            requestUptime: now,
            locksWhenConverged: locksWhenConverged
        )
        pendingFocusRequests[role] = request

        guard let configured = configuredPreviewInputs.first(where: { $0.role == role }) else {
            publishFocusState(
                role: role,
                phase: .queued,
                displayPoint: normalizedDisplayPoint,
                devicePoint: devicePoint,
                hardwareLocked: false
            )
            emit("preview_focus_queued", [
                "role": role.rawValue,
                "display_x": String(describing: normalizedDisplayPoint.x),
                "display_y": String(describing: normalizedDisplayPoint.y),
                "generation": String(previewCycleGeneration)
            ])
            return
        }

        let device = configured.device
        guard device.isFocusPointOfInterestSupported || device.isExposurePointOfInterestSupported else {
            throw MultiPhotoCaptureError.captureFailed(
                "The \(role.rawValue) camera does not support focus and exposure point selection."
            )
        }
        try device.lockForConfiguration()
        if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = false }
        CameraMacroFocusControl.applyToLockedDevice(device)
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = devicePoint
            // A tap requests a fresh scan, including when continuous AF is idle.
            if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            } else if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
        }
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = devicePoint
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            } else if device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
            }
        }
        device.isSubjectAreaChangeMonitoringEnabled = true
        device.unlockForConfiguration()

        let requestGeneration = (focusRequestGenerations[role] ?? 0) &+ 1
        focusRequestGenerations[role] = requestGeneration
        publishFocusState(
            role: role,
            phase: .adjusting,
            displayPoint: normalizedDisplayPoint,
            devicePoint: devicePoint,
            hardwareLocked: false
        )
        let focusStartedFields: [String: String] = [
            "role": role.rawValue,
            "display_x": String(describing: normalizedDisplayPoint.x),
            "display_y": String(describing: normalizedDisplayPoint.y),
            "device_x": String(describing: devicePoint.x),
            "device_y": String(describing: devicePoint.y),
            "locks_when_converged": String(locksWhenConverged),
            "continuous_auto_focus": String(device.focusMode == .continuousAutoFocus),
            "one_shot_auto_focus": String(device.focusMode == .autoFocus),
            "lens_position": String(device.lensPosition),
            "minimum_focus_distance_mm": String(device.minimumFocusDistance),
            "generation": String(previewCycleGeneration)
        ]
        emit("preview_focus_started", focusStartedFields)
        monitorFocusConvergenceOnQueue(
            role: role,
            requestGeneration: requestGeneration,
            request: request,
            sawAdjustingFocus: false
        )
    }

    private func monitorFocusConvergenceOnQueue(
        role: MultiCameraRole,
        requestGeneration: UInt64,
        request: PendingFocusRequest,
        sawAdjustingFocus: Bool
    ) {
        queue.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in
            guard let self,
                  self.focusRequestGenerations[role] == requestGeneration else { return }
            guard let configured = self.configuredPreviewInputs.first(where: { $0.role == role }) else {
                self.publishFocusState(
                    role: role,
                    phase: .queued,
                    displayPoint: request.displayPoint,
                    devicePoint: request.devicePoint,
                    hardwareLocked: false
                )
                return
            }
            let now = DispatchTime.now().uptimeNanoseconds
            let elapsed = now - request.requestUptime
            let observedAdjustment = sawAdjustingFocus || configured.device.isAdjustingFocus
            let oneShot = configured.device.isFocusModeSupported(.autoFocus)
                && configured.device.isFocusPointOfInterestSupported
            let supportsFocus = configured.device.isFocusModeSupported(.autoFocus)
                || configured.device.isFocusModeSupported(.continuousAutoFocus)
            let scanCompleted = !supportsFocus
                ? !configured.device.isAdjustingExposure
                : (oneShot ? configured.device.focusMode == .locked : observedAdjustment)
            let minimumDistance = configured.device.minimumFocusDistance
            let atNearLimit = role == .backTelephoto
                && minimumDistance >= 0 && configured.device.lensPosition <= 0.05
            if !configured.device.isAdjustingFocus, scanCompleted, elapsed >= 150_000_000 {
                self.emit("preview_focus_scan_completed", [
                    "role": role.rawValue,
                    "one_shot": String(oneShot),
                    "lens_position": String(configured.device.lensPosition),
                    "minimum_focus_distance_mm": String(configured.device.minimumFocusDistance),
                    "observed_adjustment": String(observedAdjustment)
                ])
                do {
                    let shouldLock = request.locksWhenConverged
                        && self.requestedLockedRole == role && !atNearLimit
                    if shouldLock {
                        try self.lockFocusExposureOnQueue(configured.device)
                    } else {
                        self.pendingFocusRequests.removeValue(forKey: role)
                        try self.configureContinuousPreviewFocus(on: configured.device)
                    }
                    if !atNearLimit {
                        self.recordFocusLatencyOnQueue(
                            role: role,
                            milliseconds: Double(elapsed) / 1_000_000
                        )
                    }
                    self.publishFocusState(
                        role: role,
                        phase: atNearLimit ? .tooClose : (shouldLock ? .locked : .converged),
                        displayPoint: request.displayPoint,
                        devicePoint: request.devicePoint,
                        hardwareLocked: shouldLock,
                        minimumFocusDistanceMillimeters: minimumDistance >= 0 ? minimumDistance : nil
                    )
                } catch {
                    self.publishFocusState(
                        role: role,
                        phase: .failed,
                        displayPoint: request.displayPoint,
                        devicePoint: request.devicePoint,
                        hardwareLocked: false
                    )
                }
                return
            }
            if elapsed < 1_500_000_000 {
                self.monitorFocusConvergenceOnQueue(
                    role: role,
                    requestGeneration: requestGeneration,
                    request: request,
                    sawAdjustingFocus: observedAdjustment
                )
                return
            }

            self.pendingFocusRequests.removeValue(forKey: role)
            self.publishFocusState(
                role: role,
                phase: atNearLimit ? .tooClose : .failed,
                displayPoint: request.displayPoint,
                devicePoint: request.devicePoint,
                hardwareLocked: false,
                minimumFocusDistanceMillimeters: minimumDistance >= 0 ? minimumDistance : nil
            )
            self.emit("preview_focus_failed", [
                "role": role.rawValue,
                "reason": atNearLimit ? "minimum_focus_limit" : "convergence_timeout",
                "minimum_focus_distance_mm": minimumDistance >= 0 ? String(minimumDistance) : "unknown",
                "latency_ms": String(Double(elapsed) / 1_000_000),
                "generation": String(self.previewCycleGeneration)
            ])
        }
    }

    private func applyPendingFocusRequestsForLiveRolesOnQueue() {
        let liveRoles = Set(configuredPreviewInputs.map(\.role))
        for role in liveRoles {
            guard let request = pendingFocusRequests[role] else { continue }
            try? updateFocusRequestOnQueue(
                role: role,
                displayPoint: request.displayPoint,
                locksWhenConverged: request.locksWhenConverged
            )
        }
    }

    private func lockFocusExposureOnQueue(_ device: AVCaptureDevice) throws {
        guard device.isFocusModeSupported(.locked),
              device.isExposureModeSupported(.locked) else {
            throw MultiPhotoCaptureError.captureFailed("AE/AF LOCK is not supported.")
        }
        try device.lockForConfiguration()
        device.focusMode = .locked
        device.exposureMode = .locked
        device.unlockForConfiguration()
    }

    private func unlockFocusExposureOnQueue(role: MultiCameraRole) throws {
        guard let configured = configuredPreviewInputs.first(where: { $0.role == role }) else {
            return
        }
        try configureContinuousPreviewFocus(on: configured.device)
    }

    private func deviceFocusPoint(
        fromDisplayPoint point: CGPoint,
        role: MultiCameraRole
    ) -> CGPoint {
        let resolution = orientationResolution(for: role)
        return MultiPhotoFocusPointMapper.devicePoint(
            fromDisplayPoint: point,
            videoRotationDegrees: resolution.previewRotationDegrees,
            isMirrored: resolution.mirror
        )
    }

    private func publishFocusState(
        role: MultiCameraRole,
        phase: MultiPhotoFocusPhase,
        displayPoint: CGPoint,
        devicePoint: CGPoint,
        hardwareLocked: Bool,
        minimumFocusDistanceMillimeters: Int? = nil
    ) {
        let state = MultiPhotoFocusState(
            role: role,
            phase: phase,
            displayPoint: displayPoint,
            devicePoint: devicePoint,
            isHardwareLocked: hardwareLocked,
            minimumFocusDistanceMillimeters: minimumFocusDistanceMillimeters,
            orientationResolution: orientationResolution(for: role)
        )
        let handler = eventLock.withLock { storedFocusStateHandler }
        handler?(state)
    }

    private func recordFocusLatencyOnQueue(role: MultiCameraRole, milliseconds: Double) {
        var samples = focusLatencySamplesMilliseconds[role] ?? []
        samples.append(milliseconds)
        if samples.count > 100 { samples.removeFirst(samples.count - 100) }
        focusLatencySamplesMilliseconds[role] = samples
        let sorted = samples.sorted()
        func percentile(_ value: Double) -> Double {
            let index = min(
                max(Int(ceil(Double(sorted.count) * value)) - 1, 0),
                sorted.count - 1
            )
            return sorted[index]
        }
        emit("preview_focus_converged", [
            "role": role.rawValue,
            "latency_ms": String(format: "%.2f", milliseconds),
            "p50_ms": String(format: "%.2f", percentile(0.50)),
            "p95_ms": String(format: "%.2f", percentile(0.95)),
            "max_ms": String(format: "%.2f", sorted.last ?? milliseconds),
            "sample_count": String(sorted.count),
            "generation": String(previewCycleGeneration)
        ])
    }

    private func reschedulePreviewCycleForFocusChangeOnQueue() {
        guard previewCyclePhases.count > 1 else { return }
        previewCycleTimer?.setEventHandler {}
        previewCycleTimer?.cancel()
        previewCycleTimer = nil
        previewNextPhaseDeadlineUptime = DispatchTime.now().uptimeNanoseconds + 50_000_000
        scheduleNextPreviewCycleOnQueue(generation: previewCycleGeneration)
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

    private func resumePreviewCyclingAfterManualRefresh() async {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.previewCyclePhases.count > 1 else {
                    continuation.resume()
                    return
                }
                self.previewNextPhaseDeadlineUptime = nil
                self.scheduleNextPreviewCycleOnQueue(
                    generation: self.previewCycleGeneration
                )
                continuation.resume()
            }
        }
    }

    private func resetPreviewInitializationTracking() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.previewInitializedRoles.removeAll(keepingCapacity: true)
                continuation.resume()
            }
        }
    }

    private func waitForPreviewInitialization(
        of roles: [MultiCameraRole],
        timeout: Duration
    ) async throws {
        let requiredRoles = Set(roles)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            let initialized = await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(
                        returning: requiredRoles.isSubset(of: self.previewInitializedRoles)
                    )
                }
            }
            if initialized { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        let missing = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(
                    returning: requiredRoles.subtracting(self.previewInitializedRoles)
                )
            }
        }
        throw MultiPhotoCaptureError.captureOutputNotReady(
            "startup_missing_frames:" + missing.map(\.rawValue).sorted().joined(separator: ",")
        )
    }

    private func startupRestorePhase() async -> MultiPhotoCapturePhase? {
        await withCheckedContinuation { continuation in
            queue.async {
                let current = MultiPhotoCapturePhase(
                    roles: self.configuredPreviewInputs.map(\.role),
                    deviceIDs: self.configuredPreviewInputs.map(\.deviceID)
                )
                continuation.resume(
                    returning: current.roles.isEmpty ? self.previewBasePhase : current
                )
            }
        }
    }

    private func previewRoleIsInitialized(_ role: MultiCameraRole) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.previewInitializedRoles.contains(role))
            }
        }
    }

    private func restoreStartupPreviewPhase(
        _ phase: MultiPhotoCapturePhase,
        operation: OperationToken,
        timeout: Duration
    ) async throws {
        try validate(operation)
        try await configurePreview(
            phase: phase,
            maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
            capturesPreviewFrames: true
        )
        try await startSession()
        _ = try await waitForAdvancingPreviewFrame(for: phase.roles[0], timeout: timeout)
        await alignPreviewCycleIndex(with: phase)
        await resumePreviewCyclingAfterManualRefresh()
    }

    private func alignPreviewCycleIndex(with phase: MultiPhotoCapturePhase) async {
        await withCheckedContinuation { continuation in
            queue.async {
                if let index = self.previewCyclePhases.firstIndex(where: {
                    $0.roles == phase.roles && $0.deviceIDs == phase.deviceIDs
                }) {
                    self.previewCycleIndex = index
                }
                continuation.resume()
            }
        }
    }

    private func invalidatePreviewCycleOnQueue(clearPhases: Bool) {
        previewCycleGeneration &+= 1
        previewCycleTimer?.setEventHandler {}
        previewCycleTimer?.cancel()
        previewCycleTimer = nil
        previewNextPhaseDeadlineUptime = nil
        previewTransitionContinuity.removeAll(keepingCapacity: true)
        if clearPhases {
            previewCyclePhases.removeAll(keepingCapacity: false)
            previewCycleIndex = 0
            previewBasePhase = nil
            frontRefreshPhase = nil
            previewPolicy = .balanced
            previewMasterPlan = nil
            previewFallbackPlan = nil
            previewCadence = MultiPhotoPreviewCadenceController(tier: .milliseconds500)
            previewLatencyEstimator = MultiPhotoPreviewLatencyEstimator()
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
                self.previewCadence = MultiPhotoPreviewCadenceController(tier: .milliseconds500)
                self.previewLatencyEstimator = MultiPhotoPreviewLatencyEstimator()
                self.previewNextPhaseDeadlineUptime = nil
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
              !previewResourceThrottled,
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
        let now = DispatchTime.now().uptimeNanoseconds
        if previewNextPhaseDeadlineUptime == nil || previewNextPhaseDeadlineUptime! <= now {
            previewNextPhaseDeadlineUptime = previewLatencyEstimator.nextPhaseDeadlineUptime(
                previousDeadlineUptime: previewNextPhaseDeadlineUptime,
                nowUptime: now,
                dwellMilliseconds: dwellMilliseconds
            )
        }
        guard let phaseDeadlineUptime = previewNextPhaseDeadlineUptime else { return }
        let requestedStartUptime = previewPolicy == .rollingOverlap
            ? previewLatencyEstimator.transitionStartUptime(
                phaseDeadlineUptime: phaseDeadlineUptime,
                dwellMilliseconds: dwellMilliseconds
            )
            : phaseDeadlineUptime
        let timerStartUptime = max(now + 1_000_000, requestedStartUptime)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: DispatchTime(uptimeNanoseconds: timerStartUptime),
            leeway: .milliseconds(min(120, max(20, dwellMilliseconds / 5)))
        )
        emit("preview_phase_scheduled", [
            "phase_deadline_uptime_ns": String(phaseDeadlineUptime),
            "transition_start_uptime_ns": String(timerStartUptime),
            "estimated_ewma_ms": String(format: "%.2f", previewLatencyEstimator.ewmaMilliseconds),
            "estimated_p95_ms": String(format: "%.2f", previewLatencyEstimator.p95Milliseconds),
            "applied_cadence_ms": String(dwellMilliseconds),
            "generation": String(generation)
        ])
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.previewCycleTimer?.setEventHandler {}
            self.previewCycleTimer?.cancel()
            self.previewCycleTimer = nil
            guard self.previewCycleGeneration == generation else { return }
            if self.captureOperationIsActive {
                self.previewNextPhaseDeadlineUptime = self.previewLatencyEstimator
                    .nextPhaseDeadlineUptime(
                        previousDeadlineUptime: phaseDeadlineUptime,
                        nowUptime: DispatchTime.now().uptimeNanoseconds,
                        dwellMilliseconds: dwellMilliseconds
                    )
                self.scheduleNextPreviewCycleOnQueue(generation: generation)
                return
            }
            if self.previewPolicy == .rearPinned {
                if self.frontRefreshPhase != nil {
                    self.refreshFrontPreviewOnQueue(generation: generation)
                } else {
                    self.beginRollingPreviewTransitionOnQueue(
                        generation: generation,
                        phaseDeadlineUptime: phaseDeadlineUptime,
                        enforceRollingWindowContract: false
                    )
                }
            } else if self.previewPolicy == .rollingOverlap
                && self.previewCadence.tier == .rearPinnedFrontRefresh {
                self.refreshFrontPreviewOnQueue(generation: generation)
            } else if self.previewPolicy == .rollingOverlap {
                self.beginRollingPreviewTransitionOnQueue(
                    generation: generation,
                    phaseDeadlineUptime: phaseDeadlineUptime
                )
            } else {
                self.advancePreviewCycleOnQueue(generation: generation)
            }
        }
        previewCycleTimer = timer
        timer.resume()
    }

    private func beginRollingPreviewTransitionOnQueue(
        generation: UInt64,
        phaseDeadlineUptime: UInt64,
        enforceRollingWindowContract: Bool = true
    ) {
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
        let nextIndex: Int? = {
            let start = matchingIndex ?? -1
            for offset in 1...previewCyclePhases.count {
                let candidate = (start + offset + previewCyclePhases.count)
                    % previewCyclePhases.count
                if candidate == matchingIndex { continue }
                if let requestedLockedRole,
                   !previewCyclePhases[candidate].roles.contains(requestedLockedRole) {
                    continue
                }
                return candidate
            }
            return nil
        }()
        guard let nextIndex else {
            previewNextPhaseDeadlineUptime = previewLatencyEstimator.nextPhaseDeadlineUptime(
                previousDeadlineUptime: phaseDeadlineUptime,
                nowUptime: DispatchTime.now().uptimeNanoseconds,
                dwellMilliseconds: previewCadence.tier.dwellMilliseconds
            )
            emit("preview_phase_pinned", [
                "locked_role": requestedLockedRole?.rawValue ?? "none",
                "roles": currentPhase.roles.map(\.rawValue).joined(separator: ","),
                "generation": String(generation)
            ])
            scheduleNextPreviewCycleOnQueue(generation: generation)
            return
        }
        let nextPhase = previewCyclePhases[nextIndex]
        let preservedRoles = nextPhase.roles.filter { role in
            guard let currentIndex = currentPhase.roles.firstIndex(of: role),
                  let nextRoleIndex = nextPhase.roles.firstIndex(of: role) else { return false }
            return currentPhase.deviceIDs[currentIndex] == nextPhase.deviceIDs[nextRoleIndex]
        }
        let exitingRoles = currentPhase.roles.filter { !preservedRoles.contains($0) }
        let enteringRoles = nextPhase.roles.filter { !preservedRoles.contains($0) }
        if matchingIndex != nil,
           enforceRollingWindowContract,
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
        guard !enteringRoles.isEmpty else {
            emit("preview_phase_failed", [
                "error": "rolling_transition_has_no_entering_role",
                "generation": String(generation)
            ])
            invalidatePreviewCycleOnQueue(clearPhases: false)
            return
        }

        previewCycleTransitionActive = true
        let baselines = Dictionary(uniqueKeysWithValues: enteringRoles.map {
            ($0, previewFrameTimestamps[$0])
        })
        let cachedFrameTimestamp = exitingRoles.compactMap { previewFrameTimestamps[$0] }
            .max(by: { $0.nanoseconds < $1.nanoseconds })
        let startedAt = DispatchTime.now().uptimeNanoseconds
        if let plan = previewMasterPlan {
            publishPreviewPlan(plan.runtimePlan(
                activeRoles: preservedRoles,
                refreshingRoles: enteringRoles,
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
            "phase_deadline_uptime_ns": String(phaseDeadlineUptime),
            "locked_role": requestedLockedRole?.rawValue ?? "none",
            "actual_live_count": String(preservedRoles.count),
            "generation": String(generation)
        ])
        previewTransitionContinuity = Dictionary(uniqueKeysWithValues: preservedRoles.compactMap {
            role -> (MultiCameraRole, MultiPhotoPTSContinuityTracker)? in
            guard let baseline = previewFrameTimestamps[role],
                  let frameDuration = appliedPreviewFrameDurationNanosecondsOnQueue(for: role) else {
                return nil
            }
            return (
                role,
                MultiPhotoPTSContinuityTracker(
                    baselinePresentationTimestampNanoseconds: baseline.nanoseconds,
                    appliedFrameDurationNanoseconds: frameDuration
                )
            )
        })
        let safeFallbackPhase: MultiPhotoCapturePhase? = if let requestedLockedRole {
            previewCyclePhases.first { $0.roles.contains(requestedLockedRole) }
        } else {
            previewBasePhase
        }
        Task { [weak self] in
            guard let self else { return }
            await self.performRollingPreviewTransition(
                generation: generation,
                previousPhase: currentPhase,
                nextPhase: nextPhase,
                nextIndex: nextIndex,
                enteringRoles: enteringRoles,
                baselines: baselines,
                cachedFrameTimestamp: cachedFrameTimestamp,
                startedAt: startedAt,
                phaseDeadlineUptime: phaseDeadlineUptime,
                safeFallbackPhase: safeFallbackPhase
            )
        }
    }

    private func performRollingPreviewTransition(
        generation: UInt64,
        previousPhase: MultiPhotoCapturePhase,
        nextPhase: MultiPhotoCapturePhase,
        nextIndex: Int,
        enteringRoles: [MultiCameraRole],
        baselines: [MultiCameraRole: CaptureClock?],
        cachedFrameTimestamp: CaptureClock?,
        startedAt: UInt64,
        phaseDeadlineUptime: UInt64,
        safeFallbackPhase: MultiPhotoCapturePhase?
    ) async {
        do {
            let result = try await transitionPreview(
                to: nextPhase,
                maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                expectedPreviewGeneration: generation
            )
            try await startSession()
            let sessionStartedAt = DispatchTime.now().uptimeNanoseconds
            let framesByRole = try await waitForAdvancingPreviewFrames(
                for: enteringRoles,
                after: baselines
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
                    let commitStartToFirstPTS = Double(finishedAt - result.commitStartedUptime)
                        / 1_000_000
                    let commitToFirstPTS = Double(finishedAt - result.commitCompletedUptime)
                        / 1_000_000
                    self.previewLatencyEstimator.record(milliseconds: commitToFirstPTS)
                    let continuity = result.preservedRoles.compactMap { role in
                        self.previewTransitionContinuity[role].map { (role, $0) }
                    }
                    let continuityIsComplete = continuity.count == result.preservedRoles.count
                        && continuity.allSatisfy { $0.1.advancingFrameCount > 0 }
                    let continuityWithinTwoFrames = continuityIsComplete
                        && continuity.allSatisfy { $0.1.isWithinTwoFrameLimit }
                    let continuityGapFrames = continuity.map { role, tracker in
                        String(format: "%@=%.3f", role.rawValue, tracker.maximumGapFrames)
                    }.joined(separator: ",")
                    let continuityGapNanoseconds = continuity.map { role, tracker in
                        "\(role.rawValue)=\(tracker.maximumGapNanoseconds)"
                    }.joined(separator: ",")
                    let continuityFrameDurations = continuity.map { role, tracker in
                        "\(role.rawValue)=\(tracker.appliedFrameDurationNanoseconds)"
                    }.joined(separator: ",")
                    let continuitySampleCounts = continuity.map { role, tracker in
                        "\(role.rawValue)=\(tracker.advancingFrameCount)"
                    }.joined(separator: ",")
                    self.previewTransitionContinuity.removeAll(keepingCapacity: true)
                    let thermalState = ProcessInfo.processInfo.thermalState
                    let stable = result.hardwareCost <= 0.9
                        && result.systemPressureCost <= 0.9
                        && thermalState != .serious
                        && thermalState != .critical
                        && commitToFirstPTS <= Double(appliedCadence.dwellMilliseconds * 2)
                        && continuityWithinTwoFrames
                    let nextCadence = stable
                        ? self.previewCadence.recordStableTransition()
                        : self.previewCadence.recordFailure()
                    if let plan = self.previewMasterPlan {
                        self.publishPreviewPlan(plan.runtimePlan(
                            activeRoles: nextPhase.roles,
                            reason: "rolling_live"
                        ))
                    }
                    let firstFrameTimestamp = framesByRole.values.min {
                        $0.nanoseconds < $1.nanoseconds
                    }
                    let cacheAgeMilliseconds = cachedFrameTimestamp.flatMap { cached in
                        firstFrameTimestamp.map {
                            max(0, $0.nanoseconds - cached.nanoseconds) / 1_000_000
                        }
                    }
                    let queueWaitMilliseconds = Double(
                        result.configurationStartedUptime - startedAt
                    ) / 1_000_000
                    let preCommitMilliseconds = Double(
                        result.commitStartedUptime - result.configurationStartedUptime
                    ) / 1_000_000
                    let commitMilliseconds = Double(
                        result.commitCompletedUptime - result.commitStartedUptime
                    ) / 1_000_000
                    let sessionStartMilliseconds = Double(
                        sessionStartedAt - result.commitCompletedUptime
                    ) / 1_000_000
                    let firstPTSAfterSessionMilliseconds = Double(
                        finishedAt - sessionStartedAt
                    ) / 1_000_000
                    let firstPTSByRole = enteringRoles.compactMap { role in
                        framesByRole[role].map { "\(role.rawValue)=\($0.nanoseconds)" }
                    }.joined(separator: ",")
                    let deadlineOffsetMilliseconds = Double(
                        Int64(finishedAt) - Int64(phaseDeadlineUptime)
                    ) / 1_000_000
                    self.emit("preview_phase_advanced", [
                        "phase": String(nextIndex),
                        "roles": nextPhase.roles.map(\.rawValue).joined(separator: ","),
                        "preserved_roles": result.preservedRoles.map(\.rawValue).joined(separator: ","),
                        "exiting_roles": result.exitingRoles.map(\.rawValue).joined(separator: ","),
                        "entering_roles": result.enteringRoles.map(\.rawValue).joined(separator: ","),
                        "preserved_connection_count": String(result.preservedConnectionCount),
                        "preserved_pts_gap_frames": continuityGapFrames,
                        "preserved_pts_max_gap_ns": continuityGapNanoseconds,
                        "preserved_pts_frame_duration_ns": continuityFrameDurations,
                        "preserved_pts_sample_count": continuitySampleCounts,
                        "preserved_pts_within_two_frames": continuityIsComplete
                            ? String(continuityWithinTwoFrames)
                            : "unknown",
                        "first_pts_ns": String(firstFrameTimestamp?.nanoseconds ?? 0),
                        "first_pts_ns_by_role": firstPTSByRole,
                        "queue_wait_ms": String(format: "%.2f", queueWaitMilliseconds),
                        "pre_commit_ms": String(format: "%.2f", preCommitMilliseconds),
                        "commit_ms": String(format: "%.2f", commitMilliseconds),
                        "session_start_ms": String(format: "%.2f", sessionStartMilliseconds),
                        "first_pts_after_session_ms": String(
                            format: "%.2f",
                            firstPTSAfterSessionMilliseconds
                        ),
                        "commit_start_to_first_pts_ms": String(
                            format: "%.2f",
                            commitStartToFirstPTS
                        ),
                        "commit_to_first_pts_ms": String(format: "%.2f", commitToFirstPTS),
                        "post_commit_to_first_pts_ms": String(format: "%.2f", commitToFirstPTS),
                        "commit_to_first_pts_ewma_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.ewmaMilliseconds
                        ),
                        "commit_to_first_pts_p50_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.p50Milliseconds
                        ),
                        "commit_to_first_pts_p95_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.p95Milliseconds
                        ),
                        "commit_to_first_pts_max_ms": String(
                            format: "%.2f",
                            self.previewLatencyEstimator.maximumMilliseconds
                        ),
                        "phase_deadline_uptime_ns": String(phaseDeadlineUptime),
                        "phase_deadline_offset_ms": String(format: "%.2f", deadlineOffsetMilliseconds),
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
                    self.previewNextPhaseDeadlineUptime = self.previewLatencyEstimator
                        .nextPhaseDeadlineUptime(
                            previousDeadlineUptime: phaseDeadlineUptime,
                            nowUptime: finishedAt,
                            dwellMilliseconds: nextCadence.dwellMilliseconds
                        )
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
                    self.previewTransitionContinuity.removeAll(keepingCapacity: true)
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
                            activeRoles = safeFallbackPhase.roles
                            if self.requestedLockedRole == nil {
                                self.previewCadence = MultiPhotoPreviewCadenceController(
                                    tier: .rearPinnedFrontRefresh
                                )
                                plan = self.previewFallbackPlan ?? self.previewMasterPlan
                                nextCadence = .rearPinnedFrontRefresh
                            } else {
                                self.previewCadence = MultiPhotoPreviewCadenceController(
                                    tier: .milliseconds1000
                                )
                                plan = self.previewMasterPlan
                                nextCadence = .milliseconds1000
                            }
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

    private func waitForAdvancingPreviewFrames(
        for roles: [MultiCameraRole],
        after baselines: [MultiCameraRole: CaptureClock?]
    ) async throws -> [MultiCameraRole: CaptureClock] {
        try await withThrowingTaskGroup(of: (MultiCameraRole, CaptureClock).self) { group in
            for role in roles {
                group.addTask {
                    let frame = try await self.waitForAdvancingPreviewFrame(
                        for: role,
                        after: baselines[role] ?? nil
                    )
                    return (role, frame)
                }
            }
            var frames: [MultiCameraRole: CaptureClock] = [:]
            for try await (role, frame) in group {
                frames[role] = frame
            }
            return frames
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
                    if rollbackResult == "restored" {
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
                            "error": failureDescription,
                            "rollback": rollbackResult,
                            "next_cadence": self.previewCadence.tier.rawValue,
                            "generation": String(generation)
                        ])
                        self.scheduleNextPreviewCycleOnQueue(generation: generation)
                    } else {
                        self.emit("preview_front_refresh_failed", [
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
        let operation = try captureOperation.beginOperation()
        defer { captureOperation.finishOperation(operation) }
        let phases = await previewRefreshPhases()
        guard phases.policy == .rearPinned,
              let basePhase = phases.base,
              let refreshPhase = phases.front else {
            throw MultiPhotoCaptureError.noSupportedPlan
        }
        await pausePreviewCycling(clearPhases: false)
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
            await resumePreviewCyclingAfterManualRefresh()
        } catch {
            if captureOperation.isOperationValid(operation) {
                try? await configurePreview(
                    phase: basePhase,
                    maximumPhotoPixelCount: previewMaximumPhotoPixelCount,
                    capturesPreviewFrames: true
                )
                try? await startSession()
                await resumePreviewCyclingAfterManualRefresh()
            }
            emit("preview_front_refresh_failed", [
                "error": error.localizedDescription,
                "rollback": captureOperation.isOperationValid(operation) ? "attempted" : "superseded"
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
        captureOperation.captureOperationIsActive
    }

    private func avoidingKnownHardwareBudgetRejections(
        in plan: MultiPhotoCapturePlan,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?,
        operationID: UUID
    ) async -> MultiPhotoCapturePlan {
        await withCheckedContinuation { continuation in
            queue.async {
                var phases: [MultiPhotoCapturePhase] = []
                var hits: [(MultiPhotoCapturePhase, Float, MultiPhotoHardwareBudgetKey)] = []
                var pendingPhases = plan.phases
                while !pendingPhases.isEmpty {
                    let phase = pendingPhases.removeFirst()
                    guard phase.roles.count > 1,
                          let key = try? self.hardwareBudgetKey(
                            for: phase,
                            requestedPhotoDimensions: requestedPhotoDimensions,
                            maximumPhotoPixelCount: maximumPhotoPixelCount
                          ) else {
                        phases.append(phase)
                        continue
                    }
                    guard let rejectedCost = self.hardwareBudgetRejections[key] else {
                        self.emit("capture_hardware_budget_cache_miss", [
                            "operation_id": operationID.uuidString,
                            "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                            "device_ids": phase.deviceIDs.joined(separator: ","),
                            "configuration_key": Self.hardwareBudgetKeyDescription(key),
                            "reason": "no_prior_hardware_budget_overage_for_exact_configuration",
                            "actual_plan": self.capturePlanDescription(plan)
                        ])
                        phases.append(phase)
                        continue
                    }
                    hits.append((phase, rejectedCost, key))
                    let smaller = MultiPhotoHardwareBudgetPolicy.reducedConcurrencyPhases(for: phase)
                        ?? MultiPhotoHardwareBudgetPolicy.sequentialPhases(for: phase)
                        ?? [phase]
                    pendingPhases.insert(contentsOf: smaller, at: 0)
                }
                guard !hits.isEmpty else {
                    continuation.resume(returning: plan)
                    return
                }
                for (phase, cost, key) in hits {
                    self.emit("capture_hardware_budget_cache_hit", [
                        "operation_id": operationID.uuidString,
                        "rejected_roles": phase.roles.map(\.rawValue).joined(separator: ","),
                        "device_ids": phase.deviceIDs.joined(separator: ","),
                        "requested_dimensions": Self.dimensionDescription(requestedPhotoDimensions),
                        "maximum_pixel_count": maximumPhotoPixelCount.map { String($0) } ?? "none",
                        "configuration_key": Self.hardwareBudgetKeyDescription(key),
                        "prior_hardware_cost": String(cost),
                        "reason": "same_capture_configuration_previously_exceeded_hardware_budget",
                        "actual_plan": self.capturePlanDescription(MultiPhotoCapturePlan(
                            kind: .sequential, phases: phases, isExactSimultaneous: false))
                    ])
                }
                let allSingleRolePhases = phases.allSatisfy { $0.roles.count == 1 }
                continuation.resume(returning: MultiPhotoCapturePlan(
                    kind: .sequential,
                    phases: phases,
                    isExactSimultaneous: false,
                    reason: "cached_hardware_budget_smaller_concurrent_groups",
                    strategy: allSingleRolePhases ? .sequential : self.strategy(for: phases)
                ))
            }
        }
    }

    private func hardwareBudgetKey(
        for phase: MultiPhotoCapturePhase,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?
    ) throws -> MultiPhotoHardwareBudgetKey {
        let inputs = try captureInputConfigurations(
            for: phase,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount
        )
        return hardwareBudgetKey(
            for: phase,
            inputs: inputs,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount
        )
    }

    private func captureInputConfigurations(
        for phase: MultiPhotoCapturePhase,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?
    ) throws -> [CaptureInputConfiguration] {
        guard phase.roles.count == phase.deviceIDs.count else {
            throw MultiPhotoCaptureError.noSupportedPlan
        }
        var inputs: [CaptureInputConfiguration] = []
        for (role, deviceID) in zip(phase.roles, phase.deviceIDs) {
            guard let device = device(withID: deviceID) else {
                throw MultiPhotoCaptureError.deviceNotFound(deviceID)
            }
            guard self.role(for: device) == role else {
                throw MultiPhotoCaptureError.roleDeviceMismatch(role: role.rawValue, deviceID: deviceID)
            }
            let requestedOverride = requestedPhotoDimensionsByRole[role]
            let effectiveRequested = requestedOverride ?? requestedPhotoDimensions
            let maximumOverride = maximumPhotoPixelCountsByRole[role]
            let effectiveMaximum = maximumOverride ?? maximumPhotoPixelCount
            let sustainableFormat = try preferredSustainableFormat(
                for: device,
                preferLowestCost: false,
                requested: effectiveRequested,
                fewLenses: phase.roles.count <= 2
            )
            let selectedPhotoDimensions = Self.selectPhotoDimensions(
                sustainableFormat.supportedMaxPhotoDimensions,
                requested: effectiveRequested,
                preferLowestCost: false,
                maximumPixelCount: effectiveMaximum
            )
            inputs.append(CaptureInputConfiguration(
                role: role,
                deviceID: deviceID,
                device: device,
                sustainableFormat: sustainableFormat,
                requestedDimensionsOverride: requestedOverride,
                effectiveRequestedDimensions: effectiveRequested,
                maximumPixelCountOverride: maximumOverride,
                effectiveMaximumPixelCount: effectiveMaximum,
                selectedPhotoDimensions: selectedPhotoDimensions
            ))
        }
        return inputs
    }

    private func hardwareBudgetKey(
        for phase: MultiPhotoCapturePhase,
        inputs: [CaptureInputConfiguration],
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?
    ) -> MultiPhotoHardwareBudgetKey {
        let roleConfigurations = inputs.map { input in
            let format = input.sustainableFormat
            let supportedPhotoDimensions = format.supportedMaxPhotoDimensions
                .filter { $0.width > 0 && $0.height > 0 }
                .map { MultiPhotoDimensions(width: Int($0.width), height: Int($0.height)) }
                .sorted {
                    if $0.width != $1.width { return $0.width < $1.width }
                    return $0.height < $1.height
                }
            let selectedPhotoDimensions = input.selectedPhotoDimensions.map {
                MultiPhotoDimensions(width: Int($0.width), height: Int($0.height))
            }
            let videoDimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return MultiPhotoHardwareBudgetRoleConfiguration(
                role: input.role,
                deviceID: input.deviceID,
                requestedDimensionsOverride: input.requestedDimensionsOverride,
                effectiveRequestedDimensions: input.effectiveRequestedDimensions,
                maximumPixelCountOverride: input.maximumPixelCountOverride,
                effectiveMaximumPixelCount: input.effectiveMaximumPixelCount,
                selectedVideoWidth: Int(videoDimensions.width),
                selectedVideoHeight: Int(videoDimensions.height),
                selectedVideoMediaSubtype: CMFormatDescriptionGetMediaSubType(format.formatDescription),
                selectedVideoFormatIndex: input.device.formats.firstIndex(where: { $0 === format }) ?? -1,
                supportedFrameRateRanges: format.videoSupportedFrameRateRanges.map {
                    MultiPhotoFrameRateRange(
                        minimumFPS: $0.minFrameRate,
                        maximumFPS: $0.maxFrameRate
                    )
                }.sorted {
                    if $0.minimumFPS != $1.minimumFPS { return $0.minimumFPS < $1.minimumFPS }
                    return $0.maximumFPS < $1.maximumFPS
                },
                configuredFrameRate: 15,
                captureRotationDegrees: Double(captureRotationAngle(for: input.role)),
                supportedPhotoDimensions: supportedPhotoDimensions,
                selectedPhotoDimensions: selectedPhotoDimensions
            )
        }
        return MultiPhotoHardwareBudgetKey(
            roles: phase.roles,
            deviceIDs: phase.deviceIDs,
            requestedPhotoDimensions: requestedPhotoDimensions,
            maximumPhotoPixelCount: maximumPhotoPixelCount,
            roleConfigurations: roleConfigurations
        )
    }

    private static func dimensionDescription(_ dimensions: MultiPhotoDimensions?) -> String {
        guard let dimensions else { return "none" }
        return "\(dimensions.width)x\(dimensions.height)"
    }

    private static func hardwareBudgetKeyDescription(_ key: MultiPhotoHardwareBudgetKey) -> String {
        let roles = key.roleConfigurations.map { configuration in
            "\(configuration.role.rawValue)=\(configuration.deviceID){" +
            "roleRequest=\(dimensionDescription(configuration.requestedDimensionsOverride))," +
            "request=\(dimensionDescription(configuration.effectiveRequestedDimensions))," +
                "roleMaxPixels=\(configuration.maximumPixelCountOverride.map { String($0) } ?? "none")," +
                "maxPixels=\(configuration.effectiveMaximumPixelCount.map { String($0) } ?? "none")," +
            "video=\(configuration.selectedVideoWidth)x\(configuration.selectedVideoHeight)#\(configuration.selectedVideoFormatIndex)," +
            "subtype=\(configuration.selectedVideoMediaSubtype)," +
            "frameRates=\(configuration.supportedFrameRateRanges.map { "\($0.minimumFPS)-\($0.maximumFPS)" }.joined(separator: "+"))@\(configuration.configuredFrameRate)," +
            "supportedPhoto=\(configuration.supportedPhotoDimensions.map { dimensionDescription($0) }.joined(separator: "+"))," +
            "photo=\(dimensionDescription(configuration.selectedPhotoDimensions))," +
            "rotation=\(configuration.captureRotationDegrees)}"
        }.joined(separator: "|")
        return "globalRequest=\(dimensionDescription(key.requestedPhotoDimensions));" +
            "globalMaxPixels=\(key.maximumPhotoPixelCount.map { String($0) } ?? "none");" + roles
    }

    private func capturePlanDescription(_ plan: MultiPhotoCapturePlan) -> String {
        plan.phases.map { phase in
            zip(phase.roles, phase.deviceIDs).map { role, deviceID in
                "\(role.rawValue)=\(deviceID)"
            }.joined(separator: "+")
        }.joined(separator: "|")
    }

    private func rememberHardwareBudgetRejection(
        _ key: MultiPhotoHardwareBudgetKey,
        cost: Float
    ) {
        hardwareBudgetRejections.remember(key, cost: cost)
    }

    private func configure(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?,
        requestedPhotoDimensions: MultiPhotoDimensions?,
        operationID: UUID,
        phaseIndex: Int
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var configurationOpen = false
                do {
                    guard AVCaptureMultiCamSession.isMultiCamSupported else {
                        throw MultiPhotoCaptureError.multiCamUnavailable
                    }
                    let inputConfigurations = try self.captureInputConfigurations(
                        for: phase,
                        requestedPhotoDimensions: requestedPhotoDimensions,
                        maximumPhotoPixelCount: maximumPhotoPixelCount
                    )
                    let budgetKey = self.hardwareBudgetKey(
                        for: phase,
                        inputs: inputConfigurations,
                        requestedPhotoDimensions: requestedPhotoDimensions,
                        maximumPhotoPixelCount: maximumPhotoPixelCount
                    )
                    if phase.roles.count > 1,
                       let previousCost = self.hardwareBudgetRejections[budgetKey] {
                        self.emit("capture_hardware_budget_cache_hit", [
                            "operation_id": operationID.uuidString,
                            "phase": String(phaseIndex),
                            "rejected_roles": phase.roles.map(\.rawValue).joined(separator: ","),
                            "device_ids": phase.deviceIDs.joined(separator: ","),
                            "configuration_key": Self.hardwareBudgetKeyDescription(budgetKey),
                            "prior_hardware_cost": String(previousCost),
                            "reason": "same_capture_configuration_previously_exceeded_hardware_budget",
                            "actual_plan": "sequential_fallback_before_configuration"
                        ])
                        throw MultiPhotoCaptureError.hardwareBudgetExceeded(previousCost)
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

                    for inputConfiguration in inputConfigurations {
                        let role = inputConfiguration.role
                        let deviceID = inputConfiguration.deviceID
                        let device = inputConfiguration.device
                        try self.applySustainableFormat(
                            inputConfiguration.sustainableFormat,
                            on: device
                        )
                        // MERGESYNC1113: which sensor format each lens shoots from. iPhone 11 Pro, 11/13: the wide's
                        // shutter comes about 0.7 s after its request even when it is the only lens; the
                        // ultra-wide's does not. The format is the first suspect.
                        self.emit("capture_format_applied", Self.formatDiagnostics(
                            device.activeFormat, role: role, candidates: self.sustainableFormats(for: device)
                        ))
                        // MP4FOC1009: retain the selected AF point and restore
                        // continuous AF after a format change. An explicit
                        // user AE/AF lock must survive this graph transition.
                        if self.requestedLockedRole != role {
                            try self.configureContinuousPreviewFocus(on: device)
                        }
                        let input = try AVCaptureDeviceInput(device: device)
                        guard self.session.canAddInput(input) else {
                            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
                        }
                        self.session.addInputWithNoConnections(input)
                        // MPFAST1005: this is a still-only stream, not a video
                        // recording FPS. Match the existing MultiPhoto preview
                        // reservation while retaining native still dimensions
                        // and balanced quality. Adding the input clears the cap.
                        // MERGESYNC1113: one or two lenses feed the capture graph at 30 fps, three keep 15. The photos
                        // are taken from frames already in hand; at 15 fps the ultra-wide's was about 0.25 s old and
                        // the wide's 0.01-0.12 s, at 30 fps 0.14 s and 0.06-0.09 s, so the two shutters are 0.06-0.08 s
                        // apart instead of 0.12-0.25 s (iPhone 11 Pro, 11/13). The two-lens graph costs 0.69 instead
                        // of 0.45; three lenses at 30 fps were not tried and could pass the budget.
                        // Probe: `-camera.multiPhoto.captureInputFPS 15|30` forces either.
                        let forcedInputFPS = UserDefaults.standard.integer(forKey: "camera.multiPhoto.captureInputFPS")
                        let inputFPS: Int32 = forcedInputFPS == 15 || forcedInputFPS == 30
                            ? Int32(forcedInputFPS) : (phase.roles.count <= 2 ? 30 : 15)
                        input.videoMinFrameDurationOverride = CMTime(value: 1, timescale: inputFPS)

                        let output = AVCapturePhotoOutput()
                        guard self.session.canAddOutput(output) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
                        }
                        self.session.addOutputWithNoConnections(output)
                        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
                            throw MultiPhotoCaptureError.cannotAddInput(deviceID)
                        }
                        let connection = AVCaptureConnection(inputPorts: [port], output: output)
                        let orientation = self.sensorOrientationRegistry.snapshot(
                            device: device,
                            role: role,
                            orientationEpoch: self.orientationEpoch,
                            supportsMirroring: role == .front,
                            mirrorsByDefault: role == .front
                        )
                        self.sensorOrientationSnapshots[role] = orientation
                        self.applyVideoRotation(
                            to: connection,
                            angle: self.captureRotationAngle(for: role)
                        )
                        guard self.session.canAddConnection(connection) else {
                            throw MultiPhotoCaptureError.cannotAddOutput(deviceID)
                        }
                        self.session.addConnection(connection)
                        self.configureFastPhotoCapture(on: output)
                        if let dimensions = inputConfiguration.selectedPhotoDimensions {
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
                        self.preparePhotoSettings(for: configuredOutput, preallocatesPhotoResources: phase.roles.count == 1)
                    }
                    self.session.commitConfiguration()
                    configurationOpen = false
                    let hardwareCost = self.session.hardwareCost
                    self.emit("capture_graph_configured", [
                        "operation_id": operationID.uuidString,
                        "phase": String(phaseIndex),
                        "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                        "hardware_cost": String(hardwareCost),
                        "input_max_fps": "15",
                        "photo_quality": "balanced"
                    ])
                    guard hardwareCost <= 1 else {
                        let error = MultiPhotoCaptureError.hardwareBudgetExceeded(hardwareCost)
                        if MultiPhotoHardwareBudgetPolicy.shouldRemember(cost: hardwareCost, phase: phase) {
                            self.rememberHardwareBudgetRejection(budgetKey, cost: hardwareCost)
                            self.emit("capture_hardware_budget_rejection_cached", [
                                "operation_id": operationID.uuidString,
                                "phase": String(phaseIndex),
                                "roles": phase.roles.map(\.rawValue).joined(separator: ","),
                                "device_ids": phase.deviceIDs.joined(separator: ","),
                                "requested_dimensions": Self.dimensionDescription(requestedPhotoDimensions),
                                "maximum_pixel_count": maximumPhotoPixelCount.map { String($0) } ?? "none",
                                "configuration_key": Self.hardwareBudgetKeyDescription(budgetKey),
                                "hardware_cost": String(hardwareCost),
                                "reason": "committed_capture_graph_hardware_cost_exceeded_one",
                                "actual_plan": "rejected_before_start_running"
                            ])
                        }
                        throw error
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
                self.emit("capture_session_start_result", [
                    "is_running": String(self.session.isRunning),
                    "is_interrupted": String(self.session.isInterrupted),
                    "input_count": String(self.session.inputs.count),
                    "output_count": String(self.session.outputs.count),
                    "hardware_cost": String(self.session.hardwareCost),
                    "system_pressure_cost": self.sessionSystemPressureCostDescription,
                    "multi_cam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported)
                ])
                continuation.resume()
            }
        }
    }

    private func observeSessionNotifications() {
        let center = NotificationCenter.default
        sessionNotificationObservers = [
            center.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification,
                object: session,
                queue: nil
            ) { [weak self] notification in
                let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
                let fields = [
                    "domain": error?.domain ?? "unknown",
                    "code": error.map { String($0.code) } ?? "unknown",
                    "description": error?.localizedDescription ?? "unknown"
                ]
                // REVTOP1027 (C8): these notifications can arrive on main while `queue` is
                // inside startRunning(); read the session state on `queue`, not here.
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.emit("capture_session_runtime_error", fields.merging([
                        "is_running": String(self.session.isRunning),
                        "is_interrupted": String(self.session.isInterrupted),
                        "hardware_cost": String(self.session.hardwareCost),
                        "system_pressure_cost": self.sessionSystemPressureCostDescription
                    ]) { $1 })
                }
            },
            center.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification,
                object: session,
                queue: nil
            ) { [weak self] notification in
                let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?
                    .stringValue ?? "unknown"
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.emit("capture_session_interrupted", [
                        "reason": reason,
                        "is_running": String(self.session.isRunning),
                        "hardware_cost": String(self.session.hardwareCost),
                        "system_pressure_cost": self.sessionSystemPressureCostDescription
                    ])
                }
            },
            center.addObserver(
                forName: AVCaptureSession.interruptionEndedNotification,
                object: session,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.emit("capture_session_interruption_ended", [
                        "is_running": String(self.session.isRunning)
                    ])
                }
            }
        ]
    }

    private var sessionSystemPressureCostDescription: String {
        #if os(visionOS)
        return "unavailable"
        #else
        return String(session.systemPressureCost)
        #endif
    }

    private func preparedCaptureGraphMatches(
        phase: MultiPhotoCapturePhase,
        maximumPhotoPixelCount: Int?
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let matches = MultiPhotoCaptureGraphReadiness.preparedGraphMatches(
                    session: self.session,
                    outputs: self.configuredOutputs,
                    phase: phase,
                    hasActiveDelegates: !self.activeDelegates.isEmpty,
                    requestedDimensions: {
                        self.requestedPhotoDimensionsByRole[$0] ?? self.previewRequestedPhotoDimensions
                    },
                    expectedDimensions: {
                        self.preferredPhotoDimensions(
                            for: $0.device,
                            role: $0.role,
                            preferLowestCost: false,
                            requested: self.previewRequestedPhotoDimensions,
                            maximumPixelCount: maximumPhotoPixelCount
                        )
                    },
                    photoAspectMatches: Self.photoAspectMatches
                )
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
        // APICAM1105 (user): it can lower quality during rapid captures, so Multi Photo keeps it off.
        if output.isFastCapturePrioritizationSupported {
            output.isFastCapturePrioritizationEnabled = false
        }
    }

    private func preparePhotoSettings(for configured: ConfiguredPhotoOutput, preallocatesPhotoResources: Bool = true) {
        let output = configured.output
        let settings = AVCapturePhotoSettings()
        settings.maxPhotoDimensions = configured.output.maxPhotoDimensions
        settings.photoQualityPrioritization = configured.output.maxPhotoQualityPrioritization
        let shutterSound = PhotoShutterSoundConfiguration.apply(
            to: settings,
            output: configured.output
        )
        let role = configured.role.rawValue
        let dimensions = configured.output.maxPhotoDimensions
        emit("photo_dimensions_applied", [
            "role": role, "width": String(dimensions.width), "height": String(dimensions.height)
        ])
        // MPFAST1005: simultaneous outputs share the native preparation
        // budget. Per-output reservation can starve the other sensors; let the
        // grouped requests schedule those resources together instead.
        guard preallocatesPhotoResources else {
            emit("photo_preparation_scheduled_with_group", ["role": role])
            return
        }
        output.setPreparedPhotoSettingsArray([settings]) { [weak self] prepared, error in
            guard let self else { return }
            let failure = error?.localizedDescription
            self.queue.async {
                // Ignore preparation callbacks from an already retired graph.
                guard self.configuredOutputs.contains(where: { $0.output === output }) else { return }
                self.emit("photo_settings_prepared", [
                    "role": role,
                    "width": String(dimensions.width),
                    "height": String(dimensions.height),
                    "prepared": String(prepared),
                    "error": failure ?? ""
                ].merging(shutterSound.diagnosticFields) { _, value in value })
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
        MultiPhotoCaptureGraphReadiness.check(
            session: session,
            outputs: configuredOutputs,
            phase: phase,
            hasActiveDelegates: !activeDelegates.isEmpty,
            deviceRole: { self.role(for: $0) }
        )
    }

    private func capturePhase(
        phase: MultiPhotoCapturePhase,
        preferredCaptureRole: MultiCameraRole?,
        fallbackTimestamp: CaptureClock,
        operation: OperationToken,
        maximumAdditionalBytes: Int
    ) async throws -> MultiPhotoPhaseOutcome<CapturedPhoto> {
        let submissionGate = MultiPhotoCaptureSubmissionGate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard self.captureOperation.isOperationValid(operation) else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    guard phase.roles.count == phase.deviceIDs.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed("The photo roles and device configuration do not match."))
                        return
                    }
                    let outputs = self.configuredOutputs
                    guard outputs.count == phase.roles.count else {
                        continuation.resume(throwing: MultiPhotoCaptureError.captureFailed(
                            "The photo output configuration does not match."
                        ))
                        return
                    }
                    guard maximumAdditionalBytes > 0 else {
                        continuation.resume(throwing: MultiPhotoCaptureError.memoryLimitExceeded)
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
                    let coordinatorID = UUID()
                    let coordinator = CapturePhaseCoordinator(
                        expectedRoles: outputs.map(\.role),
                        maxBytes: maximumAdditionalBytes
                    ) { result in
                        self.captureOperation.clearActivePhaseCoordinator(id: coordinatorID)
                        continuation.resume(with: result)
                    }
                    self.captureOperation.setActivePhaseCoordinator(coordinator, id: coordinatorID, submissionGate: submissionGate)
                    // AUDIT1113 (A4): the deadline keeps the photos that arrived; silent lenses are reported.
                    self.queue.asyncAfter(deadline: .now() + 15) {
                        coordinator.timeOut()
                    }
                    // MPFAST1005: prepare the whole group before submitting any
                    // shutter request. No diagnostic callback belongs between
                    // two capturePhoto calls in a simultaneous phase.
                    var requests: [(output: AVCapturePhotoOutput, settings: AVCapturePhotoSettings,
                        delegate: MultiPhotoDelegate, delegateID: String, fields: [String: String])] = []
                    let submissionOrder = MultiPhotoCapturePriorityPolicy.fastestFirstSubmissionOrder(
                        roles: outputs.map(\.role), preferredRole: preferredCaptureRole,
                        userFocusedRoles: self.userFocusedRoles
                    )
                    for outputIndex in submissionOrder {
                        let configured = outputs[outputIndex]
                        let delegateID = UUID().uuidString
                        let orientationResolution = self.orientationResolution(for: configured.role)
                        let delegate = MultiPhotoDelegate(
                            role: configured.role,
                            deviceID: configured.deviceID,
                            appliedPhotoDimensions: MultiPhotoDimensions(
                                width: Int(configured.output.maxPhotoDimensions.width),
                                height: Int(configured.output.maxPhotoDimensions.height)
                            ),
                            fallbackTimestamp: fallbackTimestamp,
                            orientationResolution: orientationResolution
                        ) { result in
                            self.queue.async {
                                self.activeDelegates.removeValue(forKey: delegateID)
                                switch result {
                                case .success(let photo):
                                    if let sample = photo.calibrationSample {
                                        // DISTTABLE1112: values the device sent with this shot.
                                        switch self.lensDistortionStore.record(role: photo.role, sample: sample) {
                                        case .success(let entry):
                                            self.emit("lens_distortion_delivered", [
                                                "role": photo.role.rawValue,
                                                "coefficients": entry.coefficients.map { String($0) }.joined(separator: ","),
                                                "fit_residual_px": String(entry.fitResidualPixels ?? 0)
                                            ])
                                        case .failure(let error):
                                            self.emit("lens_distortion_delivered", [
                                                "role": photo.role.rawValue, "fit_error": String(describing: error)
                                            ])
                                        }
                                    }
                                    self.emit("photo_delegate_complete", [
                                        "operation_id": operation.id.uuidString,
                                        "role": photo.role.rawValue,
                                        "device": photo.deviceID,
                                        "bytes": String(photo.data.count),
                                        "native_capture_timestamp_valid": String(photo.hasNativeCaptureTimestamp),
                                        "capture_timestamp_ns": String(photo.presentationTimestamp.nanoseconds),
                                        "processing_callback_timestamp_ns": String(photo.hostTimestamp.nanoseconds)
                                    ])
                                case .failure(let error):
                                    let lensError = MultiPhotoCaptureError.lensFailure(role: configured.role, error: error)
                                    self.emit("photo_delegate_failed", [
                                        "operation_id": operation.id.uuidString,
                                        "role": configured.role.rawValue,
                                        "device": configured.deviceID,
                                        "error": error.localizedDescription,
                                        "error_domain": lensError.underlyingDomain ?? "none",
                                        "error_code": lensError.underlyingCode.map { String($0) } ?? "none",
                                        "media_services_reset": String(lensError.isMediaServicesReset)
                                    ])
                                }
                                coordinator.receive(role: configured.role, result)
                            }
                        }
                        self.activeDelegates[delegateID] = delegate
                        let settings = AVCapturePhotoSettings()
                        settings.maxPhotoDimensions = configured.output.maxPhotoDimensions
                        settings.photoQualityPrioritization = configured.output.maxPhotoQualityPrioritization
                        // MERGESYNC1113 (probe): `-camera.multiPhoto.captureQuality speed` asks for the fastest
                        // shutter. iPhone 11 Pro, 11/13: with `balanced` the three requests leave within 3 ms but
                        // the wide's shutter comes 0.74 s after its request (ultra-wide and telephoto: under 0.1 s).
                        if UserDefaults.standard.string(forKey: "camera.multiPhoto.captureQuality") == "speed" {
                            settings.photoQualityPrioritization = .speed
                        }
                        let shutterSound = PhotoShutterSoundConfiguration.apply(
                            to: settings,
                            output: configured.output
                        )
                        // DISTTABLE1112: ask for the lens values only where AVFoundation allows it. Nothing
                        // about the capture is changed to make it allowed; the answer is recorded.
                        let calibrationSupported = configured.output.isCameraCalibrationDataDeliverySupported
                        let calibrationDelivery = LensCalibrationDeliveryPolicy.decision(
                            outputSupportsDelivery: calibrationSupported,
                            constituentDeviceCount: settings.virtualDeviceConstituentPhotoDeliveryEnabledDevices.count
                        )
                        if calibrationDelivery.isEnabled {
                            settings.isCameraCalibrationDataDeliveryEnabled = true
                        }
                        let requestFields = [
                            "operation_id": operation.id.uuidString,
                            "role": configured.role.rawValue,
                            "device": configured.deviceID,
                            "width": String(settings.maxPhotoDimensions.width),
                            "height": String(settings.maxPhotoDimensions.height),
                            "quality": String(settings.photoQualityPrioritization.rawValue),
                            "exposure_ms": String(format: "%.2f", configured.device.exposureDuration.seconds * 1000),
                            "readiness": String(configured.output.captureReadiness.rawValue),
                            "capture_rotation": String(orientationResolution.captureRotationDegrees),
                            "orientation_epoch": String(orientationResolution.orientationEpoch),
                            "mirrored": String(orientationResolution.captureTransform.mirrorsHorizontally),
                            "zero_shutter_lag": String(configured.output.isZeroShutterLagEnabled),
                            "responsive_capture": String(configured.output.isResponsiveCaptureEnabled),
                            "fast_capture": String(configured.output.isFastCapturePrioritizationEnabled),
                            "preferred_capture_role": preferredCaptureRole?.rawValue ?? "none",
                            "calibration_delivery_supported": String(calibrationSupported),
                            "calibration_delivery": calibrationDelivery.reason
                        ].merging(MultiPhotoCaptureFocusReadiness.diagnosticFields(for: configured.device)) { _, value in value }
                            .merging(shutterSound.diagnosticFields) { _, value in value }
                        requests.append((configured.output, settings, delegate, delegateID, requestFields))
                    }
                    if !self.captureOperation.isOperationValid(operation) { submissionGate.cancel() }
                    var submittedAt: [UInt64] = []
                    let submitted = submissionGate.submitIfActive {
                        for request in requests {
                            submittedAt.append(DispatchTime.now().uptimeNanoseconds)
                            request.output.capturePhoto(with: request.settings, delegate: request.delegate)
                        }
                    }
                    guard submitted else {
                        for request in requests {
                            self.activeDelegates.removeValue(forKey: request.delegateID)
                        }
                        coordinator.cancel(with: CancellationError())
                        return
                    }
                    for (index, request) in requests.enumerated() {
                        self.emit("photo_request_begin", request.fields.merging([
                            "request_host_nanoseconds": String(submittedAt[index]),
                            "group_request_span_nanoseconds": String((submittedAt.last ?? 0) - (submittedAt.first ?? 0))
                        ]) { _, value in value })
                    }
                }
            }
        } onCancel: {
            submissionGate.cancel()
            self.captureOperation.cancelActivePhaseCoordinator(with: CancellationError())
        }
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
        if !captureOperation.isOperationValid(token) { throw CancellationError() }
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
        case [3]: return .threeSimultaneous
        case [2, 1]: return .twoPlusOne
        case [3, 1]: return .threePlusOne
        case [2, 2]: return .twoPlusTwo
        case [2, 1, 1]: return .twoPlusOnePlusOne
        case [1, 1, 1], [1, 1, 1, 1]: return .sequential
        default: return .unavailable
        }
    }

    private func measuredPlan(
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
                && format.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 15 && $0.maxFrameRate >= 15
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
        guard let range = target.videoSupportedFrameRateRanges.first(where: {
            $0.minFrameRate <= 15 && $0.maxFrameRate >= 15
        }) else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let requestedRate = 15.0
        let frameRate = min(max(requestedRate, range.minFrameRate), range.maxFrameRate)
        let timescale = CMTimeScale(max(1, Int32(frameRate.rounded(.down))))
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        // MP4FOC1009: activeFormat resets the focus/exposure points of
        // interest. A shutter-time graph change must keep the tapped subject;
        // avoid resetting the format when the current one already matches.
        if device.activeFormat !== target {
            let focusPoint = device.focusPointOfInterest
            let exposurePoint = device.exposurePointOfInterest
            device.activeFormat = target
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = focusPoint }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = exposurePoint }
        }
        let duration = CMTime(value: 1, timescale: timescale)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        let applied = CMVideoFormatDescriptionGetDimensions(target.formatDescription)
        emit("preview_format_applied", [
            "role": role(for: device)?.rawValue ?? "unknown",
            "width": String(applied.width), "height": String(applied.height),
            "fps": String(frameRate), "budget_fallback": String(preferLowestCost)
        ])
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
                    role: configured.role,
                    preferLowestCost: true,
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

    private func sustainableFormats(for device: AVCaptureDevice) -> [AVCaptureDevice.Format] {
        device.formats.filter { format in
            format.isMultiCamSupported
                && format.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 30 && $0.maxFrameRate >= 30
                }
        }.sorted { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            return Int64(left.width) * Int64(left.height) < Int64(right.width) * Int64(right.height)
        }
    }

    private static func formatLabel(_ format: AVCaptureDevice.Format) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let photo = format.supportedMaxPhotoDimensions.map { "\($0.width)x\($0.height)" }.joined(separator: "/")
        return "\(dimensions.width)x\(dimensions.height)"
            + (format.isVideoBinned ? "b" : "")
            + String(format: "@%.0f", Double(format.videoFieldOfView))
            + (format.isHighestPhotoQualitySupported ? "H" : "")
            + "[\(photo)]"
    }

    private static func formatDiagnostics(
        _ format: AVCaptureDevice.Format,
        role: MultiCameraRole,
        candidates: [AVCaptureDevice.Format]
    ) -> [String: String] {
        [
            "role": role.rawValue,
            "format": formatLabel(format),
            "binned": String(format.isVideoBinned),
            "highest_photo_quality": String(format.isHighestPhotoQualitySupported),
            "choice": UserDefaults.standard.string(forKey: "camera.multiPhoto.captureFormat") ?? "default",
            // width x height, b = binned, @ field of view, H = highest photo quality, [photo sizes]
            "candidates": candidates.map(formatLabel).joined(separator: " ")
        ]
    }

    private func applySustainableFormat(
        _ target: AVCaptureDevice.Format,
        on device: AVCaptureDevice
    ) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = target
        CameraMacroFocusControl.applyToLockedDevice(device)
        let duration = CMTime(value: 1, timescale: 30)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    private func preferredSustainableFormat(
        for device: AVCaptureDevice,
        preferLowestCost: Bool,
        requested: MultiPhotoDimensions?,
        fewLenses: Bool = false
    ) throws -> AVCaptureDevice.Format {
        let candidates = sustainableFormats(for: device)
        guard !candidates.isEmpty else {
            throw MultiPhotoCaptureError.noSupportedFormat(device.uniqueID)
        }
        let requestMatchingCandidates = requested.map { requested in
            candidates.filter { format in
                format.supportedMaxPhotoDimensions.contains {
                    Int($0.width) >= requested.width
                        && Int($0.height) >= requested.height
                        && Self.photoAspectMatches($0, requested: requested)
                }
            }
        } ?? []
        let eligibleCandidates = requestMatchingCandidates.isEmpty ? candidates : requestMatchingCandidates
        let target: AVCaptureDevice.Format
        // MERGESYNC1113: the lenses shoot from a format of up to 1920x1440 (was 1920x1080). With a 4:3 photo the
        // 1080p limit left only 640x480 (no 4:3 format lies between), and from that format the iPhone 11 Pro
        // takes some photos long after the request: the wide 0.65-0.84 s late, alone or in a group, and in one
        // three-lens take the telephoto 0.98 s late. From 1920x1440 every lens takes a frame already in hand
        // (11/13): wide and ultra-wide shutters 0.19 s apart instead of 0.70-0.87 s (graph cost 0.45), all
        // three within 0.22 s (cost 0.59, was 0.53). A graph over budget still falls back as before.
        // Probe: `-camera.multiPhoto.captureFormat small|largest|unbinned|fourThirds`.
        _ = fewLenses
        let pixelLimit: Int64 = UserDefaults.standard.string(forKey: "camera.multiPhoto.captureFormat") != "small"
            ? 1_920 * 1_440 : 1_920 * 1_080
        let probe = UserDefaults.standard.string(forKey: "camera.multiPhoto.captureFormat")
        func isFourThirds(_ format: AVCaptureDevice.Format) -> Bool {
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return abs(Double(dimensions.width) / Double(max(1, dimensions.height)) - 4.0 / 3.0) < 0.02
        }
        if !preferLowestCost, probe == "largest", let format = eligibleCandidates.last {
            target = format
        } else if !preferLowestCost, probe == "unbinned", let format = eligibleCandidates.last(where: { !$0.isVideoBinned }) {
            target = format
        } else if !preferLowestCost, probe == "fourThirds", let format = eligibleCandidates.last(where: isFourThirds) {
            target = format
        } else if preferLowestCost {
            target = eligibleCandidates[0]
        } else {
            target = eligibleCandidates.last(where: {
                let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height) <= pixelLimit
            }) ?? eligibleCandidates[0]
        }
        return target
    }

    private func preferredPhotoDimensions(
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

    private static func photoAspectMatches(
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
private final class PreviewDepthDelegate: NSObject, AVCaptureDepthDataOutputDelegate {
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

private final class PreviewFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let role: MultiCameraRole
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
