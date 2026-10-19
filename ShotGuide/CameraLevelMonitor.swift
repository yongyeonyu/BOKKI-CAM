import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import Observation
import AVKit
import os
import CoreVideo
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CaptureGeneration
import struct CameraCore.CaptureGraphPlan
import enum CameraCore.CaptureOutputStoragePolicy
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureReadiness
import enum CameraCore.CaptureResourceReadiness
import enum CameraCore.MultiCameraRole
import struct CameraCore.CaptureClock
import struct CameraCore.MultiPhotoLUTConfiguration
import struct CameraCore.MultiPhotoCapturePlan
import struct CameraCore.MultiPhotoPreviewPlan
import struct CameraCore.MultiPhotoCaptureManifest
import struct CameraCore.MultiPhotoTake
import struct CameraCore.MultiPhotoPhaseTiming
import struct CameraCore.MultiPhotoDimensions
import struct CameraCore.MultiPhotoCalibrationProfile
import enum CameraCore.MultiPhotoCompositionFOV
import struct CameraCore.MultiPhotoCompositionRequest
import CameraModesKit
import CameraUI
import CameraContracts
import DeviceHealthKit
import MultiCameraModes
import MultiCameraModeRuntime
import Combine
import LUTKit
import VideoModes
@preconcurrency import CoreLocation
import CoreMotion
import CryptoKit
import class MultiPhotoModeRuntime.MultiPhotoCaptureService
import struct MultiPhotoModeRuntime.MultiPhotoFocusState
import struct MultiPhotoModeRuntime.MultiPhotoMemoryResult
import struct MultiPhotoModeRuntime.MultiPhotoProcessingProgress
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import enum ImagePipeline.MultiPhotoOutputFormat
import ImageIO
import struct LUTKit.LUTLibrary
import Photos
import SensorEngine
import SwiftUI
import UIKit

// RFTOP1019A: moved out of CameraCaptureController.swift unchanged.
@MainActor
final class CameraLevelMonitor: ObservableObject {
    // MODSPD2901: continuous motion values are plain stored properties; the
    // motion handler publishes ONE objectWillChange per sample, and only when a
    // value moved enough to be visible, instead of ~9 publisher fires at 30 Hz.
    private(set) var angle: Angle = .zero
    private(set) var yaw: Double = 0
    @Published private(set) var isAvailable = false
    private(set) var hasDeviceMotionSample = false
    // BUBHAP1003: plain freshness metadata stops haptics if motion delivery stalls.
    private(set) var lastSampleUptime: TimeInterval?
    private(set) var userAccelerationG: Double = 0
    /// Gravity components used to drive the bubble level. `bubbleX` is the
    /// left/right roll component (gravity.x), `bubbleY` the front/back pitch
    /// component (gravity.z). Both ~0 when the phone is held perfectly upright
    /// (portrait) or flat-level, moving toward ±1 as it tilts. Range clamped by
    /// the view to the bubble's full-scale angle.
    private(set) var levelGravity = SIMD3<Double>(0, -1, 0)
    private(set) var bubbleX: Double = 0
    private(set) var bubbleY: Double = 0
    @Published private(set) var isBubbleCentered = false
    /// Device roll in radians using the same convention as the video Horizon
    /// Lock pipeline (`atan2(-gx, -gy)`): 0 when the phone is upright, positive
    /// as it tilts. Used to level a still photo at capture time (PHZLOCK91E).
    /// nil when gravity is too close to flat to derive a reliable roll.
    private(set) var gravityRollRadians: Double?
    private var motionPublicationGate = MotionHUDPublicationGate()

    /// Three-stage horizon alignment relative to the nearest cardinal
    /// (0 / ±90 / 180), so it works in portrait AND landscape:
    ///   off      — tilt beyond ~2° (indicator yellow)
    ///   aligned  — within ~2° (indicator green): level enough, full-res save
    ///   precise  — within 0.5° (indicator blue): dead-on level
    /// Hysteresis on each boundary prevents colour flicker on hand shake.
    enum LevelAlignment { case off, aligned, precise }
    @Published private(set) var alignment: LevelAlignment = .off
    /// Kept for existing callers: true for aligned OR precise (green/blue),
    /// which is the "level enough → save full resolution" condition.
    var isLevel: Bool { alignment != .off }
    // Green (aligned) band: engage ≤2°, release >3°.
    private static let alignedEngageDegrees = 2.0
    private static let alignedReleaseDegrees = 3.0
    // Blue (precise) band: engage ≤0.5°, release >0.9°.
    private static let preciseEngageDegrees = 0.5
    private static let preciseReleaseDegrees = 0.9

    private let motionManager = CMMotionManager()
    static func bubbleIsCentered(x: Double, y: Double, wasCentered: Bool) -> Bool {
        guard x.isFinite, y.isFinite else { return false }
        let threshold = sin((wasCentered ? preciseReleaseDegrees : preciseEngageDegrees) * .pi / 180)
        return abs(x) <= threshold && abs(y) <= threshold
    }

