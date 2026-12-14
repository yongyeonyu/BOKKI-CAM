import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreImage
import Foundation
import ImageIO
import UIKit

/// GLOW1114: the still the Light panel draws on: one preview frame as it was on screen, with the look,
/// at most 1600 px long. `orientation` shows it as the photo taken at that moment would be seen.
struct CameraLightPanelSource: @unchecked Sendable {
    let id = UUID()
    let image: CIImage
    let orientation: CGImagePropertyOrientation
    /// "preview", or "reference" when no preview frame could be had (Multi Photo).
    let origin: String
}

/// GLOW1114 / STAR1114 (user): the Light setting for saved photos and its panel in the look picker.
/// LIGHTPREV1127 (user): the Photo and Portrait viewfinder shows the effect too. The panel does not run while recording.
extension CameraCaptureController {
    nonisolated static func loadPhotoLightEffect(defaults: UserDefaults = .standard) -> CameraLightEffectSettings {
        CameraLightEffectSettings(defaults: defaults)
    }

    // MARK: CINEMA1122

    nonisolated static let photoCinemaKey = "camera.photo.cinema"
    nonisolated static let photoCinemaPresetKey = "camera.photo.cinema.preset"

    nonisolated static func loadPhotoCinema(defaults: UserDefaults = .standard) -> CameraCinemaStack {
        if let text = defaults.string(forKey: photoCinemaKey), let data = text.data(using: .utf8),
           let stack = try? JSONDecoder().decode(CameraCinemaStack.self, from: data) {
            return stack.normalized
        }
        if let name = defaults.string(forKey: photoCinemaPresetKey), let preset = CameraCinemaPreset(rawValue: name) {
            return preset.stack
        }
        return CameraCinemaStack()
    }

    nonisolated static func savePhotoCinema(_ stack: CameraCinemaStack, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(stack.normalized), let text = String(data: data, encoding: .utf8) else { return }
        defaults.set(text, forKey: photoCinemaKey)
    }

    /// What the Light panel and a still draw: the chosen light effect with the cinema techniques after it.
    var photoLightAndCinemaEffect: CameraLightEffect? {
        CameraLightEffect.combined(photoLightEffect.activeEffect, cinema: photoCinema)
    }

    func setPhotoCinema(_ value: CameraCinemaStack) {
        let value = value.normalized
        guard !isRecording, value != photoCinema else { return }
        photoCinema = value
        CameraDiagnostics.shared.record("cinema_effect_changed", fields: value.diagnosticFields.merging(
            ["camera_mode": settings.mode.rawValue]) { current, _ in current })
        renderLightPanelStill()
        refreshPhotoViewfinderEffect()
        // A Video take with cinema techniques is written from the data output, like a live-graded one.
        if settings.mode == .video {
            if settings.liveLUTRecording != liveLUTRecordingWanted(settings) { applySettings(settings) }
            refreshPreviewFrameDeliveryAfterControlChange()
        }
    }

    /// Light is offered for stills (never RAW: no processed still is made) and, LIGHTVID1114, for a plain Video take.
    var lightEffectAvailable: Bool {
        (settings.mode.isPhotoMode && settings.photoCodec != .raw) || videoLightEligible(settings)
    }

    /// LIGHTVID1114: frame rates the video effect is drawn at. Measured per frame on iPhone 11 Pro; see
    /// docs/development-validation.md. `-camera.video.light.maxFrameRate` overrides for measuring.
    /// CINEMA60FPS1122: the limit is per model (`DeviceFeatures.videoEffectMaxFrameRate`): 30, and 60 on A16 and later.
    nonisolated static var videoLightMaximumFrameRate: Double {
        let override = UserDefaults.standard.double(forKey: "camera.video.light.maxFrameRate")
        return override > 0 ? override : LiveLUTPolicy.videoEffectMaxFrameRate
    }

