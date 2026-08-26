import XCTest
@testable import LUTKit

final class LUTKitTests: XCTestCase {
    func testProcessorAppliesRoleLUTAndKeepsAlphaAndIntensityBounded() throws {
        let lut = try CubeLUTParser().parse("""
        LUT_3D_SIZE 2
        0 0 0
        0 0 1
        0 1 0
        0 1 1
        1 0 0
        1 0 1
        1 1 0
        1 1 1
        """, identifier: "swap-red-blue")
        let input = Data([255, 0, 32, 77])
        let full = try LUTProcessor().apply(to: input, lut: lut, intensity: 1)
        XCTAssertEqual(Array(full), [32, 0, 255, 77])

        let half = try LUTProcessor().apply(to: input, lut: lut, intensity: 0.5)
        XCTAssertEqual(Array(half), [144, 0, 144, 77])
        XCTAssertThrowsError(try LUTProcessor().apply(to: Data([0, 1, 2]), lut: lut))
    }

    func testStrictThreeDimensionalCubeParsing() throws {
        let cube = """
        TITLE \"Identity\"
        LUT_3D_SIZE 2
        DOMAIN_MIN 0 0 0
        DOMAIN_MAX 1 1 1
        0 0 0
        1 0 0
        0 1 0
        1 1 0
        0 0 1
        1 0 1
        0 1 1
        1 1 1
        """
        let lut = try CubeLUTParser().parse(cube, identifier: "identity", name: "Identity")
        XCTAssertEqual(lut.descriptor.dimension, .threeD)
        XCTAssertEqual(lut.values.count, 8)
        XCTAssertEqual(lut.title, "Identity")
    }

    func testParserRejectsWrongRowCountAndDuplicateHeaders() {
        XCTAssertThrowsError(try CubeLUTParser().parse("LUT_3D_SIZE 2\n0 0 0"))
        XCTAssertThrowsError(try CubeLUTParser().parse("LUT_3D_SIZE 2\nLUT_3D_SIZE 2"))
    }

    func testBuiltInIdentityIsComplete() {
        let lut = LUTCatalog.identity3D(size: 3)
        XCTAssertEqual(lut.values.count, 27)
        XCTAssertEqual(lut.descriptor.source, .builtIn)
    }

    func testSampleClampsNonFiniteInput() {
        let value = LUTCatalog.identity3D().sample(
            red: .nan,
            green: .infinity,
            blue: -.infinity
        )
        XCTAssertTrue(value.red.isFinite)
        XCTAssertTrue(value.green.isFinite)
        XCTAssertTrue(value.blue.isFinite)
    }
}
