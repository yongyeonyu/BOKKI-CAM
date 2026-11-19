#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

// DISTTABLE1112: reading the lens values the device reports (AVCameraCalibrationData).
@preconcurrency import AVFoundation
import CameraHardwareKit
import CameraCore
import Foundation

public enum LensDistortionDeviceModel {
    /// Hardware model the table is keyed by, for example "iPhone12,3".
    public static let current: String = {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var machine = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &machine, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: machine)
    }()
}

extension LensCalibrationSample {
    init(_ data: AVCameraCalibrationData) {
        func floats(_ data: Data?) -> [Double] {
            guard let data else { return [] }
            return data.withUnsafeBytes { buffer in
                (0..<(buffer.count / MemoryLayout<Float32>.size)).map {
                    Double(buffer.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Float32>.size, as: Float32.self))
                }
            }
        }
        let intrinsic = data.intrinsicMatrix
        let extrinsic = data.extrinsicMatrix
        self.init(
            // simd matrices are column-major; written out row by row.
            intrinsicMatrix: (0..<3).flatMap { row in (0..<3).map { Double(intrinsic[$0][row]) } },
            referenceWidth: Int(data.intrinsicMatrixReferenceDimensions.width.rounded()),
            referenceHeight: Int(data.intrinsicMatrixReferenceDimensions.height.rounded()),
            distortionCenterX: Double(data.lensDistortionCenter.x),
            distortionCenterY: Double(data.lensDistortionCenter.y),
            lookupTable: floats(data.lensDistortionLookupTable),
            inverseLookupTable: floats(data.inverseLensDistortionLookupTable),
            pixelSize: Double(data.pixelSize),
            extrinsicMatrix: (0..<3).flatMap { row in (0..<4).map { Double(extrinsic[$0][row]) } }
        )
    }
}

extension LensDistortionImageState {
    /// What a photo from `device` has been through as it is configured now.
    init(device: AVCaptureDevice) {
        self = device.isGeometricDistortionCorrectionSupported && device.isGeometricDistortionCorrectionEnabled
            ? .deviceCorrected
            : .uncorrected
    }
}

/// Values delivered with photos in this run, and the correction state of each lens.
final class LensDistortionLiveStore: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [MultiCameraRole: LensDistortionEntry] = [:]
    private var imageStates: [MultiCameraRole: LensDistortionImageState] = [:]

    func setImageStates(_ states: [MultiCameraRole: LensDistortionImageState]) {
        lock.withLock { imageStates = states }
    }

    /// The fitted entry, or the reason the delivered values could not be used.
    func record(role: MultiCameraRole, sample: LensCalibrationSample) -> Result<LensDistortionEntry, Error> {
        do {
            let entry = try LensDistortionFitter.entry(
                deviceModel: LensDistortionDeviceModel.current, role: role, sample: sample
            )
            lock.withLock { entries[role] = entry }
            return .success(entry)
        } catch {
            return .failure(error)
        }
    }

    /// `profile` with the distortion each rear lens should be straightened with: live values first,
    /// then the bundled table. A lens whose correction state is not known is left alone.
    func applying(
        to profile: MultiPhotoCalibrationProfile,
        table: LensDistortionTable = .bundled
    ) -> MultiPhotoCalibrationProfile {
        let (entries, imageStates) = lock.withLock { (self.entries, self.imageStates) }
        var resolved: [ResolvedLensDistortion] = []
        var status: [String: String] = [:]
        for role in [MultiCameraRole.backUltraWide, .backWide, .backTelephoto] {
            guard let imageState = imageStates[role] else { continue }
            let resolution = LensDistortionResolver.resolve(
                table: table, deviceModel: LensDistortionDeviceModel.current, role: role,
                live: entries[role], imageState: imageState
            )
            status[role.rawValue] = resolution.reason == .imageStateMismatch
                ? "\(resolution.reason.rawValue)(\(imageState.rawValue))"
                : resolution.reason.rawValue
            if let distortion = resolution.distortion { resolved.append(distortion) }
        }
        return profile.withLensDistortion(resolved, status: status)
    }
}

