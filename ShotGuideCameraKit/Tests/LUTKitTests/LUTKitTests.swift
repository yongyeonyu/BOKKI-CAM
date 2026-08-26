import XCTest
@testable import LUTKit

final class LUTKitTests: XCTestCase {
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
}
