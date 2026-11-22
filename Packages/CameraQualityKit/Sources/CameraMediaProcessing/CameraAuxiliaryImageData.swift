import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// HDRKEEP1101 (sensor direct, item 5): a still from the camera carries more than its picture — the
/// HDR gain map that lets a phone show highlights brighter than SDR white, depth/disparity and the
/// portrait/semantic mattes. A re-encode that only writes the picture drops them, so the photo loses
/// its highlight headroom (and size) against Apple's own file. When the pixels keep their positions
/// (colour look, stamp, metadata) these are copied across unchanged.
public enum CameraAuxiliaryImageData {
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

    /// Copies every auxiliary image of `source`'s first image onto `destination`'s pending image.
    /// Call after `CGImageDestinationAddImage` and before `CGImageDestinationFinalize`.
    /// Returns the types copied.
    @discardableResult
    public static func copy(from source: CGImageSource, to destination: CGImageDestination) -> [String] {
        var copied: [String] = []
        for type in types {
            guard let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type) else { continue }
            CGImageDestinationAddAuxiliaryDataInfo(destination, type, info)
            copied.append(type as String)
        }
        return copied
    }

    /// RELREVIEW1122: the same copy for a picture that was written upright (its stored orientation applied and the
    /// file tagged `1`). The auxiliary images are still in the sensor's grid, so they are turned by `orientation`
    /// too; otherwise a phone held upright kept a landscape gain map and depth under an upright picture.
    /// Types that cannot be turned are left out rather than written misaligned.
    @discardableResult
    public static func copy(from source: CGImageSource, to destination: CGImageDestination,
                            uprighting orientation: CGImagePropertyOrientation) -> [String] {
        guard orientation != .up else { return copy(from: source, to: destination) }
        var copied: [String] = []
        for type in types {
            guard var info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type) as? [CFString: Any],
                  let data = info[kCGImageAuxiliaryDataInfoData] as? Data,
                  var description = info[kCGImageAuxiliaryDataInfoDataDescription] as? [CFString: Any],
                  let width = (description[kCGImagePropertyWidth] as? NSNumber)?.intValue,
                  let height = (description[kCGImagePropertyHeight] as? NSNumber)?.intValue,
                  let bytesPerRow = (description[kCGImagePropertyBytesPerRow] as? NSNumber)?.intValue,
                  let format = (description[kCGImagePropertyPixelFormat] as? NSNumber)?.uint32Value,
                  width > 0, height > 0, bytesPerRow > 0, data.count >= bytesPerRow * height,
                  let input = pixelBuffer(width: width, height: height, format: format),
                  fill(input, with: data, bytesPerRow: bytesPerRow, height: height) else { continue }
            let turned = CIImage(cvPixelBuffer: input, options: [.colorSpace: NSNull()]).oriented(orientation)
            let extent = turned.extent.integral
            let outWidth = Int(extent.width), outHeight = Int(extent.height)
            guard outWidth > 0, outHeight > 0,
                  let output = pixelBuffer(width: outWidth, height: outHeight, format: format) else { continue }
            let bounds = CGRect(x: 0, y: 0, width: outWidth, height: outHeight)
            valueContext.render(turned.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)),
                                to: output, bounds: bounds, colorSpace: nil)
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
            copied.append(type as String)
        }
        return copied
    }

    /// Values, not colours: no colour management on the way in or out.
    private static let valueContext = CIContext(options: [
        .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    private static func pixelBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, attributes, &buffer) == kCVReturnSuccess
        else { return nil }
        return buffer
    }

    private static func fill(_ buffer: CVPixelBuffer, with data: Data, bytesPerRow: Int, height: Int) -> Bool {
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
