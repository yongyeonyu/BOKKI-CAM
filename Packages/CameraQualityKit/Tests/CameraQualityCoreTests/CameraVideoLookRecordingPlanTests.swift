import CameraContracts
import Testing
@testable import CameraQualityCore

// LOGFILM1122: Log monitoring against a baked look.

@Test func logOriginalKeepsItsFileAndShowsTheLookOnTheViewfinderOnly() {
    let plan = CameraVideoColorProfilePolicy.recordingPlan(
        source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .originalWithMonitoring)
    #expect(plan.lookInFile == false)
    #expect(plan.lookOnViewfinder)
    // The writer is given no colour dictionary: the camera's own Log tags stay.
    #expect(plan.fileTagging == .keepsSource)
    #expect(plan.fileColor == nil)
    #expect(plan.viewfinderColor?.transferFunction == .rec709)
    #expect(plan.viewfinderColor?.bitDepth == .ten)
    #expect(plan.viewfinderMatchesFile == false)
}

@Test func bakedLookOnLogWritesACompleteSDRTagSetThatMatchesTheViewfinder() {
    let rec709 = CameraVideoColorProfilePolicy.recordingPlan(
        source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .bakedLook, bakedGamut: .rec709)
    #expect(rec709.lookInFile)
    #expect(rec709.fileTagging == .writes(.rec709))
    #expect(rec709.fileColor?.gamut == .rec709)
    #expect(rec709.fileColor?.bitDepth == .ten)
    #expect(rec709.fileColor?.dynamicRange == .sdr)
    #expect(rec709.viewfinderMatchesFile)

    let p3 = CameraVideoColorProfilePolicy.recordingPlan(
        source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .bakedLook, bakedGamut: .displayP3)
    #expect(p3.fileTagging == .writes(.displayP3))
    #expect(p3.viewfinderMatchesFile)
    // The tags written are the ones that describe the picture in the file.
    #expect(CameraVideoFileColorTags.tags(for: p3.fileColor!) == .displayP3)
    #expect(CameraVideoFileColorTags.tags(for: rec709.fileColor!) == .rec709)
    // A gamut a baked SDR file is not written in falls back to Rec. 709.
    let wide = CameraVideoColorProfilePolicy.recordingPlan(
        source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .bakedLook, bakedGamut: .rec2020)
    #expect(wide.fileTagging == .writes(.rec709))
}

@Test func logBakesIntoDisplayP3ByDefault() {
    #expect(CameraVideoColorProfilePolicy.logBakedGamut == .displayP3)
    let plan = CameraVideoColorProfilePolicy.recordingPlan(
        source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .bakedLook)
    #expect(plan.fileTagging == .writes(.displayP3))
    #expect(plan.fileColor?.gamut == .displayP3)
}

@Test func theTwoModesNeverShareAFilePictureOnLog() {
    let original = CameraVideoColorProfilePolicy.recordingPlan(
        source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .originalWithMonitoring)
    let baked = CameraVideoColorProfilePolicy.recordingPlan(
        source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .bakedLook)
    #expect(original.fileTagging != baked.fileTagging)
    #expect(original.lookInFile != baked.lookInFile)
    // Both show the same developed picture on the viewfinder: monitoring previews what baking would save.
    #expect(original.viewfinderColor == baked.viewfinderColor)
}

@Test func bakedLookOnSDRAndHDRStaysInTheSourceEncoding() {
    for (source, gamut, tags) in [
        (CameraVideoSourceEncoding.sdr, CameraColorGamut.displayP3, CameraVideoFileColorTags.displayP3),
        (.sdr, .rec709, .rec709), (.hlg, .rec2020, .hlg2020), (.pq, .rec2020, .pq2020)
    ] {
        let plan = CameraVideoColorProfilePolicy.recordingPlan(
            source: source, sourceGamut: gamut, hasLook: true, mode: .bakedLook)
        #expect(plan.lookInFile)
        #expect(plan.fileTagging == .keepsSource)
        #expect(plan.viewfinderMatchesFile)
        #expect(CameraVideoFileColorTags.tags(for: plan.fileColor!) == tags)
    }
}

@Test func aTakeWithoutALookIsTheSourceInEveryMode() {
    for source in CameraVideoSourceEncoding.allCases {
        for mode in CameraVideoLookRecordingMode.allCases {
            let plan = CameraVideoColorProfilePolicy.recordingPlan(
                source: source, sourceGamut: .rec2020, hasLook: false, mode: mode)
            #expect(plan.lookInFile == false)
            #expect(plan.lookOnViewfinder == false)
            #expect(plan.fileTagging == .keepsSource)
            #expect(plan.viewfinderMatchesFile)
        }
    }
}

@Test func tagsExistOnlyForPicturesAVideoFileCanName() {
    #expect(CameraVideoFileColorTags.tags(for: .sRGBSDR8Full) == nil)
    let linear = CameraVideoColorProfilePolicy.resolve(gamut: .rec2020, transferFunction: .linear, range: .full).output
    #expect(CameraVideoFileColorTags.tags(for: linear) == nil)
    #expect(CameraVideoFileColorTags.rec709.yCbCrMatrix == "ITU_R_709_2")
    #expect(CameraVideoFileColorTags.hlg2020.yCbCrMatrix == "ITU_R_2020")
}
