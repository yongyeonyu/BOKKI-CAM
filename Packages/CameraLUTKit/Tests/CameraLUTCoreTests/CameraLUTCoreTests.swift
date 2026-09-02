import Foundation
import CameraContracts
import Testing
@testable import CameraLUTCore

@Test func identityLUTHasExpectedSample() throws {
    let lut = LUTCatalog.identity3D()
    #expect(lut.sample(red: 0, green: 0, blue: 0) == (try LUTRGB(red: 0, green: 0, blue: 0)))
}

@Test func defaultLibraryAndSelectionUseAppleNoEffectIdentity() {
    let library = LUTLibrary()
    #expect(library.identifiers == ["identity"])

    let selection = CameraLUTSelection(identifier: "missing", intensity: 2, generation: 7)
    let resolved = library.resolve(selection)
    #expect(resolved.selection == CameraLUTSelection.identity(generation: 7))
    #expect(resolved.lut.descriptor.identifier == "identity")

    let configuration = MultiPhotoLUTConfiguration(identifier: "missing", intensity: 1)
    #expect(configuration.lutSelectionSnapshot == CameraLUTSelection(identifier: "missing", intensity: 1))
    #expect(configuration.selection(for: .front)?.identifier == "missing")
}

@Test func selectionAndProcessorClampNonFiniteOrOutOfRangeIntensity() throws {
    let lut = try CubeLUTParser().parse(
        """
        LUT_3D_SIZE 2
        0 0 0
        0 0 1
        0 1 0
        0 1 1
        1 0 0
        1 0 1
        1 1 0
        1 1 1
        """,
        identifier: "swap"
    )
    let processor = LUTProcessor()
    let rgba = Data([255, 0, 0, 91])

    #expect(CameraLUTSelection(identifier: "swap", intensity: -1).effectiveIntensity == 0)
    #expect(CameraLUTSelection(identifier: "swap", intensity: 2).effectiveIntensity == 1)
    #expect(CameraLUTSelection(identifier: "swap", intensity: .nan).effectiveIntensity == 0)
    #expect(try processor.apply(to: rgba, lut: lut, intensity: .nan) == rgba)
    #expect(try processor.apply(to: rgba, lut: lut, intensity: 2) == Data([0, 0, 255, 91]))
}

@Test func latestFrameGateAllowsOneInFlightAndKeepsNewestPendingFrame() async {
    let gate = LUTLatestFrameGate<Int>()
    let first = await gate.submit(1)
    #expect(first?.frame == 1)
    guard let first else { return }

    let second = await gate.submit(2)
    let third = await gate.submit(3)
    #expect(second == nil)
    #expect(third == nil)
    #expect(await gate.isInFlight)
    #expect(await gate.hasPendingFrame)

    let next = await gate.complete(first)
    #expect(next?.frame == 3)
    guard let next else { return }
    #expect(await gate.complete(first) == nil)
    #expect(await gate.complete(next) == nil)
    #expect(!(await gate.isInFlight))
    #expect(!(await gate.hasPendingFrame))
}
