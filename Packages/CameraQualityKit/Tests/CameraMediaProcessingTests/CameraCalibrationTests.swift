import CoreImage
import XCTest
import simd
@testable import CameraMediaProcessing

/// CALIB1101: protocol round trip, geometry, ΔE2000 reference values and an end-to-end synthetic
/// calibration (Checker screen drawn, tinted and seen in perspective, then measured and corrected).
final class CameraCalibrationTests: XCTestCase {
    func testMessagesRoundTripThroughJSON() throws {
        let display = CalibrationDisplayInfo(brightnessLocked: true, trueTone: false, widthPx: 2048, heightPx: 2732)
        let layout = CalibrationLayout(rows: 4, columns: 6, marginFraction: 0.12, gapFraction: 0.1, orientation: "landscape")
        let messages: [CalibrationMessage] = [
            .hello(device: "iPhone19,7"),
            .ready(device: "iPad14,6", display: display, charts: ["cc24_after2014"]),
            .show(seq: 3, target: .flat(p3: [1, 1, 1])),
            .shown(seq: 4, target: .chart(id: "cc24_after2014"), layout: layout,
                   patches: [CalibrationPatch(index: 0, name: "dark skin", row: 0, column: 0, p3: [0.45, 0.32, 0.27],
                                              lab: [37.5, 14.4, 14.9])]),
            .end, .error(seq: 5, message: "unknown chart"),
            .ready(device: "iPad14,6", display: display, charts: [], features: ["handshake"]),
            .show(seq: 6, target: .flat(p3: [0, 0, 0]), step: CalibrationStep(index: 2, total: 29, label: "Black")),
            .captured(seq: 6, ok: true, step: CalibrationStep(index: 2, total: 29, label: "Black")),
            .ack(seq: 6),
        ]
        for message in messages {
            XCTAssertEqual(try CalibrationMessage.decode(try message.encoded()), message)
        }
        let wire = String(data: try CalibrationMessage.show(seq: 1, target: .chart(id: "cc24_after2014")).encoded(), encoding: .utf8)!
        XCTAssertTrue(wire.contains("\"type\":\"show\"") && wire.contains("\"kind\":\"chart\""))
    }

    func testCheckerQRCodeCarriesTheToken() {
        let payload = CalibrationQRCode.payload(token: "A1B2")
        XCTAssertEqual(CalibrationQRCode.token(in: payload), "A1B2")
        XCTAssertNil(CalibrationQRCode.token(in: "https://example.com"))
        XCTAssertNil(CalibrationQRCode.token(in: "bokkicalib://connect?pv=9&token=A1B2"))
    }

