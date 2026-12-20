@preconcurrency import AVFoundation
import CameraContracts
import CameraEngineCore
import CoreMedia
import Foundation

/// APRAUT1007: a read-only device fact, including fixed-aperture lenses.
public struct CameraDeviceApertureReading: Equatable, Sendable {
    public let fNumber: Double
    public let range: ClosedRange<Double>
    public let deviceID: String
    public let isSimulated: Bool

    public init?(fNumber: Double, range: ClosedRange<Double>, deviceID: String, isSimulated: Bool = false) {
        guard fNumber.isFinite, fNumber > 0, range.lowerBound.isFinite,
              range.upperBound.isFinite, range.lowerBound > 0 else { return nil }
        self.fNumber = fNumber
        self.range = range
        self.deviceID = deviceID
        self.isSimulated = isSimulated
    }

    public init?(device: AVCaptureDevice) {
        #if os(iOS) || os(tvOS) || targetEnvironment(macCatalyst)
        let value = Double(device.lensAperture)
        guard value.isFinite, value > 0 else { return nil }
        var range = value...value
        if #available(iOS 27, tvOS 27, macCatalyst 27, *) {
            let lower = Double(device.activeFormat.minLensAperture)
            let upper = Double(device.activeFormat.maxLensAperture)
            if lower.isFinite, upper.isFinite, lower > 0, upper >= lower { range = lower...upper }
        }
        self.init(fNumber: value, range: range, deviceID: device.uniqueID)
        #else
        return nil
        #endif
    }
}

public struct CameraDeviceFrameRateRange: Equatable, Sendable {
    public let minimumFrameRate: Double
    public let maximumFrameRate: Double

    public init(minimumFrameRate: Double, maximumFrameRate: Double) {
        self.minimumFrameRate = minimumFrameRate
        self.maximumFrameRate = maximumFrameRate
    }
}

public struct CameraDevicePhotoDimensions: Equatable, Sendable {
    public let width: Int
    public let height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public struct CameraDeviceFormatFacts: Equatable, Sendable {
    public let deviceOrder: Int
    public let width: Int
    public let height: Int
    public let frameRateRanges: [CameraDeviceFrameRateRange]
    public let photoDimensions: [CameraDevicePhotoDimensions]
    public let pixelFormatType: UInt32
    public let supportsHDR: Bool
    public let supportsDepth: Bool
    public let supportsMultiCam: Bool
    public let supportsHighPhotoQuality: Bool
    public let supportsCinematicVideo: Bool
    public let supportsSpatialVideo: Bool
    public let minimumSimulatedAperture: Float
    public let maximumSimulatedAperture: Float
    public let defaultSimulatedAperture: Float
    public let minimumCinematicZoomFactor: Double
    public let maximumCinematicZoomFactor: Double
    public let cinematicFrameRateRange: CameraDeviceFrameRateRange?
    public let supportedColorSpaceRawValues: [Int]

    init(
        deviceOrder: Int,
        width: Int,
        height: Int,
        frameRateRanges: [CameraDeviceFrameRateRange],
        photoDimensions: [CameraDevicePhotoDimensions],
        pixelFormatType: UInt32,
        supportsHDR: Bool,
        supportsDepth: Bool,
        supportsMultiCam: Bool,
        supportsHighPhotoQuality: Bool,
        supportsCinematicVideo: Bool,
        supportsSpatialVideo: Bool,
        minimumSimulatedAperture: Float,
        maximumSimulatedAperture: Float,
        defaultSimulatedAperture: Float,
        minimumCinematicZoomFactor: Double,
        maximumCinematicZoomFactor: Double,
        cinematicFrameRateRange: CameraDeviceFrameRateRange?,
        supportedColorSpaceRawValues: [Int] = [0]
    ) {
        self.deviceOrder = deviceOrder
        self.width = width
        self.height = height
        self.frameRateRanges = frameRateRanges
        self.photoDimensions = photoDimensions
        self.pixelFormatType = pixelFormatType
        self.supportsHDR = supportsHDR
        self.supportsDepth = supportsDepth
        self.supportsMultiCam = supportsMultiCam
        self.supportsHighPhotoQuality = supportsHighPhotoQuality
        self.supportsCinematicVideo = supportsCinematicVideo
        self.supportsSpatialVideo = supportsSpatialVideo
        self.minimumSimulatedAperture = minimumSimulatedAperture
        self.maximumSimulatedAperture = maximumSimulatedAperture
        self.defaultSimulatedAperture = defaultSimulatedAperture
        self.minimumCinematicZoomFactor = minimumCinematicZoomFactor
        self.maximumCinematicZoomFactor = maximumCinematicZoomFactor
        self.cinematicFrameRateRange = cinematicFrameRateRange
        self.supportedColorSpaceRawValues = supportedColorSpaceRawValues
    }
}

public struct CameraDeviceVideoFormatFacts: Equatable, Sendable {
    public let deviceOrder: Int
    public let width: Int
    public let height: Int
    public let frameRateRanges: [CameraDeviceFrameRateRange]
    public let supportsHDR: Bool
    public let supportsMultiCam: Bool
    public let supportsCinematicVideo: Bool
    public let supportsSpatialVideo: Bool
    public let minimumCinematicZoomFactor: Double
    public let maximumCinematicZoomFactor: Double
    public let cinematicFrameRateRange: CameraDeviceFrameRateRange?

