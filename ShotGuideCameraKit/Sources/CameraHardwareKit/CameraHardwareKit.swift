@preconcurrency import AVFoundation
import CameraContracts
import CameraEngineCore
import CoreMedia
import Foundation

public enum HardwareAuthorizationState: String, Codable, Equatable, Sendable {
    case authorized
    case notDetermined
    case restricted
    case denied
    case unavailable
}

public enum CameraHardwareSensorKind: String, Codable, CaseIterable, Sendable {
    case wide
    case ultraWide
    case telephoto
    case trueDepth
    case dual
    case dualWide
    case triple
}

public enum MicrophoneAuthorizationReadiness: String, Codable, Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
    case restricted
    case unavailable
}

public enum MicrophoneRouteRole: String, Codable, CaseIterable, Equatable, Sendable {
    case front
    case back
    case omnidirectional
}

public enum MicrophoneRouteReadiness: String, Codable, Equatable, Sendable {
    case ready
    case degraded
    case unavailable
}

public struct MicrophoneRouteStatus: Codable, Equatable, Sendable {
    public let role: MicrophoneRouteRole
    public let readiness: MicrophoneRouteReadiness
    public let portCount: Int

    public init(
        role: MicrophoneRouteRole,
        readiness: MicrophoneRouteReadiness,
        portCount: Int
    ) {
        self.role = role
        self.readiness = readiness
        self.portCount = max(0, portCount)
    }
}

public struct MicrophoneReadinessReport: Codable, Equatable, Sendable {
    public let authorization: MicrophoneAuthorizationReadiness
    public let inputPrepared: Bool
    public let routes: [MicrophoneRouteStatus]

    public init(
        authorization: MicrophoneAuthorizationReadiness,
        inputPrepared: Bool,
        routes: [MicrophoneRouteStatus]
    ) {
        self.authorization = authorization
        self.inputPrepared = inputPrepared
        self.routes = routes
    }

    public static let unavailable = make(
        authorization: .unavailable,
        inputPrepared: false,
        portCounts: [:]
    )

    public static func make(
        authorization: MicrophoneAuthorizationReadiness,
        inputPrepared: Bool,
        portCounts: [MicrophoneRouteRole: Int]
    ) -> Self {
        let routes = MicrophoneRouteRole.allCases.map { role in
            let count = max(0, portCounts[role, default: 0])
            let readiness: MicrophoneRouteReadiness = authorization == .authorized
                && inputPrepared
                && count > 0
                ? .ready
                : .unavailable
            return MicrophoneRouteStatus(
                role: role,
                readiness: readiness,
                portCount: count
            )
        }
        return Self(
            authorization: authorization,
            inputPrepared: inputPrepared,
            routes: routes
        )
    }

    public var overallReadiness: MicrophoneRouteReadiness {
        guard authorization == .authorized, inputPrepared else { return .unavailable }
        return routes.contains(where: { $0.readiness == .ready }) ? .ready : .degraded
    }

    public var readbackValue: String {
        let routeValues = routes.map {
            "\($0.role.rawValue)=\($0.readiness.rawValue):\($0.portCount)"
        }
        return ([
            "state=\(overallReadiness.rawValue)",
            "authorization=\(authorization.rawValue)",
            "input_prepared=\(inputPrepared)"
        ] + routeValues).joined(separator: ";")
    }
}

/// Owns public AVFoundation hardware discovery without creating or mutating a
/// capture session. Session lifecycle remains with the application runtime.
public enum CameraHardwareDiscovery {
    public static var videoDeviceTypes: [AVCaptureDevice.DeviceType] {
#if os(iOS) || os(tvOS)
        [
            .builtInTrueDepthCamera,
            .builtInWideAngleCamera,
            .builtInUltraWideCamera,
            .builtInTelephotoCamera,
            .builtInDualCamera,
            .builtInDualWideCamera,
            .builtInTripleCamera
        ]
#else
        [.builtInWideAngleCamera]
#endif
    }

    public static func authorizationState(
        for mediaType: AVMediaType
    ) -> HardwareAuthorizationState {
        authorizationState(AVCaptureDevice.authorizationStatus(for: mediaType))
    }

    public static func authorizationState(
        _ status: AVAuthorizationStatus
    ) -> HardwareAuthorizationState {
        switch status {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        @unknown default: .unavailable
        }
    }