    /// Screen found from a white and a black shot, even with a lamp brighter than the screen in
    /// the corner of the room (what broke the corner-marker search on a real photo).
    func testScreenIsFoundFromWhiteAndBlackShotsDespiteALamp() throws {
        let room = CGRect(x: 0, y: 0, width: 1200, height: 1600)
        let lamp = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 20, y: 1450, width: 160, height: 130))
        func photo(_ level: Double) -> CIImage {
            let screen = CIImage(color: CIColor(red: level, green: level, blue: level)).cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 1400))
                .applyingFilter("CIPerspectiveTransform", parameters: [
                    "inputTopLeft": CIVector(x: 140, y: 1400), "inputTopRight": CIVector(x: 1060, y: 1430),
                    "inputBottomRight": CIVector(x: 1040, y: 160), "inputBottomLeft": CIVector(x: 120, y: 140)])
            return lamp.composited(over: screen.composited(over: CIImage(color: CIColor(red: 0.12, green: 0.1, blue: 0.08)).cropped(to: room)))
                .cropped(to: room)
        }
        let white = try XCTUnwrap(CameraCalibrationAnalysis.Bitmap(image: photo(0.85)))
        let black = try XCTUnwrap(CameraCalibrationAnalysis.Bitmap(image: photo(0.02)))
        let corners = try CameraCalibrationAnalysis.screenCorners(white: white, black: black)
        // Bitmap rows run top-down: CI y 1400 → row 200.
        let expected: [SIMD2<Double>] = [SIMD2(140, 200), SIMD2(1060, 170), SIMD2(1040, 1440), SIMD2(120, 1460)]
        for (c, e) in zip(corners, expected) {
            XCTAssertEqual(c.x, e.x, accuracy: 12)
            XCTAssertEqual(c.y, e.y, accuracy: 12)
        }
    }

    func testDeltaE2000MatchesSharmaReferencePairs() {
        // Sharma, Wu & Dalal (2005) test data, pairs 1 and 17.
        XCTAssertEqual(CameraCalibrationAnalysis.deltaE2000(SIMD3(50, 2.6772, -79.7751), SIMD3(50, 0, -82.7485)), 2.0425, accuracy: 0.0005)
        XCTAssertEqual(CameraCalibrationAnalysis.deltaE2000(SIMD3(50, 2.5, 0), SIMD3(73, 25, -18)), 27.1492, accuracy: 0.0005)
    }

    func testFullScreenColourIsReadFromTheFrameCentre() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let screen = CIImage(color: CIColor(red: 0.62, green: 0.31, blue: 0.18, alpha: 1, colorSpace: p3)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 1600))
        // A dark room shows at the edges; only the centre counts.
        let photo = screen.cropped(to: CGRect(x: 0, y: 200, width: 1200, height: 1200))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 1600)))
        let value = try CameraCalibrationAnalysis.measureFlat(photo: photo)
        XCTAssertEqual(value.x, 0.62, accuracy: 0.01)
        XCTAssertEqual(value.y, 0.31, accuracy: 0.01)
        XCTAssertEqual(value.z, 0.18, accuracy: 0.01)
    }

    func testSyntheticScreenIsFoundMeasuredAndCorrected() throws {
        let width = 1000.0, height = 1400.0
        let layout = CalibrationLayout(rows: 6, columns: 4, marginFraction: 0.14, gapFraction: 0.12, orientation: "portrait")
        let display = CalibrationDisplayInfo(brightnessLocked: true, widthPx: Int(width), heightPx: Int(height))
        var patches: [CalibrationPatch] = []
        for r in 0..<6 { for c in 0..<4 {
            let i = r * 4 + c
            let p3 = [0.15 + 0.7 * Double((i * 37) % 24) / 23, 0.15 + 0.7 * Double((i * 11) % 24) / 23,
                      0.15 + 0.7 * Double((i * 5) % 24) / 23]
            patches.append(CalibrationPatch(index: i, name: "p\(i)", row: r, column: c, p3: p3))
        } }
        let p3Space = CGColorSpace(name: CGColorSpace.displayP3)!
        func box(_ rect: CGRect, _ rgb: [Double]) -> CIImage {
            CIImage(color: CIColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1, colorSpace: p3Space)!)
                .cropped(to: CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height))
        }
        var screen = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        let short = min(width, height), size = 0.06 * short, inset = 0.02 * short
        for corner in [CGRect(x: inset, y: inset, width: size, height: size),
                       CGRect(x: width - inset - size, y: inset, width: size, height: size),
                       CGRect(x: width - inset - size, y: height - inset - size, width: size, height: size),
                       CGRect(x: inset, y: height - inset - size, width: size, height: size)] {
            screen = box(corner, [1, 1, 1]).composited(over: screen)
        }
        for p in patches {
            screen = box(CameraCalibrationAnalysis.patchRect(row: p.row, column: p.column, layout: layout,
                                                             width: width, height: height), p.p3).composited(over: screen)
        }
        // The "camera": a warm cast with lowered blue (linear gains), seen slightly in perspective,
        // on a dark room.
        let tinted = screen.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1.08, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.02, y: 0.97, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0.03, z: 0.82, w: 0)])
        let photo = tinted.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: 140, y: 1500), "inputTopRight": CIVector(x: 1090, y: 1530),
            "inputBottomRight": CIVector(x: 1060, y: 110), "inputBottomLeft": CIVector(x: 120, y: 90)])
            .composited(over: CIImage(color: CIColor(red: 0.05, green: 0.05, blue: 0.05)).cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 1600)))
            .cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 1600))

        let bitmap = try XCTUnwrap(CameraCalibrationAnalysis.Bitmap(image: photo))
        let found = try CameraCalibrationAnalysis.findFiducials(in: bitmap)
        let canvas = CameraCalibrationAnalysis.canvasSize(display: display, layout: layout)
        let h = try XCTUnwrap(CameraCalibrationAnalysis.homography(
            from: CameraCalibrationAnalysis.fiducialCentres(width: canvas.x, height: canvas.y), to: found))
        let measured = CameraCalibrationAnalysis.samplePatches(in: bitmap, homography: h, layout: layout,
                                                               patches: patches, canvas: canvas)
        let profile = try XCTUnwrap(CameraCalibrationProfile.fit(
            measured: measured, patches: patches, deviceModel: "test", cameraID: "wide", chartID: "synthetic",
            checkerDevice: "test", display: display, sensorFields: [:]))
        XCTAssertGreaterThan(profile.averageDeltaEBefore, 3, "the tint must be visible before correction")
        XCTAssertLessThan(profile.averageDeltaEAfter, 1.5, "correction must bring patches back to target")
        XCTAssertLessThan(profile.averageDeltaEAfter, profile.averageDeltaEBefore / 3)

        // The one-call path finds the same patches, also with the Checker turned 90° and 180°.
        for degrees in [0.0, 90, 180] {
            let turned = photo.transformed(by: CGAffineTransform(rotationAngle: degrees * .pi / 180))
            let placed = turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
            let values = try CameraCalibrationAnalysis.measure(photo: placed, display: display, layout: layout, patches: patches)
            for (a, b) in zip(values, measured) {
                XCTAssertEqual(a.x, b.x, accuracy: 0.03, "rotation \(degrees)")
                XCTAssertEqual(a.y, b.y, accuracy: 0.03, "rotation \(degrees)")
            }
        }
    }
}
