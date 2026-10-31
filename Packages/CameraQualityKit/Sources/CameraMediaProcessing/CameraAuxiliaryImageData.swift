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
}
