#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

// PHOTORES1119 probe only: how large a photo each rear lens can deliver when the lenses shoot together.
// 1. Formats: per rear lens, the largest photo of any format and of the formats a multi-camera session
//    accepts (what Multi Photo uses now).
// 2. Captures: on the rear virtual camera (dual wide first) in a regular session, one constituent capture
//    per distinct photo size, largest first, recording the size of every photo delivered.
// The photos are dropped; nothing is saved. The app's own camera must be stopped first.
@preconcurrency import AVFoundation
import Foundation
import ImageIO

public struct PhotoResolutionProbeReport: Codable, Sendable {
    public struct Lens: Codable, Sendable {
        public var deviceType: String
        public var largestPhoto: String?
        public var largestMultiCamPhoto: String?
        public var multiCamFormats: Int
        public var formats: Int
    }

    public struct Photo: Codable, Sendable {
        public var sourceDeviceType: String
        public var resolvedDimensions: String
        public var imagePixels: String?
        public var bytes: Int
        public var error: String?
    }

    public struct Capture: Codable, Sendable {
        public var requestedMaxPhoto: String
        public var formatDescription: String
        public var constituentDeliverySupported: Bool
        public var photos: [Photo] = []
        public var error: String?
        public var elapsedMilliseconds: Int?
    }

    public var state: String
    public var deviceModel: String
    public var virtualDeviceType: String?
    public var lenses: [Lens] = []
    public var captures: [Capture] = []
    public var notes: [String] = []

    public init(state: String, deviceModel: String) {
        self.state = state
        self.deviceModel = deviceModel
    }
}

public final class PhotoResolutionProbeSession: @unchecked Sendable {
    private let saveDirectory: URL?

    /// `saveDirectory`: where the single-lens photos are written; `nil` skips them.
    public init(saveDirectory: URL? = nil) { self.saveDirectory = saveDirectory }

    private static func text(_ dimensions: CMVideoDimensions) -> String { "\(dimensions.width)x\(dimensions.height)" }
    private static func pixels(_ dimensions: CMVideoDimensions) -> Int { Int(dimensions.width) * Int(dimensions.height) }

    public func measure(maximumCaptures: Int = 3) async -> PhotoResolutionProbeReport {
        var report = PhotoResolutionProbeReport(state: "measuring", deviceModel: LensDistortionDeviceModel.current)
        let lensTypes: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
        for type in lensTypes {
            guard let device = AVCaptureDevice.default(type, for: .video, position: .back) else { continue }
            let all = device.formats.flatMap(\.supportedMaxPhotoDimensions)
            let multiCamFormats = device.formats.filter(\.isMultiCamSupported)
            let multiCam = multiCamFormats.flatMap(\.supportedMaxPhotoDimensions)
            report.lenses.append(.init(
                deviceType: type.rawValue,
                largestPhoto: all.max(by: { Self.pixels($0) < Self.pixels($1) }).map(Self.text),
                largestMultiCamPhoto: multiCam.max(by: { Self.pixels($0) < Self.pixels($1) }).map(Self.text),
                multiCamFormats: multiCamFormats.count,
                formats: device.formats.count
            ))
        }

        let virtualTypes: [AVCaptureDevice.DeviceType] = [.builtInDualWideCamera, .builtInTripleCamera]
        guard let device = virtualTypes.lazy
            .compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first else {
            report.state = "no_rear_virtual_camera"
            return report
        }
        report.virtualDeviceType = device.deviceType.rawValue

        // One format per distinct largest photo size, largest first.
        var seen = Set<String>()
        var candidates: [(AVCaptureDevice.Format, CMVideoDimensions)] = []
        let ranked = device.formats.compactMap { format -> (AVCaptureDevice.Format, CMVideoDimensions)? in
            format.supportedMaxPhotoDimensions.max(by: { Self.pixels($0) < Self.pixels($1) }).map { (format, $0) }
        }.sorted { Self.pixels($0.1) > Self.pixels($1.1) }
        for candidate in ranked where seen.insert(Self.text(candidate.1)).inserted {
            candidates.append(candidate)
            if candidates.count == maximumCaptures { break }
        }
        report.notes.append("virtual_formats=\(device.formats.count)")

        for (format, dimensions) in candidates {
            report.captures.append(await capture(device: device, format: format, dimensions: dimensions))
        }

        // Each rear lens alone at its largest photo, kept as a file for comparison with the merge.
        if let saveDirectory {
            for type in [AVCaptureDevice.DeviceType.builtInUltraWideCamera, .builtInWideAngleCamera] {
                guard let lens = AVCaptureDevice.default(type, for: .video, position: .back),
                      let best = lens.formats.compactMap({ format -> (AVCaptureDevice.Format, CMVideoDimensions)? in
                          format.supportedMaxPhotoDimensions.max(by: { Self.pixels($0) < Self.pixels($1) }).map { (format, $0) }
                      }).max(by: { Self.pixels($0.1) < Self.pixels($1.1) }) else { continue }
                let name = type == .builtInUltraWideCamera ? "single-ultrawide" : "single-wide"
                report.captures.append(await capture(
                    device: lens, format: best.0, dimensions: best.1,
                    saveTo: saveDirectory.appendingPathComponent("\(name).jpg")
                ))
            }
        }
        report.state = "done"
        return report
    }

