import AVFoundation
import CoreMedia

/// AIRMONO1018A: with AirPods connected the take runs in dual route: the capture audio is two
/// channels (iPhone microphone and AirPods microphone). Saved as is, the movie plays the iPhone
/// microphone in one ear and the AirPods in the other, and the iPhone microphone adds room noise.
/// The movie's audio is the AirPods microphone copied to both channels; the separate iPhone and
/// AirPods tracks are still recorded by the AirPods track recorder.
enum AudioChannelRemap {
    /// Returns a copy of `sampleBuffer` whose channels all carry `sourceChannel`, or nil when the
    /// buffer is not interleaved multi-channel linear PCM (the caller then uses the original).
    static func duplicating(channel sourceChannel: Int, in sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mChannelsPerFrame >= 2,
              sourceChannel >= 0, sourceChannel < Int(asbd.mChannelsPerFrame),
              asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
              asbd.mBitsPerChannel >= 8,
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let channelCount = Int(asbd.mChannelsPerFrame)
        let length = CMBlockBufferGetDataLength(block)
        let bytesPerSample = Int(asbd.mBitsPerChannel / 8)
        let frameSize = bytesPerSample * channelCount
        guard length > 0, length % frameSize == 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: length)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &bytes) == kCMBlockBufferNoErr else { return nil }
        for frame in 0..<(length / frameSize) {
            let base = frame * frameSize
            let source = base + sourceChannel * bytesPerSample
            for channel in 0..<channelCount where channel != sourceChannel {
                let target = base + channel * bytesPerSample
                for byte in 0..<bytesPerSample { bytes[target + byte] = bytes[source + byte] }
            }
        }
        var newBlock: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: length, flags: 0, blockBufferOut: &newBlock) == kCMBlockBufferNoErr,
              let newBlock else { return nil }
        let replaced = bytes.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: newBlock, offsetIntoDestination: 0, dataLength: length)
        }
        guard replaced == kCMBlockBufferNoErr else { return nil }
        var result: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: newBlock, formatDescription: format,
            sampleCount: CMItemCount(CMSampleBufferGetNumSamples(sampleBuffer)),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            packetDescriptions: nil, sampleBufferOut: &result) == noErr else { return nil }
        return result
    }
}
