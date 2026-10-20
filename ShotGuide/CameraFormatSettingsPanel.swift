import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraInteractionKit
import CameraMediaProcessing
import CameraUI
import MultiCameraModes
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import VideoModes
import Foundation
import PhotosUI
import SwiftUI
import UIKit

// RFC0111006: format choices keep their original bindings, click-time policy and dismiss order.
struct CameraFormatSettingsPanel: View {
    @Binding var mode: CameraMode
    @Binding var settings: ShotGuideCaptureSettings
    @Binding var isRecording: Bool
    @Binding var isVideoFormatPopoverPresented: Bool
    @Binding var showLowPhotoResolutions: Bool
    let capability: CaptureCapability
    let outputIsPortrait: Bool
    let videoResolutionLabel: (CaptureVideoResolution) -> String
    let resolutionOnly: (String) -> String
    let notifySettingsChanged: () -> Void

    // Selectable video resolutions come from the active lens and mode policy.
    private var standardVideoFormats: [CameraFormat] {
        capability.formats.filter { $0.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled) }
    }

    private var videoResolutionChoices: [CaptureVideoResolution] {
        if mode == .video {
            // UIFMT1020B/E: everything this camera side offers, narrowed by the pinned aspect / frame rate.
            return formatTable.resolutions(pins: pins)
        }
        // Other modes use the observed active sensor's supported formats.
        let lensID = capability.activeVideoDeviceID
        let raw = standardVideoFormats
            .filter { lensID == nil || $0.deviceID == lensID }
            .map { CaptureVideoResolution(width: $0.width, height: $0.height) }
            .filter(\.atLeastHD720)
        return CaptureVideoResolution.sortedUnique(raw).reversed()
    }

    // Frame-rate choices for the active lens (video modes), high→low.
    private var videoFrameRateChoices: [Double] {
        if mode == .video {
            return formatTable.frameRates(pins: pins)
        }
        let lensID = capability.activeVideoDeviceID
        let matchingFormats = standardVideoFormats
            .filter { format in
                (lensID == nil || format.deviceID == lensID)
                    && (settings.videoResolution.isAutomatic
                        || sameVideoResolution(
                            CaptureVideoResolution(width: format.width, height: format.height),
                            settings.videoResolution
                        ))
            }
        let rates = matchingFormats
            .flatMap { [$0.minimumFrameRate, $0.maximumFrameRate] }
            .filter { $0.isFinite && $0 > 0 }
        let common: Set<Double> = [24, 25, 30, 60, 120, 240]
        return Set(rates.map { $0.rounded() }).union(common.filter { rate in
            matchingFormats.contains {
                $0.minimumFrameRate <= rate + 0.01 && $0.maximumFrameRate >= rate - 0.01
            }
        }).sorted(by: >)
    }

    @State private var showLowVideoResolutions = false
    // UIFMT1020E: filters the user has pinned in this menu (aspect, resolution, frame rate).
    @State private var pinnedAspect: CameraAspectRatio?
    @State private var pinnedResolution: CaptureVideoResolution?
    @State private var pinnedFrameRate: Double?

    private var formatTable: VideoFormatTable {
        VideoFormatTable(options: VideoCombinationFormatPolicy.unionOptions(settings: settings, capability: capability))
    }

    private var pins: VideoFormatTable.Pins {
        .init(aspect: pinnedAspect, resolution: pinnedResolution, frameRate: pinnedFrameRate)
    }

    private var currentSelection: VideoFormatTable.Selection {
        .init(resolution: settings.videoResolution, frameRate: settings.frameRate, aspect: settings.aspectRatio)
    }

    private func apply(_ selection: VideoFormatTable.Selection, switchLens: Bool = true) {
        settings.videoResolution = selection.resolution
        settings.frameRate = selection.frameRate
        // Horizon lock offers its own aspect set (4:3 / 1:1) and crops itself; never leave that set.
        if !settings.horizonLockMode.isEnabled { settings.aspectRatio = selection.aspect }
        if switchLens { switchLensForSelectedCombination() }
        notifySettingsChanged()
    }

    // A raster whose short side reaches 1080 (1920x1080, 1440x1080, 1080x1080 and larger) is mainstream.
    private static let mainVideoShortSideFloor = 1_080

    private func isMainVideoResolution(_ resolution: CaptureVideoResolution) -> Bool {
        min(resolution.width, resolution.height) >= Self.mainVideoShortSideFloor
    }

    private var mainVideoResolutionChoices: [CaptureVideoResolution] {
        videoResolutionChoices.filter(isMainVideoResolution)
    }

    private var lowVideoResolutionChoices: [CaptureVideoResolution] {
        videoResolutionChoices.filter { !isMainVideoResolution($0) }
    }

    @ViewBuilder
    private func videoResolutionRow(_ resolution: CaptureVideoResolution) -> some View {
        popoverRow(
            title: videoResolutionLabel(resolution),
            selected: sameVideoResolution(settings.videoResolution, resolution)
        ) {
            if mode == .video {
                selectVideoResolution(resolution)
                return
            }
            settings.videoResolution = resolution
            let maximumFrameRate: Double? = if mode == .video {
                // Prefer the best rate the current lens already records at this resolution;
                // fall back to any lens when it does not offer the resolution at all.
                VideoCombinationFormatPolicy.options(settings: settings, capability: capability)
                    .filter { sameVideoResolution($0.resolution, resolution) }
                    .map(\.frameRate).max()
                    ?? VideoCombinationFormatPolicy.unionOptions(settings: settings, capability: capability)
                        .filter { sameVideoResolution($0.resolution, resolution) }
                        .map(\.frameRate).max()
            } else {
                standardVideoFormats.filter({
                    (capability.activeVideoDeviceID == nil
                        || $0.deviceID == capability.activeVideoDeviceID)
                        && sameVideoResolution(
                            CaptureVideoResolution(width: $0.width, height: $0.height),
                            resolution
                        )
                }).map(\.maximumFrameRate).filter({ $0.isFinite && $0 > 0 }).max()
            }
            if let highest = maximumFrameRate {
                settings.frameRate = highest
            }
            switchLensForSelectedCombination()
            notifySettingsChanged()
        }
        .accessibilityIdentifier("shotguide.camera.videoResolution.\(resolution.rawValue)")
    }

    // UIFMT1020F: only native aspects are offered, so a stored aspect this camera cannot record natively
    // (for example 1:1 on the rear camera) moves to the nearest native one.
    private func normalizeVideoAspectToNative() {
        guard mode == .video, !settings.horizonLockMode.isEnabled else { return }
        let native = formatTable.aspects(pins: .init())
        guard !native.isEmpty, !native.contains(settings.aspectRatio), let first = native.first else { return }
        // Opening the menu must not move the camera: no lens switch here.
        apply(formatTable.selecting(aspect: first, current: currentSelection), switchLens: false)
    }

    private func selectVideoResolution(_ resolution: CaptureVideoResolution) {
        if let pinned = pinnedResolution, sameVideoResolution(pinned, resolution) {
            pinnedResolution = nil
            return
        }
        pinnedResolution = resolution
        apply(formatTable.selecting(resolution: resolution, current: currentSelection))
    }

    private func selectVideoFrameRate(_ rate: Double) {
        if let pinned = pinnedFrameRate, Int(pinned.rounded()) == Int(rate.rounded()) {
            pinnedFrameRate = nil
            return
        }
        pinnedFrameRate = rate
        apply(formatTable.selecting(frameRate: rate, current: currentSelection))
    }

    private func selectVideoAspect(_ aspect: CameraAspectRatio) {
        if pinnedAspect == aspect {
            pinnedAspect = nil
            return
        }
        pinnedAspect = aspect
        apply(formatTable.selecting(aspect: aspect, current: currentSelection))
    }

    // UIFMT1020B: a combination the current lens cannot record (e.g. 4K 120 on the combined
    // multi-lens camera) is recorded on the single lens that offers it.
    private func switchLensForSelectedCombination() {
        guard mode == .video,
              let lens = VideoCombinationFormatPolicy.lensSupporting(
                resolution: settings.videoResolution, frameRate: settings.frameRate,
                settings: settings, capability: capability) else { return }
        settings.lensID = lens.id
        settings.zoomFactor = lens.minimumZoomFactor
    }

    // Unified format popover: Resolution + Aspect + (video) Frame rate.
    var body: some View {
        let isVideo = mode.requiresVideoRecording && !settings.usesMultiCamSession
        return VStack(spacing: 0) {
            popoverSectionHeader(cameraUIString("camera.menu.resolution"))
            if isVideo {
                ForEach(mainVideoResolutionChoices, id: \.self) { resolution in
                    videoResolutionRow(resolution)
                }
                if lowVideoResolutionChoices.count == 1, let only = lowVideoResolutionChoices.first {
                    videoResolutionRow(only)   // a single low raster is not worth a fold
                } else if lowVideoResolutionChoices.count > 1 {
                    // UIFMT1020D: rasters under 1080 on the short side (1280x720 and below) are folded away.
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { showLowVideoResolutions.toggle() }
                    } label: {
                        HStack {
                            Text("Lower Resolutions").font(.system(size: 15))
                            Spacer()
                            Image(systemName: showLowVideoResolutions ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shotguide.camera.videoResolution.lowMore")
                    if showLowVideoResolutions
                        || lowVideoResolutionChoices.contains(where: { sameVideoResolution(settings.videoResolution, $0) }) {
                        ForEach(lowVideoResolutionChoices, id: \.self) { resolution in
                            videoResolutionRow(resolution)
                        }
                    }
                }
            } else {
                let photoStandard = capability.supportedPhotoResolutions.filter(\.atLeastHD1080)
                let photoLow = capability.supportedPhotoResolutions.filter { !$0.atLeastHD1080 }
                ForEach(photoStandard, id: \.self) { resolution in
                    popoverRow(
                        title: resolutionOnly(resolution.displayLabel(portrait: outputIsPortrait)),
                        selected: settings.photoResolution == resolution
                    ) {
                        settings.photoResolution = resolution
                        notifySettingsChanged()
                    }
                    .accessibilityIdentifier("shotguide.camera.photoResolution.\(resolution.rawValue)")
                }
                if !photoLow.isEmpty {
                    // Sub-1080 photo resolutions are collapsed under a
                    // "Low Resolution" more-view so they don't clutter the list.
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { showLowPhotoResolutions.toggle() }
                    } label: {
                        HStack {
                            Text("Low Resolution").font(.system(size: 15))
                            Spacer()
                            Image(systemName: showLowPhotoResolutions ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shotguide.camera.photoResolution.lowMore")
                    if showLowPhotoResolutions {
                        ForEach(photoLow, id: \.self) { resolution in
                            popoverRow(
                                title: resolutionOnly(resolution.displayLabel(portrait: outputIsPortrait)),
                                selected: settings.photoResolution == resolution
                            ) {
                                settings.photoResolution = resolution
                                notifySettingsChanged()
                            }
                            .accessibilityIdentifier("shotguide.camera.photoResolution.\(resolution.rawValue)")
                        }
                    }
                }
            }

            Divider().overlay(.white.opacity(0.15))
            popoverSectionHeader("Aspect Ratio")
            ForEach(settings.horizonLockMode.isEnabled
                    ? (mode == .video ? [.fourByThree, .oneByOne] : [.fourByThree])
                    : (mode == .video && isVideo
                        ? formatTable.aspects(pins: pins)
                        : CameraAspectRatio.allCases)) { ratio in
                popoverRow(title: ratio.rawValue, selected: settings.aspectRatio == ratio) {
                    if mode == .video, isVideo, !settings.horizonLockMode.isEnabled {
                        selectVideoAspect(ratio)
                        return
                    }
                    settings.aspectRatio = ratio
                    notifySettingsChanged()
                }
                .accessibilityIdentifier("shotguide.camera.aspect.\(ratio.rawValue)")
            }

            if isVideo, !videoFrameRateChoices.isEmpty {
                Divider().overlay(.white.opacity(0.15))
                popoverSectionHeader("Frame Rate")
                ForEach(videoFrameRateChoices, id: \.self) { rate in
                    popoverRow(
                        title: "\(Int(rate)) FPS",
                        selected: Int(settings.frameRate) == Int(rate)
                    ) {
                        if mode == .video {
                            selectVideoFrameRate(rate)
                            return
                        }
                        settings.frameRate = rate
                        switchLensForSelectedCombination()
                        notifySettingsChanged()
                    }
                    .accessibilityIdentifier("shotguide.camera.frameRate.\(Int(rate))")
                }
            }
        }
        .foregroundStyle(.white)
        .onAppear { normalizeVideoAspectToNative() }
    }

    private func sameVideoResolution(_ a: CaptureVideoResolution, _ b: CaptureVideoResolution) -> Bool {
        max(a.width, a.height) == max(b.width, b.height)
            && min(a.width, a.height) == min(b.width, b.height)
    }

    private func popoverSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
    }

    private func popoverRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            isVideoFormatPopoverPresented = false
        } label: {
            HStack {
                Text(title).font(.system(size: 15))
                Spacer()
                if selected { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isRecording)
    }

}
