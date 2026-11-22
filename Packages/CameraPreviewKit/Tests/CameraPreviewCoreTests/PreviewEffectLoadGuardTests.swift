import Foundation
import Testing
@testable import CameraPreviewCore

// LOGFILM1122: the viewfinder's effects under heat and dropped frames.

@Test func seriousHeatDropsTheGlowAtOnceAndCriticalLeavesColourOnly() {
    var guardState = PreviewEffectLoadGuard()
    #expect(guardState.record(dropped: false, thermalState: .nominal) == .full)
    #expect(guardState.record(dropped: false, thermalState: .fair) == .full)
    // The first frame after the phone turns serious already has no glow; grain stays.
    let serious = guardState.record(dropped: false, thermalState: .serious)
    #expect(serious == .withoutGlow)
    #expect(serious.drawsGlow == false)
    #expect(serious.drawsGrain)
    let critical = guardState.record(dropped: false, thermalState: .critical)
    #expect(critical == .colourOnly)
    #expect(critical.drawsGlow == false)
    #expect(critical.drawsGrain == false)
}

@Test func heatIsNotWaitedOutByFramesThatKeepUp() {
    var guardState = PreviewEffectLoadGuard()
    for _ in 0..<(PreviewEffectLoadGuard.framesPerRecovery * 5) {
        #expect(guardState.record(dropped: false, thermalState: .serious) == .withoutGlow)
    }
}

@Test func coolingBringsEffectsBackOneStepAtATime() {
    var guardState = PreviewEffectLoadGuard()
    guardState.record(dropped: false, thermalState: .critical)
    // Cool again: not full at once.
    #expect(guardState.record(dropped: false, thermalState: .nominal) == .colourOnly)
    for _ in 0..<(PreviewEffectLoadGuard.framesPerRecovery - 2) { guardState.record(dropped: false, thermalState: .nominal) }
    #expect(guardState.level == .colourOnly)
    #expect(guardState.record(dropped: false, thermalState: .nominal) == .withoutGlow)
    for _ in 0..<(PreviewEffectLoadGuard.framesPerRecovery - 1) { guardState.record(dropped: false, thermalState: .nominal) }
    #expect(guardState.level == .withoutGlow)
    #expect(guardState.record(dropped: false, thermalState: .nominal) == .full)
}

@Test func droppedFramesInARowStepDownAndASingleDropDoesNot() {
    var guardState = PreviewEffectLoadGuard()
    // Two drops, then a frame on time: nothing changes.
    guardState.record(dropped: true, thermalState: .nominal)
    guardState.record(dropped: true, thermalState: .nominal)
    #expect(guardState.record(dropped: false, thermalState: .nominal) == .full)
    for _ in 0..<(PreviewEffectLoadGuard.dropsPerStep - 1) { guardState.record(dropped: true, thermalState: .nominal) }
    #expect(guardState.level == .full)
    #expect(guardState.record(dropped: true, thermalState: .nominal) == .withoutGlow)
    for _ in 0..<PreviewEffectLoadGuard.dropsPerStep { guardState.record(dropped: true, thermalState: .nominal) }
    #expect(guardState.level == .colourOnly)
    // It stops at the lowest level.
    for _ in 0..<20 { guardState.record(dropped: true, thermalState: .nominal) }
    #expect(guardState.level == .colourOnly)
}

@Test func recoveryNeverGoesAboveWhatTheHeatAllows() {
    var guardState = PreviewEffectLoadGuard()
    for _ in 0..<(PreviewEffectLoadGuard.dropsPerStep * 2) { guardState.record(dropped: true, thermalState: .serious) }
    #expect(guardState.level == .colourOnly)
    for _ in 0..<(PreviewEffectLoadGuard.framesPerRecovery * 4) { guardState.record(dropped: false, thermalState: .serious) }
    #expect(guardState.level == .withoutGlow)
}

@Test func levelsAreOrderedFromColourOnlyToFull() {
    #expect(PreviewEffectLevel.allCases.sorted() == [.colourOnly, .withoutGlow, .full])
    #expect(PreviewEffectLoadGuard.ceiling(for: .nominal) == .full)
    #expect(PreviewEffectLoadGuard.ceiling(for: .serious) == .withoutGlow)
    #expect(PreviewEffectLoadGuard.ceiling(for: .critical) == .colourOnly)
}
