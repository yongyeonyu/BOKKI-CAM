import Testing
@testable import StillModes

private let proRAW = NaturalRAWFormat(pixelFormat: 1, isBayer: false, isAppleProRAW: true)
private let bayer14 = NaturalRAWFormat(pixelFormat: 2, isBayer: true, isAppleProRAW: false)
private let bayer16 = NaturalRAWFormat(pixelFormat: 3, isBayer: true, isAppleProRAW: false)

private func facts(
    requested: Bool = true,
    isPhotoMode: Bool = true,
    usesRawCodec: Bool = false,
    livePhotoEnabled: Bool = false,
    isBurst: Bool = false,
    rawFormats: [NaturalRAWFormat] = [bayer14]
) -> NaturalPhotoFacts {
    NaturalPhotoFacts(
        requested: requested, isPhotoMode: isPhotoMode, usesRawCodec: usesRawCodec,
        livePhotoEnabled: livePhotoEnabled, isBurst: isBurst, rawFormats: rawFormats
    )
}

@Test func naturalPicksTheFirstBayerFormatAndNeverProRAW() {
    #expect(NaturalPhotoPlan.bayerFormat(in: [proRAW, bayer14, bayer16]) == 2)
    #expect(NaturalPhotoPlan.bayerFormat(in: [proRAW]) == nil)
    #expect(NaturalPhotoPlan.bayerFormat(in: []) == nil)
    // A format that claims both is treated as ProRAW and skipped.
    let both = NaturalRAWFormat(pixelFormat: 9, isBayer: true, isAppleProRAW: true)
    #expect(NaturalPhotoPlan.bayerFormat(in: [both, bayer16]) == 3)
}

@Test func naturalResolvesToTheBayerFormat() {
    #expect(NaturalPhotoPlan.resolve(facts: facts(rawFormats: [proRAW, bayer14])) == .natural(pixelFormat: 2))
    #expect(NaturalPhotoPlan.resolve(facts: facts()).isNatural)
}

@Test func naturalFallsBackToStandardWithAReason() {
    #expect(NaturalPhotoPlan.resolve(facts: facts(requested: false)) == .standard(.notRequested))
    #expect(NaturalPhotoPlan.resolve(facts: facts(isPhotoMode: false)) == .standard(.notPhotoMode))
    #expect(NaturalPhotoPlan.resolve(facts: facts(usesRawCodec: true)) == .standard(.rawCodec))
    #expect(NaturalPhotoPlan.resolve(facts: facts(livePhotoEnabled: true)) == .standard(.livePhoto))
    #expect(NaturalPhotoPlan.resolve(facts: facts(isBurst: true)) == .standard(.burst))
    // A virtual multi-lens camera, or ProRAW only: no Bayer RAW.
    #expect(NaturalPhotoPlan.resolve(facts: facts(rawFormats: [])) == .standard(.noBayerFormat))
    #expect(NaturalPhotoPlan.resolve(facts: facts(rawFormats: [proRAW])) == .standard(.noBayerFormat))
}

@Test func onlyAMissingBayerFormatIsToldToTheUser() {
    #expect(NaturalPhotoFallback.noBayerFormat.userMessage != nil)
    for quiet in [NaturalPhotoFallback.notRequested, .notPhotoMode, .rawCodec, .livePhoto, .burst] {
        #expect(quiet.userMessage == nil)
    }
}

@Test func naturalRequestSkipsAppleMultiFrameWork() {
    #expect(NaturalPhotoPlan.qualityPrioritization == .speed)
    #expect(NaturalPhotoPlan.isAutoVirtualDeviceFusionEnabled == false)
    #expect(NaturalPhotoPlan.isAutoContentAwareDistortionCorrectionEnabled == false)
}

@Test func naturalSessionNeedsPhotoModeProcessedCodecAndNoLivePhoto() {
    #expect(NaturalPhotoPlan.wantsNaturalSession(
        requested: true, isPhotoMode: true, usesRawCodec: false, livePhotoEnabled: false))
    #expect(!NaturalPhotoPlan.wantsNaturalSession(
        requested: false, isPhotoMode: true, usesRawCodec: false, livePhotoEnabled: false))
    #expect(!NaturalPhotoPlan.wantsNaturalSession(
        requested: true, isPhotoMode: false, usesRawCodec: false, livePhotoEnabled: false))
    #expect(!NaturalPhotoPlan.wantsNaturalSession(
        requested: true, isPhotoMode: true, usesRawCodec: true, livePhotoEnabled: false))
    #expect(!NaturalPhotoPlan.wantsNaturalSession(
        requested: true, isPhotoMode: true, usesRawCodec: false, livePhotoEnabled: true))
}

@Test func naturalDevelopDefaultsAddNoSharpeningOrLocalToneMap() {
    let settings = NaturalRAWDevelopSettings.standard
    #expect(settings.sharpnessAmount == 0)
    #expect(settings.luminanceNoiseReductionAmount == 0.05)
    #expect(settings.colorNoiseReductionAmount == 0.35)
    #expect(settings.localToneMapAmount == 0)
    #expect(settings.isLensCorrectionEnabled)
    // Half of the decoder's contrast curve keeps highlights the sensor recorded.
    #expect(settings.boostAmount == 0.3)
    #expect(NaturalRAWDevelopSettings(boostAmount: 3).boostAmount == 1)
    #expect(NaturalRAWDevelopSettings(boostAmount: .nan).boostAmount == 0)
}

