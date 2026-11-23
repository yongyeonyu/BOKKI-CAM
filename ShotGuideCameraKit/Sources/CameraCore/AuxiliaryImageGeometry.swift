import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// HDRKEEP1101: when a still is cropped or levelled, its auxiliary images (HDR/ISO gain map, depth,
/// disparity, mattes) get the same geometry so they still line up — otherwise the re-encode would
/// drop them and the photo lose its highlight headroom. Each auxiliary image keeps its own (lower)
/// resolution: it is scaled up to the picture, moved like the picture, and scaled back down.
public enum AuxiliaryImageGeometry {
    nonisolated(unsafe) public static let types: [CFString] = [
        kCGImageAuxiliaryDataTypeHDRGainMap,
        kCGImageAuxiliaryDataTypeISOGainMap,
        kCGImageAuxiliaryDataTypeDepth,
        kCGImageAuxiliaryDataTypeDisparity,
        kCGImageAuxiliaryDataTypePortraitEffectsMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte,
    ]

    /// Values, not colours: no colour management on the way in or out.
    nonisolated(unsafe) private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    /// Adds `source`'s auxiliary images to `destination` (after `CGImageDestinationAddImage`),
    /// transformed by `geometry`. `geometry` receives an image in the picture's pixel space
    /// (Core Image coordinates, origin bottom-left, extent `mainSize`) and returns it moved and
    /// cropped so its extent is `(0, 0, outputSize)`. Types that cannot be transformed are left out.
    @discardableResult
    public static func addTransformed(
        from source: CGImageSource,
        mainSize: CGSize,
        outputSize: CGSize,
        to destination: CGImageDestination,
        geometry: (CIImage) -> CIImage
    ) -> [String] {
        guard mainSize.width > 0, mainSize.height > 0, outputSize.width > 0, outputSize.height > 0 else { return [] }
        var added: [String] = []
        for type in types {
            guard var info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type) as? [CFString: Any],
                  let data = info[kCGImageAuxiliaryDataInfoData] as? Data,
                  var description = info[kCGImageAuxiliaryDataInfoDataDescription] as? [CFString: Any],
                  let width = (description[kCGImagePropertyWidth] as? NSNumber)?.intValue,
                  let height = (description[kCGImagePropertyHeight] as? NSNumber)?.intValue,
                  let bytesPerRow = (description[kCGImagePropertyBytesPerRow] as? NSNumber)?.intValue,
                  let format = (description[kCGImagePropertyPixelFormat] as? NSNumber)?.uint32Value,
                  width > 0, height > 0, data.count >= bytesPerRow * height,
                  let input = pixelBuffer(width: width, height: height, format: format),
                  copy(data, bytesPerRow: bytesPerRow, height: height, into: input) else { continue }
            let sx = mainSize.width / CGFloat(width), sy = mainSize.height / CGFloat(height)
            let outWidth = max(1, Int((outputSize.width / sx).rounded()))
            let outHeight = max(1, Int((outputSize.height / sy).rounded()))
            let moved = geometry(CIImage(cvPixelBuffer: input, options: [.colorSpace: NSNull()])
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy)))
                .transformed(by: CGAffineTransform(scaleX: CGFloat(outWidth) / outputSize.width,
                                                   y: CGFloat(outHeight) / outputSize.height))
            let bounds = CGRect(x: 0, y: 0, width: outWidth, height: outHeight)
            guard let output = pixelBuffer(width: outWidth, height: outHeight, format: format) else { continue }
            context.render(moved.cropped(to: bounds), to: output, bounds: bounds, colorSpace: nil)
            CVPixelBufferLockBaseAddress(output, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(output) else { continue }
            let outRow = CVPixelBufferGetBytesPerRow(output)
            description[kCGImagePropertyWidth] = outWidth
            description[kCGImagePropertyHeight] = outHeight
            description[kCGImagePropertyBytesPerRow] = outRow
            info[kCGImageAuxiliaryDataInfoData] = Data(bytes: base, count: outRow * outHeight)
            info[kCGImageAuxiliaryDataInfoDataDescription] = description
            CGImageDestinationAddAuxiliaryDataInfo(destination, type, info as CFDictionary)
            added.append(type as String)
        }
        return added
    }

    private static func pixelBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, attributes, &buffer) == kCVReturnSuccess
        else { return nil }
        return buffer
    }

    private static func copy(_ data: Data, bytesPerRow: Int, height: Int, into buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let destinationRow = CVPixelBufferGetBytesPerRow(buffer)
        let rowBytes = min(bytesPerRow, destinationRow)
        data.withUnsafeBytes { raw in
            guard let source = raw.baseAddress else { return }
            for row in 0..<height {
                memcpy(base.advanced(by: row * destinationRow), source.advanced(by: row * bytesPerRow), rowBytes)
            }
        }
        return true
    }
}
