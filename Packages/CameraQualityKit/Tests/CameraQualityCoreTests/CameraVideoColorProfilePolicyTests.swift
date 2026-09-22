import CameraContracts
import Testing
@testable import CameraQualityCore

@Test func videoColorProfilePolicyResolvesSDRAndHLGProfiles() {
    let sdr = CameraVideoColorProfilePolicy.resolve(
        gamut: .rec709,
        transferFunction: .rec709,
        range: .video
    )
    #expect(sdr == CameraImageColorContract(
        input: .rec709SDR8Video,
        working: .rec709SDR8Video,
        output: .rec709SDR8Video
    ))

    let hlg = CameraVideoColorProfilePolicy.resolve(
        gamut: .displayP3,
        transferFunction: .hlg,
        range: .full
    )
    let expectedHLG = CameraColorDescriptor(
        gamut: .displayP3,
        transferFunction: .hlg,
        range: .full,
        bitDepth: .ten,
        dynamicRange: .hdr
    )
    #expect(hlg.input == expectedHLG)
    #expect(hlg.working == expectedHLG)
    #expect(hlg.output == expectedHLG)
}

@Test func videoColorProfilePolicyPreservesPQAndLinearHDRRules() {
    let pq = CameraVideoColorProfilePolicy.resolve(
        gamut: .rec2020,
        transferFunction: .pq,
        range: .video
    )
    #expect(pq.output == .rec2020HDR10Video)

    let linear = CameraVideoColorProfilePolicy.resolve(
        gamut: .rec2020,
        transferFunction: .linear,
        range: .full
    )
    #expect(linear.output.dynamicRange == .hdr)
    #expect(linear.output.bitDepth == .sixteenFloat)
    #expect(linear.output.range == .full)

    let nonRec2020Linear = CameraVideoColorProfilePolicy.resolve(
        gamut: .displayP3,
        transferFunction: .linear,
        range: .video
    )
    #expect(nonRec2020Linear.output.dynamicRange == .sdr)
    #expect(nonRec2020Linear.output.bitDepth == .eight)
}
