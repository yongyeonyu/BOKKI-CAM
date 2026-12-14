import CoreVideo
import Foundation

/// STABOPT1214 (PAIDQA1120 #7): shared `CVPixelBufferPool` creation helper so
/// capture runtimes and renderers do not duplicate attribute dictionaries.
public enum CameraPixelBufferPoolFactory {
    public static func makePool(
        width: Int,
        height: Int,
        pixelFormat: OSType,
        minimumBufferCount: Int = 4,
        metalCompatible: Bool = true
    ) -> (pool: CVPixelBufferPool?, status: CVReturn) {
        guard width > 0, height > 0 else {
            return (nil, kCVReturnInvalidSize)
        }
        let poolAttributes: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: max(1, minimumBufferCount)
        ]
        var pixelAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        if metalCompatible {
            pixelAttributes[kCVPixelBufferMetalCompatibilityKey as String] = true
        }
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttributes as CFDictionary,
            pixelAttributes as CFDictionary,
            &pool
        )
        return (status == kCVReturnSuccess ? pool : nil, status)
    }

    /// W2 S5: fast, strictly validated plane-by-plane pixel buffer copy (single memcpy per plane
    /// when strides match, active-pixel row copy otherwise). Rejects mismatched geometry/padding.
    public static func copyPixelBuffer(_ source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(destination, []) }

        let planes = CVPixelBufferGetPlaneCount(source)
        guard planes == CVPixelBufferGetPlaneCount(destination) else { return false }
        let pixelFormat = CVPixelBufferGetPixelFormatType(source)
        for plane in 0..<max(1, planes) {
            let src = planes == 0 ? CVPixelBufferGetBaseAddress(source) : CVPixelBufferGetBaseAddressOfPlane(source, plane)
            let dst = planes == 0 ? CVPixelBufferGetBaseAddress(destination) : CVPixelBufferGetBaseAddressOfPlane(destination, plane)
            let srcStride = planes == 0 ? CVPixelBufferGetBytesPerRow(source) : CVPixelBufferGetBytesPerRowOfPlane(source, plane)
            let dstStride = planes == 0 ? CVPixelBufferGetBytesPerRow(destination) : CVPixelBufferGetBytesPerRowOfPlane(destination, plane)
            let rows = planes == 0 ? CVPixelBufferGetHeight(source) : CVPixelBufferGetHeightOfPlane(source, plane)
            let dstRows = planes == 0 ? CVPixelBufferGetHeight(destination) : CVPixelBufferGetHeightOfPlane(destination, plane)
            let columns = planes == 0 ? CVPixelBufferGetWidth(source) : CVPixelBufferGetWidthOfPlane(source, plane)
            let dstColumns = planes == 0 ? CVPixelBufferGetWidth(destination) : CVPixelBufferGetWidthOfPlane(destination, plane)
            guard let src, let dst, rows == dstRows, columns == dstColumns else { return false }
            let bytes: Int
            switch pixelFormat {
            case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
                bytes = columns * (plane == 0 ? 1 : 2)
            case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
                bytes = columns * (plane == 0 ? 2 : 4)
            case kCVPixelFormatType_32BGRA:
                bytes = columns * 4
            default:
                bytes = srcStride
            }
            guard srcStride >= bytes, dstStride >= bytes else { return false }
            if srcStride == dstStride {
                dst.copyMemory(from: src, byteCount: rows * srcStride)
            } else {
                for row in 0..<rows {
                    dst.advanced(by: row * dstStride).copyMemory(from: src.advanced(by: row * srcStride), byteCount: bytes)
                }
            }
        }
        return true
    }
}
