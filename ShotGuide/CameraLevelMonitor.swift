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
import CameraMediaProcessing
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
import CameraContracts
import Combine
import LUTKit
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

/// HZJIT1031 / HZSYNC1031: the roll that rotates a Horizon viewfinder.
///
/// A frame shows the world as it was when it was captured, so it is levelled by the roll at that capture
/// time, not by the live roll: the rotation changes together with the frame instead of running ahead of it
/// at display rate (which is what looked like jitter). Motion arrives at 100 Hz and is kept as a short
/// history; `frameCaptured` reads it at the frame's own timestamp, interpolating. While no frames arrive
/// (hardware-layer preview) a display link samples a fixed latency in the past instead.
@MainActor
final class HorizonPreviewRoll: ObservableObject {
    /// Residual roll against the nearest cardinal in radians, nil while there is no usable motion.
    @Published private(set) var radians: Double?
    /// Assumed capture-to-display age of a preview frame; only used when no frame timestamps arrive.
    static let frameLatency: TimeInterval = 0.07
    /// A frame callback newer than this keeps the display-link fallback quiet.
    private static let frameSyncHold: TimeInterval = 0.15

    private struct History {
        var samples: [(time: TimeInterval, roll: Double)] = []
        var lastFrameSync: TimeInterval = 0
        var active = false
    }
    private nonisolated let state = OSAllocatedUnfairLock(initialState: History())
    private var link: CADisplayLink?

    /// BGMIN1101 (user: minimise background work): nothing reads this roll unless Horizon levels a
    /// viewfinder. Left running, its display link woke the main thread at up to 120 Hz in every mode
    /// and held the screen at its top refresh rate.
    func setActive(_ active: Bool) {
        state.withLock {
            $0.active = active
            if !active { $0.samples.removeAll(keepingCapacity: true) }
        }
        guard !active else { return }
        link?.invalidate()
        link = nil
        apply(nil)
    }

    func record(_ roll: Double?, at time: TimeInterval) {
        guard state.withLock({ $0.active }) else { return }
        guard let roll, roll.isFinite else {
            state.withLock { $0.samples.removeAll(keepingCapacity: true) }
            return
        }
        state.withLock {
            // A cardinal wrap is a jump of ~90°; the sampler never blends across it.
            $0.samples.append((time, roll))
            if $0.samples.count > 64 { $0.samples.removeFirst($0.samples.count - 64) }
        }
        startIfNeeded()
    }

    /// Called on the capture queue for every delivered preview frame with its capture timestamp (seconds on
    /// the host clock). Levels that frame by the roll at its capture time.
    nonisolated func frameCaptured(atHostSeconds captured: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        // A timestamp on another clock would read far outside the history; fall back to the fixed latency.
        let time = abs(captured - now) < 1 ? captured : now - Self.frameLatency
        let value = state.withLock { history -> Double?? in
            guard history.active else { return nil }
            history.lastFrameSync = now
            return .some(Self.sample(history.samples, at: time))
        }
        guard let value else { return }
        DispatchQueue.main.async { [weak self] in self?.apply(value) }
    }

    private func apply(_ value: Double?) {
        if let value {
            if radians == nil || abs(radians! - value) > 0.000_02 { radians = value }
        } else if radians != nil {
            radians = nil
        }
    }

