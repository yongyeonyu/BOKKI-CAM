import CoreImage
import CoreML
import CoreVideo
import Foundation
import Vision

public enum CameraPersonMaskRenderer {
    public static func backgroundMask(
        for source: CIImage,
        quality: VNGeneratePersonSegmentationRequest.QualityLevel,
        usesCPUOnly: Bool = false,
        maximumDimension: CGFloat = 0,
        requiresPerson: Bool = false,
        feathersEdges: Bool = true,
        session: CameraPersonSegmentationSession? = nil
    ) throws -> CIImage? {
        // OMNMX1015A: Infinite procedural CIImages and subpixel crops can
        // reach Vision as 0×0. Validate the actual analysis raster first.
        guard !source.extent.isInfinite, !source.extent.isNull, !source.extent.isEmpty,
              maximumDimension.isFinite, maximumDimension <= 0 || maximumDimension >= 1,
              source.extent.width.isFinite, source.extent.height.isFinite,
              source.extent.width >= 1, source.extent.height >= 1 else { return nil }
        let analysis = analysisImage(source, maximumDimension: maximumDimension)
        guard !analysis.extent.isInfinite, !analysis.extent.isEmpty,
              analysis.extent.width.isFinite, analysis.extent.height.isFinite,
              analysis.extent.width >= 1, analysis.extent.height >= 1 else { return nil }

        let handler = VNImageRequestHandler(
            ciImage: analysis,
            options: [:]
        )
        // HWPATH-H6: a per-frame caller passes its own session so one request is reused for
        // its frame stream instead of being built (and re-prepared) every frame. Other callers,
        // and a session whose request is busy, get a fresh request as before.
        let observation: VNPixelBufferObservation?
        if let slot = session?.slot(quality: quality, usesCPUOnly: usesCPUOnly), slot.lock.try() {
            defer { slot.lock.unlock() }
            try handler.perform([slot.request])
            observation = slot.request.results?.first
        } else {
            let request = Self.makeRequest(quality: quality, usesCPUOnly: usesCPUOnly)
            try handler.perform([request])
            observation = request.results?.first
        }
        guard let observation else { return nil }
        // PORTRA1003: Vision can return an empty person mask. Portrait must
        // leave the scene sharp rather than treating the entire scene as background.
        if requiresPerson, !containsPerson(observation.pixelBuffer) { return nil }

        let personMask = CIImage(cvPixelBuffer: observation.pixelBuffer)
        let background = CameraMaskCompositor.normalizedMask(personMask, to: source.extent)
            .applyingFilter("CIColorInvert")
        // PORQLT1004: Portrait owns a single canonical feather. Keep the
        // established smoothing for generic LUT/video consumers.
        guard feathersEdges else { return background.cropped(to: source.extent) }
        return background
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5])
            .cropped(to: source.extent)
    }

    public static func containsPerson(_ mask: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return false }
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var foreground = 0
        var samples = 0
        for y in Swift.stride(from: 0, to: height, by: max(1, height / 64)) {
            for x in Swift.stride(from: 0, to: width, by: max(1, width / 64)) {
                samples += 1
                if bytes[y * stride + x] >= 128 { foreground += 1 }
            }
        }
        return samples > 0 && foreground >= max(3, samples / 200)
    }

    /// HWPATH-H6: the same configuration the per-call request always had.
    static func makeRequest(
        quality: VNGeneratePersonSegmentationRequest.QualityLevel,
        usesCPUOnly: Bool
    ) -> VNGeneratePersonSegmentationRequest {
        let request = VNGeneratePersonSegmentationRequest()
        Self.restrictToCPU(request, when: usesCPUOnly)
        // PORANE1030: the live person mask runs on the Neural Engine whenever Vision offers it.
        if !usesCPUOnly { Self.restrictToNeuralEngine(request) }
        request.qualityLevel = quality
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }

    /// REVTOP1027: `usesCPUOnly` is deprecated (iOS 17); pick the CPU compute device for the
    /// request's main stage instead. Leaves the request alone when CPU is not requested or the
    /// stage offers no CPU device.
    static func restrictToCPU(_ request: VNRequest, when cpuOnly: Bool) {
        guard cpuOnly,
              let devices = try? request.supportedComputeStageDevices[.main],
              let cpu = devices.first(where: {
                  if case .cpu = $0 { return true }
                  return false
              }) else { return }
        request.setComputeDevice(cpu, for: .main)
    }

    static func restrictToNeuralEngine(_ request: VNRequest) {
        guard let devices = try? request.supportedComputeStageDevices[.main],
              let neuralEngine = devices.first(where: {
                  if case .neuralEngine = $0 { return true }
                  return false
              }) else { return }
        request.setComputeDevice(neuralEngine, for: .main)
    }

    public static func analysisImage(_ source: CIImage, maximumDimension: CGFloat) -> CIImage {
        let largest = max(source.extent.width, source.extent.height)
        guard maximumDimension > 0, largest > maximumDimension else { return source }
        let scale = maximumDimension / largest
        return source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }
}

/// HWPATH-H6: the person-segmentation requests of one frame stream (one live preview).
/// Owned by that stream so its request — and Vision's per-request preparation — is reused
/// frame to frame and never shared with another stream or with still photos.
public final class CameraPersonSegmentationSession: @unchecked Sendable {
    final class Slot: @unchecked Sendable {
        let lock = NSLock()
        let request: VNGeneratePersonSegmentationRequest
        init(request: VNGeneratePersonSegmentationRequest) { self.request = request }
    }

    private let lock = NSLock()
    private var slots: [String: Slot] = [:]

    public init() {}

    func slot(
        quality: VNGeneratePersonSegmentationRequest.QualityLevel,
        usesCPUOnly: Bool
    ) -> Slot {
        let key = "\(quality.rawValue).\(usesCPUOnly)"
        return lock.withLock {
            if let slot = slots[key] { return slot }
            let slot = Slot(request: CameraPersonMaskRenderer.makeRequest(quality: quality, usesCPUOnly: usesCPUOnly))
            slots[key] = slot
            return slot
        }
    }
}
