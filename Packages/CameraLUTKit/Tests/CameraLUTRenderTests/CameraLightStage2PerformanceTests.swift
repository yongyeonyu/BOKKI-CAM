import CoreImage
import CoreVideo
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120: one 48 MP `apply` per effect at the top of its ranges. Opt in: `LIGHT2_PERF=1 swift test --filter CameraLightStage2PerformanceTests`.
/// Prints the time of each and fails over the generous ceiling (`limit`, seconds, this machine, debug build).
final class CameraLightStage2PerformanceTests: XCTestCase {
    private let width = 8064, height = 6048
    private let limit = 60.0

    private func time(_ name: String, _ make: (CIImage, CGRect) -> CIImage) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIGHT2_PERF"] == "1", "set LIGHT2_PERF=1 to time 48 MP")
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        var dots: [(x: Double, y: Double, radius: Double)] = []
        for i in 0..<12 {
            let x: Double = 0.08 + 0.07 * Double(i)
            let y: Double = 0.3 + 0.15 * Double(i % 3)
            dots.append((x: x, y: y, radius: 14.0))
        }
        let source = LightTest.scene(width: 1008, height: 756, dots: dots, background: 0.1)
            .transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_64RGBAHalf, nil, &buffer)
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let start = Date()
        context.render(make(source, canvas), to: buffer!)
        let seconds = Date().timeIntervalSince(start)
        print("LIGHT2_PERF \(name) 48MP: \(String(format: "%.2f", seconds)) s")
        XCTAssertLessThan(seconds, limit, name)
    }

    func testPrism() throws { try time("prism") { CameraPrism(split: 0.02, angle: 45, fringe: 1, intensity: 1).apply(to: $0, canvas: $1) } }
    func testFilmDamage() throws { try time("damage") { CameraFilmDamage(dust: 1, scratches: 1, hairs: 1).apply(to: $0, canvas: $1) } }
    func testDateStamp() throws { try time("datestamp") { CameraDateStamp(size: 0.06, glow: 1).apply(to: $0, canvas: $1, date: Date()) } }
    func testGlow() throws { try time("glow") { CameraGlow(mode: .diffusion, radius: 0.08, intensity: 1).apply(to: $0, canvas: $1) } }
    func testHaze() throws {
        try time("haze") { image, canvas in
            CameraHaze(amount: 1, gradient: 1, softness: 1).apply(to: image, canvas: canvas, keep: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 4000, height: 6048)))
        }
    }
    func testGlitter() throws { try time("glitter") { CameraGlitter(density: 1, size: 0.03, points: 6, intensity: 1).apply(to: $0, canvas: $1) } }
}