    init(
        deviceOrder: Int,
        width: Int,
        height: Int,
        frameRateRanges: [CameraDeviceFrameRateRange],
        supportsHDR: Bool,
        supportsMultiCam: Bool,
        supportsCinematicVideo: Bool = false,
        supportsSpatialVideo: Bool = false,
        minimumCinematicZoomFactor: Double = 0,
        maximumCinematicZoomFactor: Double = 0,
        cinematicFrameRateRange: CameraDeviceFrameRateRange? = nil
    ) {
        self.deviceOrder = deviceOrder
        self.width = width
        self.height = height
        self.frameRateRanges = frameRateRanges
        self.supportsHDR = supportsHDR
        self.supportsMultiCam = supportsMultiCam
        self.supportsCinematicVideo = supportsCinematicVideo
        self.supportsSpatialVideo = supportsSpatialVideo
        self.minimumCinematicZoomFactor = minimumCinematicZoomFactor
        self.maximumCinematicZoomFactor = maximumCinematicZoomFactor
        self.cinematicFrameRateRange = cinematicFrameRateRange
    }
}

public struct CameraDeviceFormatSnapshot: Equatable, Sendable {
    public let sensorRegistryDescriptor: SensorRegistryDescriptor
    public let formats: [CameraDeviceFormatFacts]
    public let maximumPhotoDimensions: CameraDevicePhotoDimensions?
    public let supportedPhotoDimensions: [CameraDevicePhotoDimensions]
    public let supportsHighPhotoQuality: Bool

    init(
        sensorRegistryDescriptor: SensorRegistryDescriptor,
        formats: [CameraDeviceFormatFacts],
        maximumPhotoDimensions: CameraDevicePhotoDimensions?,
        supportedPhotoDimensions: [CameraDevicePhotoDimensions],
        supportsHighPhotoQuality: Bool
    ) {
        self.sensorRegistryDescriptor = sensorRegistryDescriptor
        self.formats = formats
        self.maximumPhotoDimensions = maximumPhotoDimensions
        self.supportedPhotoDimensions = supportedPhotoDimensions
        self.supportsHighPhotoQuality = supportsHighPhotoQuality
    }
}

struct CameraDeviceFormatSnapshotBuilder {
    private let deviceID: String
    private let position: String
    private let sensorKind: String
    private let deviceType: String
    private let isVirtualDevice: Bool
    private var formats: [CameraDeviceFormatFacts] = []
    private var registryFormats: [VideoFormat] = []
    private var minimumFrameRate: Double?
    private var maximumFrameRate: Double?
    private var maximumWidth = 0
    private var maximumHeight = 0
    private var maximumPhotoWidth = 0
    private var maximumPhotoHeight = 0
    private var maximumPhotoDimensions: CameraDevicePhotoDimensions?
    private var supportedPhotoDimensions: [CameraDevicePhotoDimensions] = []
    private var supportsHDR = false
    private var supportsDepth = false
    private var supportsMultiCam = false
    private var supportsHighPhotoQuality = false

    init(
        deviceID: String,
        position: String,
        sensorKind: String,
        deviceType: String,
        isVirtualDevice: Bool
    ) {
        self.deviceID = deviceID
        self.position = position
        self.sensorKind = sensorKind
        self.deviceType = deviceType
        self.isVirtualDevice = isVirtualDevice
    }

