import CameraContracts
import CameraLUTRender
import CoreImage
import XCTest
@testable import CameraMediaProcessing

final class AdaptivePhotoExportTests: XCTestCase {
    func testDirectGradeRejectsScalingCroppingAndMirroring() {
        let size = CGSize(width: 1920, height: 1080)
        let portrait = CGSize(width: 1080, height: 1920)
        func check(_ t: CGAffineTransform, _ out: CGSize) -> CGImagePropertyOrientation? {
            CompositedVideoWriter.orientation(t, size: size, output: out)
        }
        XCTAssertEqual(check(.identity, size), .up)
        XCTAssertEqual(check(.init(a: 0,b: 1,c: -1,d: 0,tx: 1080,ty: 0), portrait), .right)
        XCTAssertEqual(check(.init(a: 0,b: -1,c: 1,d: 0,tx: 0,ty: 1920), portrait), .left)
        XCTAssertEqual(check(.init(a: -1,b: 0,c: 0,d: -1,tx: 1920,ty: 1080), size), .down)
        XCTAssertNil(check(.init(a: -1,b: 0,c: 0,d: 1,tx: 1920,ty: 0), size))
        XCTAssertNil(check(.init(translationX: 0, y: 1), size))
        XCTAssertNil(check(.init(scaleX: 0.5, y: 0.5), CGSize(width: 960, height: 540)))
        XCTAssertNil(check(.identity, portrait))
    }

    func testExportMatchesCameraPhotoGraph() throws {
        let root = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let looks = CameraLUTPresets.load(cubesIn: root.appendingPathComponent("ShotGuide/LUTs"), onSkipped: nil)
            .filter(CameraAdaptiveLook.supports)
        XCTAssertFalse(looks.isEmpty)
        let context = CIContext()
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let canvas = CGRect(x: 0, y: 0, width: 384, height: 128)
        let colors = [CIColor(red: 0.28, green: 0.28, blue: 0.28),
                      CIColor(red: 0.91, green: 0.9, blue: 0.92),
                      CIColor(red: 0.8, green: 0.45, blue: 0.2)]
        var chart = CIImage.empty()
        for (index, color) in colors.enumerated() {
            let patch = CGRect(x: 128 * index, y: 0, width: 128, height: 128)
            chart = CIImage(color: color).cropped(to: patch).composited(over: chart)
        }
        let data = try XCTUnwrap(context.jpegRepresentation(of: chart, colorSpace: space))
        let input = try XCTUnwrap(CIImage(data: data))
        func means(_ image: CIImage) -> [Int] {
            colors.indices.flatMap { index -> [Int] in
                let rect = CGRect(x: 128 * index + 32, y: 32, width: 64, height: 64)
                let area = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
                var rgba = [UInt8](repeating: 0, count: 4)
                context.render(area, toBitmap: &rgba, rowBytes: 4, bounds: area.extent, format: .RGBA8, colorSpace: space)
                return rgba.prefix(3).map(Int.init)
            }
        }
        let processor = CameraEncodedImageProcessor()
        for lut in looks {
            let frame = try CameraLUTRenderer.shared.filteredImage(input.clampedToExtent(), lut: lut, intensity: 0.8,
                canvas: canvas, recipeTable: .required, division: .off, adaptiveLook: true, capture: .photo)
            let reference = means(frame)
            for format in [CameraImageOutputFormat.jpeg, .heif] {
                let result = try processor.process(originalData: data, lut: lut, intensity: 0.8,
                    outputFormat: format, faces: [], adaptiveLook: true)
                let photo = try XCTUnwrap(CIImage(data: result.data))
                XCTAssertEqual(photo.extent, canvas)
                let diff = zip(means(photo), reference).map { abs($0 - $1) }.max()!
                print("ADAPT1218", lut.descriptor.identifier, format, "patch max", diff)
                XCTAssertLessThanOrEqual(diff, 5)
            }
        }
    }
}
