// PERF1011A1: Single-owner stereo PCM storage. The recorder serializes access;
// this reference type deliberately does not promise thread safety or Sendable.
public final class AudioRoutePCMBuffer {
    public private(set) var startFrame: Int64
    public var frameCount: Int { (storage.count - consumedSamples) / 2 }
    public var endFrame: Int64 { startFrame + Int64(frameCount) }

    private let maximumFrames: Int
    private var storage: [Float] = []
    private var consumedSamples = 0

    public init(startFrame: Int64, maximumFrames: Int) {
        precondition(maximumFrames > 0 && maximumFrames <= Int.max / 4)
        self.startFrame = startFrame
        self.maximumFrames = maximumFrames
    }

    public func insert(samples: [Float], at incomingStartFrame: Int64) {
        guard !samples.isEmpty, samples.count.isMultiple(of: 2) else { return }
        var incomingStartFrame = incomingStartFrame
        var incoming = samples[...]
        if frameCount == 0 {
            guard incomingStartFrame >= startFrame else { return }
            startFrame = incomingStartFrame
        }
        if incomingStartFrame < startFrame {
            let droppedFrames = min(Int64(incoming.count / 2), startFrame - incomingStartFrame)
            guard droppedFrames < Int64(incoming.count / 2) else { return }
            incoming = incoming.dropFirst(Int(droppedFrames) * 2)
            incomingStartFrame += droppedFrames
        }

        if incomingStartFrame > endFrame {
            let gap = incomingStartFrame - endFrame
            if gap > Int64(maximumFrames) {
                storage.removeAll(keepingCapacity: true)
                consumedSamples = 0
                startFrame = incomingStartFrame
            } else {
                append(contentsOf: repeatElement(Float.zero, count: Int(gap) * 2))
            }
        } else {
            let overlap = max(0, endFrame - incomingStartFrame)
            guard overlap < Int64(incoming.count / 2) else { return }
            incoming = incoming.dropFirst(Int(overlap) * 2)
        }
        append(contentsOf: incoming)
    }

    public func samples(startFrame: Int64, frameCount: Int) -> [Float] {
        precondition(frameCount >= 0 && frameCount <= Int.max / 2)
        var output = [Float](repeating: 0, count: frameCount * 2)
        let overlapStart = max(startFrame, self.startFrame)
        let overlapEnd = min(startFrame + Int64(frameCount), endFrame)
        guard overlapEnd > overlapStart else { return output }
        let sourceOffset = consumedSamples + Int(overlapStart - self.startFrame) * 2
        let destinationOffset = Int(overlapStart - startFrame) * 2
        let count = Int(overlapEnd - overlapStart) * 2
        output.replaceSubrange(destinationOffset..<(destinationOffset + count),
                               with: storage[sourceOffset..<(sourceOffset + count)])
        return output
    }

    public func discard(before frame: Int64) {
        guard frame > startFrame else { return }
        discardFirstFrames(Int(min(Int64(frameCount), frame - startFrame)))
    }

    private func discardFirstFrames(_ count: Int) {
        consumedSamples += count * 2
        startFrame += Int64(count)
        if consumedSamples == storage.count {
            storage.removeAll(keepingCapacity: true)
            consumedSamples = 0
        }
    }

    private func append<C: Collection>(contentsOf samples: C) where C.Element == Float {
        // Cap before appending, including large callbacks and zero-filled gaps.
        // This preserves the same newest frames as trimming after an append.
        let excess = max(0, frameCount * 2 + samples.count - maximumFrames * 2)
        let existingDrop = min(excess, frameCount * 2)
        discardFirstFrames(existingDrop / 2)
        let incomingDrop = excess - existingDrop
        startFrame += Int64(incomingDrop / 2)

        // Trimming each 10ms block advances only an index. Compact amortized
        // on append, once at least half the storage has been consumed.
        if consumedSamples > 0, consumedSamples >= storage.count / 2 {
            storage.removeFirst(consumedSamples)
            consumedSamples = 0
        }
        storage.append(contentsOf: samples.dropFirst(incomingDrop))
    }
}
