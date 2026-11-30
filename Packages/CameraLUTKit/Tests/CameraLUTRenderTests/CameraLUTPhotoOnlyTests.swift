import CoreImage
@testable import CameraLUTRender
import XCTest

/// PRINT1111, PHOTOONLY1111: the look that is for photos only.
final class CameraLUTPhotoOnlyTests: XCTestCase {
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private lazy var context = CIContext(options: [.workingColorSpace: linear])

    private func pixel(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> SIMD3<Float> {
        var out = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &out, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: linear)
        return SIMD3(out[0], out[1], out[2])
    }

    private func grey(_ level: CGFloat, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: level, green: level, blue: level, colorSpace: linear)!).cropped(to: rect)
    }

    /// LUTSOKCHO1130: Sokcho divides each picture on its own, so it is photo-only too.
    func testOnlyNaplesAndSokchoArePhotoOnlyAndFrozenIdentifiersCount() {
        XCTAssertTrue(CameraLUTPresets.isPhotoOnly("shotguide-naples_print"))
        XCTAssertTrue(CameraLUTPresets.isPhotoOnly("shotguide-naples_print@0123456789abcdef"))
        let others = CameraLUTPresets.cities.map { "shotguide-" + $0.file }.filter { CameraLUTPresets.isPhotoOnly($0) }
        XCTAssertEqual(others, ["shotguide-sokcho_backlight", "shotguide-naples_print"])
    }

    /// The print's corner is paper whatever the picture, and its middle is still the picture.
    func testPrintFramesThePictureInPaper() {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 600)
        var frame = CameraLUTStylize.oldPrint
        frame.grain = 0
        let dark = frame.apply(to: grey(0.02, canvas), canvas: canvas, amount: 1)
        let paper = pixel(dark, 396, 596)
        XCTAssertGreaterThan(paper.x, 0.3)
        XCTAssertGreaterThan(paper.x, paper.z * 1.3, "paper is warm")
        XCTAssertLessThan(pixel(dark, 220, 330).y, 0.12, "the middle is still the dark picture")
        // The same place on a picture twice the size: the pattern is laid out in short sides.
        let big = CGRect(x: 0, y: 0, width: 800, height: 1200)
        let large = frame.apply(to: grey(0.02, big), canvas: big, amount: 1)
        XCTAssertEqual(pixel(large, 792, 1192).x, paper.x, accuracy: 0.08)
    }
}