    mutating func append(_ facts: CameraDeviceFormatFacts) {
        formats.append(facts)
        for range in facts.frameRateRanges {
            minimumFrameRate = min(minimumFrameRate ?? range.minimumFrameRate, range.minimumFrameRate)
            maximumFrameRate = max(maximumFrameRate ?? range.maximumFrameRate, range.maximumFrameRate)
        }
        maximumWidth = max(maximumWidth, facts.width)
        maximumHeight = max(maximumHeight, facts.height)
        supportsHDR = supportsHDR || facts.supportsHDR
        supportsDepth = supportsDepth || facts.supportsDepth
        supportsMultiCam = supportsMultiCam || facts.supportsMultiCam
        supportsHighPhotoQuality = supportsHighPhotoQuality || facts.supportsHighPhotoQuality

        for dimensions in facts.photoDimensions {
            supportedPhotoDimensions.append(dimensions)
            maximumPhotoWidth = max(maximumPhotoWidth, dimensions.width)
            maximumPhotoHeight = max(maximumPhotoHeight, dimensions.height)
            if let current = maximumPhotoDimensions,
               Int64(dimensions.width) * Int64(dimensions.height)
                <= Int64(current.width) * Int64(current.height) {
                continue
            }
            maximumPhotoDimensions = dimensions
        }

        let ranges = facts.frameRateRanges
        guard facts.width > 0,
              facts.height > 0,
              let minimumFrameRate = ranges.map(\.minimumFrameRate).min(),
              let maximumFrameRate = ranges.map(\.maximumFrameRate).max(),
              maximumFrameRate > 0 else { return }
        registryFormats.append(VideoFormat(
            id: "format-\(facts.deviceOrder)-\(facts.width)x\(facts.height)-\(maximumFrameRate)",
            width: facts.width,
            height: facts.height,
            minimumFrameRate: minimumFrameRate,
            maximumFrameRate: maximumFrameRate,
            supportsHDR: facts.supportsHDR
        ))
    }

    func build() -> CameraDeviceFormatSnapshot {
        CameraDeviceFormatSnapshot(
            sensorRegistryDescriptor: SensorRegistryDescriptor(
                id: deviceID,
                position: position,
                sensorKind: sensorKind,
                deviceType: deviceType,
                isVirtualDevice: isVirtualDevice,
                minimumFrameRate: minimumFrameRate ?? 0,
                maximumFrameRate: maximumFrameRate ?? 0,
                maximumWidth: maximumWidth,
                maximumHeight: maximumHeight,
                maximumPhotoWidth: maximumPhotoWidth,
                maximumPhotoHeight: maximumPhotoHeight,
                supportsHDR: supportsHDR,
                supportsDepth: supportsDepth,
                supportsMultiCam: supportsMultiCam,
                formats: registryFormats
            ),
            formats: formats,
            maximumPhotoDimensions: maximumPhotoDimensions,
            supportedPhotoDimensions: supportedPhotoDimensions,
            supportsHighPhotoQuality: supportsHighPhotoQuality
        )
    }
}

public extension CameraHardwareDiscovery {
    #if os(iOS) || os(tvOS)
    // HLG is always HDR, including formats without the switchable EDR feature.
    // This fact ranks candidates only. A device setter still requires isVideoHDRSupported.
    private static func supportsHDRCapture(_ format: AVCaptureDevice.Format) -> Bool {
        format.isVideoHDRSupported || format.supportedColorSpaces.contains(.HLG_BT2020)
    }
    #endif
    /// ALLPD1015A: returns the active formats for the video-device inputs feeding a
    /// connection. This is a read-only hardware fact lookup; it does not
    /// configure the session or alter any input or connection state.
    static func activeVideoInputFormats(
        for connection: AVCaptureConnection
    ) -> [AVCaptureDevice.Format] {
        connection.inputPorts.compactMap { port in
            (port.input as? AVCaptureDeviceInput)?.device.activeFormat
        }
    }