/// DISTTABLE1112 probe only: one measuring capture on the rear virtual camera, which is the one
/// configuration where AVFoundation delivers calibration data per lens (constituent photo delivery,
/// geometric correction off). Nothing is written anywhere; the photos are dropped. The app's own
/// camera must be stopped first, and Multi Photo captures never use this session.
public final class LensDistortionProbeSession: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    // Everything below is touched on `queue` only.
    private let queue = DispatchQueue(label: "com.taption.shotguide.distortion-probe", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var output: AVCapturePhotoOutput?
    private var device: AVCaptureDevice?
    private var correctionChanged = false
    private var report = LensDistortionProbeReport(state: "unavailable", deviceModel: LensDistortionDeviceModel.current)
    private var finish: ((LensDistortionProbeReport) -> Void)?
    private var delivered: [(deviceType: String, sample: LensCalibrationSample?)] = []
    private var captureError: String?

    public override init() { super.init() }

    /// One measuring capture; call once per instance.
    public func measure(timeoutSeconds: Double = 20) async -> LensDistortionProbeReport {
        await withCheckedContinuation { continuation in
            queue.async {
                self.finish = { continuation.resume(returning: $0) }
                self.startOnQueue(timeoutSeconds: timeoutSeconds)
            }
        }
    }

    private static func role(for deviceType: AVCaptureDevice.DeviceType) -> MultiCameraRole? {
        switch deviceType {
        case .builtInUltraWideCamera: .backUltraWide
        case .builtInWideAngleCamera: .backWide
        case .builtInTelephotoCamera: .backTelephoto
        default: nil
        }
    }

    /// Stops the session, puts the device back as it was and hands the report over, once.
    private func completeOnQueue() {
        guard let finish else { return }
        self.finish = nil
        if let session, session.isRunning { session.stopRunning() }
        if correctionChanged, let device, (try? device.lockForConfiguration()) != nil {
            device.isGeometricDistortionCorrectionEnabled = UltraWideGeometricCorrection.isCorrectionEnabled
            device.unlockForConfiguration()
        }
        session = nil
        output = nil
        device = nil
        finish(report)
    }

    private func startOnQueue(timeoutSeconds: Double) {
        let model = report.deviceModel
        let virtualTypes: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera
        ]
        guard let device = virtualTypes.lazy
            .compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first else {
            report.notes.append("no_rear_virtual_camera")
            return completeOnQueue()
        }
        self.device = device
        report.virtualDeviceType = device.deviceType.rawValue
        let constituents = device.constituentDevices
        report.lenses = constituents.map {
            LensDistortionProbeLens(
                deviceModel: model,
                role: Self.role(for: $0.deviceType)?.rawValue ?? $0.deviceType.rawValue,
                deviceType: $0.deviceType.rawValue
            )
        }

        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()
        self.session = session
        self.output = output
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            session.commitConfiguration()
            report.notes.append("cannot_add_virtual_camera_input")
            return completeOnQueue()
        }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            report.notes.append("cannot_add_photo_output")
            return completeOnQueue()
        }
        session.addOutput(output)
        let constituentSupported = output.isVirtualDeviceConstituentPhotoDeliverySupported
        if constituentSupported { output.isVirtualDeviceConstituentPhotoDeliveryEnabled = true }
        session.commitConfiguration()
        report.notes.append("constituent_photo_delivery_supported=\(constituentSupported)")

        // Calibration data is only delivered with the device's own geometric correction off.
        let correctionSupported = device.isGeometricDistortionCorrectionSupported
        let correctionWasEnabled = correctionSupported && device.isGeometricDistortionCorrectionEnabled
        if correctionWasEnabled, (try? device.lockForConfiguration()) != nil {
            device.isGeometricDistortionCorrectionEnabled = false
            device.unlockForConfiguration()
            correctionChanged = true
        }
        report.notes.append("virtual_camera_geometric_correction_supported=\(correctionSupported)")
        report.notes.append("virtual_camera_geometric_correction_was_enabled=\(correctionWasEnabled)")
        report.notes.append("virtual_camera_geometric_correction_turned_off_for_probe=\(correctionChanged)")

        let deliverySupported = output.isCameraCalibrationDataDeliverySupported
        let decision = LensCalibrationDeliveryPolicy.decision(
            outputSupportsDelivery: deliverySupported,
            constituentDeviceCount: constituentSupported ? constituents.count : 0
        )
        for index in report.lenses.indices {
            report.lenses[index].deliverySupported = deliverySupported
            report.lenses[index].deliveryEnabled = decision.isEnabled
        }
        guard decision.isEnabled else {
            for index in report.lenses.indices {
                report.lenses[index].missing.append("calibration_delivery_\(decision.reason)")
            }
            return completeOnQueue()
        }

        session.startRunning()
        guard session.isRunning else {
            report.notes.append("probe_session_did_not_start")
            return completeOnQueue()
        }
        // The lenses of a virtual camera need a moment before a constituent capture.
        queue.asyncAfter(deadline: .now() + 2) {
            guard self.finish != nil, let output = self.output, let device = self.device else { return }
            let settings = AVCapturePhotoSettings()
            settings.flashMode = .off
            settings.isAutoVirtualDeviceFusionEnabled = false
            settings.virtualDeviceConstituentPhotoDeliveryEnabledDevices = device.constituentDevices
            settings.isCameraCalibrationDataDeliveryEnabled = true
            output.capturePhoto(with: settings, delegate: self)
        }
        queue.asyncAfter(deadline: .now() + timeoutSeconds) {
            guard self.finish != nil else { return }
            self.captureError = self.captureError ?? "timed_out"
            self.captureFinishedOnQueue()
        }
    }

    private func captureFinishedOnQueue() {
        guard finish != nil else { return }
        report.state = captureError == nil ? "done" : "capture_failed"
        if let captureError { report.notes.append("capture_error=\(captureError)") }
        for index in report.lenses.indices {
            let type = report.lenses[index].deviceType
            guard let photo = delivered.first(where: { $0.deviceType == type }) else {
                report.lenses[index].missing.append("no_photo_for_lens")
                continue
            }
            guard let sample = photo.sample else {
                report.lenses[index].missing.append("photo_without_calibration_data")
                continue
            }
            report.lenses[index].delivered = true
            report.lenses[index].sample = sample
            if sample.lookupTable.isEmpty {
                report.lenses[index].missing.append("no_lens_distortion_lookup_table")
                continue
            }
            do {
                report.lenses[index].fit = try LensDistortionFitter.fit(
                    lookupTable: sample.lookupTable,
                    centerX: sample.distortionCenterX, centerY: sample.distortionCenterY,
                    referenceWidth: sample.referenceWidth, referenceHeight: sample.referenceHeight
                )
            } catch {
                report.lenses[index].fitError = String(describing: error)
            }
        }
        completeOnQueue()
    }

    public func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let deviceType = photo.sourceDeviceType?.rawValue ?? ""
        let sample = photo.cameraCalibrationData.map(LensCalibrationSample.init)
        let failure = error?.localizedDescription
        queue.async {
            if let failure { self.captureError = failure }
            self.delivered.append((deviceType, sample))
        }
    }

    public func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        let failure = error?.localizedDescription
        queue.async {
            if let failure { self.captureError = failure }
            self.captureFinishedOnQueue()
        }
    }
}

#endif
