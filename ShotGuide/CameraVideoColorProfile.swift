@preconcurrency import AVFoundation
import CameraContracts
import CameraPreviewKit
import CameraQualityCore
import CoreImage
import CoreVideo
import Foundation
import LUTKit

// RFTOP1013A: rendering responsibility extracted without changing the pipeline.
/// AVFoundation/Core Image adapters for the package-owned display-color policy.
extension CameraPreviewDisplayColorPlan {
    static func resolve(
        profile: CameraVideoColorProfile,
        usesVideoColorProfile: Bool,
        supportsExtendedDynamicRangeContent: Bool
    ) -> Self {
        resolve(
            sourceColorContract: profile.colorContract,
            usesVideoColorProfile: usesVideoColorProfile,
            supportsExtendedDynamicRangeContent: supportsExtendedDynamicRangeContent
        )
    }

    static func previewImage(
        from pixelBuffer: CVPixelBuffer,
        profile: CameraVideoColorProfile,
        toneMapHDRInput: Bool
    ) -> CIImage {
        previewImage(
            from: pixelBuffer,
            sourceColorSpace: CameraVideoColorProfile.sourceColorSpace(
                for: pixelBuffer,
                profile: profile
            ),
            toneMapHDRInput: toneMapHDRInput
        )
    }

    /// Same conversion as `previewImage(from:profile:toneMapHDRInput:)` for
    /// callers that already resolved the source colour space. Reading it needs
    /// three `CVBufferCopyAttachment` calls, and the answer only changes with
    /// the delivered format, so the live preview resolves it once per format
    /// instead of once per frame.
    static func previewImage(
        from pixelBuffer: CVPixelBuffer,
        sourceColorSpace: CGColorSpace?,
        toneMapHDRInput: Bool
    ) -> CIImage {
        var options: [CIImageOption: Any] = [.toneMapHDRtoSDR: toneMapHDRInput]
        if let sourceColorSpace {
            options[.colorSpace] = sourceColorSpace
        }
        return CIImage(cvPixelBuffer: pixelBuffer, options: options)
    }

    static func renderColorSpace(
        for plan: Self,
        displayColorSpace: CGColorSpace,
        hdrColorSpace: CGColorSpace
    ) -> CGColorSpace {
        guard plan.usesExtendedDynamicRangeContent else { return displayColorSpace }
        return (try? SharedCameraLUTRenderer.shared.colorSpace(for: plan.colorContract.output)) ?? hdrColorSpace
    }
}

struct CameraVideoColorProfile: Equatable, Sendable {
    let colorContract: CameraImageColorContract
    let colorPrimaries: String
    let transferFunction: String
    let yCbCrMatrix: String

    var sdrPreviewColorContract: CameraImageColorContract {
        CameraPreviewDisplayColorPlan.sdrPreviewColorContract(for: colorContract)
    }

    static func sourceColorSpace(
        for pixelBuffer: CVPixelBuffer,
        profile: CameraVideoColorProfile? = nil
    ) -> CGColorSpace? {
        let profile = profile ?? read(from: pixelBuffer)
        let hasExplicitVideoProfile = (CVBufferCopyAttachment(
            pixelBuffer,
            kCVImageBufferColorPrimariesKey,
            nil
        ) as? String) != nil || (CVBufferCopyAttachment(
            pixelBuffer,
            kCVImageBufferTransferFunctionKey,
            nil
        ) as? String) != nil || (CVBufferCopyAttachment(
            pixelBuffer,
            kCVImageBufferYCbCrMatrixKey,
            nil
        ) as? String) != nil

        if hasExplicitVideoProfile {
            return try? SharedCameraLUTRenderer.shared.colorSpace(for: profile.colorContract.input)
        }

        // Untagged preview buffers (the plain videoDataOutput path) must not be
        // interpreted as Rec.709: the capture device is pinned to P3_D65, so a
        // 709 default rotates the wide-gamut chroma into a narrower space and
        // renders washed-out / grey (COLGRY9231). Fall back to Display P3 when
        // the buffer exposes no color space of its own.
        return CVImageBufferGetColorSpace(pixelBuffer)?.takeUnretainedValue()
            ?? CGColorSpace(name: CGColorSpace.displayP3)
            ?? (try? SharedCameraLUTRenderer.shared.colorSpace(for: profile.colorContract.input))
    }

    static func read(from pixelBuffer: CVPixelBuffer) -> CameraVideoColorProfile {
        resolve(
            colorPrimaries: CVBufferCopyAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, nil) as? String,
            transferFunction: CVBufferCopyAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, nil) as? String,
            yCbCrMatrix: CVBufferCopyAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, nil) as? String,
            range: colorRange(for: CVPixelBufferGetPixelFormatType(pixelBuffer))
        )
    }

    static func resolve(
        colorPrimaries: String?,
        transferFunction: String?,
        yCbCrMatrix: String?,
        range: CameraColorRange = .video
    ) -> CameraVideoColorProfile {
        let primaries = colorPrimaries ?? AVVideoColorPrimaries_ITU_R_709_2
        let transfer = transferFunction ?? AVVideoTransferFunction_ITU_R_709_2
        let matrix = yCbCrMatrix ?? AVVideoYCbCrMatrix_ITU_R_709_2
        let gamut: CameraColorGamut
        if primaries == AVVideoColorPrimaries_P3_D65 {
            gamut = .displayP3
        } else if primaries == AVVideoColorPrimaries_ITU_R_2020 {
            gamut = .rec2020
        } else {
            gamut = .rec709
        }
        let transferValue: CameraTransferFunction
        if transfer == AVVideoTransferFunction_ITU_R_2100_HLG {
            transferValue = .hlg
        } else if transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ {
            transferValue = .pq
        } else if transfer == AVVideoTransferFunction_Linear {
            transferValue = .linear
        } else {
            transferValue = .rec709
        }
        let colorContract = CameraVideoColorProfilePolicy.resolve(
            gamut: gamut,
            transferFunction: transferValue,
            range: range
        )
        return CameraVideoColorProfile(
            colorContract: colorContract,
            colorPrimaries: primaries,
            transferFunction: transfer,
            yCbCrMatrix: matrix
        )
    }

    static func colorRange(for pixelFormatType: OSType) -> CameraColorRange {
        switch pixelFormatType {
        case kCVPixelFormatType_32ARGB,
             kCVPixelFormatType_32BGRA,
             kCVPixelFormatType_32ABGR,
             kCVPixelFormatType_32RGBA,
             kCVPixelFormatType_420YpCbCr8PlanarFullRange,
             kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_422YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_444YpCbCr8BiPlanarFullRange:
            return .full
        default:
            return .video
        }
    }

    static func read(from description: CMFormatDescription?) -> CameraVideoColorProfile {
        guard let description else {
            return resolve(colorPrimaries: nil, transferFunction: nil, yCbCrMatrix: nil)
        }
        let extensions = CMFormatDescriptionGetExtensions(description) as NSDictionary? ?? [:]
        return resolve(
            colorPrimaries: extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String,
            transferFunction: extensions[kCMFormatDescriptionExtension_TransferFunction] as? String,
            yCbCrMatrix: extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String,
            range: (extensions[kCMFormatDescriptionExtension_FullRangeVideo] as? NSNumber)?.boolValue == true
                ? .full
                : .video
        )
    }
}

