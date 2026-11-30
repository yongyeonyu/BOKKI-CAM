import CoreImage
import XCTest
import simd
@testable import CameraMediaProcessing

/// CALIB1101: protocol round trip, geometry, ΔE2000 reference values and an end-to-end synthetic
/// calibration (Checker screen drawn, tinted and seen in perspective, then measured and corrected).
final class CameraCalibrationTests: XCTestCase {
    /// CHARTLINK1130: a peer seen with another `pv` stays invitable, and the QR token rides in the invitation.
    func testInvitationChecksVersionFirstAndCarriesTheToken() {
        let v1 = ["pv": "1", "token": "ABC234"]
        XCTAssertNil(CameraCalibrationLink.invitation(info: ["pv": "2"], name: "iPad", token: nil, invited: []))
        XCTAssertNil(CameraCalibrationLink.invitation(info: nil, name: "iPad", token: nil, invited: []))
        XCTAssertEqual(CameraCalibrationLink.invitation(info: v1, name: "iPad", token: nil, invited: []), .some(nil))
        XCTAssertEqual(CameraCalibrationLink.invitation(info: v1, name: "iPad", token: "ABC234", invited: []),
                       .some(Data("ABC234".utf8)))
        XCTAssertNil(CameraCalibrationLink.invitation(info: v1, name: "iPad", token: "OTHER9", invited: []))
        XCTAssertNil(CameraCalibrationLink.invitation(info: v1, name: "iPad", token: nil, invited: ["iPad"]))
    }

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