    /// LIGHTVID1114: a take the effect can be drawn on while it records: plain Video written from the data output,
    /// with no look or a look that grades live. Horizon Lock, time-lapse, ProRes, regional looks and the software
    /// aperture keep their own frame paths and take no effect.
    func videoLightEligible(_ settings: ShotGuideCaptureSettings) -> Bool {
        guard settings.mode == .video, !settings.horizonLockMode.isEnabled, settings.timeLapseIntervalSeconds == 0,
              settings.videoCodec != .proRes422, settings.frameRate <= Self.videoLightMaximumFrameRate,
              activeRegionalLUT == nil, activeSoftwareApertureFNumber == nil else { return false }
        let look = availableLUTs.first { $0.id == selectedLUTIdentifier }
        let lookDraws = look.map { !$0.hasNoEffect } == true && lutIntensity > 0
        return !lookDraws || liveLUTGradingEligible(settings)
    }

    /// LIGHTVID1114: the effect a Video take started now draws on its frames; nil when off or not eligible.
    func activeVideoLightEffect(_ settings: ShotGuideCaptureSettings) -> CameraLightEffect? {
        // CINEMA1122: the cinema techniques ride the same eligibility (plain Video up to the device's frame rate limit, no ProRes, no Horizon Lock).
        guard videoLightEligible(settings) else { return nil }
        // NEXT1126 (user decision 2026-12-14): cap live Cinema video at 1080p on A13 devices so 30 fps holds its frame budget.
        if let maxShortSide = LiveLUTPolicy.cinemaVideoMaxShortSide,
           !settings.videoResolution.isAutomatic,
           min(settings.videoResolution.width, settings.videoResolution.height) > maxShortSide {
            return photoLightEffect.activeEffect
        }
        return photoLightAndCinemaEffect
    }

    /// The effect a still taken now carries; nil when off, in a video mode, or for RAW.
    func activePhotoLightEffect(codec: CapturePhotoCodec) -> CameraLightEffect? {
        guard settings.mode.isPhotoMode, codec != .raw else { return nil }
        return photoLightAndCinemaEffect   // CINEMA1122
    }

    /// LIGHTVID1114 / LIGHTPREV1127: what the viewfinder draws: the effect a Photo or Portrait still taken now
    /// carries, or a Video take started now would record.
    var viewfinderLightEffect: CameraLightEffect? { viewfinderLightEffect(for: settings) }

    func viewfinderLightEffect(for settings: ShotGuideCaptureSettings) -> CameraLightEffect? {
        guard settings.mode == .photo || settings.mode == .portrait else { return activeVideoLightEffect(settings) }
        return settings.photoCodec == .raw ? nil : photoLightAndCinemaEffect
    }

    private func refreshPhotoViewfinderEffect() {
        guard settings.mode == .photo || settings.mode == .portrait else { return }
        if viewfinderLightEffect != nil { Task.detached(priority: .utility) { LiveLightTrailRenderer.warmUp() } }
        refreshPreviewFrameDeliveryAfterControlChange()   // the viewfinder draws the effect from frames
    }

    /// Clockwise turn from the picture on screen to the take as it is watched (a phone held sideways under a
    /// portrait screen records a landscape take).
    var viewfinderLightTurnDegrees: Int {
        CameraLightEffect.screenToPhotoTurn(
            captureRotationDegrees: cameraOrientationState.videoRotationAngle,
            previewRotationDegrees: Double(previewRotationAngle(for: activeSensorRole)))
    }

    func setPhotoLightEffect(_ value: CameraLightEffectSettings) {
        guard !isRecording, value != photoLightEffect else { return }
        let modeChanged = value.mode != photoLightEffect.mode
        photoLightEffect = value
        if modeChanged {
            CameraDiagnostics.shared.record("light_effect_mode_changed", fields: [
                "light_mode": value.mode.rawValue, "camera_mode": settings.mode.rawValue
            ])
        }
        renderLightPanelStill()
        refreshPhotoViewfinderEffect()
        // LIGHTVID1114: a Video take with the effect is written from the data output, like a live-graded one.
        if settings.mode == .video {
            if value.mode != .off { Task.detached(priority: .utility) { LiveLightTrailRenderer.warmUp() } }
            if settings.liveLUTRecording != liveLUTRecordingWanted(settings) { applySettings(settings) }
            refreshPreviewFrameDeliveryAfterControlChange()   // the viewfinder draws the effect from frames
        }
    }

