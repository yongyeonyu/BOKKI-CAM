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
}
