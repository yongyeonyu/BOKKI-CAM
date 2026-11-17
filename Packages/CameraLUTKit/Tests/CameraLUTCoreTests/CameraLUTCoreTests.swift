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

// LITE1103: the fast path reads the same cube the full parser reads, and hands it anything unusual.
struct CubeLUTFastParserTests {
    private let parser = CubeLUTParser()

    @Test func bundledCubesMatchTheFullParser() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../ShotGuide/LUTSources").standardizedFileURL
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "cube" }
        #expect(files.count > 10)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(try parser.parse(text) == parser.parseLineByLine(text), "\(file.lastPathComponent)")
        }
    }

    @Test func unusualFilesMatchTheFullParser() throws {
        let body = "0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n"
        let accepted = [
            "LUT_3D_SIZE 2\n" + body,
            "# comment\r\nTITLE \"A b\"\r\nLUT_3D_SIZE 2\r\n" + body.replacingOccurrences(of: "\n", with: "\r\n"),
            "LUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n" + body,
            "LUT_3D_SIZE 2\n" + body.replacingOccurrences(of: "1 ", with: "1e0 "),
            "LUT_3D_SIZE 2\n" + body.replacingOccurrences(of: "\n", with: " # c\n"),
            "LUT_3D_SIZE 2\n" + body.replacingOccurrences(of: "1 ", with: "0.1234567890123456789 "),
            "LUT_3D_SIZE 2\n" + body.replacingOccurrences(of: "0 0 0", with: "-0.5 .25 1.")
        ]
        for text in accepted {
            #expect(try parser.parse(text) == parser.parseLineByLine(text), "\(text)")
        }
        let rejected = ["", "0 0 0\n", "LUT_3D_SIZE 2\n0 0\n", "LUT_3D_SIZE 2\n" + body + "1 1 1\n", "LUT_3D_SIZE 2\nLUT_3D_SIZE 2\n" + body,
                        "LUT_3D_SIZE 2\n" + body.replacingOccurrences(of: "1 ", with: "1.2.3 ")]
        for text in rejected {
            #expect(throws: (any Error).self, "\(text)") { try parser.parse(text) }
        }
    }

    /// A domain other than 0…1 is refused at import (no renderer rescales to it), and a cube past
    /// Core Image's colour cube limit is refused before its rows are read.
    @Test func nonUnitDomainsAndOversizedCubesAreRefused() throws {
        let body = "0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n"
        #expect(throws: CubeLUTError.unsupportedDomain) {
            try parser.parse("LUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 2 2 2\n" + body)
        }
        #expect(throws: CubeLUTError.unsupportedDomain) {
            try parser.parse("LUT_3D_SIZE 2\nDOMAIN_MIN -0.1 0 0\n" + body)
        }
        #expect(throws: CubeLUTError.invalidDomain) {
            try parser.parse("LUT_3D_SIZE 2\nDOMAIN_MIN 1 1 1\nDOMAIN_MAX 0 0 0\n" + body)
        }
        let limit = CubeLUTParser.maximum3DSize
        #expect(throws: CubeLUTError.cubeTooLarge(size: limit + 1, maximum: limit)) {
            try parser.parse("LUT_3D_SIZE \(limit + 1)\n" + body)
        }
        #expect(throws: CubeLUTError.wrongValueCount(expected: limit * limit * limit, actual: 8)) {
            try parser.parse("LUT_3D_SIZE \(limit)\n" + body)
        }
    }
}

