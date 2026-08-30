import CameraContracts
import CameraLUTCore
import CameraLUTRender
import CoreImage
import Foundation

public enum CameraRenderStyle: String, Codable, CaseIterable, Sendable {
    case natural
    case warm
    case cool
    case highContrast
    case monochrome
}

public enum CameraRenderQuality: String, Codable, CaseIterable, Sendable {
    case economy
    case balanced
    case enhanced
    case maximum
}

public struct CameraQualityRenderOptions: Codable, Equatable, Sendable {
    public let quality: CameraRenderQuality
    public let style: CameraRenderStyle
    public let automaticAdjustment: Bool
    public let hdrLikeTone: Bool
    public let lowLightRecovery: Bool

    public init(
        quality: CameraRenderQuality = .balanced,
        style: CameraRenderStyle = .natural,
        automaticAdjustment: Bool = false,
        hdrLikeTone: Bool = false,
        lowLightRecovery: Bool = false
    ) {
        self.quality = quality
        self.style = style
        self.automaticAdjustment = automaticAdjustment
        self.hdrLikeTone = hdrLikeTone
        self.lowLightRecovery = lowLightRecovery
    }
}

public struct CameraQualityRenderResult: Sendable {
    public let image: CIImage
    public let appliedFeatures: [String]
    public let colorContract: CameraImageColorContract

    public init(
        image: CIImage,
        appliedFeatures: [String],
        colorContract: CameraImageColorContract
    ) {
        self.image = image
        self.appliedFeatures = appliedFeatures
        self.colorContract = colorContract
    }
}

public final class CameraQualityRenderer: @unchecked Sendable {
    public static let shared = CameraQualityRenderer()

    private let lutRenderer: CameraLUTRenderer

    public init(lutRenderer: CameraLUTRenderer = .shared) {
        self.lutRenderer = lutRenderer
    }

    public func process(
        _ source: CIImage,
        options: CameraQualityRenderOptions = CameraQualityRenderOptions(),
        lut: CubeLUT? = nil,
        lutIntensity: Double = 0,
        preparedCube: CameraPreparedLUTCube? = nil,
        colorContract: CameraImageColorContract = .displayP3SDR
    ) throws -> CameraQualityRenderResult {
        var image = source
        var appliedFeatures: [String] = []

        if options.automaticAdjustment {
            image = applyAutomaticAdjustment(to: image, quality: options.quality)
            appliedFeatures.append("shotguide_auto_adjustment")
        }
        if options.hdrLikeTone, options.quality != .economy {
            image = applyHDRLikeTone(to: image, quality: options.quality)
            appliedFeatures.append("shotguide_hdr_like_tone")
        }
        if options.lowLightRecovery, usesExpensiveFilters(options.quality) {
            image = applyLowLightRecovery(to: image, quality: options.quality)
            appliedFeatures.append("shotguide_low_light_recovery")
        }
        image = applyStyle(options.style, to: image, quality: options.quality)
        if options.style != .natural {
            appliedFeatures.append("shotguide_style_\(options.style.rawValue)")
        }
        if let lut, lutIntensity > 0 {
            image = try lutRenderer.filteredImage(
                image,
                lut: lut,
                intensity: lutIntensity,
                colorContract: colorContract,
                preparedCube: preparedCube
            )
            appliedFeatures.append("shotguide_lut_\(lut.descriptor.identifier)")
        }
        return CameraQualityRenderResult(
            image: image,
            appliedFeatures: appliedFeatures,
            colorContract: colorContract
        )
    }

    private func usesExpensiveFilters(_ quality: CameraRenderQuality) -> Bool {
        quality == .enhanced || quality == .maximum
    }

    private func applyAutomaticAdjustment(
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        let filter = CIFilter(name: "CIColorControls")
        filter?.setValue(image, forKey: kCIInputImageKey)
        filter?.setValue(quality == .economy ? 1.01 : 1.03, forKey: kCIInputContrastKey)
        filter?.setValue(quality == .maximum ? 1.04 : 1.02, forKey: kCIInputSaturationKey)
        return filter?.outputImage ?? image
    }

    private func applyHDRLikeTone(
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        let filter = CIFilter(name: "CIHighlightShadowAdjust")
        filter?.setValue(image, forKey: kCIInputImageKey)
        filter?.setValue(quality == .maximum ? 0.65 : 0.45, forKey: "inputHighlightAmount")
        filter?.setValue(quality == .maximum ? 0.55 : 0.35, forKey: "inputShadowAmount")
        return filter?.outputImage ?? image
    }

    private func applyLowLightRecovery(
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        let exposure = CIFilter(name: "CIExposureAdjust")
        exposure?.setValue(image, forKey: kCIInputImageKey)
        exposure?.setValue(quality == .maximum ? 0.55 : 0.35, forKey: kCIInputEVKey)
        let exposed = exposure?.outputImage ?? image

        let noise = CIFilter(name: "CINoiseReduction")
        noise?.setValue(exposed, forKey: kCIInputImageKey)
        noise?.setValue(quality == .maximum ? 0.03 : 0.02, forKey: "inputNoiseLevel")
        noise?.setValue(quality == .maximum ? 0.45 : 0.25, forKey: "inputSharpness")
        return noise?.outputImage ?? exposed
    }

    private func applyStyle(
        _ style: CameraRenderStyle,
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        guard style != .natural else { return image }
        let filter = CIFilter(name: "CIColorControls")
        filter?.setValue(image, forKey: kCIInputImageKey)
        switch style {
        case .natural:
            return image
        case .warm:
            filter?.setValue(1.08, forKey: kCIInputSaturationKey)
            filter?.setValue(0.03, forKey: kCIInputBrightnessKey)
        case .cool:
            filter?.setValue(0.94, forKey: kCIInputSaturationKey)
            filter?.setValue(-0.02, forKey: kCIInputBrightnessKey)
        case .highContrast:
            filter?.setValue(1.22, forKey: kCIInputContrastKey)
            filter?.setValue(quality == .maximum ? 1.05 : 1, forKey: kCIInputSaturationKey)
        case .monochrome:
            filter?.setValue(0, forKey: kCIInputSaturationKey)
            filter?.setValue(1.08, forKey: kCIInputContrastKey)
        }
        return filter?.outputImage ?? image
    }
}
