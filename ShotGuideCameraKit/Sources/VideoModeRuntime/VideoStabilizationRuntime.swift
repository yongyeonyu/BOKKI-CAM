import AVFoundation
import CameraHardwareKit
import Foundation
import VideoModes

public struct VideoStabilizationConnectionReadback: Sendable {
    public let preferredModeRawValue: Int
    public let activeModeRawValue: Int

    public init(preferredModeRawValue: Int, activeModeRawValue: Int) {
        self.preferredModeRawValue = preferredModeRawValue
        self.activeModeRawValue = activeModeRawValue
    }
}

public enum VideoStabilizationConnectionRuntime {
    @discardableResult
    public static func apply(
        _ preference: VideoConnectionStabilizationPreference,
        to connection: AVCaptureConnection
    ) -> VideoStabilizationConnectionReadback? {
#if os(iOS) || os(tvOS) || targetEnvironment(macCatalyst)
        guard connection.isVideoStabilizationSupported else { return nil }
        // STBAUT1011: .auto can choose >1 s of cinematic lookahead. Resolve
        // once for the actual input format, including movie and Omni writers.
        let resolved = preference == .automatic
            ? automaticPreference(connection: connection) ?? .off : preference
        guard let mode = nativeMode(for: resolved) else { return nil }
        if connection.preferredVideoStabilizationMode != mode {
            connection.preferredVideoStabilizationMode = mode
        }
        return VideoStabilizationConnectionReadback(
            preferredModeRawValue: connection.preferredVideoStabilizationMode.rawValue,
            activeModeRawValue: connection.activeVideoStabilizationMode.rawValue
        )
#else
        nil
#endif
    }

    /// ALLPD1015A: applies AVFoundation's system automatic mode for the isolated
    /// capture-matched latency probe. Production automatic capture continues
    /// through `apply(_:to:)` and resolves to a concrete low-latency mode.
    @discardableResult
    public static func applySystemAutomaticLatencyProbe(
        to connection: AVCaptureConnection
    ) -> VideoStabilizationConnectionReadback? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-ShotGuideUITestPerformanceStabilization"),
              arguments.contains("-ShotGuideUITestNoPreferencePersistence") else { return nil }
#if os(iOS) || os(tvOS) || targetEnvironment(macCatalyst)
        guard connection.isVideoStabilizationSupported else { return nil }
        connection.preferredVideoStabilizationMode = .auto
        return VideoStabilizationConnectionReadback(
            preferredModeRawValue: connection.preferredVideoStabilizationMode.rawValue,
            activeModeRawValue: connection.activeVideoStabilizationMode.rawValue
        )
#else
        return nil
#endif
    }

#if os(iOS) || os(tvOS) || targetEnvironment(macCatalyst)
    private static func automaticPreference(connection: AVCaptureConnection)
        -> VideoConnectionStabilizationPreference? {
        let formats = CameraHardwareDiscovery.activeVideoInputFormats(for: connection)
        guard !formats.isEmpty else { return nil }
        func supports(_ preference: VideoConnectionStabilizationPreference) -> Bool {
            guard let mode = nativeMode(for: preference) else { return false }
            return formats.allSatisfy { $0.isVideoStabilizationModeSupported(mode) }
        }
        return VideoModeStabilizationPolicy.automaticPreference(
            supportsLowLatency: supports(.lowLatency), supportsStandard: supports(.standard))
    }

    /// ACTPER1005: callers provide formats already matching their sensor,
    /// raster and cadence. Stabilization must not relax those constraints.
    public static func compatibleFormats(
        for preference: VideoConnectionStabilizationPreference,
        among formats: [AVCaptureDevice.Format],
        requiresHDR: Bool
    ) -> [AVCaptureDevice.Format] {
        guard preference != .off, preference != .automatic else { return formats }
        guard let mode = nativeMode(for: preference) else { return [] }
        return formats.filter {
            $0.isVideoStabilizationModeSupported(mode) && (!requiresHDR || $0.isVideoHDRSupported)
        }
    }

    public static func nativeMode(for preference: VideoConnectionStabilizationPreference) -> AVCaptureVideoStabilizationMode? {
        switch preference {
        case .off: return .off
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .cinematicExtended: return .cinematicExtended
        case .cinematicExtendedEnhanced:
            guard #available(iOS 18.0, tvOS 18.0, macCatalyst 18.0, *) else { return nil }
            return .cinematicExtendedEnhanced
        case .previewOptimized:
            guard #available(iOS 17.0, tvOS 17.0, macCatalyst 17.0, *) else { return nil }
            return .previewOptimized
        case .lowLatency:
            #if os(iOS) && !targetEnvironment(macCatalyst)
            guard #available(iOS 26.0, *) else { return nil }
            return .lowLatency
            #else
            return nil
            #endif
        case .automatic: return .auto
        }
    }

    public static func status(
        for preference: VideoConnectionStabilizationPreference,
        connection: AVCaptureConnection?,
        format: AVCaptureDevice.Format?
    ) -> VideoStabilizationStatus {
        let mode = nativeMode(for: preference)
        // .auto asks AVFoundation to choose a supported mode; it is not a
        // concrete format capability to pass to isVideoStabilizationModeSupported.
        let formatSupported = preference == .off || (preference == .automatic
            ? connection.map { automaticPreference(connection: $0) != nil } == true
            : mode.map { format?.isVideoStabilizationModeSupported($0) == true } == true)
        return VideoStabilizationStatus(
            requested: preference,
            connectionSupported: connection?.isVideoStabilizationSupported == true,
            formatSupported: formatSupported,
            preferredModeRawValue: connection?.preferredVideoStabilizationMode.rawValue,
            activeModeRawValue: connection?.activeVideoStabilizationMode.rawValue
        )
    }
#endif
}