@Test func naturalDevelopValuesAreClamped() {
    let high = NaturalRAWDevelopSettings(
        sharpnessAmount: 4, luminanceNoiseReductionAmount: 0.9, colorNoiseReductionAmount: 2, localToneMapAmount: -1)
    #expect(high.sharpnessAmount == 1)
    #expect(high.luminanceNoiseReductionAmount == 0.2)
    #expect(high.colorNoiseReductionAmount == 1)
    #expect(high.localToneMapAmount == 0)
    let broken = NaturalRAWDevelopSettings(
        sharpnessAmount: .nan, luminanceNoiseReductionAmount: .infinity, colorNoiseReductionAmount: .nan)
    #expect(broken.sharpnessAmount == 0)
    #expect(broken.luminanceNoiseReductionAmount == 0)
    #expect(broken.colorNoiseReductionAmount == 0)
}

@Test func brightnessMatchMovesExposureTowardsTheReference() {
    // Developed twice as bright as the reference: one stop down.
    #expect(abs(NaturalBrightnessMatch.exposureOffset(developed: 0.4, reference: 0.2) + 1) < 0.001)
    #expect(abs(NaturalBrightnessMatch.exposureOffset(developed: 0.1, reference: 0.15) - 0.585) < 0.001)
    #expect(NaturalBrightnessMatch.exposureOffset(developed: 0.2, reference: 0.2) == 0)
}

@Test func brightnessMatchIsLimitedAndIgnoresBrokenInput() {
    #expect(NaturalBrightnessMatch.exposureOffset(developed: 0.9, reference: 0.01) == -2)
    #expect(NaturalBrightnessMatch.exposureOffset(developed: 0.01, reference: 0.9) == 1)
    #expect(NaturalBrightnessMatch.exposureOffset(developed: 0, reference: 0.2) == 0)
    #expect(NaturalBrightnessMatch.exposureOffset(developed: .nan, reference: 0.2) == 0)
    #expect(NaturalBrightnessMatch.clamped(.infinity) == 0)
}

@Test func brightnessLogAverageIsNotDecidedByAFewHighlights() {
    #expect(NaturalBrightnessMatch.logAverage([]) == nil)
    #expect(NaturalBrightnessMatch.logAverage([.nan]) == nil)
    let flat = NaturalBrightnessMatch.logAverage([Float](repeating: 0.18, count: 100))!
    #expect(abs(flat - 0.182) < 0.001)
    // Five blown pixels in a hundred move the plain mean by a quarter, the log average by far less.
    let withHighlights = NaturalBrightnessMatch.logAverage(
        [Float](repeating: 0.18, count: 95) + [Float](repeating: 1, count: 5))!
    #expect(withHighlights < 0.2)
    #expect(NaturalBrightnessMatch.logAverage([0, 0, 0])! > 0)
}

@Test func naturalSwitchesAVirtualCameraToThePhysicalWide() {
    #expect(NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: true, currentIsVirtual: true, hasPhysicalWide: true))
    #expect(!NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: false, currentIsVirtual: true, hasPhysicalWide: true))
    #expect(!NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: true, currentIsVirtual: false, hasPhysicalWide: true))
    #expect(!NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: true, currentIsVirtual: true, hasPhysicalWide: false))
}

@Test func naturalMovesALensWithoutBayerRAWToTheWide() {
    #expect(NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: true, lensOffersBayer: false, lensIsWide: false, hasWide: true))
    #expect(!NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: true, lensOffersBayer: true, lensIsWide: false, hasWide: true))
    // The wide itself is never left (Bayer can be hidden there for other reasons): no loop.
    #expect(!NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: true, lensOffersBayer: false, lensIsWide: true, hasWide: true))
    #expect(!NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: false, lensOffersBayer: false, lensIsWide: false, hasWide: true))
    #expect(!NaturalPhotoPlan.switchesToWideCamera(wantsNaturalSession: true, lensOffersBayer: false, lensIsWide: false, hasWide: false))
}

@Test func naturalNoiseReductionLevelsCoverTheDevelopRange() {
    #expect(NaturalNoiseReductionLevel.allCases.map(\.amount) == [0, 0.05, 0.1, 0.2])
    #expect(NaturalNoiseReductionLevel.nearest(to: nil) == .low)
    #expect(abs(Double(NaturalRAWDevelopSettings.standard.luminanceNoiseReductionAmount) - NaturalNoiseReductionLevel.low.amount) < 1e-6)
    #expect(NaturalNoiseReductionLevel.nearest(to: 0.12) == .medium)
    #expect(NaturalNoiseReductionLevel.nearest(to: 0.5) == .high)
    #expect(NaturalNoiseReductionLevel.nearest(to: .nan) == .low)
    for level in NaturalNoiseReductionLevel.allCases {
        let range = NaturalRAWDevelopSettings.luminanceNoiseReductionRange
        #expect(range.contains(Float(level.amount)))
    }
}