    static func formatSnapshot(for device: AVCaptureDevice) -> CameraDeviceFormatSnapshot {
        let nativeFormats = device.formats
#if os(iOS) || os(tvOS)
        let isVirtualDevice = !device.constituentDevices.isEmpty
#else
        let isVirtualDevice = false
#endif
        var builder = CameraDeviceFormatSnapshotBuilder(
            deviceID: device.uniqueID,
            position: device.position == .front ? "front" : "back",
            sensorKind: sensorKind(for: device.deviceType).rawValue,
            deviceType: device.deviceType.rawValue,
            isVirtualDevice: isVirtualDevice
        )

        for (index, format) in nativeFormats.enumerated() {
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let frameRateRanges = cameraDeviceFrameRateRanges(for: format)
            let photoDimensions = format.supportedMaxPhotoDimensions.map {
                CameraDevicePhotoDimensions(width: Int($0.width), height: Int($0.height))
            }
#if os(iOS) || os(tvOS)
            let supportsHDR = supportsHDRCapture(format)
            let supportsDepth = !format.supportedDepthDataFormats.isEmpty
            let supportsMultiCam = format.isMultiCamSupported
            let supportsHighPhotoQuality = format.isHighPhotoQualitySupported
            let supportsCinematicVideo = format.isCinematicVideoCaptureSupported
            let supportsSpatialVideo = format.isSpatialVideoCaptureSupported
            let minimumSimulatedAperture = format.minSimulatedAperture
            let maximumSimulatedAperture = format.maxSimulatedAperture
            let defaultSimulatedAperture = format.defaultSimulatedAperture
            let minimumCinematicZoomFactor = Double(format.videoMinZoomFactorForCinematicVideo)
            let maximumCinematicZoomFactor = Double(format.videoMaxZoomFactorForCinematicVideo)
            let cinematicFrameRateRange = format.videoFrameRateRangeForCinematicVideo.map {
                CameraDeviceFrameRateRange(
                    minimumFrameRate: $0.minFrameRate,
                    maximumFrameRate: $0.maxFrameRate
                )
            }
#else
            let supportsHDR = false
            let supportsDepth = false
            let supportsMultiCam = false
            let supportsHighPhotoQuality = false
            let supportsCinematicVideo = false
            let supportsSpatialVideo = false
            let minimumSimulatedAperture: Float = 0
            let maximumSimulatedAperture: Float = 0
            let defaultSimulatedAperture: Float = 0
            let minimumCinematicZoomFactor = 0.0
            let maximumCinematicZoomFactor = 0.0
            let cinematicFrameRateRange: CameraDeviceFrameRateRange? = nil
#endif
            builder.append(CameraDeviceFormatFacts(
                deviceOrder: index,
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                frameRateRanges: frameRateRanges,
                photoDimensions: photoDimensions,
                pixelFormatType: CMFormatDescriptionGetMediaSubType(format.formatDescription),
                supportsHDR: supportsHDR,
                supportsDepth: supportsDepth,
                supportsMultiCam: supportsMultiCam,
                supportsHighPhotoQuality: supportsHighPhotoQuality,
                supportsCinematicVideo: supportsCinematicVideo,
                supportsSpatialVideo: supportsSpatialVideo,
                minimumSimulatedAperture: minimumSimulatedAperture,
                maximumSimulatedAperture: maximumSimulatedAperture,
                defaultSimulatedAperture: defaultSimulatedAperture,
                minimumCinematicZoomFactor: minimumCinematicZoomFactor,
                maximumCinematicZoomFactor: maximumCinematicZoomFactor,
                cinematicFrameRateRange: cinematicFrameRateRange,
                supportedColorSpaceRawValues: format.supportedColorSpaces.map(\.rawValue)
            ))
        }
        return builder.build()
    }

    /// Reads only the facts used by video format selection from one native array.
    /// The retained order maps directly back to that same array for application.
    static func videoFormatFacts(
        from nativeFormats: [AVCaptureDevice.Format]
    ) -> [CameraDeviceVideoFormatFacts] {
        nativeFormats.enumerated().map { index, format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
#if os(iOS) || os(tvOS)
            let supportsHDR = supportsHDRCapture(format)
            let supportsMultiCam = format.isMultiCamSupported
            let supportsCinematicVideo = format.isCinematicVideoCaptureSupported
            let supportsSpatialVideo = format.isSpatialVideoCaptureSupported
            let minimumCinematicZoomFactor = Double(format.videoMinZoomFactorForCinematicVideo)
            let maximumCinematicZoomFactor = Double(format.videoMaxZoomFactorForCinematicVideo)
            let cinematicFrameRateRange = format.videoFrameRateRangeForCinematicVideo.map {
                CameraDeviceFrameRateRange(
                    minimumFrameRate: $0.minFrameRate,
                    maximumFrameRate: $0.maxFrameRate
                )
            }
#else
            let supportsHDR = false
            let supportsMultiCam = false
            let supportsCinematicVideo = false
            let supportsSpatialVideo = false
            let minimumCinematicZoomFactor = 0.0
            let maximumCinematicZoomFactor = 0.0
            let cinematicFrameRateRange: CameraDeviceFrameRateRange? = nil
#endif
            return CameraDeviceVideoFormatFacts(
                deviceOrder: index,
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                frameRateRanges: cameraDeviceFrameRateRanges(for: format),
                supportsHDR: supportsHDR,
                supportsMultiCam: supportsMultiCam,
                supportsCinematicVideo: supportsCinematicVideo,
                supportsSpatialVideo: supportsSpatialVideo,
                minimumCinematicZoomFactor: minimumCinematicZoomFactor,
                maximumCinematicZoomFactor: maximumCinematicZoomFactor,
                cinematicFrameRateRange: cinematicFrameRateRange
            )
        }
    }
}

private func cameraDeviceFrameRateRanges(
    for format: AVCaptureDevice.Format
) -> [CameraDeviceFrameRateRange] {
    format.videoSupportedFrameRateRanges.map {
        CameraDeviceFrameRateRange(
            minimumFrameRate: $0.minFrameRate,
            maximumFrameRate: $0.maxFrameRate
        )
    }
}
