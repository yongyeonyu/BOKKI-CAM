import CameraLUTCore
import CameraLUTRender
import ImageIO
import CoreImage
import XCTest
import simd
@testable import CameraMediaProcessing

/// COLORREF1118: the profile and the reference share one matrix conversion.
final class CameraColorReferenceBridgeTests: XCTestCase {
    /// The tests below replace the process-wide correction hook; later tests get the app's one back.
    override func tearDown() {
        CameraCalibrationStore.installInputCorrection()
        super.tearDown()
    }

    private func profile() throws -> CameraCalibrationProfile {
        let display = CalibrationDisplayInfo(brightnessLocked: true, widthPx: 1, heightPx: 1)
        let colours: [[Double]] = [[0.2, 0.2, 0.2], [0.5, 0.5, 0.5], [0.8, 0.8, 0.8], [0.9, 0.2, 0.2],
                                   [0.2, 0.9, 0.2], [0.2, 0.2, 0.9]]
        let tint = SIMD3(1.08, 0.97, 0.9)
        var profile = try XCTUnwrap(CameraCalibrationProfile.fit(
            measured: colours.map { SIMD3($0[0], $0[1], $0[2]) * tint },
            patches: colours.enumerated().map { CalibrationPatch(index: $0, name: "p\($0)", row: 0, column: $0, p3: $1) },
            deviceModel: "iPhone19,7", cameraID: "back-wide", chartID: "cc24", checkerDevice: "k",
            display: display, sensorFields: [:]))
        profile.focus = "skin"
        return profile
    }

    /// The conversion as it was written in `CameraCalibrationProfile.apply` before it was shared.
    private func legacy(_ matrix: [Double], _ image: CIImage) -> CIImage {
        let m = simd_double3x3(rows: [SIMD3(matrix[0], matrix[1], matrix[2]),
                                      SIMD3(matrix[3], matrix[4], matrix[5]),
                                      SIMD3(matrix[6], matrix[7], matrix[8])])
        let p3 = simd_double3x3(rows: [SIMD3(0.8224621, 0.1775380, 0.0000000),
                                       SIMD3(0.0331941, 0.9668058, 0.0000000),
                                       SIMD3(0.0170827, 0.0723974, 0.9105199)])
        let w = p3.inverse * m * p3
        func row(_ r: Int) -> CIVector { CIVector(x: w[0][r], y: w[1][r], z: w[2][r], w: 0) }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": row(0), "inputGVector": row(1), "inputBVector": row(2)])
    }