    public static func requestAuthorization(
        for mediaType: AVMediaType
    ) async -> HardwareAuthorizationState {
        let current = authorizationState(for: mediaType)
        guard current == .notDetermined else { return current }
        let granted = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: mediaType) { granted in
                continuation.resume(returning: granted)
            }
        }
        return granted ? .authorized : authorizationState(for: mediaType)
    }

    public static func discoverySession(
        position: AVCaptureDevice.Position = .unspecified,
        deviceTypes: [AVCaptureDevice.DeviceType]? = nil
    ) -> AVCaptureDevice.DiscoverySession {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes ?? videoDeviceTypes,
            mediaType: .video,
            position: position
        )
    }

    public static func discoverVideoDevices(
        position: AVCaptureDevice.Position = .unspecified,
        deviceTypes: [AVCaptureDevice.DeviceType]? = nil,
        physicalOnly: Bool = false
    ) -> [AVCaptureDevice] {
        let devices = discoverySession(position: position, deviceTypes: deviceTypes).devices
#if os(iOS) || os(tvOS)
        return physicalOnly
            ? devices.filter { $0.constituentDevices.isEmpty }
            : devices
#else
        return devices
#endif
    }

    public static func sensorKind(
        for deviceType: AVCaptureDevice.DeviceType
    ) -> CameraHardwareSensorKind {
#if os(iOS) || os(tvOS)
        switch deviceType {
        case .builtInUltraWideCamera: .ultraWide
        case .builtInTelephotoCamera: .telephoto
        case .builtInTrueDepthCamera: .trueDepth
        case .builtInDualCamera: .dual
        case .builtInDualWideCamera: .dualWide
        case .builtInTripleCamera: .triple
        default: .wide
        }
#else
        .wide
#endif
    }

    public static func sensorRegistryDescriptor(
        for device: AVCaptureDevice
    ) -> SensorRegistryDescriptor {
        let formats = device.formats.enumerated().compactMap { index, format -> VideoFormat? in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let ranges = format.videoSupportedFrameRateRanges
            guard dimensions.width > 0,
                  dimensions.height > 0,
                  let minimumFrameRate = ranges.map(\.minFrameRate).min(),
                  let maximumFrameRate = ranges.map(\.maxFrameRate).max(),
                  maximumFrameRate > 0 else { return nil }
#if os(iOS) || os(tvOS)
            let supportsHDR = format.isVideoHDRSupported
#else
            let supportsHDR = false
#endif
            return VideoFormat(
                id: "format-\(index)-\(dimensions.width)x\(dimensions.height)-\(maximumFrameRate)",
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                minimumFrameRate: minimumFrameRate,
                maximumFrameRate: maximumFrameRate,
                supportsHDR: supportsHDR
            )
        }
        let ranges = device.formats.flatMap(\.videoSupportedFrameRateRanges)
        let dimensions = device.formats.map {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription)
        }
        let photoDimensions = device.formats.flatMap(\.supportedMaxPhotoDimensions)
#if os(iOS) || os(tvOS)
        let isVirtualDevice = !device.constituentDevices.isEmpty
        let supportsHDR = device.formats.contains { $0.isVideoHDRSupported }
        let supportsDepth = device.formats.contains { !$0.supportedDepthDataFormats.isEmpty }
        let supportsMultiCam = device.formats.contains { $0.isMultiCamSupported }
#else
        let isVirtualDevice = false
        let supportsHDR = false
        let supportsDepth = false
        let supportsMultiCam = false
#endif
        return SensorRegistryDescriptor(
            id: device.uniqueID,
            position: device.position == .front ? "front" : "back",
            sensorKind: sensorKind(for: device.deviceType).rawValue,
            deviceType: device.deviceType.rawValue,
            isVirtualDevice: isVirtualDevice,
            minimumFrameRate: ranges.map(\.minFrameRate).min() ?? 0,
            maximumFrameRate: ranges.map(\.maxFrameRate).max() ?? 0,
            maximumWidth: dimensions.map { Int($0.width) }.max() ?? 0,
            maximumHeight: dimensions.map { Int($0.height) }.max() ?? 0,
            maximumPhotoWidth: photoDimensions.map { Int($0.width) }.max() ?? 0,
            maximumPhotoHeight: photoDimensions.map { Int($0.height) }.max() ?? 0,
            supportsHDR: supportsHDR,
            supportsDepth: supportsDepth,
            supportsMultiCam: supportsMultiCam,
            formats: formats
        )
    }

    public static func makeDefaultAudioInput() -> AVCaptureDeviceInput? {
        guard let device = defaultAudioDevice() else { return nil }
        return try? AVCaptureDeviceInput(device: device)
    }

    public static func defaultAudioDevice() -> AVCaptureDevice? {
        AVCaptureDevice.default(for: .audio)
    }

    public static func microphoneAuthorizationReadiness(
        _ status: HardwareAuthorizationState
    ) -> MicrophoneAuthorizationReadiness {
        switch status {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .unavailable: .unavailable
        }
    }

    public static func microphoneReadiness(
        input: AVCaptureDeviceInput?,
        authorization: HardwareAuthorizationState
    ) -> MicrophoneReadinessReport {
        guard let input else {
            return .make(
                authorization: microphoneAuthorizationReadiness(authorization),
                inputPrepared: false,
                portCounts: [:]
            )
        }
#if os(iOS) || os(tvOS)
        let positions: [(MicrophoneRouteRole, AVCaptureDevice.Position)] = [
            (.front, .front),
            (.back, .back),
            (.omnidirectional, .unspecified)
        ]
        var portCounts: [MicrophoneRouteRole: Int] = [:]
        for (role, position) in positions {
            let ports = input.ports(
                for: .audio,
                sourceDeviceType: .microphone,
                sourceDevicePosition: position
            )
            portCounts[role] = Set(ports.map(ObjectIdentifier.init)).count
        }
        if portCounts[.omnidirectional, default: 0] == 0 {
            portCounts[.omnidirectional] = Set(
                input.ports
                    .filter { $0.mediaType == .audio }
                    .map(ObjectIdentifier.init)
            ).count
        }
#else
        let portCounts: [MicrophoneRouteRole: Int] = [
            .omnidirectional: input.ports.filter { $0.mediaType == .audio }.count
        ]
#endif
        return .make(
            authorization: microphoneAuthorizationReadiness(authorization),
            inputPrepared: true,
            portCounts: portCounts
        )
    }
}
