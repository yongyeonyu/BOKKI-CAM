import CameraMediaProcessing
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

// RFTOP1013A: rendering responsibility extracted without changing the pipeline.
struct NormalizedPhotoDepthMap: Equatable, Sendable {
    let data: Data
    let nearDepthMeters: Float
    let farDepthMeters: Float
    let validPixelRatio: Double
}

enum PhotoDepthMapNormalizer {
    private struct NormalizedPixels {
        let data: Data
        let width: Int
        let height: Int
        let nearDepthMeters: Float
        let farDepthMeters: Float
        let validPixelRatio: Double
    }

    static func encode(_ pixelBuffer: CVPixelBuffer) -> NormalizedPhotoDepthMap? {
        guard let normalized = normalize(pixelBuffer),
              let provider = CGDataProvider(data: normalized.data as CFData),
              let image = CGImage(
                width: normalized.width,
                height: normalized.height,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: normalized.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return NormalizedPhotoDepthMap(
            data: output as Data,
            nearDepthMeters: normalized.nearDepthMeters,
            farDepthMeters: normalized.farDepthMeters,
            validPixelRatio: normalized.validPixelRatio
        )
    }

    static func normalizedPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        guard let normalized = normalize(pixelBuffer) else { return nil }
        var output: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            normalized.width,
            normalized.height,
            kCVPixelFormatType_OneComponent8,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &output
        )
        guard status == kCVReturnSuccess, let output else { return nil }
        CVPixelBufferLockBaseAddress(output, [])
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let destination = CVPixelBufferGetBaseAddress(output) else { return nil }
        let destinationBytesPerRow = CVPixelBufferGetBytesPerRow(output)
        normalized.data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else { return }
            for row in 0..<normalized.height {
                destination.advanced(by: row * destinationBytesPerRow).copyMemory(
                    from: source.advanced(by: row * normalized.width),
                    byteCount: normalized.width
                )
            }
        }
        return output
    }

    private static func normalize(_ pixelBuffer: CVPixelBuffer) -> NormalizedPixels? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_DepthFloat32 else {
            return nil
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let rowStride = CVPixelBufferGetBytesPerRow(pixelBuffer) / MemoryLayout<Float>.stride
        let source = baseAddress.assumingMemoryBound(to: Float.self)
        let sampleStep = max(1, width * height / 65_536)
        var samples: [Float] = []
        samples.reserveCapacity(min(width * height, 65_536))
        var sampleIndex = 0
        for y in 0..<height {
            for x in 0..<width {
                let value = source[y * rowStride + x]
                if sampleIndex.isMultiple(of: sampleStep), value.isFinite, value > 0 {
                    samples.append(value)
                }
                sampleIndex += 1
            }
        }
        guard samples.count >= 2 else { return nil }
        samples.sort()
        let near = samples[Int(Double(samples.count - 1) * 0.05)]
        let far = samples[Int(Double(samples.count - 1) * 0.95)]
        guard far - near > max(0.001, near * 0.01) else { return nil }

        var validPixelCount = 0
        var pixels = Data(count: width * height)
        pixels.withUnsafeMutableBytes { bytes in
            guard let destination = bytes.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in 0..<height {
                for x in 0..<width {
                    let value = source[y * rowStride + x]
                    guard value.isFinite, value > 0 else {
                        destination[y * width + x] = 0
                        continue
                    }
                    validPixelCount += 1
                    let normalized = min(max((value - near) / (far - near), 0), 1)
                    destination[y * width + x] = UInt8((normalized * 255).rounded())
                }
            }
        }
        let validPixelRatio = Double(validPixelCount) / Double(width * height)
        guard validPixelRatio >= 0.2 else { return nil }
        return NormalizedPixels(
            data: pixels,
            width: width,
            height: height,
            nearDepthMeters: near,
            farDepthMeters: far,
            validPixelRatio: validPixelRatio
        )
    }
}

/// APRALL2801: software depth-of-field. iPhone lens apertures are fixed, so
/// outside Cinematic the aperture control maps an f-number to a background blur
/// radius and blurs the background region using the existing person/background
/// mask. Cinematic keeps its hardware `simulatedAperture` path and never uses
/// this helper.
enum SoftwareApertureRenderer {
    /// Aperture range offered outside Cinematic.
    static let minimumFNumber: Double = 1.4
    static let maximumFNumber: Double = 16
    /// Maximum background blur radius in source pixels at the widest aperture.
    static let maximumBlurRadius: Double = 24

    /// Monotonic f-number → blur radius. Smaller f = more blur; f/16 ≈ 0.
    /// Uses the reciprocal of the f-number (proportional to entrance-pupil
    /// diameter) normalised so f/16 maps to 0 and f/1.4 to `maxRadius`.
    static func blurRadius(forFNumber fNumber: Double, maxRadius: Double = maximumBlurRadius) -> Double {
        guard fNumber.isFinite, fNumber > 0 else { return 0 }
        let clamped = min(max(fNumber, minimumFNumber), maximumFNumber)
        let widest = 1 / minimumFNumber
        let narrowest = 1 / maximumFNumber
        let normalized = (1 / clamped - narrowest) / (widest - narrowest)
        return min(max(normalized, 0), 1) * maxRadius
    }

    /// True when the requested aperture produces a visible blur.
    static func hasEffect(fNumber: Double) -> Bool {
        blurRadius(forFNumber: fNumber) > 0.5
    }

    /// Blur the background of `source` using `backgroundMask` (white = background)
    /// with a radius derived from `fNumber`. Returns `source` unchanged when the
    /// aperture is effectively off.
    static func blurredBackground(
        source: CIImage,
        backgroundMask: CIImage,
        fNumber: Double
    ) -> CIImage? {
        let radius = blurRadius(forFNumber: fNumber)
        guard radius > 0.5, !source.extent.isEmpty else { return source }
        let mask = backgroundMask.extent == source.extent
            ? backgroundMask
            : CameraMaskCompositor.normalizedMask(backgroundMask, to: source.extent)
        let blur = CIFilter(name: "CIMaskedVariableBlur")
        blur?.setValue(source.clampedToExtent(), forKey: kCIInputImageKey)
        blur?.setValue(mask, forKey: "inputMask")
        blur?.setValue(min(max(radius, 0), maximumBlurRadius), forKey: kCIInputRadiusKey)
        return blur?.outputImage?.cropped(to: source.extent)
    }
}