    /// CHARTNAME1101: the renamed app and the builds already installed both connect.
    func testReadyDecodesWithEitherAppName() throws {
        for app in ["BOKKI Chart", "BOKKI Checker"] {
            let json = #"{"type":"ready","pv":1,"app":"\#(app)","device":"iPad","charts":["c"],"display":{"gamut":"P3","brightnessLocked":true,"widthPx":2048,"heightPx":2732}}"#
            guard case .ready(let device, _, let charts, _) = try CalibrationMessage.decode(Data(json.utf8)) else {
                return XCTFail("not ready")
            }
            XCTAssertEqual(device, "iPad")
            XCTAssertEqual(charts, ["c"])
        }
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

    // MARK: CALIBV2-1101

    func testResultAndStepPhaseRoundTrip() throws {
        let result = CalibrationResult(focus: "skin", look: "Istanbul Sepia", averageBefore: 6.2, averageAfter: 2.1,
                                       skinAverageAfter: 1.3, verifyAverageAfter: 2.4,
                                       patches: [.init(name: "dark skin", p3: [0.43, 0.32, 0.26], before: 5.1, after: 1.2, skin: true)])
        let messages: [CalibrationMessage] = [
            .result(seq: 41, result: result),
            .show(seq: 7, target: .flat(p3: [0.5, 0.5, 0.5]),
                  step: CalibrationStep(index: 3, total: 34, label: "Grey 50 %", phase: .exposure, retake: true))
        ]
        for message in messages {
            XCTAssertEqual(try CalibrationMessage.decode(message.encoded()), message)
        }
        // A v1 step (no phase / retake keys) still decodes.
        let v1 = #"{"type":"show","seq":1,"target":{"kind":"flat","p3":[1,1,1]},"step":{"index":1,"total":29,"label":"White"}}"#
        XCTAssertEqual(try CalibrationMessage.decode(Data(v1.utf8)),
                       .show(seq: 1, target: .flat(p3: [1, 1, 1]), step: CalibrationStep(index: 1, total: 29, label: "White")))
    }

    func testMonkSkinTonesConvertToDisplayP3() {
        let tones = CalibrationSkinTones.tones
        XCTAssertEqual(tones.count, 10)
        XCTAssertEqual(tones[0].name, "Skin tone 1")
        XCTAssertEqual(tones[0].p3[0], 0.9586, accuracy: 0.001)
        XCTAssertEqual(tones[9].p3[2], 0.1274, accuracy: 0.001)
    }

    /// A camera with a known colour error is corrected; the skin focus fits skin tighter than balanced.
    func testWeightedFitRecoversTheCameraAndFavoursSkin() throws {
        let error = simd_double3x3(rows: [SIMD3(0.92, 0.10, -0.02), SIMD3(0.03, 0.95, 0.02), SIMD3(0.01, -0.06, 1.05)])
        var colours: [(String, [Double], Bool)] = CalibrationSkinTones.tones.map { ($0.name, $0.p3, true) }
        for (i, p3) in [[0.8, 0.2, 0.2], [0.2, 0.7, 0.2], [0.2, 0.3, 0.8], [0.9, 0.8, 0.2], [0.6, 0.2, 0.7],
                        [0.1, 0.6, 0.7], [0.5, 0.5, 0.5], [0.9, 0.9, 0.9]].enumerated() {
            colours.append(("c\(i)", p3, false))
        }
        func samples(_ focus: CalibrationFocus, bend: Bool) -> [CameraCalibrationProfile.Sample] {
            colours.map { name, p3, skin in
                var m = error * CameraCalibrationAnalysis.linear(SIMD3(p3[0], p3[1], p3[2]))
                // A non-linear twist on saturated colours that one matrix cannot fully undo.
                if bend && !skin { m.z *= 1.15 }
                return .init(name: name, p3: p3, measured: m, weight: focus.weight(skin: skin, neutral: false), skin: skin)
            }
        }
        let display = CalibrationDisplayInfo(brightnessLocked: true, widthPx: 2048, heightPx: 2732)
        func fit(_ focus: CalibrationFocus, bend: Bool) throws -> CameraCalibrationProfile {
            let list = samples(focus, bend: bend)
            return try XCTUnwrap(CameraCalibrationProfile.fit(
                samples: list, verify: Array(list.prefix(3)), focus: focus, lutID: "shotguide-test", deviceModel: "test",
                cameraID: "wide", checkerDevice: "iPad", display: display, sensorFields: [:]))
        }
        let clean = try fit(.balanced, bend: false)
        XCTAssertLessThan(clean.averageDeltaEAfter, 0.6)
        XCTAssertGreaterThan(clean.averageDeltaEBefore, 1)
        XCTAssertEqual(clean.lutID, "shotguide-test")
        XCTAssertEqual(clean.verify?.count, 3)

        func skinError(_ p: CameraCalibrationProfile) -> Double {
            let skin = p.patches.filter { $0.name.hasPrefix("Skin tone") }
            return skin.map(\.deltaEAfter).reduce(0, +) / Double(skin.count)
        }
        let balanced = try fit(.balanced, bend: true), skin = try fit(.skin, bend: true)
        XCTAssertLessThan(skinError(skin), skinError(balanced))
        XCTAssertEqual(skin.focus, "skin")
    }

    func testFlatStatsFlagsAMovedPhone() {
        let size = 100
        func raster(_ edge: Bool) -> CameraCalibrationAnalysis.LinearBitmap {
            var pixels = [Float](repeating: 0, count: size * size * 4)
            for y in 0..<size { for x in 0..<size {
                let v: Float = edge && x > 60 ? 0.02 : 0.4
                pixels[(y * size + x) * 4] = v; pixels[(y * size + x) * 4 + 1] = v; pixels[(y * size + x) * 4 + 2] = v
            } }
            return .init(width: size, height: size, pixels: pixels)
        }
        let corners: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(100, 0), SIMD2(100, 100), SIMD2(0, 100)]
        XCTAssertLessThan(CameraCalibrationAnalysis.flatStats(raster(false), corners: corners).unevenness, 0.01)
        XCTAssertGreaterThan(CameraCalibrationAnalysis.flatStats(raster(true), corners: corners).unevenness, 0.08)
    }

