@preconcurrency import AVFoundation
import CameraCore
import CameraPreviewKit
import CameraUI
import CoreImage
import ImagePipeline
import MultiPhotoModeRuntime
import LUTKit
import MetalKit
import QuartzCore
import SwiftUI
import UIKit
import CameraQualityRender

// REFACTOR1116: Metal surface coordinator moved out of MultiPhotoPreview.swift unchanged.
final class MultiPhotoPreviewSurfaceCoordinator: NSObject, ObservableObject,
    MTKViewDelegate, @unchecked Sendable {
    private final class SurfaceFrame {
        let pixelBuffer: CVPixelBuffer
        let metalTexture: CVMetalTexture
        let texture: MTLTexture
        let sourceColorSpace: CGColorSpace
        let colorProfile: CameraVideoColorProfile
        let identity: MultiPhotoPreviewFrameIdentity
        let receivedUptimeNanoseconds: UInt64
        let orientationResolution: CameraOrientationResolution

        init(
            pixelBuffer: CVPixelBuffer,
            metalTexture: CVMetalTexture,
            texture: MTLTexture,
            identity: MultiPhotoPreviewFrameIdentity,
            receivedUptimeNanoseconds: UInt64,
            orientationResolution: CameraOrientationResolution,
            fallbackColorSpace: CGColorSpace
        ) {
            self.pixelBuffer = pixelBuffer
            self.metalTexture = metalTexture
            self.texture = texture
            let colorProfile = CameraVideoColorProfile.read(from: pixelBuffer)
            self.colorProfile = colorProfile
            self.sourceColorSpace = CameraVideoColorProfile.sourceColorSpace(
                for: pixelBuffer,
                profile: colorProfile
            )
                ?? fallbackColorSpace
            self.identity = identity
            self.receivedUptimeNanoseconds = receivedUptimeNanoseconds
            self.orientationResolution = orientationResolution
        }
    }

    private struct SurfaceSlot {
        var front: SurfaceFrame?
        var back: SurfaceFrame?
        var swapGate = MultiPhotoPreviewFrameSwapGate()
        var latestSourceGeneration: UInt64?
        var latestOrientationEpoch: UInt64?
        var inputFrameCount = 0
        var swappedFrameCount = 0
        var repeatedFrameCount = 0
        var regressedPTSCount = 0
        var previousGenerationCount = 0
        var previousOrientationEpochCount = 0
        var emptyTextureCount = 0
        var blackFrameCount = 0
        var needsDraw = false
    }

    private final class WeakMetalView {
        weak var view: MTKView?
        var role: MultiCameraRole
        var targetAspectRatio: CGFloat?

        init(view: MTKView, role: MultiCameraRole, targetAspectRatio: CGFloat?) {
            self.view = view
            self.role = role
            self.targetAspectRatio = targetAspectRatio
        }
    }

    @Published private(set) var availableRoles = Set<MultiCameraRole>()
    @Published private(set) var sourceAspectRatios: [MultiCameraRole: CGFloat] = [:]
    @Published private(set) var orientationResolutions: [MultiCameraRole: CameraOrientationResolution] = [:]
    @Published private(set) var reliabilityValue =
        "windows=0;swaps=0;repeat=0;regress=0;oldgen=0;oldepoch=0;empty=0;black=0;missed=0;renderFailures=0"

    private let stateLock = NSLock()
    private let device: MTLDevice?
    private let imageContext: CIContext?
    private let commandQueue: MTLCommandQueue?
    private var textureCache: CVMetalTextureCache?
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()
    private weak var service: MultiPhotoCaptureService?
    private var displayLink: CADisplayLink?
    private var slots: [MultiCameraRole: SurfaceSlot] = [:]
    private var views: [ObjectIdentifier: WeakMetalView] = [:]
    private var lastDisplayTimestamp: CFTimeInterval?
    private var metricsStartedUptime = DispatchTime.now().uptimeNanoseconds
    private var displayTickCount = 0
    private var missedDisplayDeadlineCount = 0
    private var displayIntervalNanosecondsTotal: UInt64 = 0
    private var renderLatencySamplesMilliseconds: [Double] = []
    private var renderFailureCount = 0
    private var metricWindowCount = 0
    private var cumulativeSwapCount = 0
    private var cumulativeRepeatedFrameCount = 0
    private var cumulativeRegressedPTSCount = 0
    private var cumulativePreviousGenerationCount = 0
    private var cumulativePreviousOrientationEpochCount = 0
    private var cumulativeEmptyTextureCount = 0
    private var cumulativeBlackFrameCount = 0
    private var cumulativeMissedDisplayDeadlineCount = 0
    private var cumulativeRenderFailureCount = 0
    private var lutItem: CameraLUTItem?
    private var lutIntensity = 0.0
    private var preparedLUTCubeData: CameraPreparedLUTCube?
    /// MERGEADJ1113: straightens the ultra-wide feed while the merge preview shows it; `nil` = off.
    private var mergeUltraWideDistortion: ResolvedLensDistortion?
    /// MERGEZOOM1113: what the ultra-wide view draws while the adjust panel is open. Both rectangles are
    /// unit rectangles of that view as it is laid out at 1x, top-left origin.
    struct MergeDrawViewport: Equatable {
        /// The part of the 1x view drawn across the whole view (the unit square at 1x).
        var region: CGRect
        /// Where the wide feed sits; it is drawn by the ultra-wide view so both zoom as one picture.
        var wideRect: CGRect?
    }
    private var mergeDrawViewport: MergeDrawViewport?
    /// MERGEPREV1119: where the wide sits in the ultra-wide picture, as the preview lays it out; `nil` outside
    /// the merge preview. The alignment is measured from the live feeds for this footprint.
    struct MergeFootprint: Equatable {
        /// Centre of the wide from the ultra-wide's centre: fraction of its width (x right), of its height (y up).
        var offsetX: Double
        var offsetY: Double
        /// Footprint width as a fraction of the ultra-wide's width times the zoom ratio.
        var scale: Double
        var zoomRatio: Double
        var manuallyAdjusted: Bool
    }
    private var mergeFootprint: MergeFootprint?
    private var mergeAlignment: LensPairAlignment?
    private var mergeAlignmentMisses = 0
    /// The last few measurements; the drawn alignment follows their median, so one odd measurement does not move the picture.
    private var mergeAlignmentHistory: [LensPairAlignment] = []
    private var mergeAlignmentTask: Task<Void, Never>?
    /// MERGEPREV1119: the drawn alignment's homography, for the wide view laid over the ultra-wide (the ultra-wide
    /// itself is not moved, so the picture does not breathe). Long-side units of the ultra-wide, y down.
    @Published private(set) var mergeWideHomography: [Double]?
    private func publishMergeWideHomography(_ homography: [Double]?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.mergeWideHomography != homography else { return }
            self.mergeWideHomography = homography
        }
    }
    private lazy var mergeAlignmentCore = WideExtendedCompositionCore(context: imageContext)

    override init() {
        // HWPATH-H3: shared device, realtime context and texture cache; own command queue.
        let resources = CameraGPUResources.shared
        self.device = resources?.device
        imageContext = resources.map { _ in CameraGPUResources.context(.realtime) }
        commandQueue = resources?.makeCommandQueue(label: "MultiPhotoPreview")
        textureCache = resources?.textureCache
        super.init()
    }

    func connect(
        to service: MultiPhotoCaptureService,
        lutItem: CameraLUTItem?,
        intensity: Double
    ) {
        guard self.service !== service else { return }
        disconnect(from: self.service)
        self.service = service
        setLUT(item: lutItem, intensity: intensity)
        guard device != nil, textureCache != nil else {
            CameraDiagnostics.shared.record("multi_photo_gpu_surface_unavailable")
            return
        }
        service.previewPixelFrameHandler = { [weak self] role, frame in
            self?.receive(frame, for: role)
        }
        let link = CADisplayLink(target: self, selector: #selector(displayTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 15,
            maximum: 15,
            preferred: 15
        )
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func setLUT(item: CameraLUTItem?, intensity: Double) {
        let clampedIntensity = min(max(intensity, 0), 1)
        let changed = stateLock.withLock {
            lutItem?.id != item?.id || lutIntensity != clampedIntensity
        }
        guard changed else { return }
        let prepared = item.flatMap { CameraLUTRenderer.prepareCubeData(for: $0) }
        CameraDiagnostics.shared.record("multi_photo_lut_preview_changed", fields: [
            "lut": item?.id ?? "none",
            "intensity": String(format: "%.3f", clampedIntensity),
            "redraw_retained_frames": "true"
        ])
        stateLock.withLock {
            lutItem = item
            lutIntensity = clampedIntensity
            preparedLUTCubeData = prepared
            for role in MultiCameraRole.allCases {
                guard var slot = slots[role], slot.front != nil else { continue }
                slot.needsDraw = true
                slots[role] = slot
            }
        }
    }

    /// MERGEADJ1113: `nil` or values that change nothing cost nothing in `draw`.
    func setMergeUltraWideDistortion(_ distortion: ResolvedLensDistortion?) {
        let effective = distortion.flatMap { $0.isIdentity ? nil : $0 }
        stateLock.withLock {
            guard mergeUltraWideDistortion != effective else { return }
            mergeUltraWideDistortion = effective
            mergeAlignment = nil
            publishMergeWideHomography(nil)
            mergeAlignmentMisses = 0
            mergeAlignmentHistory = []
            guard var slot = slots[.backUltraWide], slot.front != nil else { return }
            slot.needsDraw = true
            slots[.backUltraWide] = slot
        }
    }

    /// MERGEZOOM1113: `nil` = the ultra-wide view draws only its own feed, as always.
    func setMergeDrawViewport(_ viewport: MergeDrawViewport?) {
        stateLock.withLock {
            guard mergeDrawViewport != viewport else { return }
            mergeDrawViewport = viewport
            guard var slot = slots[.backUltraWide], slot.front != nil else { return }
            slot.needsDraw = true
            slots[.backUltraWide] = slot
        }
    }

    /// MERGEPREV1119: the alignment is measured every couple of seconds while a footprint is set, and starts
    /// over when the footprint or the straightening changes (the picture it was measured on is gone).
    func setMergeFootprint(_ footprint: MergeFootprint?) {
        stateLock.withLock {
            guard mergeFootprint != footprint else { return }
            // The zoom ratio is read again every second and moves in the fourth digit: a footprint that moved
            // less than this keeps what was measured.
            if let old = mergeFootprint, let footprint,
               abs(old.offsetX - footprint.offsetX) < 0.005, abs(old.offsetY - footprint.offsetY) < 0.005,
               abs(old.scale / footprint.scale - 1) < 0.01, old.manuallyAdjusted == footprint.manuallyAdjusted {
                mergeFootprint = footprint
                return
            }
            mergeFootprint = footprint
            mergeAlignment = nil
            publishMergeWideHomography(nil)
            mergeAlignmentMisses = 0
            mergeAlignmentHistory = []
            if var slot = slots[.backUltraWide], slot.front != nil {
                slot.needsDraw = true
                slots[.backUltraWide] = slot
            }
            mergeAlignmentTask?.cancel()
            mergeAlignmentTask = nil
            guard footprint != nil else { return }
            mergeAlignmentTask = Task.detached(priority: .utility) { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                while !Task.isCancelled {
                    self?.measureMergeAlignment()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }

    /// The feed as the merge preview shows it before the look: colour, straightening, turn. No look, so the
    /// two feeds are compared as they are.
    private static func mergeComparisonImage(_ frame: SurfaceFrame, distortion: ResolvedLensDistortion?) -> CIImage {
        let colorPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: frame.colorProfile, usesVideoColorProfile: false,
            supportsExtendedDynamicRangeContent: false
        )
        var image = CameraPreviewDisplayColorPlan.previewImage(
            from: frame.pixelBuffer, profile: frame.colorProfile, toneMapHDRInput: colorPlan.toneMapHDRInput
        )
        if let distortion, !image.extent.isInfinite,
           let corrected = LensDistortionImageCorrection.undistorted(
               image, distortion, exifOrientation: image.extent.width >= image.extent.height ? 1 : 6
           ) {
            image = corrected.image
        }
        return orientedImage(image, transform: frame.orientationResolution.previewTransform)
    }

    private func measureMergeAlignment() {
        let state: (MergeFootprint, ResolvedLensDistortion?, SurfaceFrame, SurfaceFrame)? = stateLock.withLock {
            guard let footprint = mergeFootprint,
                  let ultra = slots[.backUltraWide]?.front, let wide = slots[.backWide]?.front else { return nil }
            return (footprint, mergeUltraWideDistortion, ultra, wide)
        }
        guard let (footprint, distortion, ultraFrame, wideFrame) = state else { return }
        let found = mergeAlignmentCore.measurePreviewAlignment(
            wide: Self.mergeComparisonImage(wideFrame, distortion: nil),
            ultraWide: Self.mergeComparisonImage(ultraFrame, distortion: distortion),
            zoomRatio: footprint.zoomRatio,
            centreOffsetX: footprint.offsetX, centreOffsetY: footprint.offsetY,
            footprintScale: footprint.scale, manuallyAdjusted: footprint.manuallyAdjusted
        )
        CameraDiagnostics.shared.record("merge_preview_alignment", fields: [
            "applied": found == nil ? "false" : "true",
            "model": found?.model.rawValue ?? "none",
            "k1_delta": String(format: "%.4f", found?.k1Delta ?? 0),
            "rotation_deg": String(format: "%.3f", found?.rotationDegrees ?? 0),
            "matches": String(found?.usedMatches ?? 0),
            "footprint_scale": String(format: "%.4f", footprint.scale),
            "manual": String(footprint.manuallyAdjusted),
            "drawn_k1": String(format: "%.4f", stateLock.withLock { mergeAlignment?.k1Delta ?? 0 }),
            "drawn_rotation_deg": String(format: "%.3f", stateLock.withLock { mergeAlignment?.rotationDegrees ?? 0 })
        ])
        stateLock.withLock {
            // The footprint moved while this was measured: the result belongs to a picture that is gone.
            // A measurement from a loop that was stopped (the footprint moved a lot) belongs to a picture that is gone.
            guard !Task.isCancelled, mergeFootprint != nil else { return }
            let previous = mergeAlignment
            if let found {
                mergeAlignmentMisses = 0
                mergeAlignmentHistory.append(found)
                if mergeAlignmentHistory.count > 5 { mergeAlignmentHistory.removeFirst() }
                // The median of the last few, then a quarter of the way to it from what is drawn.
                let target = Self.median(of: mergeAlignmentHistory)
                // A change too small to see (under ~1.5 px on a 1100 px screen) is not drawn: the picture
                // would otherwise breathe with every measurement.
                if let previous, Self.largestMove(from: previous, to: target) < Self.visibleMove {
                    mergeAlignment = previous
                } else {
                    mergeAlignment = previous.map { Self.blended($0, target, weight: 0.25) } ?? target
                }
            } else {
                // A scene with nothing to match says nothing about the lenses: what was measured stays drawn
                // (it is cleared only when the footprint or the straightening changes).
                mergeAlignmentMisses += 1
            }
            guard mergeAlignment != previous else { return }
            publishMergeWideHomography(mergeAlignment?.homography)
        }
    }

    /// Long-side units; 0.0015 of the ultra-wide's long side.
    private static let visibleMove = 0.0015

    /// How far the alignment moves the ultra-wide's centre, corners and edge middles, long-side units.
    private static func largestMove(from a: LensPairAlignment, to b: LensPairAlignment) -> Double {
        var largest = 0.0
        for x in [-0.5, 0, 0.5] {
            for y in [-0.375, 0, 0.375] {
                let p = LensPairAlignmentFitter.predicted(x, y, homography: a.homography, k1: a.k1Delta)
                let q = LensPairAlignmentFitter.predicted(x, y, homography: b.homography, k1: b.k1Delta)
                largest = max(largest, ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)).squareRoot())
            }
        }
        return largest
    }

    /// `old` moved `weight` of the way to `new`.
    private static func blended(_ old: LensPairAlignment, _ new: LensPairAlignment, weight: Double) -> LensPairAlignment {
        LensPairAlignment(
            model: new.model,
            homography: zip(old.homography, new.homography).map { $0 + ($1 - $0) * weight },
            k1Delta: old.k1Delta + (new.k1Delta - old.k1Delta) * weight,
            rmsResidualBefore: new.rmsResidualBefore, rmsResidual: new.rmsResidual,
            usedMatches: new.usedMatches, rejectedMatches: new.rejectedMatches, reason: new.reason
        )
    }

    /// Entry by entry median of the homographies and of k1.
    private static func median(of alignments: [LensPairAlignment]) -> LensPairAlignment {
        func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let last = alignments[alignments.count - 1]
        return LensPairAlignment(
            model: last.model,
            homography: (0..<9).map { index in middle(alignments.map { $0.homography[index] }) },
            k1Delta: middle(alignments.map(\.k1Delta)),
            rmsResidualBefore: last.rmsResidualBefore, rmsResidual: last.rmsResidual,
            usedMatches: last.usedMatches, rejectedMatches: last.rejectedMatches, reason: last.reason
        )
    }

    func disconnect(from service: MultiPhotoCaptureService?) {
        guard self.service != nil else { return }
        if service === self.service {
            service?.previewPixelFrameHandler = nil
        }
        displayLink?.invalidate()
        displayLink = nil
        self.service = nil
        stateLock.lock()
        slots.removeAll(keepingCapacity: false)
        views.removeAll(keepingCapacity: false)
        lutItem = nil
        lutIntensity = 0
        preparedLUTCubeData = nil
        mergeUltraWideDistortion = nil
        mergeDrawViewport = nil
        mergeFootprint = nil
        mergeAlignment = nil
        mergeAlignmentTask?.cancel()
        mergeAlignmentTask = nil
        stateLock.unlock()
        mergeWideHomography = nil
        availableRoles.removeAll(keepingCapacity: false)
        sourceAspectRatios.removeAll(keepingCapacity: false)
        orientationResolutions.removeAll(keepingCapacity: false)
        lastDisplayTimestamp = nil
        metricsStartedUptime = DispatchTime.now().uptimeNanoseconds
        displayTickCount = 0
        displayIntervalNanosecondsTotal = 0
        renderLatencySamplesMilliseconds.removeAll(keepingCapacity: false)
        renderFailureCount = 0
        metricWindowCount = 0
        cumulativeSwapCount = 0
        cumulativeRepeatedFrameCount = 0
        cumulativeRegressedPTSCount = 0
        cumulativePreviousGenerationCount = 0
        cumulativePreviousOrientationEpochCount = 0
        cumulativeEmptyTextureCount = 0
        cumulativeBlackFrameCount = 0
        cumulativeMissedDisplayDeadlineCount = 0
        cumulativeRenderFailureCount = 0
        reliabilityValue =
            "windows=0;swaps=0;repeat=0;regress=0;oldgen=0;oldepoch=0;empty=0;black=0;missed=0;renderFailures=0"
        if let textureCache { CVMetalTextureCacheFlush(textureCache, 0) }
    }

    func setDisplayActive(_ active: Bool) {
        displayLink?.isPaused = !active
        guard active else { return }
        stateLock.withLock {
            lastDisplayTimestamp = nil
            metricsStartedUptime = DispatchTime.now().uptimeNanoseconds
            displayTickCount = 0
            missedDisplayDeadlineCount = 0
            displayIntervalNanosecondsTotal = 0
            renderLatencySamplesMilliseconds.removeAll(keepingCapacity: true)
            renderFailureCount = 0
        }
    }

    func register(
        _ view: MTKView,
        for role: MultiCameraRole,
        targetAspectRatio: CGFloat?
    ) {
        view.device = device
        view.delegate = self
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        if let layer = view.layer as? CAMetalLayer {
            layer.colorspace = colorSpace
            layer.wantsExtendedDynamicRangeContent = false
        }
        view.enableSetNeedsDisplay = false
        view.isPaused = true
        view.autoResizeDrawable = true
        view.backgroundColor = .black
        stateLock.withLock {
            if let reference = views[ObjectIdentifier(view)] {
                // SwiftUI reuses a tile view when the user swaps its sensor.
                reference.role = role
                reference.targetAspectRatio = targetAspectRatio
            } else {
                views[ObjectIdentifier(view)] = WeakMetalView(
                    view: view,
                    role: role,
                    targetAspectRatio: targetAspectRatio
                )
            }
            var slot = slots[role] ?? SurfaceSlot()
            slot.needsDraw = slot.front != nil
            slots[role] = slot
        }
    }

    func unregister(_ view: MTKView) {
        _ = stateLock.withLock {
            views.removeValue(forKey: ObjectIdentifier(view))
        }
        view.delegate = nil
    }

    private func receive(_ frame: MultiPhotoPreviewPixelFrame, for role: MultiCameraRole) {
        guard let textureCache else {
            service?.requestPreviewJPEGFallback(for: role)
            return
        }
        let pixelBuffer = frame.pixelBuffer
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            service?.requestPreviewJPEGFallback(for: role)
            stateLock.withLock {
                var slot = slots[role] ?? SurfaceSlot()
                slot.emptyTextureCount += 1
                slots[role] = slot
            }
            return
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        if isZeroFilledFrame(pixelBuffer, width: width, height: height) {
            // A valid camera image can be completely black in a dark scene.
            // Keep the BGRA frame on the normal Metal path so a dark sensor
            // does not get reported as an unavailable preview surface.
            stateLock.withLock {
                var slot = slots[role] ?? SurfaceSlot()
                slot.blackFrameCount += 1
                slots[role] = slot
            }
        }
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &cvTexture
        )
        guard status == kCVReturnSuccess,
              let cvTexture,
              let texture = CVMetalTextureGetTexture(cvTexture) else {
            service?.requestPreviewJPEGFallback(for: role)
            stateLock.withLock {
                var slot = slots[role] ?? SurfaceSlot()
                slot.emptyTextureCount += 1
                slots[role] = slot
            }
            return
        }
        let candidate = SurfaceFrame(
            pixelBuffer: pixelBuffer,
            metalTexture: cvTexture,
            texture: texture,
            identity: MultiPhotoPreviewFrameIdentity(
                generation: frame.sourceGeneration,
                presentationTimestampNanoseconds: frame.presentationTimestamp.nanoseconds
            ),
            receivedUptimeNanoseconds: frame.receivedUptimeNanoseconds,
            orientationResolution: frame.orientationResolution,
            fallbackColorSpace: colorSpace
        )
        var accepted = false
        var colorProfileReport: [String: String]?
        stateLock.withLock {
            var slot = slots[role] ?? SurfaceSlot()
            if let latestSourceGeneration = slot.latestSourceGeneration,
               candidate.identity.generation < latestSourceGeneration {
                slot.previousGenerationCount += 1
                slots[role] = slot
                return
            }
            let candidateOrientationEpoch = candidate.orientationResolution.orientationEpoch
            if let latestOrientationEpoch = slot.latestOrientationEpoch,
               candidateOrientationEpoch < latestOrientationEpoch {
                slot.previousOrientationEpochCount += 1
                slots[role] = slot
                return
            }
            if slot.latestSourceGeneration != candidate.identity.generation {
                slot.latestSourceGeneration = candidate.identity.generation
                slot.swapGate = MultiPhotoPreviewFrameSwapGate()
                slot.back = nil
            }
            if slot.latestOrientationEpoch != candidateOrientationEpoch {
                slot.latestOrientationEpoch = candidateOrientationEpoch
                slot.back = nil
            }
            slot.inputFrameCount += 1
            let reference = slot.back?.identity ?? slot.front?.identity
            let decision = MultiPhotoPreviewFrameSwapGate(displayed: reference)
                .decision(for: candidate.identity)
            switch decision {
            case .accept:
                let previousProfile = slot.back?.colorProfile ?? slot.front?.colorProfile
                slot.back = candidate
                accepted = true
                if previousProfile != candidate.colorProfile {
                    let input = candidate.colorProfile.colorContract.input
                    let output = candidate.colorProfile.sdrPreviewColorContract.output
                    colorProfileReport = [
                        "role": role.rawValue,
                        "color_primaries": candidate.colorProfile.colorPrimaries,
                        "transfer_function": candidate.colorProfile.transferFunction,
                        "ycbcr_matrix": candidate.colorProfile.yCbCrMatrix,
                        "input_gamut": input.gamut.rawValue,
                        "input_dynamic_range": input.dynamicRange.rawValue,
                        "input_bit_depth": String(input.bitDepth.rawValue),
                        "source_color_space": candidate.sourceColorSpace.name
                            .map(String.init(describing:)) ?? "display_p3_fallback",
                        "tone_map_hdr_to_sdr": String(input.dynamicRange == .hdr),
                        "output_gamut": output.gamut.rawValue,
                        "output_dynamic_range": output.dynamicRange.rawValue,
                        "lut": lutItem?.id ?? "none",
                        "lut_intensity": String(format: "%.3f", lutIntensity)
                    ]
                }
            case .repeatedFrame:
                slot.repeatedFrameCount += 1
            case .presentationTimestampRegressed:
                slot.regressedPTSCount += 1
            case .previousGeneration:
                slot.previousGenerationCount += 1
            }
            slots[role] = slot
        }
        if accepted {
            service?.clearPreviewJPEGFallback(for: role)
        }
        if let colorProfileReport {
            CameraDiagnostics.shared.record(
                "multi_photo_preview_color_contract_changed",
                fields: colorProfileReport
            )
        }
    }

    @objc private func displayTick(_ link: CADisplayLink) {
        let now = DispatchTime.now().uptimeNanoseconds
        var viewsToDraw: [MTKView] = []
        var rolesToDraw = Set<MultiCameraRole>()
        var newAvailableRoles = Set<MultiCameraRole>()
        var newAspectRatios: [MultiCameraRole: CGFloat] = [:]
        var newOrientationResolutions: [MultiCameraRole: CameraOrientationResolution] = [:]
        var reportFields: [String: String]?
        var newReliabilityValue: String?

        stateLock.lock()
        displayTickCount += 1
        if let previous = lastDisplayTimestamp {
            let interval = max(0, link.timestamp - previous)
            let intervalNanoseconds = UInt64((interval * 1_000_000_000).rounded())
            displayIntervalNanosecondsTotal += intervalNanoseconds
            let expected = max(1 / 120, link.targetTimestamp - link.timestamp)
            if interval > expected * 1.5 + 0.002 {
                missedDisplayDeadlineCount += 1
            }
        }
        lastDisplayTimestamp = link.timestamp

        for role in MultiCameraRole.allCases {
            var slot = slots[role] ?? SurfaceSlot()
            if let back = slot.back {
                switch slot.swapGate.commit(back.identity) {
                case .accept:
                    slot.front = back
                    slot.back = nil
                    slot.swappedFrameCount += 1
                    slot.needsDraw = true
                case .repeatedFrame:
                    slot.repeatedFrameCount += 1
                    slot.back = nil
                case .presentationTimestampRegressed:
                    slot.regressedPTSCount += 1
                    slot.back = nil
                case .previousGeneration:
                    slot.previousGenerationCount += 1
                    slot.back = nil
                }
            }
            if let front = slot.front {
                newAvailableRoles.insert(role)
                newOrientationResolutions[role] = front.orientationResolution
                newAspectRatios[role] = front.orientationResolution.previewTransform.displayAspectRatio(
                    sourceWidth: front.texture.width,
                    sourceHeight: front.texture.height
                )
                if slot.needsDraw {
                    rolesToDraw.insert(role)
                    slot.needsDraw = false
                }
            }
            slots[role] = slot
        }
        // MERGEZOOM1113: the ultra-wide view draws the wide feed too while the adjust panel is open.
        if mergeDrawViewport?.wideRect != nil, rolesToDraw.contains(.backWide) {
            rolesToDraw.insert(.backUltraWide)
        }
        views = views.filter { $0.value.view != nil }
        viewsToDraw = views.values.compactMap { reference in
            rolesToDraw.contains(reference.role) ? reference.view : nil
        }

        if now - metricsStartedUptime >= 1_000_000_000 {
            let elapsed = max(1, now - metricsStartedUptime)
            let displayFPS = Double(displayTickCount) * 1_000_000_000 / Double(elapsed)
            let averageDisplayInterval = displayTickCount > 1
                ? Double(displayIntervalNanosecondsTotal) / Double(displayTickCount - 1) / 1_000_000
                : 0
            let renderSamples = renderLatencySamplesMilliseconds.sorted()
            func percentile(_ value: Double) -> Double {
                guard !renderSamples.isEmpty else { return 0 }
                let index = min(
                    max(Int(ceil(Double(renderSamples.count) * value)) - 1, 0),
                    renderSamples.count - 1
                )
                return renderSamples[index]
            }
            let roleMetrics = MultiCameraRole.allCases.map { role -> String in
                let slot = slots[role] ?? SurfaceSlot()
                let cacheAge = slot.front.map {
                    Double(now - $0.receivedUptimeNanoseconds) / 1_000_000
                } ?? -1
                return [
                    role.rawValue,
                    "in=\(slot.inputFrameCount)",
                    "swap=\(slot.swappedFrameCount)",
                    "repeat=\(slot.repeatedFrameCount)",
                    "regress=\(slot.regressedPTSCount)",
                    "oldgen=\(slot.previousGenerationCount)",
                    "oldepoch=\(slot.previousOrientationEpochCount)",
                    "empty=\(slot.emptyTextureCount)",
                    "black=\(slot.blackFrameCount)",
                    String(format: "age=%.1f", cacheAge)
                ].joined(separator: ":")
            }.joined(separator: ";")
            metricWindowCount += 1
            cumulativeSwapCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.swappedFrameCount ?? 0)
            }
            cumulativeRepeatedFrameCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.repeatedFrameCount ?? 0)
            }
            cumulativeRegressedPTSCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.regressedPTSCount ?? 0)
            }
            cumulativePreviousGenerationCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.previousGenerationCount ?? 0)
            }
            cumulativePreviousOrientationEpochCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.previousOrientationEpochCount ?? 0)
            }
            cumulativeEmptyTextureCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.emptyTextureCount ?? 0)
            }
            cumulativeBlackFrameCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.blackFrameCount ?? 0)
            }
            cumulativeMissedDisplayDeadlineCount += missedDisplayDeadlineCount
            cumulativeRenderFailureCount += renderFailureCount
            newReliabilityValue = [
                "windows=\(metricWindowCount)",
                "swaps=\(cumulativeSwapCount)",
                "repeat=\(cumulativeRepeatedFrameCount)",
                "regress=\(cumulativeRegressedPTSCount)",
                "oldgen=\(cumulativePreviousGenerationCount)",
                "oldepoch=\(cumulativePreviousOrientationEpochCount)",
                "empty=\(cumulativeEmptyTextureCount)",
                "black=\(cumulativeBlackFrameCount)",
                "missed=\(cumulativeMissedDisplayDeadlineCount)",
                "renderFailures=\(cumulativeRenderFailureCount)"
            ].joined(separator: ";")
            reportFields = [
                "display_fps": String(format: "%.2f", displayFPS),
                "actual_display_interval_ms": String(format: "%.3f", averageDisplayInterval),
                "missed_display_deadlines": String(missedDisplayDeadlineCount),
                "render_p50_ms": String(format: "%.2f", percentile(0.50)),
                "render_p95_ms": String(format: "%.2f", percentile(0.95)),
                "render_max_ms": String(format: "%.2f", renderSamples.last ?? 0),
                "render_failures": String(renderFailureCount),
                "roles": roleMetrics
            ]
            for role in MultiCameraRole.allCases {
                var slot = slots[role] ?? SurfaceSlot()
                slot.inputFrameCount = 0
                slot.swappedFrameCount = 0
                slot.repeatedFrameCount = 0
                slot.regressedPTSCount = 0
                slot.previousGenerationCount = 0
                slot.previousOrientationEpochCount = 0
                slot.emptyTextureCount = 0
                slot.blackFrameCount = 0
                slots[role] = slot
            }
            metricsStartedUptime = now
            displayTickCount = 0
            missedDisplayDeadlineCount = 0
            displayIntervalNanosecondsTotal = 0
            renderLatencySamplesMilliseconds.removeAll(keepingCapacity: true)
            renderFailureCount = 0
        }
        stateLock.unlock()

        if availableRoles != newAvailableRoles { availableRoles = newAvailableRoles }
        if sourceAspectRatios != newAspectRatios { sourceAspectRatios = newAspectRatios }
        if orientationResolutions != newOrientationResolutions {
            orientationResolutions = newOrientationResolutions
        }
        if let newReliabilityValue { reliabilityValue = newReliabilityValue }
        for view in viewsToDraw { view.draw() }
        if let reportFields {
            CameraDiagnostics.shared.record(
                "multi_photo_display_metrics",
                fields: reportFields
            )
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func isZeroFilledFrame(
        _ pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int
    ) -> Bool {
        guard width > 0, height > 0,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return false }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let sampleCount = 7
        for rowIndex in 0..<sampleCount {
            let y = min(height - 1, (rowIndex * height + height / 2) / sampleCount)
            let row = bytes.advanced(by: y * bytesPerRow)
            for columnIndex in 0..<sampleCount {
                let x = min(width - 1, (columnIndex * width + width / 2) / sampleCount)
                let pixel = row.advanced(by: x * 4)
                if pixel[0] > 2 || pixel[1] > 2 || pixel[2] > 2 { return false }
            }
        }
        return true
    }

    func draw(in view: MTKView) {
        let renderState: (
            frame: SurfaceFrame, lutItem: CameraLUTItem?, lutCube: CameraPreparedLUTCube?, lutIntensity: Double,
            targetAspectRatio: CGFloat?, distortion: ResolvedLensDistortion?,
            viewport: MergeDrawViewport?, wideFrame: SurfaceFrame?, alignment: LensPairAlignment?
        )? = stateLock.withLock {
            guard let metalView = views[ObjectIdentifier(view)],
                  let frame = slots[metalView.role]?.front else { return nil }
            let isUltraWide = metalView.role == .backUltraWide
            let viewport = isUltraWide ? mergeDrawViewport : nil
            return (
                frame, lutItem, preparedLUTCubeData, lutIntensity, metalView.targetAspectRatio,
                isUltraWide ? mergeUltraWideDistortion : nil,
                viewport, viewport?.wideRect == nil ? nil : slots[.backWide]?.front,
                nil as LensPairAlignment?
            )
        }
        guard let renderState else { return }
        let frame = renderState.frame
        guard let imageContext,
              let commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let drawable = view.currentDrawable,
              view.drawableSize.width > 0,
              view.drawableSize.height > 0 else {
            stateLock.withLock {
                guard let role = views[ObjectIdentifier(view)]?.role else { return }
                var slot = slots[role] ?? SurfaceSlot()
                slot.needsDraw = true
                slots[role] = slot
                renderFailureCount += 1
            }
            return
        }
        /// One feed as it is shown: colour, straightening (ultra-wide in the merge preview only), turn, look.
        func displayImage(
            _ frame: SurfaceFrame, distortion: ResolvedLensDistortion?, alignment: LensPairAlignment? = nil
        ) -> CIImage {
            let colorPlan = CameraPreviewDisplayColorPlan.resolve(
                profile: frame.colorProfile, usesVideoColorProfile: false,
                supportsExtendedDynamicRangeContent: false
            )
            var textureImage = CameraPreviewDisplayColorPlan.previewImage(
                from: frame.pixelBuffer,
                profile: frame.colorProfile,
                toneMapHDRInput: colorPlan.toneMapHDRInput
            )
            // MERGEADJ1113: the merge preview shows the ultra-wide as the merge will straighten it, with the
            // same kernel and placement. The feed is the sensor picture unturned (a buffer that arrives
            // already turned a quarter is told apart by its shape), and its video crop is taken to be centred.
            // MERGEPREV1119: the automatic alignment's k1 change goes on top of the straightening, as in the saved photo.
            var straightening = distortion
            if let alignment, !textureImage.extent.isInfinite {
                straightening = WideExtendedCompositionCore.distortion(
                    adding: alignment, to: distortion,
                    pictureWidth: Int(textureImage.extent.width), pictureHeight: Int(textureImage.extent.height)
                ) ?? distortion
            }
            if let straightening, !textureImage.extent.isInfinite,
               let corrected = LensDistortionImageCorrection.undistorted(
                   textureImage, straightening,
                   exifOrientation: textureImage.extent.width >= textureImage.extent.height ? 1 : 6
               ) {
                textureImage = corrected.image
            }
            // Core Image imports the pixel buffer in canonical image coordinates;
            // only the immutable role-specific display transform remains.
            var oriented = Self.orientedImage(
                textureImage,
                transform: frame.orientationResolution.previewTransform
            )
            if let alignment,
               let warped = WideExtendedCompositionCore.homographyWarped(oriented, homography: alignment.homography) {
                oriented = warped
            }
            return renderState.lutItem.flatMap { item in
                guard !item.isIdentity, renderState.lutIntensity > 0 else { return oriented }
                return CameraLUTRenderer.filteredImage(
                    oriented,
                    item: item,
                    intensity: renderState.lutIntensity,
                    colorContract: colorPlan.colorContract,
                    preparedCubeData: renderState.lutCube,
                    recipeTable: .whenReady   // LITE1103
                ) ?? oriented
            } ?? oriented
        }
        /// `image` scaled to fit inside `rect`, centred.
        func fitted(_ image: CIImage, in rect: CGRect) -> CIImage {
            let normalized = image.transformed(by: CGAffineTransform(
                translationX: -image.extent.minX,
                y: -image.extent.minY
            ))
            let scale = min(
                rect.width / max(normalized.extent.width, 1),
                rect.height / max(normalized.extent.height, 1)
            )
            let scaled = normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return scaled.transformed(by: CGAffineTransform(
                translationX: rect.midX - scaled.extent.width / 2 - scaled.extent.minX,
                y: rect.midY - scaled.extent.height / 2 - scaled.extent.minY
            ))
        }
        let destination = CGRect(origin: .zero, size: view.drawableSize)
        // MERGEZOOM1113: the view as it is laid out at 1x, in drawable pixels. Zoomed, that layout is larger
        // than the drawable and shifted, so Core Image scales the camera frames themselves to the zoom and
        // only the part inside the drawable is rendered. Rows count from the top in `region`, from the
        // bottom here.
        var layout = destination
        if let region = renderState.viewport?.region, region.width > 0, region.height > 0,
           region != CGRect(x: 0, y: 0, width: 1, height: 1) {
            let width = destination.width / region.width, height = destination.height / region.height
            layout = CGRect(x: -region.minX * width, y: -(1 - region.maxY) * height, width: width, height: height)
        }
        var picture = fitted(
            displayImage(frame, distortion: renderState.distortion, alignment: renderState.alignment),
            in: cameraPreviewWidthFitRect(aspectRatio: renderState.targetAspectRatio, in: layout)
        )
        if let unit = renderState.viewport?.wideRect, let wideFrame = renderState.wideFrame {
            // The wide feed on its part of the ultra-wide, as its own view draws it at 1x: fitted into
            // the box over black.
            let box = CGRect(
                x: layout.minX + unit.minX * layout.width,
                y: layout.minY + (1 - unit.maxY) * layout.height,
                width: unit.width * layout.width,
                height: unit.height * layout.height
            )
            picture = fitted(displayImage(wideFrame, distortion: nil), in: box)
                .composited(over: CIImage(color: .black).cropped(to: box))
                .composited(over: picture)
        }
        let composed = picture.composited(
            over: CIImage(color: .black).cropped(to: destination)
        )
        imageContext.render(
            composed,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: destination,
            colorSpace: colorSpace
        )
        commandBuffer.present(drawable)
        commandBuffer.addCompletedHandler { [weak self, frame] commandBuffer in
            guard let self else { return }
            let latency = Double(
                DispatchTime.now().uptimeNanoseconds - frame.receivedUptimeNanoseconds
            ) / 1_000_000
            self.stateLock.withLock {
                self.renderLatencySamplesMilliseconds.append(latency)
                if self.renderLatencySamplesMilliseconds.count > 240 {
                    self.renderLatencySamplesMilliseconds.removeFirst(
                        self.renderLatencySamplesMilliseconds.count - 240
                    )
                }
                if commandBuffer.status == .error { self.renderFailureCount += 1 }
            }
        }
        commandBuffer.commit()
    }

    private static func orientedImage(
        _ image: CIImage,
        transform: CameraSourceToDisplayTransform
    ) -> CIImage {
        var result = image.transformed(by: CGAffineTransform(
            rotationAngle: CGFloat(-transform.rotationDegrees * .pi / 180)
        ))
        result = result.transformed(by: CGAffineTransform(
            translationX: -result.extent.minX,
            y: -result.extent.minY
        ))
        if transform.mirrorsHorizontally {
            result = result.oriented(.upMirrored)
            result = result.transformed(by: CGAffineTransform(
                translationX: -result.extent.minX,
                y: -result.extent.minY
            ))
        }
        return result
    }
}
