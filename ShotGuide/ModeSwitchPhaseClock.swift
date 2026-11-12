@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraCore
import CameraHardwareKit
import CameraMediaProcessing
import CameraQualityRender
import LUTKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Photos
import SensorEngine
import CameraModesKit
import CameraPreviewKit
import CameraSessionRuntime
import VideoModeRuntime
import VideoModes
import StillModes
import SingleCameraModeRuntime
import UniformTypeIdentifiers
import UIKit
import VideoToolbox
import os

// REFSPLIT1112: the mode-switch phase clock, moved out of CameraCaptureService.swift unchanged.

/// MODSW1015A: monotonic phase marks for one mode transition; shared across the
/// controller task and the capture-session lease closure.
final class ModeSwitchPhaseClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ProcessInfo.processInfo.systemUptime
    private var marks: [(name: String, elapsedMilliseconds: Double)] = []

    func mark(_ name: String) {
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        lock.withLock { marks.append((name, elapsed)) }
    }

    func fields(mode: String) -> [String: String] {
        var result = ["mode": mode]
        var previous = 0.0
        for item in lock.withLock({ marks }) {
            result[item.name + "_ms"] = String(format: "%.1f", item.elapsedMilliseconds - previous)
            previous = item.elapsedMilliseconds
        }
        result["total_ms"] = String(format: "%.1f", previous)
        return result
    }
}