    func setLightPanelOpen(_ open: Bool) {
        let open = open && lightEffectAvailable && !isRecording
        guard open != isLightPanelOpen else { return }
        isLightPanelOpen = open
        if !open { endLightPanel() }
    }

    /// The panel appeared: grab a fresh frame (every time it opens) and draw the effect on it.
    func beginLightPanel() {
        guard isLightPanelOpen, lightEffectAvailable, !isRecording else {
            isLightPanelOpen = false
            return
        }
        lightPanelGrabTask?.cancel()
        lightPanelSource = nil
        lightPanelStill = nil
        lightPanelGrabTask = Task { [weak self] in
            guard let self else { return }
            let requestedFrame = !singlePreviewFrameDeliveryRequired(for: settings)
            let source = await grabLightPanelSource()
            releaseLightPanelPreviewFrame()
            guard !Task.isCancelled, isLightPanelOpen, let source else { return }
            lightPanelSource = source
            CameraDiagnostics.shared.record("light_panel_still_ready", fields: [
                "origin": source.origin,
                "width": String(Int(source.image.extent.width)),
                "height": String(Int(source.image.extent.height)),
                "photo_orientation": String(source.orientation.rawValue),
                "frame_requested": String(requestedFrame && source.origin == "preview"),
                "light_mode": photoLightEffect.mode.rawValue
            ])
            renderLightPanelStill()
        }
    }

    /// The panel went away: drop the still and give back the frame tap if it was taken for the panel.
    func endLightPanel() {
        lightPanelGrabTask?.cancel()
        lightPanelGrabTask = nil
        releaseLightPanelPreviewFrame()
        lightPanelSource = nil
        lightPanelStill = nil
        lightPanelRenderRevision &+= 1
    }

    private func releaseLightPanelPreviewFrame() {
        guard lightPanelRequestsPreviewFrame else { return }
        lightPanelRequestsPreviewFrame = false
        refreshPreviewFrameDeliveryAfterControlChange()
    }

