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
            // W2 S5: reuse shared CameraPixelBufferPoolFactory.
            let (newPool, status) = CameraPixelBufferPoolFactory.makePool(
                width: width, height: height, pixelFormat: type,
                minimumBufferCount: 1, metalCompatible: true
            )
            guard status == kCVReturnSuccess, let newPool else {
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
        guard CameraPixelBufferPoolFactory.copyPixelBuffer(pixels, to: destination) else {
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
}
