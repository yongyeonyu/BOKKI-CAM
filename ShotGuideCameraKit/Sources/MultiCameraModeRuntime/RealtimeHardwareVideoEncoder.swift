#if canImport(VideoToolbox)
@preconcurrency import VideoToolbox
@preconcurrency import CoreMedia
import Foundation

/// RTPIPH1006: encode the GPU compositor's native raster once; the movie writer
/// receives compressed samples and cannot select a second software encoder.
@available(iOS 17.4, macOS 14.2, *)
public final class RealtimeHardwareVideoEncoder: @unchecked Sendable {
    public struct Failure: Error, CustomStringConvertible, Sendable {
        public let operation: String
        public let status: OSStatus
        public var description: String { "hardware_encoder_\(operation):\(status)" }
    }

    private let session: VTCompressionSession
    public let usesHardwareEncoder: Bool
    public let pixelBufferPool: CVPixelBufferPool
    public let width: Int
    public let height: Int
    public let bitRate: Int
    public let frameRate: Double

    public init(width: Int, height: Int, codec: CMVideoCodecType,
                bitRate: Int, frameRate: Double) throws {
        guard width >= 2, height >= 2, width <= Int(Int32.max), height <= Int(Int32.max),
              width.isMultiple(of: 2), height.isMultiple(of: 2),
              bitRate > 0, frameRate.isFinite, frameRate > 0 else {
            throw Failure(operation: "arguments", status: kVTParameterErr)
        }
        self.width = width; self.height = height
        self.bitRate = bitRate; self.frameRate = frameRate
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(allocator: kCFAllocatorDefault,
            width: Int32(width), height: Int32(height), codecType: codec,
            encoderSpecification: [
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
                kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true
            ] as CFDictionary,
            imageBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:],
                kCVPixelBufferMetalCompatibilityKey: true
            ] as CFDictionary,
            compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &created)
        guard status == noErr, let created else {
            throw Failure(operation: "create", status: status)
        }
        do {
            let properties: [CFString: Any] = [
                kVTCompressionPropertyKey_RealTime: true,
                kVTCompressionPropertyKey_AllowFrameReordering: false,
                kVTCompressionPropertyKey_AverageBitRate: bitRate,
                kVTCompressionPropertyKey_ExpectedFrameRate: frameRate,
                kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 2.0,
                kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
                kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
                kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2
            ]
            let configured = VTSessionSetProperties(created, propertyDictionary: properties as CFDictionary)
            guard configured == noErr else { throw Failure(operation: "configure", status: configured) }
            let prepared = VTCompressionSessionPrepareToEncodeFrames(created)
            guard prepared == noErr else { throw Failure(operation: "prepare", status: prepared) }
            // REVTOP1027: the copied value arrives retained (+1). Writing it straight into a
            // `CFTypeRef?` through a raw pointer hid that from ARC and leaked one reference per
            // session; take ownership explicitly instead.
            var copied: Unmanaged<CFTypeRef>?
            let readback = withUnsafeMutablePointer(to: &copied) { pointer in
                VTSessionCopyProperty(created,
                    key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                    allocator: kCFAllocatorDefault, valueOut: UnsafeMutableRawPointer(pointer))
            }
            let hardware = copied?.takeRetainedValue()
            guard readback == noErr, let number = hardware as? NSNumber, number.boolValue,
                  let pool = VTCompressionSessionGetPixelBufferPool(created) else {
                throw Failure(operation: "hardware_readback", status: readback == noErr ? kVTParameterErr : readback)
            }
            session = created
            usesHardwareEncoder = true
            pixelBufferPool = pool
        } catch {
            VTCompressionSessionInvalidate(created)
            throw error
        }
    }

    public func encode(_ image: CVPixelBuffer, presentationTime: CMTime,
                       duration: CMTime = .invalid,
                       output: @escaping @Sendable (OSStatus, VTEncodeInfoFlags, CMSampleBuffer?) -> Void) throws {
        guard CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height else {
            throw Failure(operation: "raster_changed", status: kVTParameterErr)
        }
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: image,
            presentationTimeStamp: presentationTime, duration: duration,
            frameProperties: nil, infoFlagsOut: nil, outputHandler: output)
        guard status == noErr else { throw Failure(operation: "encode", status: status) }
    }

    /// All output handlers have been invoked when this returns. Their consumer
    /// queue must then drain before the movie writer is marked finished.
    public func complete() throws {
        let status = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        guard status == noErr else { throw Failure(operation: "complete", status: status) }
    }

    deinit { VTCompressionSessionInvalidate(session) }
}
#endif