    /// One frame of the single-lens preview. A preview that sends no frames (the plain native preview) is
    /// asked for frames until one arrives (at most 2 s). Multi Photo has no single-lens frame: the look
    /// picker's reference picture is used instead.
    private func grabLightPanelSource() async -> CameraLightPanelSource? {
        let canUseFrames = hasActiveCaptureSession && settings.mode != .multiPhoto && !settings.usesMultiCamSession
        var frame: CameraSensorDriver.FrameSnapshot?
        if canUseFrames {
            let flowing = singlePreviewFrameDeliveryRequired(for: settings)
            let before = sensorDriver.currentFrameSnapshot()?.sequence
            if flowing, let current = sensorDriver.currentFrameSnapshot() {
                frame = current
            } else {
                if !flowing {
                    lightPanelRequestsPreviewFrame = true
                    refreshPreviewFrameDeliveryAfterControlChange()
                }
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, isLightPanelOpen, !isRecording else { return nil }
                    if let current = sensorDriver.currentFrameSnapshot(), current.sequence != before {
                        frame = current
                        break
                    }
                }
            }
        }
        let resolution = sensorDriver.orientationResolutionSnapshot
        let screenAngle = Double(previewRotationAngle(for: activeSensorRole))
        let rotation = resolution?.previewRotationDegrees ?? screenAngle
        let mirrored = resolution?.mirror ?? false
        let turn = CameraLightEffect.screenToPhotoTurn(
            captureRotationDegrees: cameraOrientationState.videoRotationAngle, previewRotationDegrees: screenAngle)
        let look = activePreviewLUT
        let lookAmount = previewLUTIntensity
        return await Task.detached(priority: .userInitiated) {
            Self.makeLightPanelSource(frame: frame, rotationDegrees: rotation, mirrored: mirrored,
                                      photoTurnDegrees: turn, look: look, lookAmount: lookAmount)
        }.value
    }

    nonisolated private static func makeLightPanelSource(
        frame: CameraSensorDriver.FrameSnapshot?, rotationDegrees: Double, mirrored: Bool,
        photoTurnDegrees: Int, look: CameraLUTItem?, lookAmount: Double
    ) -> CameraLightPanelSource? {
        let image: CIImage
        let origin: String
        let orientation: CGImagePropertyOrientation
        if let frame {
            image = screenOriented(CIImage(cvPixelBuffer: frame.pixelBuffer), clockwiseDegrees: rotationDegrees,
                                   mirrored: mirrored)
            origin = "preview"
            orientation = CameraLightEffect.orientation(forClockwiseTurn: photoTurnDegrees)
        } else if let data = UIImage(named: "LUTReference")?.pngData(),
                  let reference = CIImage(data: data, options: [.applyOrientationProperty: true]) {
            image = reference.transformed(by: CGAffineTransform(translationX: -reference.extent.minX,
                                                                y: -reference.extent.minY))
            origin = "reference"
            orientation = .up
        } else {
            return nil
        }
        let scale = min(1, 1_600 / max(image.extent.width, image.extent.height, 1))
        var still = scale < 1 ? image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : image
        still = still.transformed(by: CGAffineTransform(translationX: -still.extent.minX, y: -still.extent.minY))
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        if let look, !look.isIdentity, lookAmount > 0 {
            still = CameraLUTRenderer.filteredImage(still, item: look, intensity: lookAmount, colorSpace: space) ?? still
        }
        // Rendered once, so moving a value redraws only the effect, not the look.
        let bounds = CGRect(x: 0, y: 0, width: still.extent.width.rounded(.down), height: still.extent.height.rounded(.down))
        guard bounds.width > 1, bounds.height > 1,
              let cgImage = CameraGPUResources.context(.realtime).createCGImage(still, from: bounds, format: .RGBA8,
                                                                                colorSpace: space) else { return nil }
        return CameraLightPanelSource(image: CIImage(cgImage: cgImage), orientation: orientation, origin: origin)
    }

    /// Preview pixels turned the way the viewfinder turns them (AVFoundation angles are clockwise; Core
    /// Image is y-up), then mirrored when the viewfinder mirrors.
    nonisolated private static func screenOriented(_ image: CIImage, clockwiseDegrees: Double, mirrored: Bool) -> CIImage {
        var output = image
        let degrees = clockwiseDegrees.truncatingRemainder(dividingBy: 360)
        if degrees != 0 {
            output = output.transformed(by: CGAffineTransform(rotationAngle: -degrees * .pi / 180))
        }
        output = output.transformed(by: CGAffineTransform(translationX: -output.extent.minX, y: -output.extent.minY))
        if mirrored {
            output = output.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: output.extent.width, ty: 0))
        }
        return output
    }

    /// Draws the current effect on the panel's still. A change made while a draw is running is drawn right
    /// after it, so a held slider never queues more than one draw.
    func renderLightPanelStill() {
        guard isLightPanelOpen, !isRecording, let source = lightPanelSource else { return }
        lightPanelRenderRevision &+= 1
        guard !lightPanelRendering else { return }
        lightPanelRendering = true
        let revision = lightPanelRenderRevision
        let effect = photoLightAndCinemaEffect   // CINEMA1122
        Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                Self.drawLightPanelStill(source, effect: effect)
            }.value
            guard let self else { return }
            lightPanelRendering = false
            guard isLightPanelOpen, lightPanelSource?.id == source.id else { return }
            if let image { lightPanelStill = image }
            if lightPanelRenderRevision != revision { renderLightPanelStill() }
        }
    }

    nonisolated private static func drawLightPanelStill(_ source: CameraLightPanelSource,
                                                        effect: CameraLightEffect?) -> UIImage? {
        let lit = effect?.applyUpright(to: source.image, orientation: source.orientation) ?? source.image
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let cgImage = CameraGPUResources.context(.realtime).createCGImage(
            lit, from: source.image.extent, format: .RGBA8, colorSpace: space) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