    private func updateIsLevel(rollDegrees: Double) {
        // Distance to the nearest cardinal multiple of 90°.
        let mod = rollDegrees.truncatingRemainder(dividingBy: 90)
        let distance = min(abs(mod), 90 - abs(mod))
        // Resolve the aligned (green) band with hysteresis first.
        var aligned = alignment != .off
        if aligned {
            if distance > Self.alignedReleaseDegrees { aligned = false }
        } else {
            if distance <= Self.alignedEngageDegrees { aligned = true }
        }
        guard aligned else {
            if alignment != .off { alignment = .off }
            return
        }
        // Within the green band — decide precise (blue) with its own hysteresis.
        let wasPrecise = alignment == .precise
        let precise: Bool
        if wasPrecise {
            precise = distance <= Self.preciseReleaseDegrees
        } else {
            precise = distance <= Self.preciseEngageDegrees
        }
        let next: LevelAlignment = precise ? .precise : .aligned
        if alignment != next { alignment = next }
    }

    func start() {
        guard motionManager.isDeviceMotionAvailable else {
            isAvailable = false
            hasDeviceMotionSample = false
            lastSampleUptime = nil
            gravityRollRadians = nil
            return
        }
        guard !motionManager.isDeviceMotionActive else {
            isAvailable = true
            return
        }
        isAvailable = true
        hasDeviceMotionSample = false
        lastSampleUptime = nil
        gravityRollRadians = nil
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let gravity = motion.gravity
            let acceleration = motion.userAcceleration
            // ONE roll signal for everything: the crosshair rotation, the
            // green/blue level judgment, AND the photo/preview levelling all use
            // this same value, so they cannot disagree (the earlier bug: the
            // crosshair used atan2(gx,-gy) but levelling used atan2(-gx,-gy),
            // opposite x sign, so the cross read level while the frame was not).
            let rawRoll = atan2(gravity.x, -gravity.y)
            // Bubble, screen-relative in every orientation:
            //  X (screen left/right) = roll residual vs nearest cardinal, so it
            //    is the on-screen left/right tilt in portrait AND landscape.
            //  Y (screen up/down) = pitch = gravity.z (camera pointing up/down),
            //    which is the same physical meaning whichever way the phone is
            //    rolled, so it needs no orientation remap.
            let quarter = Double.pi / 2
            let bubbleResidual = rawRoll - (rawRoll / quarter).rounded() * quarter
            let nextBubbleX = sin(bubbleResidual)
            // Need enough horizontal gravity projection for a stable roll; below
            // that the phone is near-flat and atan2 is noise.
            let projection = sqrt(gravity.x * gravity.x + gravity.y * gravity.y)
            let nextRoll: Double?
            if projection >= 0.25 {
                // Levelling roll: residual tilt relative to the nearest cardinal
                // using atan2(-gx,-gy) — this is the sign the on-device-verified
                // level photo used (door/floor came out level). A later attempt
                // to "unify" this with the crosshair's atan2(gx,-gy) FLIPPED the
                // x sign and regressed both preview and saved photo, so it is
                // restored here. The bubble indicator reads raw gravity.x
                // independently, so this does not affect it.
                let levelRoll = atan2(-gravity.x, -gravity.y)
                nextRoll = levelRoll - (levelRoll / quarter).rounded() * quarter
            } else {
                nextRoll = nil
            }
            let nextAcceleration = sqrt(
                acceleration.x * acceleration.x
                    + acceleration.y * acceleration.y
                    + acceleration.z * acceleration.z
            )
            let visibleChange = motionPublicationGate.shouldPublish(.init(
                roll: rawRoll, bubbleX: nextBubbleX, bubbleY: gravity.z,
                hasLevelRoll: nextRoll != nil, acceleration: nextAcceleration
            ), at: ProcessInfo.processInfo.systemUptime)
            if visibleChange { objectWillChange.send() }
            hasDeviceMotionSample = true
            lastSampleUptime = ProcessInfo.processInfo.systemUptime
            levelGravity = SIMD3<Double>(gravity.x, gravity.y, gravity.z)
            angle = .radians(rawRoll)
            yaw = motion.attitude.yaw
            bubbleX = nextBubbleX
            bubbleY = gravity.z
            gravityRollRadians = nextRoll
            userAccelerationG = nextAcceleration
            updateIsLevel(rollDegrees: rawRoll * 180 / .pi)
            let centered = Self.bubbleIsCentered(
                x: nextBubbleX, y: gravity.z, wasCentered: isBubbleCentered
            )
            if isBubbleCentered != centered { isBubbleCentered = centered }
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        motionPublicationGate = MotionHUDPublicationGate()
        objectWillChange.send()
        isAvailable = false
        hasDeviceMotionSample = false
        lastSampleUptime = nil
        userAccelerationG = 0
        gravityRollRadians = nil
        alignment = .off
        bubbleX = 0
        bubbleY = 0
        isBubbleCentered = false
    }
}