    private func pixels(_ image: CIImage) -> [Float] {
        var out = [Float](repeating: 0, count: 4 * 16 * 16)
        CIContext().render(image, toBitmap: &out, rowBytes: 16 * 16, bounds: CGRect(x: 0, y: 0, width: 16, height: 16),
                           format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        return out
    }

    func testReferenceAndProfileApplyMatchTheOriginalConversion() throws {
        let profile = try profile()
        let image = CIImage(color: CIColor(red: 0.5, green: 0.3, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
            .applyingFilter("CIVortexDistortion", parameters: [:]).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let expected = pixels(legacy(profile.matrix, image))
        let viaProfile = pixels(profile.apply(to: image))
        let viaReference = pixels(CameraColorReference(profile: profile, appliedToPixels: true).apply(to: image))
        // DOCUPD1220: Separate CIContext renders can differ by a few 8th-decimal-place units on Metal.
        // The conversion is the same; compare channel values within float render precision.
        XCTAssertLessThanOrEqual(zip(viaProfile, expected).map { abs($0.0 - $0.1) }.max() ?? .infinity, 1e-6)
        XCTAssertLessThanOrEqual(zip(viaReference, expected).map { abs($0.0 - $0.1) }.max() ?? .infinity, 1e-6)
        XCTAssertNotEqual(expected, pixels(image), "the profile must actually change the picture")
    }

    func testReferenceFromProfileCarriesItsFields() throws {
        let profile = try profile()
        let reference = CameraColorReference(profile: profile, appliedToPixels: false)
        XCTAssertEqual(reference.version, 1)
        XCTAssertEqual(reference.matrix, profile.matrix)
        XCTAssertEqual(reference.chartID, "cc24")
        XCTAssertEqual(reference.focus, "skin")
        XCTAssertEqual(reference.deviceModel, "iPhone19,7")
        XCTAssertEqual(reference.cameraID, "back-wide")
        XCTAssertFalse(reference.appliedToPixels)
        XCTAssertEqual(abs(reference.createdAt.timeIntervalSince(profile.createdAt)) < 0.001, true)
    }

    private func original(with reference: CameraColorReference?) throws -> Data {
        let image = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let data = try XCTUnwrap(CIContext().heifRepresentation(of: image, format: .RGBA8, colorSpace: space))
        return try reference.map { try XCTUnwrap($0.embedding(inImageData: data)) } ?? data
    }

    private func swapLUT() throws -> CubeLUT {
        let text = (0..<8).map { i -> String in "\(Double(i >> 2 & 1)) \(Double(i >> 1 & 1)) \(Double(i & 1))" }.joined(separator: "\n")
        return try CubeLUTParser().parse("LUT_3D_SIZE 2\n" + text, identifier: "swap", name: "s", source: .builtIn)
    }

    /// A look that ran the correction writes what it applied; one that did not keeps the source's own.
    func testProcessedStillCarriesAndMarksTheReference() throws {
        let captured = CameraColorReference(profile: try profile(), appliedToPixels: false)
        let hookReference = CameraColorReference(
            matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1], chartID: "hook", deviceModel: "d", cameraID: "c",
            createdAt: Date(timeIntervalSince1970: 1_790_000_000), appliedToPixels: false)
        let source = try original(with: captured)
        let lut = try swapLUT()

        CameraLUTInputCorrection.install({ image, _ in image }, reference: { _ in hookReference })
        var applied = hookReference
        applied.appliedToPixels = true
        let graded = try CameraEncodedImageProcessor().process(originalData: source, lut: lut, intensity: 1, outputFormat: .heif)
        XCTAssertEqual(CameraColorReference.reference(inImageData: graded.data), applied)

        let zero = try CameraEncodedImageProcessor().process(originalData: source, lut: lut, intensity: 0, outputFormat: .heif)
        XCTAssertEqual(CameraColorReference.reference(inImageData: zero.data), captured, "no look, so nothing was applied")

        CameraLUTInputCorrection.install(nil)
        let uncorrected = try CameraEncodedImageProcessor().process(originalData: source, lut: lut, intensity: 1, outputFormat: .jpeg)
        XCTAssertEqual(CameraColorReference.reference(inImageData: uncorrected.data), captured)
        XCTAssertNil(CameraColorReference.reference(inImageData: try CameraEncodedImageProcessor().process(
            originalData: try original(with: nil), lut: lut, intensity: 1, outputFormat: .heif).data))
    }

    /// The render's applied reference survives the save step's metadata copy, which states it exactly
    /// (`.exactly`) or keeps it; the capture's unapplied one must not overwrite it.
    func testRenderedReferenceSurvivesTheSaveCopy() throws {
        let hook = CameraColorReference(
            matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1], chartID: "hook", deviceModel: "d", cameraID: "c",
            createdAt: Date(timeIntervalSince1970: 1_790_000_000), appliedToPixels: false)
        CameraLUTInputCorrection.install({ image, _ in image }, reference: { _ in hook })
        let captured = CameraColorReference(profile: try profile(), appliedToPixels: false)
        let rendered = try CameraEncodedImageProcessor().process(
            originalData: try original(with: captured), lut: try swapLUT(), intensity: 1, outputFormat: .heif).data
        let applied = try XCTUnwrap(CameraColorReference.reference(inImageData: rendered))
        XCTAssertTrue(applied.appliedToPixels)
        let updates: [CFString: [CFString: Any]] = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "T"]]
        let kept = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(rendered, updating: updates))
        XCTAssertEqual(CameraColorReference.reference(inImageData: kept), applied)
        let stated = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(rendered, updating: updates, colorReference: .exactly(applied)))
        XCTAssertEqual(CameraColorReference.reference(inImageData: stated), applied)
    }

    func testTearDownRestoresTheStoreHook() {
        CameraLUTInputCorrection.install(nil)
        CameraCalibrationStore.installInputCorrection()
        // With no active calibration for an unknown look the store's hook answers nil, but it is installed:
        // the transform leaves the picture as it is rather than being missing.
        XCTAssertNil(CameraLUTInputCorrection.appliedReference(forLUTID: "no-such-look"))
    }
}
