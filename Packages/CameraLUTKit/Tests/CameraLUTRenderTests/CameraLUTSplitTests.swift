import CameraLUTCore
@testable import CameraLUTRender
import CoreImage
import XCTest

/// LUTSOKCHO1130: a look with two colour tables, one for the subject and one for what is behind it.
final class CameraLUTSplitTests: XCTestCase {
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private lazy var context = CIContext(options: [.workingColorSpace: linear])
    private let look = "test-two-tables"
    private let canvas = CGRect(x: 0, y: 0, width: 400, height: 300)

    private var bundledCubes: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
    }

    override func tearDown() {
        CameraLUTSplit.setBack(nil, forIdentifier: look)
        CameraLUTSplit.loadBacks(from: bundledCubes)
        super.tearDown()
    }

    private func pixel(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> SIMD3<Float> {
        var out = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &out, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: linear)
        return SIMD3(out[0], out[1], out[2])
    }

    private func assertColour(_ got: SIMD3<Float>, _ want: SIMD3<Float>, _ note: String = "", line: UInt = #line) {
        let off = max(abs(got.x - want.x), abs(got.y - want.y), abs(got.z - want.z))
        XCTAssertLessThan(off, 0.02, "\(got) \(note)", line: line)
    }

    private func flat(_ level: CGFloat, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: level, green: level, blue: level, colorSpace: linear)!).cropped(to: rect)
    }

    /// A table that turns every colour into one.
    private func table(_ r: Int, _ g: Int, _ b: Int, id: String) throws -> CubeLUT {
        let text = "LUT_3D_SIZE 2\n" + String(repeating: "\(r) \(g) \(b)\n", count: 8)
        return try CubeLUTParser().parse(text, identifier: id, name: id, source: .builtIn)
    }

    /// Dark and flat on the left, bright and flat on the right.
    private var backlit: CIImage {
        flat(0.004, CGRect(x: 0, y: 0, width: 200, height: 300)).composited(over: flat(0.7, canvas))
    }

    func testSokchoIsListedInOrderPhotoOnlyAndCarriesItsSecondTable() throws {
        let looks = try CameraLUTPresets.load(cubesIn: bundledCubes)
        let names = looks.map(\.descriptor.name)
        let sokcho = try XCTUnwrap(names.firstIndex(of: "Sokcho"))
        XCTAssertEqual(names[sokcho - 1], "Jeju")
        XCTAssertEqual(looks[sokcho].descriptor.identifier, "shotguide-sokcho_backlight")
        XCTAssertEqual(looks[sokcho].descriptor.size, 33)
        XCTAssertEqual(CameraLUTPresets.flag(forIdentifier: "shotguide-sokcho_backlight"), "🇰🇷")
        XCTAssertEqual(CameraLUTPresets.group(forIdentifier: "shotguide-sokcho_backlight"), "Clean")
        XCTAssertTrue(CameraLUTPresets.isPhotoOnly("shotguide-sokcho_backlight"))
        XCTAssertTrue(CameraLUTPresets.lastSkippedCubes.isEmpty)
        // The second table is found by the look's identifier (a frozen one too) and is not a look of its own.
        let back = try XCTUnwrap(CameraLUTSplit.back(forIdentifier: "shotguide-sokcho_backlight@0123456789abcdef"))
        XCTAssertEqual(back.descriptor.size, 33)
        XCTAssertNotEqual(back.values, looks[sokcho].values)
        XCTAssertFalse(looks.contains { $0.descriptor.identifier.contains("back") && $0.descriptor.identifier != "shotguide-sokcho_backlight" })
        XCTAssertEqual(looks.filter { CameraLUTSplit.isSplit($0.descriptor.identifier) }.map(\.descriptor.name), ["Sokcho"])
        XCTAssertEqual(CameraLUTSplit.bundledIdentifiers, ["shotguide-sokcho_backlight"])
    }

    func testAMissingSecondTableLeavesAnOrdinaryLookAndIsReported() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        // Another folder without the file is reported, and leaves the table read from the app's own folder alone.
        XCTAssertEqual(CameraLUTSplit.loadBacks(from: bundledCubes), [])
        XCTAssertEqual(CameraLUTSplit.loadBacks(from: empty), ["sokcho_backlight_back"])
        XCTAssertTrue(CameraLUTSplit.isSplit("shotguide-sokcho_backlight"))
        // The folder that gave the table, once the file is gone from it, leaves the look an ordinary one.
        let copy = empty.appendingPathComponent("copy", isDirectory: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: bundledCubes.appendingPathComponent("sokcho_backlight_back.cubebin"),
                                         to: copy.appendingPathComponent("sokcho_backlight_back.cubebin"))
        XCTAssertEqual(CameraLUTSplit.loadBacks(from: copy), [])
        try FileManager.default.removeItem(at: copy.appendingPathComponent("sokcho_backlight_back.cubebin"))
        XCTAssertEqual(CameraLUTSplit.loadBacks(from: copy), ["sokcho_backlight_back"])
        XCTAssertFalse(CameraLUTSplit.isSplit("shotguide-sokcho_backlight"))
        XCTAssertEqual(CameraLUTSplit.loadBacks(from: bundledCubes), [])
        XCTAssertTrue(CameraLUTSplit.isSplit("shotguide-sokcho_backlight"))
    }

    /// The dark part and the part with fine detail are the subject; a bright, smooth part is the background.
    func testTheDivisionTakesDarkAndDetailedPartsAsTheSubject() throws {
        let mask = try XCTUnwrap(CameraLUTSplit.mask(for: backlit, canvas: canvas))
        XCTAssertEqual(mask.extent, canvas)
        XCTAssertGreaterThan(pixel(mask, 50, 150).x, 0.95)
        XCTAssertLessThan(pixel(mask, 350, 150).x, 0.05)
        // Bright, but full of fine detail: in focus.
        let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputColor0": CIColor(red: 0.45, green: 0.45, blue: 0.45, colorSpace: linear)!,
            "inputColor1": CIColor(red: 0.8, green: 0.8, blue: 0.8, colorSpace: linear)!,
            "inputWidth": 2, "inputSharpness": 1, kCIInputCenterKey: CIVector(x: 0, y: 0)
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 200, height: 300))
        let detailed = try XCTUnwrap(CameraLUTSplit.mask(for: checker.composited(over: flat(0.7, canvas)), canvas: canvas))
        XCTAssertGreaterThan(pixel(detailed, 50, 150).x, 0.95)
        XCTAssertLessThan(pixel(detailed, 350, 150).x, 0.05)
        // Nothing to divide on a canvas without a size.
        XCTAssertNil(CameraLUTSplit.mask(for: backlit, canvas: .infinite))
        XCTAssertNil(CameraLUTSplit.mask(for: backlit, canvas: .zero))
    }

    /// The same picture at another size and place divides the same way: the work is done at one size.
    func testTheDivisionDoesNotDependOnThePicturesSize() throws {
        let big = CGRect(x: 100, y: 50, width: 4000, height: 3000)
        let picture = flat(0.004, CGRect(x: 100, y: 50, width: 2000, height: 3000)).composited(over: flat(0.7, big))
        let mask = try XCTUnwrap(CameraLUTSplit.mask(for: picture, canvas: big))
        XCTAssertEqual(mask.extent, big)
        XCTAssertGreaterThan(pixel(mask, 600, 1500).x, 0.95)
        XCTAssertLessThan(pixel(mask, 3600, 1500).x, 0.05)
    }

    /// A large picture's sensor noise is not fine detail: a bright, noisy, out-of-focus background stays background.
    /// The noise (about 9 % per pixel, a high-ISO frame) left after a plain shrink reads as focus (0.42 measured); after Lanczos it does not.
    func testNoiseInALargePictureIsNotTakenForFocus() throws {
        let big = CGRect(x: 0, y: 0, width: 4000, height: 3000)
        // Opaque first: the generator's own alpha is random, and the matrix works on unpremultiplied colour.
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.settingAlphaOne(in: .infinite)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.3, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.3, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.3, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.55, y: 0.55, z: 0.55, w: 1)
            ]).cropped(to: big)
        let picture = flat(0.004, CGRect(x: 0, y: 0, width: 2000, height: 3000)).composited(over: noise)
        let mask = try XCTUnwrap(CameraLUTSplit.mask(for: picture, canvas: big))
        XCTAssertGreaterThan(pixel(mask, 600, 1500).x, 0.95)
        XCTAssertLessThan(pixel(mask, 3400, 1500).x, 0.05, "the noisy background")
    }

    func testEachPartOfThePictureTakesItsOwnTable() throws {
        let renderer = CameraLUTRenderer()
        let green = try table(0, 1, 0, id: look)
        CameraLUTSplit.setBack(try table(1, 0, 0, id: look + "#back"), forIdentifier: look)
        let divided = try renderer.filteredImage(backlit, lut: green, intensity: 1, canvas: canvas)
        assertColour(pixel(divided, 50, 150), SIMD3(0, 1, 0), "the dark subject takes the look's own table")
        assertColour(pixel(divided, 350, 150), SIMD3(1, 0, 0), "the bright background takes the second table")
        // A frozen copy of the look is the same look.
        let frozen = try table(0, 1, 0, id: look + "@0123456789abcdef")
        assertColour(pixel(try renderer.filteredImage(backlit, lut: frozen, intensity: 1, canvas: canvas), 350, 150), SIMD3(1, 0, 0))
        // Switched off, and in the live grade's bake (no finish), the look's own table is everywhere.
        let off = try renderer.filteredImage(backlit, lut: green, intensity: 1, canvas: canvas, division: .off)
        assertColour(pixel(off, 350, 150), SIMD3(0, 1, 0))
        let bake = try renderer.filteredImage(backlit, lut: green, intensity: 1, canvas: canvas, includesFinish: false)
        assertColour(pixel(bake, 350, 150), SIMD3(0, 1, 0))
        // A replaced second table is used at once, not the one prepared before.
        CameraLUTSplit.setBack(try table(0, 0, 1, id: look + "#back"), forIdentifier: look)
        assertColour(pixel(try renderer.filteredImage(backlit, lut: green, intensity: 1, canvas: canvas), 350, 150), SIMD3(0, 0, 1))
        // An ordinary look is untouched.
        CameraLUTSplit.setBack(nil, forIdentifier: look)
        assertColour(pixel(try renderer.filteredImage(backlit, lut: green, intensity: 1, canvas: canvas), 350, 150), SIMD3(0, 1, 0))
    }

    func testACallersDivisionIsUsedAtAnySizeAndStrengthMixesBothParts() throws {
        let renderer = CameraLUTRenderer()
        let green = try table(0, 1, 0, id: look)
        CameraLUTSplit.setBack(try table(1, 0, 0, id: look + "#back"), forIdentifier: look)
        // The caller says the right half is the subject, on a mask a tenth of the picture's size.
        let small = CGRect(x: 0, y: 0, width: 40, height: 30)
        let given = flat(1, CGRect(x: 20, y: 0, width: 20, height: 30)).composited(over: flat(0, small))
        let divided = try renderer.filteredImage(backlit, lut: green, intensity: 1, canvas: canvas, division: .mask(given))
        assertColour(pixel(divided, 350, 150), SIMD3(0, 1, 0))
        assertColour(pixel(divided, 50, 150), SIMD3(1, 0, 0))
        // At half strength each part is halfway between the picture and its own table.
        let half = try renderer.filteredImage(backlit, lut: green, intensity: 0.5, canvas: canvas)
        let back = pixel(half, 350, 150), front = pixel(half, 50, 150)
        XCTAssertGreaterThan(back.x, back.y + 0.1)
        XCTAssertGreaterThan(back.z, 0.2, "the picture's own grey is still there")
        XCTAssertGreaterThan(front.y, front.x + 0.1)
    }

    /// Sokcho itself on a backlit picture: the background keeps more of its light than the subject's table would leave it.
    func testSokchoLeavesTheBackgroundItsOwnTable() throws {
        let renderer = CameraLUTRenderer()
        let sokcho = try XCTUnwrap(try CameraLUTPresets.load(cubesIn: bundledCubes).first { $0.descriptor.name == "Sokcho" })
        let divided = try renderer.filteredImage(backlit, lut: sokcho, intensity: 1, canvas: canvas, includesCorrection: false)
        let single = try renderer.filteredImage(backlit, lut: sokcho, intensity: 1, canvas: canvas, includesCorrection: false, division: .off)
        XCTAssertEqual(pixel(divided, 50, 150).y, pixel(single, 50, 150).y, accuracy: 0.002, "the subject is the same either way")
        XCTAssertGreaterThan(abs(pixel(divided, 350, 150).y - pixel(single, 350, 150).y), 0.01, "the background is not")
    }

    /// Visual check only: SOKCHO_PHOTO=<a JPEG> SOKCHO_OUT=<folder> writes the division and Sokcho with and without it.
    func testWriteSokchoOnAPhotoWhenAsked() throws {
        let env = ProcessInfo.processInfo.environment
        guard let photo = env["SOKCHO_PHOTO"], let out = env["SOKCHO_OUT"] else { throw XCTSkip("visual check only") }
        let image = try XCTUnwrap(CIImage(contentsOf: URL(fileURLWithPath: photo), options: [.applyOrientationProperty: true]))
        let sokcho = try XCTUnwrap(try CameraLUTPresets.load(cubesIn: bundledCubes).first { $0.descriptor.name == "Sokcho" })
        let renderer = CameraLUTRenderer()
        let folder = URL(fileURLWithPath: out, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        func write(_ picture: CIImage, _ name: String) throws {
            try context.writeJPEGRepresentation(of: picture, to: folder.appendingPathComponent(name), colorSpace: sRGB)
        }
        try write(try XCTUnwrap(CameraLUTSplit.mask(for: image, canvas: image.extent)), "mask.jpg")
        try write(try renderer.filteredImage(image, lut: sokcho, intensity: 1, canvas: image.extent), "sokcho.jpg")
        try write(try renderer.filteredImage(image, lut: sokcho, intensity: 1, canvas: image.extent, division: .off), "sokcho-one-table.jpg")
    }
}