    /// CALIBFF1101: prints the flat-field reading of a device run's DNGs when CALIB_DNG_DIR is set
    /// (01-White.dng, 02-Black.dng, then any flats).
    func testDeviceRunFlatFieldWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["CALIB_DNG_DIR"] else { throw XCTSkip("set CALIB_DNG_DIR") }
        func load(_ name: String) throws -> CameraCalibrationAnalysis.LinearBitmap {
            let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(name))
            return try XCTUnwrap(CameraCalibrationAnalysis.developRAW(data).flatMap { CameraCalibrationAnalysis.LinearBitmap(image: $0) })
        }
        let white = try load("01-White.dng"), black = try load("02-Black.dng")
        let corners = try CameraCalibrationAnalysis.screenCorners(white: white, black: black)
        let field = CameraCalibrationAnalysis.flatField(white: white, black: black, corners: corners)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".dng") }.sorted().dropFirst(2)
        for name in names {
            let flat = try load(name)
            let old = CameraCalibrationAnalysis.flatStats(flat, corners: corners).unevenness
            let new = CameraCalibrationAnalysis.flatStats(flat, field: field)
            print(String(format: "CALIBFF %@ old %.3f new %.3f mean %.3f %.3f %.3f", name, old, new.unevenness,
                         new.mean.x, new.mean.y, new.mean.z))
        }
    }

    // MARK: CALIB1102

    func testCatalogMessagesRoundTripAndMatchTheChartWire() throws {
        let info = CalibrationChartInfo(id: "gray_6", title: "6-step gray", category: "gray", rows: 1, columns: 6, count: 6)
        let messages: [CalibrationMessage] = [
            .catalogRequest, .catalog([info]), .catalog([]),
            .describe(seq: 9, id: "gray_6"), .describe(seq: nil, id: "gray_6"),
            .described(seq: 9, id: "gray_6", info: info,
                       patches: [CalibrationPatch(index: 0, name: "g0", row: 0, column: 0, p3: [0, 0, 0], lab: [0, 0, 0], clipped: true)]),
        ]
        for message in messages {
            XCTAssertEqual(try CalibrationMessage.decode(message.encoded()), message)
        }
        XCTAssertEqual(String(data: try CalibrationMessage.catalogRequest.encoded(), encoding: .utf8), #"{"type":"catalog"}"#)
        let wire = #"{"type":"catalog","future":1,"catalog":[{"id":"skin_monk","title":"Monk","category":"skin","subtitle":"s","rows":2,"columns":5,"count":10,"source":"x","extra":true}]}"#
        XCTAssertEqual(try CalibrationMessage.decode(Data(wire.utf8)),
                       .catalog([CalibrationChartInfo(id: "skin_monk", title: "Monk", category: "skin", subtitle: "s",
                                                      rows: 2, columns: 5, count: 10, source: "x")]))
        XCTAssertThrowsError(try CalibrationMessage.decode(Data(#"{"type":"describe"}"#.utf8)))
    }

    func testPatchesTargetEncodesAsSpecifiedAndValidates() throws {
        let target = CalibrationTarget.patches(rows: 1, columns: 2, patches: [
            CalibrationCustomPatch(name: "skin A", lab: [65, 18, 17]), CalibrationCustomPatch(p3: [0.5, 0.5, 0.5])])
        let message = CalibrationMessage.show(seq: 7, target: target)
        XCTAssertEqual(try CalibrationMessage.decode(message.encoded()), message)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: message.encoded()) as? [String: Any])
        let t = try XCTUnwrap(json["target"] as? [String: Any])
        XCTAssertEqual(t["kind"] as? String, "patches")
        XCTAssertEqual(t["rows"] as? Int, 1)
        XCTAssertEqual((t["patches"] as? [[String: Any]])?.first?["lab"] as? [Double], [65, 18, 17])
        XCTAssertNil((t["patches"] as? [[String: Any]])?.first?["p3"])
        XCTAssertNil(target.problem)

        func bad(_ rows: Int, _ columns: Int, _ patches: [CalibrationCustomPatch]) -> String? {
            CalibrationTarget.patches(rows: rows, columns: columns, patches: patches).problem
        }
        let gray = CalibrationCustomPatch(p3: [0.5, 0.5, 0.5])
        XCTAssertNotNil(bad(2, 2, [gray]))
        XCTAssertNotNil(bad(0, 0, []))
        XCTAssertNotNil(bad(1, 1, [CalibrationCustomPatch(p3: [1.2, 0, 0])]))
        XCTAssertNotNil(bad(1, 1, [CalibrationCustomPatch(lab: [101, 0, 0])]))
        XCTAssertNotNil(bad(1, 1, [CalibrationCustomPatch(lab: [50, 201, 0])]))
        XCTAssertNotNil(bad(1, 1, [CalibrationCustomPatch(name: "empty", p3: [0, 0])]))
        XCTAssertNil(bad(32, 32, Array(repeating: gray, count: 1024)))
        XCTAssertNotNil(bad(1, 1025, Array(repeating: gray, count: 1025)))
        // A flat or chart target never has a problem.
        XCTAssertNil(CalibrationTarget.chart(id: "x").problem)
    }

    func testClippedIsOptionalOnTheWireAndMarksPatchesUnreliable() throws {
        let old = #"{"type":"shown","seq":1,"target":{"kind":"chart","id":"c"},"patches":[{"index":0,"name":"a","row":0,"column":0,"p3":[1,0,0]}]}"#
        guard case .shown(_, _, _, let patches) = try CalibrationMessage.decode(Data(old.utf8)) else { return XCTFail() }
        XCTAssertNil(patches[0].clipped)
        XCTAssertTrue(patches[0].isReliable)
        let new = old.replacingOccurrences(of: #""p3":[1,0,0]"#, with: #""p3":[1,0,0],"clipped":true"#)
        guard case .shown(_, _, _, let clippedPatches) = try CalibrationMessage.decode(Data(new.utf8)) else { return XCTFail() }
        XCTAssertFalse(clippedPatches[0].isReliable)
        // Not sent when absent: an old Checker sees the CALIB1101 patch shape.
        let encoded = String(data: try JSONEncoder().encode(patches[0]), encoding: .utf8)!
        XCTAssertFalse(encoded.contains("clipped"))
    }

    func testNewRequestsAreNotSentToAChartWithoutTheFeature() async throws {
        let link = CameraCalibrationLink(displayName: "test")
        XCTAssertTrue(link.features.isEmpty)      // an old Chart's `ready` lists no CALIB1102 feature
        func unsupported(_ feature: String, _ call: () async throws -> Void) async {
            do { try await call(); XCTFail("sent without \(feature)") } catch {
                XCTAssertEqual(error as? CameraCalibrationLink.LinkError, .unsupported(feature))
            }
        }
        await unsupported("catalog") { _ = try await link.catalog() }
        await unsupported("catalog") { _ = try await link.describe("gray_6") }
        await unsupported("custom") {
            _ = try await link.show(rows: 1, columns: 1, patches: [CalibrationCustomPatch(p3: [0, 0, 0])])
        }
    }

    func testClippedPatchesAreLeftOutOfTheFit() throws {
        let display = CalibrationDisplayInfo(brightnessLocked: true, widthPx: 100, heightPx: 100)
        let colours: [[Double]] = [[0.2, 0.2, 0.2], [0.5, 0.5, 0.5], [0.8, 0.8, 0.8], [0.9, 0.2, 0.2],
                                   [0.2, 0.9, 0.2], [0.2, 0.2, 0.9], [1, 0, 0]]
        let patches = colours.enumerated().map { i, p3 in
            CalibrationPatch(index: i, name: "p\(i)", row: 0, column: i, p3: p3, clipped: i == 6 ? true : nil)
        }
        let measured = colours.map { SIMD3($0[0], $0[1], $0[2]) }
        let profile = try XCTUnwrap(CameraCalibrationProfile.fit(
            measured: measured, patches: patches, deviceModel: "d", cameraID: "c", chartID: "x",
            checkerDevice: "k", display: display, sensorFields: [:]))
        XCTAssertEqual(profile.patches.map(\.name), (0..<6).map { "p\($0)" })

        func sample(_ i: Int, clipped: Bool) -> CameraCalibrationProfile.Sample {
            let c = SIMD3(colours[i][0], colours[i][1], colours[i][2])
            return .init(name: "p\(i)", p3: colours[i], measured: CameraCalibrationAnalysis.linear(c), weight: 1, skin: false,
                         clipped: clipped)
        }
        let samples = (0..<7).map { sample($0, clipped: $0 == 6) }
        let v2 = try XCTUnwrap(CameraCalibrationProfile.fit(
            samples: samples, verify: [sample(0, clipped: false), sample(6, clipped: true)], focus: .balanced, lutID: "l",
            deviceModel: "d", cameraID: "c", checkerDevice: "k", display: display, sensorFields: [:]))
        XCTAssertEqual(v2.patches.count, 6)
        XCTAssertEqual(v2.verify?.count, 1)
    }

    // MARK: CALIBVERIFY1102

    func testVerifyShotLoopShowsOncePerTargetAndShootsEveryLUT() {
        let shots = CalibrationVerifyPlan.shots(targets: 3, luts: 4)
        XCTAssertEqual(shots.count, 12)
        // Target-major: all LUTs of a target before the next target (one `show` per target).
        XCTAssertEqual(shots.map(\.target), [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2])
        XCTAssertEqual(shots.map(\.lut), [0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3])
        XCTAssertTrue(CalibrationVerifyPlan.shots(targets: 2, luts: 0).isEmpty)
        XCTAssertEqual(CalibrationVerifyPlan.showLabel(target: "red", luts: 12), "Verify · red · 12 LUTs")
        XCTAssertEqual(CalibrationVerifyPlan.showLabel(target: "red", luts: 1), "Verify · red")
        XCTAssertEqual(CalibrationVerifyPlan.shotLabel(target: "red", lutName: "Berlin Gray", lut: 2, of: 12),
                       "Verify · red · LUT 3 of 12 · Berlin Gray")
    }

    func testLUTSelectionIsRememberedAndNewLUTsStartChosen() throws {
        let suite = "CalibrationLUTSelectionTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let all = ["berlin", "dublin", "helsinki"]
        XCTAssertEqual(CalibrationLUTSelection(defaults: defaults).selected(from: all), all)
        CalibrationLUTSelection(defaults: defaults).setSelected("dublin", false)
        // A new object on the same defaults (a later launch) sees the choice.
        let later = CalibrationLUTSelection(defaults: defaults)
        XCTAssertEqual(later.selected(from: all), ["berlin", "helsinki"])
        XCTAssertFalse(later.isSelected("dublin"))
        XCTAssertEqual(later.selected(from: all + ["zurich"]), ["berlin", "helsinki", "zurich"])
        later.setSelected("dublin", true)
        XCTAssertEqual(CalibrationLUTSelection(defaults: defaults).selected(from: all), all)
    }

    func testPerLUTVerifyAveragesAndRidesOnTheResultWithoutBreakingOldOnes() throws {
        let ideal = SIMD3(0.5, 0.5, 0.5)
        let off = SIMD3(0.55, 0.5, 0.5)
        let lut = CalibrationLUTVerify(id: "berlin", name: "Berlin Gray", names: ["red", "blue"],
                                       expected: [ideal, ideal], actual: [ideal, off])
        XCTAssertEqual(lut.patches[0].deltaE, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(lut.patches[1].deltaE, 0.5)
        XCTAssertEqual(lut.average, (lut.patches[0].deltaE + lut.patches[1].deltaE) / 2, accuracy: 1e-12)

        let result = CalibrationResult(focus: "balanced", look: "Berlin Gray", averageBefore: 5, averageAfter: 2,
                                       skinAverageAfter: 1, verifyAverageAfter: 2, patches: [], verifyLUTs: [lut])
        XCTAssertEqual(try CalibrationMessage.decode(CalibrationMessage.result(seq: 1, result: result).encoded()),
                       .result(seq: 1, result: result))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: CalibrationMessage.result(seq: 1, result: result).encoded())
                                 as? [String: Any])
        let rows = try XCTUnwrap((json["result"] as? [String: Any])?["verifyLUTs"] as? [[String: Any]])
        XCTAssertEqual(Set(rows[0].keys), ["id", "name", "average", "patches"])
        XCTAssertEqual(Set((rows[0]["patches"] as? [[String: Any]])?[0].keys.map { $0 } ?? []), ["name", "deltaE"])
        // Without LUT numbers the key is absent, so the CALIB1101 shape is unchanged.
        let plain = CalibrationResult(focus: "balanced", look: "x", averageBefore: 1, averageAfter: 1,
                                      skinAverageAfter: 1, verifyAverageAfter: 1, patches: [])
        let plainJSON = String(data: try CalibrationMessage.result(seq: 2, result: plain).encoded(), encoding: .utf8)!
        XCTAssertFalse(plainJSON.contains("verifyLUTs"))
    }

    func testProfileKeepsPerLUTVerifyAndOldProfilesStillDecode() throws {
        let display = CalibrationDisplayInfo(brightnessLocked: true, widthPx: 1, heightPx: 1)
        let colours: [[Double]] = [[0.2, 0.2, 0.2], [0.5, 0.5, 0.5], [0.8, 0.8, 0.8], [0.9, 0.2, 0.2],
                                   [0.2, 0.9, 0.2], [0.2, 0.2, 0.9]]
        var profile = try XCTUnwrap(CameraCalibrationProfile.fit(
            measured: colours.map { SIMD3($0[0], $0[1], $0[2]) },
            patches: colours.enumerated().map { CalibrationPatch(index: $0, name: "p\($0)", row: 0, column: $0, p3: $1) },
            deviceModel: "d", cameraID: "c", chartID: "x", checkerDevice: "k", display: display, sensorFields: [:]))
        XCTAssertNil(profile.verifyLUTs)
        profile.verifyLUTs = [CalibrationLUTVerify(id: "a", name: "A", patches: [.init(name: "red", deltaE: 1.5)])]
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(CameraCalibrationProfile.self, from: encoder.encode(profile)).verifyLUTs,
                       profile.verifyLUTs)
        XCTAssertEqual(profile.result(look: "A", skinNames: []).verifyLUTs, profile.verifyLUTs)
        // A profile saved before this feature has no key and decodes with nil.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(profile)) as? [String: Any])
        object["verifyLUTs"] = nil
        XCTAssertNil(try decoder.decode(CameraCalibrationProfile.self,
                                        from: JSONSerialization.data(withJSONObject: object)).verifyLUTs)
    }
}

