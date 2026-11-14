import CoreImage
import Foundation
import XCTest
@testable import CameraLUTRender

/// Tuning aid, not a check: `LIGHT_TUNE_IN=<picture> LIGHT_TUNE_OUT=<folder> swift test --filter CameraLightTuningTests`
/// writes the picture with Glow and Starlight at their defaults, to look at.
final class CameraLightTuningTests: XCTestCase {
    func testWritesGlowAndStarlightOnAGivenPicture() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let input = environment["LIGHT_TUNE_IN"], let output = environment["LIGHT_TUNE_OUT"] else {
            throw XCTSkip("Set LIGHT_TUNE_IN and LIGHT_TUNE_OUT")
        }
        let picture = try XCTUnwrap(CIImage(contentsOf: URL(fileURLWithPath: input), options: [.applyOrientationProperty: true]))
        let context = CIContext()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let effects: [(String, CIImage)] = [
            ("glow", CameraLightStreak.default.apply(to: picture, canvas: picture.extent)),
            ("glow_up", CameraLightStreak(angleDegrees: 90, length: 0.5, intensity: 0.6).apply(to: picture, canvas: picture.extent)),
            ("star4", CameraStarlight.default.apply(to: picture, canvas: picture.extent)),
            ("star6", CameraStarlight(points: 6, angleDegrees: 45, length: 0.18, intensity: 0.6).apply(to: picture, canvas: picture.extent))
        ]
        for (name, image) in effects {
            let url = URL(fileURLWithPath: output).appendingPathComponent("\(name).jpg")
            try context.writeJPEGRepresentation(of: image, to: url, colorSpace: space)
        }
    }
}
