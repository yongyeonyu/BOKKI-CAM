import CoreImage
import XCTest
@testable import CameraLUTRender

/// CINEMA1122: helpers of the cinema tests. Pictures are built from float bitmaps (row 0 is the top, as a bitmap
/// read-back counts) so a test can name a pixel as (x, y from the top).
enum Cinema {
    struct Frame {
        let width: Int, height: Int
        var data: [Float]
        init(width: Int, height: Int, _ pixel: (Int, Int) -> (Float, Float, Float)) {
            self.width = width
            self.height = height
            data = [Float](repeating: 1, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let p = pixel(x, y)
                    let i = (y * width + x) * 4
                    data[i] = p.0; data[i + 1] = p.1; data[i + 2] = p.2; data[i + 3] = 1
                }
            }
        }
        func at(_ x: Int, _ y: Int) -> (r: Float, g: Float, b: Float, a: Float) {
            let i = (y * width + x) * 4
            return (data[i], data[i + 1], data[i + 2], data[i + 3])
        }
        var image: CIImage {
            CIImage(bitmapData: Data(bytes: data, count: data.count * 4), bytesPerRow: width * 16,
                    size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: nil)
        }
        var canvas: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    }

    static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    static func read(_ image: CIImage, _ width: Int, _ height: Int) -> Frame {
        var frame = Frame(width: width, height: height) { _, _ in (0, 0, 0) }
        context.render(image, toBitmap: &frame.data, rowBytes: width * 16, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBAf, colorSpace: nil)
        return frame
    }

    /// A dark picture with white discs at (x, y from the top).
    static func discs(_ width: Int, _ height: Int, _ dots: [(Double, Double, Double)], background: Float = 0.02) -> Frame {
        Frame(width: width, height: height) { x, y in
            for dot in dots where hypot(Double(x) + 0.5 - dot.0, Double(y) + 0.5 - dot.1) <= dot.2 { return (1, 1, 1) }
            return (background, background, background)
        }
    }

    static func flat(_ width: Int, _ height: Int, _ r: Float, _ g: Float, _ b: Float) -> Frame {
        Frame(width: width, height: height) { _, _ in (r, g, b) }
    }

    /// A picture with NaN, infinity and negative values scattered in it.
    static func hostile(_ width: Int, _ height: Int) -> Frame {
        Frame(width: width, height: height) { x, y in
            switch (x + y * 7) % 11 {
            case 0: return (.nan, 0.5, 0.5)
            case 1: return (.infinity, .infinity, 0.2)
            case 2: return (-0.3, 0.1, -.infinity)
            case 3: return (1, 1, 1)
            default: return (Float(x % 7) / 7, Float(y % 5) / 5, 0.3)
            }
        }
    }

    /// Every channel finite and alpha 1.
    static func assertClean(_ frame: Frame, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        var bad = 0, alpha = 0
        for i in stride(from: 0, to: frame.data.count, by: 4) {
            if !(frame.data[i].isFinite && frame.data[i + 1].isFinite && frame.data[i + 2].isFinite) { bad += 1 }
            if abs(frame.data[i + 3] - 1) > 0.002 { alpha += 1 }
        }
        XCTAssertEqual(bad, 0, "\(message): non-finite pixels", file: file, line: line)
        XCTAssertEqual(alpha, 0, "\(message): alpha changed", file: file, line: line)
    }

    static func maxDifference(_ a: Frame, _ b: Frame) -> Float {
        zip(a.data, b.data).map { abs($0 - $1) }.filter { $0.isFinite }.max() ?? 0
    }

    static func requiresGPU() throws {
        try XCTSkipIf(CameraCinemaGPU.shared == nil, "no Metal device")
    }

    /// An encode/decode round trip.
    static func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }
}