    private func capture(
        device: AVCaptureDevice, format: AVCaptureDevice.Format, dimensions: CMVideoDimensions,
        saveTo file: URL? = nil
    ) async -> PhotoResolutionProbeReport.Capture {
        var result = PhotoResolutionProbeReport.Capture(
            requestedMaxPhoto: Self.text(dimensions),
            formatDescription: Self.text(CMVideoFormatDescriptionGetDimensions(format.formatDescription))
                + (format.isMultiCamSupported ? " multicam" : ""),
            constituentDeliverySupported: false
        )
        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()
        session.beginConfiguration()
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            session.commitConfiguration()
            result.error = "cannot_add_input"
            return result
        }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            result.error = "cannot_add_output"
            return result
        }
        session.addOutput(output)
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            device.unlockForConfiguration()
        } catch {
            session.commitConfiguration()
            result.error = "cannot_set_format"
            return result
        }
        output.maxPhotoDimensions = dimensions
        let virtual = device.isVirtualDevice
        result.constituentDeliverySupported = virtual && output.isVirtualDeviceConstituentPhotoDeliverySupported
        if result.constituentDeliverySupported { output.isVirtualDeviceConstituentPhotoDeliveryEnabled = true }
        if !virtual { output.maxPhotoQualityPrioritization = .quality }
        session.commitConfiguration()
        guard result.constituentDeliverySupported || !virtual else {
            result.error = "constituent_delivery_unsupported"
            return result
        }
        session.startRunning()
        defer { session.stopRunning() }
        guard session.isRunning else {
            result.error = "session_did_not_start"
            return result
        }
        try? await Task.sleep(for: .seconds(2))
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        settings.flashMode = .off
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        if virtual {
            settings.isAutoVirtualDeviceFusionEnabled = false
            settings.virtualDeviceConstituentPhotoDeliveryEnabledDevices = device.constituentDevices
        } else {
            settings.photoQualityPrioritization = .quality
        }
        let started = Date()
        let collector = Collector()
        collector.saveTo = file
        let photos: [PhotoResolutionProbeReport.Photo] = await withCheckedContinuation { continuation in
            collector.finish = { continuation.resume(returning: $0) }
            output.capturePhoto(with: settings, delegate: collector)
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { collector.complete(error: "timed_out") }
        }
        result.photos = photos
        result.error = collector.error
        result.elapsedMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
        return result
    }

    final class Collector: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var photos: [PhotoResolutionProbeReport.Photo] = []
        var finish: (([PhotoResolutionProbeReport.Photo]) -> Void)?
        var saveTo: URL?
        private(set) var error: String?

        func complete(error: String?) {
            let done: (([PhotoResolutionProbeReport.Photo]) -> Void)?, delivered: [PhotoResolutionProbeReport.Photo]
            lock.lock()
            done = finish
            finish = nil
            if done != nil, let error { self.error = error }
            delivered = photos
            lock.unlock()
            done?(delivered)
        }

        func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
            let data = photo.fileDataRepresentation()
            if let data, let saveTo { try? data.write(to: saveTo, options: .atomic) }
            var imagePixels: String?
            if let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = properties[kCGImagePropertyPixelWidth] as? Int,
               let height = properties[kCGImagePropertyPixelHeight] as? Int {
                imagePixels = "\(width)x\(height)"
            }
            let dimensions = photo.resolvedSettings.photoDimensions
            let entry = PhotoResolutionProbeReport.Photo(
                sourceDeviceType: photo.sourceDeviceType?.rawValue ?? "",
                resolvedDimensions: "\(dimensions.width)x\(dimensions.height)",
                imagePixels: imagePixels,
                bytes: data?.count ?? 0,
                error: error?.localizedDescription
            )
            lock.withLock { photos.append(entry) }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?
        ) {
            complete(error: error?.localizedDescription)
        }
    }
}

