import CoreVideo

public enum VideoDataPixelFormatPolicy {
    public static func preferredPixelFormat(available: [OSType], hdrEnabled: Bool) -> OSType {
        if hdrEnabled, available.contains(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) {
            return kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        }
        if available.contains(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
            return kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
        if available.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
            return kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        return available.first ?? kCVPixelFormatType_32BGRA
    }
}