    private func startIfNeeded() {
        guard link == nil else { return }
        let link = CADisplayLink(target: HorizonPreviewRollTarget(self), selector: #selector(HorizonPreviewRollTarget.tick))
        // LITE1103: 120 Hz costs power, and a fallback between camera frames has no need for it.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    fileprivate func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let synced = state.withLock { now - $0.lastFrameSync < Self.frameSyncHold }
        guard !synced else { return }
        let target = state.withLock { Self.sample($0.samples, at: now - Self.frameLatency) }
        apply(target)
    }

    private nonisolated static func sample(_ history: [(time: TimeInterval, roll: Double)], at time: TimeInterval) -> Double? {
        guard let first = history.first, let last = history.last else { return nil }
        if time <= first.time { return first.roll }
        if time >= last.time { return last.roll }
        for index in 1..<history.count where history[index].time >= time {
            let a = history[index - 1], b = history[index]
            guard abs(b.roll - a.roll) < .pi / 4, b.time > a.time else { return b.roll }
            let f = (time - a.time) / (b.time - a.time)
            return a.roll + (b.roll - a.roll) * f
        }
        return last.roll
    }
}

private final class HorizonPreviewRollTarget: NSObject {
    private weak var owner: HorizonPreviewRoll?
    init(_ owner: HorizonPreviewRoll) { self.owner = owner }
    @MainActor @objc func tick() { owner?.tick() }
}

// RFTOP1019A: moved out of CameraCaptureController.swift unchanged.
@MainActor
final class CameraLevelMonitor: ObservableObject {
    /// Display-rate roll for viewfinder rotation (see `HorizonPreviewRoll`).
    let previewRoll = HorizonPreviewRoll()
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
    /// HZFIX1029: the roll quantized to 0.5°, published so the leveled-output readouts
    /// (label, status chip, crop box) refresh as the phone tilts without a 60 Hz re-render.
    @Published private(set) var quantizedRollRadians: Double?
    private var motionPublicationGate = MotionHUDPublicationGate()
    private var motionSampleCounter = 0

    /// Three-stage horizon alignment relative to the nearest cardinal
    /// (0 / ±90 / 180), so it works in portrait AND landscape:
    ///   off      — tilt beyond ~2° (indicator yellow)
    ///   aligned  — within ~2° (indicator green): level enough, full-res save
    ///   precise  — within 0.5° (indicator blue): dead-on level
    /// Hysteresis on each boundary prevents colour flicker on hand shake.
    enum LevelAlignment { case off, aligned, precise }
    @Published private(set) var alignment: LevelAlignment = .off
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

    /// BGMIN1101: 100 Hz on the main thread only while Horizon levels a viewfinder; the HUD, bubble and
    /// alignment need about 33 Hz, which every other moment now runs at.
    private var viewfinderLeveling = false
    private var sampleInterval: TimeInterval { viewfinderLeveling ? 1.0 / 100.0 : 1.0 / 33.0 }

    func setViewfinderLeveling(_ requested: Bool) {
        let enabled = requested || CameraProcessingActivity.comparesWithBeforeNoBackground
        guard enabled != viewfinderLeveling else { return }
        viewfinderLeveling = enabled
        previewRoll.setActive(enabled)
        motionManager.deviceMotionUpdateInterval = sampleInterval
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
        motionManager.deviceMotionUpdateInterval = sampleInterval
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let gravity = motion.gravity
            let acceleration = motion.userAcceleration
            // rawRoll (atan2(gx,-gy)) drives the crosshair rotation and the
            // green/blue level judgment (sign-insensitive). Photo/preview
            // levelling uses the opposite-sign levelRoll below; do not unify them.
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
            #if SHOTGUIDE_RECORDING_ACCEPTANCE
            // Debug only: `-ShotGuideDebugRoll <degrees>` stands in for a tilted phone so the viewfinder
            // rotation can be checked from a screenshot.
            if let index = LaunchArguments.index(in: ProcessInfo.processInfo.arguments, .debugRoll),
               ProcessInfo.processInfo.arguments.indices.contains(index + 1),
               let degrees = Double(ProcessInfo.processInfo.arguments[index + 1]) {
                let forced = degrees * .pi / 180
                gravityRollRadians = forced
                previewRoll.record(forced, at: motion.timestamp)
            } else {
                previewRoll.record(nextRoll, at: motion.timestamp)
            }
            #else
            previewRoll.record(nextRoll, at: motion.timestamp)
            #endif
            motionSampleCounter &+= 1
            // The HUD, bubble and alignment only need ~33 Hz; the viewfinder roll above takes every sample.
            guard !viewfinderLeveling || motionSampleCounter % 3 == 0 else { return }
            let quantized = nextRoll.map { ($0 * 180 / .pi * 2).rounded() / 2 * .pi / 180 }
            if quantized != quantizedRollRadians { quantizedRollRadians = quantized }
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
