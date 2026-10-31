@preconcurrency import AVFoundation
import CameraCore
import CoreMedia
import CoreVideo
import Foundation

/// MCPREV1006: release camera-owned pixels before writer startup, encoding,
/// Horizon or PiP work. Each sensor keeps its own FIFO and bounded pixel pool.
public final class MultiCameraRecordingFrameQueue: @unchecked Sendable {
    public static let ownedBufferAttachmentKey = "com.taption.shotguide.multicam.recordingOwnedBuffer"
    private let queue: DispatchQueue
    private let lock = NSLock()
    private let maximumQueuedFrames: Int
    private let maximumOwnedBuffers: Int
    private let pixelBudgetBytes: UInt64
    private var pool: CVPixelBufferPool?
    private var poolSignature: String?
    private var poolCapacity = 0
    private var pending = 0
    private var maximumPending = 0
    private var copiedFrames = 0
    private var orderedDrains = 0
    private var copyFailures = 0

    public init(label: String, maximumQueuedFrames: Int = 12, maximumOwnedBuffers: Int = 24) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
        self.maximumQueuedFrames = max(1, maximumQueuedFrames)
        self.maximumOwnedBuffers = max(4, maximumOwnedBuffers)
        // The budget changes buffer ownership only, never the media profile.
        pixelBudgetBytes = min(384 * 1_024 * 1_024,
                               max(96 * 1_024 * 1_024, ProcessInfo.processInfo.physicalMemory / 32))
    }

    /// One serial camera producer calls submit. Preview receives the owned
    /// sample immediately; the full-quality recording consumers run on FIFO.
    public func submit(
        _ source: CMSampleBuffer,
        preview: ((CMSampleBuffer) -> Void)? = nil,
        process: @escaping @Sendable (CMSampleBuffer) -> Void
    ) {
        // HWPATH-H1: the FIFO keeps up to maximumQueuedFrames past this callback, more than
        // AVFoundation's delivery pool holds, so this owner copies (one memcpy/plane into the pool).
        // Downstream preview sees the owned attachment and retains it without a second copy.
        let hasCapacity = lock.withLock { pending < maximumQueuedFrames }
        if hasCapacity, let owned = makeOwnedSample(source) {
            preview?(owned)
            lock.withLock {
                pending += 1
                copiedFrames += 1
                maximumPending = max(maximumPending, pending)
            }
            let ownedBox = UncheckedSendableBox(owned)
            queue.async { [self] in
                autoreleasepool { process(ownedBox.value) }
                lock.withLock { pending -= 1 }
            }
            return
        }
        // Sustained overload must not silently discard a recorded frame or
        // change quality. Drain in order instead of growing memory without a
        // bound; expose this exceptional slow path in the take's diagnostics.
        lock.withLock { orderedDrains += 1 }
        preview?(source)
        queue.sync { autoreleasepool { process(source) } }
    }

    /// The owner closes camera admission and drains its callbacks first.
    /// Only after this barrier may it stop the recorder's sample admission.
    public func drain() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    public func readback() -> [String: String] {
        lock.withLock {
            ["owned_copies": String(copiedFrames), "pending_frames": String(pending),
             "maximum_pending_frames": String(maximumPending),
             "ordered_pressure_drains": String(orderedDrains),
             "copy_failures": String(copyFailures), "pool_capacity": String(poolCapacity)]
        }
    }

    // Pool construction/copies are used only by the serial capture producer.
    // Consumers return their leases by releasing the app-owned sample buffers.
    private func makeOwnedSample(_ source: CMSampleBuffer) -> CMSampleBuffer? {
        guard let pixels = CMSampleBufferGetImageBuffer(source),
              let format = CMSampleBufferGetFormatDescription(source) else {
            lock.withLock { copyFailures += 1 }
            return nil
        }
        let width = CVPixelBufferGetWidth(pixels)
        let height = CVPixelBufferGetHeight(pixels)
        let type = CVPixelBufferGetPixelFormatType(pixels)
        let signature = "\(width)x\(height):\(type)"
        if signature != poolSignature {
            var newPool: CVPixelBufferPool?
            let attributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: type,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            guard CVPixelBufferPoolCreate(kCFAllocatorDefault,
                [kCVPixelBufferPoolMinimumBufferCountKey as String: 1] as CFDictionary,
                attributes as CFDictionary, &newPool) == kCVReturnSuccess, let newPool else {
                lock.withLock { copyFailures += 1 }
                return nil
            }
            let bytes = max(1, CVPixelBufferGetDataSize(pixels))
            let capacity = max(4, min(maximumOwnedBuffers, Int(pixelBudgetBytes / UInt64(bytes))))
            pool = newPool
            poolSignature = signature
            lock.withLock { poolCapacity = capacity }
        }
        guard let pool else { return nil }
        let capacity = lock.withLock { poolCapacity }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool,
            [kCVPixelBufferPoolAllocationThresholdKey as String: capacity] as CFDictionary,
            &destination) == kCVReturnSuccess, let destination else {
            lock.withLock { copyFailures += 1 }
            return nil
        }
        guard Self.copyPixels(pixels, to: destination) else {
            lock.withLock { copyFailures += 1 }
            return nil
        }
        CVBufferRemoveAllAttachments(destination)
        CVBufferPropagateAttachments(pixels, destination)
        var timing = CMSampleTimingInfo()
        var sample: CMSampleBuffer?
        guard CMSampleBufferGetSampleTimingInfo(source, at: 0, timingInfoOut: &timing) == noErr,
              CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: destination, formatDescription: format, sampleTiming: &timing,
                sampleBufferOut: &sample) == noErr, let sample else {
            lock.withLock { copyFailures += 1 }
            return nil
        }
        for mode in [kCMAttachmentMode_ShouldPropagate, kCMAttachmentMode_ShouldNotPropagate] {
            if let attachments = CMCopyDictionaryOfAttachments(allocator: kCFAllocatorDefault,
                target: source, attachmentMode: mode) {
                CMSetAttachments(sample, attachments: attachments, attachmentMode: mode)
            }
        }
        if let original = CMSampleBufferGetSampleAttachmentsArray(source, createIfNecessary: false) as? [NSDictionary],
           let copied = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            for (from, to) in zip(original, copied) {
                from.forEach { to[$0.key] = $0.value }
            }
        }
        CMSetAttachment(sample, key: Self.ownedBufferAttachmentKey as CFString,
                        value: kCFBooleanTrue, attachmentMode: kCMAttachmentMode_ShouldNotPropagate)
        return sample
    }

    private static func copyPixels(_ source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(destination, []) }
        let planes = CVPixelBufferGetPlaneCount(source)
        guard planes == CVPixelBufferGetPlaneCount(destination) else { return false }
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
            // Padding may differ between the camera and IOSurface pool. Copy
            // every active pixel and reject an incompatible layout explicitly.
            let bytes: Int
            switch CVPixelBufferGetPixelFormatType(source) {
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