public struct DistortionVariantReport: Codable, Sendable {
    public struct Variant: Codable, Sendable {
        public var name: String
        public var geometricCorrection: Bool
        public var contentAwareCorrection: Bool
        public var geometricEnabledOnDevice: Bool?
        public var contentAwareEnabledOnOutput: Bool?
        public var fieldOfView: Double?
        public var correctedFieldOfView: Double?
        public var pixels: String?
        public var error: String?
    }

    public var deviceModel: String
    public var geometricSupported = false
    public var contentAwareSupported = false
    public var variants: [Variant] = []
    public var state = "measuring"

    public init(deviceModel: String) { self.deviceModel = deviceModel }
}

/// GDC1120 probe only: the same ultra-wide scene captured with the device's geometric distortion correction and the
/// photo output's content-aware distortion correction each on and off (four photos, written as `<name>.jpg`).
public final class DistortionVariantProbeSession: @unchecked Sendable {
    public init() {}

    public func measure(saveDirectory: URL) async -> DistortionVariantReport {
        var report = DistortionVariantReport(deviceModel: LensDistortionDeviceModel.current)
        guard let device = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) else {
            report.state = "no_ultra_wide"
            return report
        }
        report.geometricSupported = device.isGeometricDistortionCorrectionSupported
        let wasEnabled = device.isGeometricDistortionCorrectionEnabled
        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input),
              session.canAddOutput(output) else {
            session.commitConfiguration()
            report.state = "cannot_configure"
            return report
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        report.contentAwareSupported = output.isContentAwareDistortionCorrectionSupported
        session.startRunning()
        defer {
            session.stopRunning()
            if device.isGeometricDistortionCorrectionSupported, (try? device.lockForConfiguration()) != nil {
                device.isGeometricDistortionCorrectionEnabled = wasEnabled
                device.unlockForConfiguration()
            }
        }
        try? await Task.sleep(for: .seconds(2))
        for geometric in [true, false] {
            for contentAware in [true, false] {
                let name = "gdc-\(geometric ? "on" : "off")-cadc-\(contentAware ? "on" : "off")"
                var variant = DistortionVariantReport.Variant(
                    name: name, geometricCorrection: geometric, contentAwareCorrection: contentAware
                )
                if device.isGeometricDistortionCorrectionSupported {
                    if (try? device.lockForConfiguration()) != nil {
                        device.isGeometricDistortionCorrectionEnabled = geometric
                        device.unlockForConfiguration()
                    }
                }
                if output.isContentAwareDistortionCorrectionSupported {
                    session.beginConfiguration()
                    output.isContentAwareDistortionCorrectionEnabled = contentAware
                    session.commitConfiguration()
                }
                try? await Task.sleep(for: .seconds(2))
                variant.geometricEnabledOnDevice = device.isGeometricDistortionCorrectionEnabled
                variant.contentAwareEnabledOnOutput = output.isContentAwareDistortionCorrectionEnabled
                variant.fieldOfView = Double(device.activeFormat.videoFieldOfView)
                variant.correctedFieldOfView = Double(device.activeFormat.geometricDistortionCorrectedVideoFieldOfView)
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.flashMode = .off
                settings.photoQualityPrioritization = .speed
                if output.isContentAwareDistortionCorrectionEnabled {
                    settings.isAutoContentAwareDistortionCorrectionEnabled = true
                }
                let collector = PhotoResolutionProbeSession.Collector()
                collector.saveTo = saveDirectory.appendingPathComponent("\(name).jpg")
                let photos: [PhotoResolutionProbeReport.Photo] = await withCheckedContinuation { continuation in
                    collector.finish = { continuation.resume(returning: $0) }
                    output.capturePhoto(with: settings, delegate: collector)
                    DispatchQueue.global().asyncAfter(deadline: .now() + 15) { collector.complete(error: "timed_out") }
                }
                variant.pixels = photos.first?.imagePixels
                variant.error = collector.error ?? photos.first?.error
                report.variants.append(variant)
            }
        }
        report.state = "done"
        return report
    }
}

#endif
