// MACCAT1206: MapLibre has no Mac Catalyst slice, so these map tests run on iPhone and iPad only.
#if canImport(MapLibre)
import CameraUI
import CoreLocation
import SwiftUI
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
import enum CameraCore.RideHUDMapDirectionPolicy
import MapLibre
import Foundation
import UIKit
import XCTest
import Vision
@testable import ShotGuide

final class RideHUDLayoutTests: XCTestCase {
    func testHUDLAN1009SidebarAndVerticalMapFitWithoutChangingPortraitSnapshot() throws {
        for size in [CGSize(width: 782, height: 440), CGSize(width: 735, height: 375), CGSize(width: 3840, height: 2160)] {
            for scale in [0.55, 1, 1.6] {
                var snapshot = RideHUDLayoutSnapshot.dashboardDefault
                for id in RideHUDWidgetID.allCases { snapshot.set(.init(normalizedX: 0.84, normalizedY: 0.4, scale: scale), for: id) }
                let original = snapshot
                let export = snapshot.exportLayout(style: .dashboard, opacity: 1, landscapePresentation: true)
                let resolved = RideHUDDashboardLayoutMetrics.resolvingCollisions(export, in: size)
                let sidebar = HUDLandscapeLayout.sidebar(in: size)
                let frames = RideHUDWidgetID.allCases.filter { $0 != .map }.map {
                    RideHUDDashboardLayoutMetrics.placedFrame(for: $0, layout: resolved, in: size)
                }
                for (i, frame) in frames.enumerated() {
                    XCTAssertGreaterThanOrEqual(frame.minX, sidebar.minX - 0.001)
                    XCTAssertLessThanOrEqual(frame.maxX, sidebar.maxX + 0.001)
                    XCTAssertGreaterThanOrEqual(frame.minY, sidebar.minY - 0.001)
                    XCTAssertLessThanOrEqual(frame.maxY, sidebar.maxY + 0.001)
                    for other in frames.dropFirst(i + 1) { XCTAssertFalse(frame.intersects(other)) }
                }
                let map = RideHUDDashboardLayoutMetrics.placedFrame(for: .map, layout: resolved, in: size)
                XCTAssertGreaterThan(map.height, map.width)
                XCTAssertLessThanOrEqual(map.maxX, size.width + 0.001)
                XCTAssertGreaterThanOrEqual(map.minX, size.width * 0.75 - 0.001)
                XCTAssertEqual(resolved.mapPlacement(snapshotSize: map.size),
                    RideHUDDashboardLayoutMetrics.mapPlacement(layout: resolved, in: size))
                XCTAssertEqual(snapshot, original)
                XCTAssertFalse(snapshot.exportLayout(style: .dashboard, opacity: 1).landscapePresentation)
            }
        }
    }

    func testHUDLAN1009ExportJournalKeepsPresentationAndLegacyDefaults() throws {
        let legacy = Data(#"{"style":"dashboard","opacity":1,"widgets":[],"mapOrientation":"northUp","mapBackgroundEnabled":false}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(RideHUDExportLayout.self, from: legacy).landscapePresentation)
        let export = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 0.8, landscapePresentation: true)
        XCTAssertEqual(try JSONDecoder().decode(RideHUDExportLayout.self, from: JSONEncoder().encode(export)), export)
    }

    @MainActor
    func testHUDLAN1009LandscapeDashboardRendersVerticalMapAndLeftCards() throws {
        let size = CGSize(width: 782, height: 440)
        let snapshot = RideHUDLayoutSnapshot.dashboardDefault
        let content = RideDashboardHUD(telemetry: nil, location: nil, track: [], authorization: .denied,
            measurementSystem: .metric, levelMonitor: CameraLevelMonitor(), forceMapRadar: true, opacity: 1,
            isEditing: true, videoBounds: CGRect(origin: .zero, size: size), landscapePresentation: true,
            layout: .constant(snapshot), selectedWidget: .constant(.map), onBeginEditing: { _ in },
            onSelectionChanged: { _ in }, onLayoutChanged: { })
            .frame(width: size.width, height: size.height).background(.black)
            .environment(\.locale, Locale(identifier: "en_US"))
        let renderer = ImageRenderer(content: content); renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, 2346); XCTAssertEqual(image.height, 1320)
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = "HUDLAN1009-landscape-dashboard"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testHUDSIZ1009LegacyMapScaleFitsBothCanvasesWithoutRewritingLayout() throws {
        let legacy = Data(#"{"widgets":["map",{"normalizedX":0.19,"normalizedY":1,"scale":1.6},"altitude",{"normalizedX":0.3,"normalizedY":0.4,"scale":1.034}],"mapOrientation":"courseUp","mapBackgroundEnabled":false}"#.utf8)
        let snapshot = try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: legacy)
        let original = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(snapshot.layout(for: .map).scale, 1.6)
        XCTAssertEqual(snapshot.layout(for: .altitude).displayScale(for: .altitude), 1.034)
        XCTAssertEqual(snapshot.layout(for: .map).displayScale(for: .map), 1)
        for canvas in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390),
                       CGSize(width: 1080, height: 1920), CGSize(width: 3840, height: 2160)] {
            let export = snapshot.exportLayout(style: .dashboard, opacity: 1)
            let map = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: export, in: canvas)
            XCTAssertEqual(map.width, canvas.width, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(map.minX, -1e-6)
            XCTAssertLessThanOrEqual(map.maxX, canvas.width + 1e-6)
            XCTAssertEqual(map.maxY, canvas.height, accuracy: 1e-6)
            XCTAssertEqual(export.mapPlacement(snapshotSize: map.size), .bottom)
            XCTAssertEqual(export.widgets.first { $0.id == "map" }?.scale, 1.6)
        }
        XCTAssertEqual(try JSONDecoder().decode(RideHUDLayoutSnapshot.self,
            from: JSONEncoder().encode(snapshot)), snapshot)
        XCTAssertEqual(try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: original), snapshot)
    }

    func testHUDSIZ1009EveryMapStepFitsAndKeepsItsAspectAndDock() {
        for canvas in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390)] {
            for step in 0...9 {
                for (y, dock) in [(0.0, HUDMapFadeLayout.Placement.top), (0.5, .floating), (1.0, .bottom)] {
                    var snapshot = RideHUDLayoutSnapshot.dashboardDefault
                    let scale = HUDWidgetSizeSteps.scale(for: step, isMap: true)
                    snapshot.set(.init(normalizedX: 0, normalizedY: y, scale: scale), for: .map)
                    let export = snapshot.exportLayout(style: .dashboard, opacity: 1)
                    let map = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: export, in: canvas)
                    XCTAssertEqual(map.width / canvas.width, scale, accuracy: 1e-6)
                    XCTAssertEqual(map.width / map.height, canvas.width / (canvas.height * 0.18), accuracy: 1e-6)
                    XCTAssertGreaterThanOrEqual(map.minX, -1e-6)
                    XCTAssertLessThanOrEqual(map.maxX, canvas.width + 1e-6)
                    XCTAssertEqual(export.mapPlacement(snapshotSize: map.size), dock)
                    if dock == .top { XCTAssertEqual(map.minY, 0, accuracy: 1e-6) }
                    if dock == .bottom { XCTAssertEqual(map.maxY, canvas.height, accuracy: 1e-6) }
                }
            }
        }
    }

    @MainActor
    func testHUDSIZ1009DashboardReadoutRendersAtMinimumAndNextMapStep() throws {
        let canvas = CGSize(width: 390, height: 844)
        let monitor = CameraLevelMonitor()
        for step in [0, 1, 9] {
            var snapshot = RideHUDLayoutSnapshot.dashboardDefault
            snapshot.set(.init(normalizedX: 0.5, normalizedY: 1,
                scale: HUDWidgetSizeSteps.scale(for: step, isMap: true)), for: .map)
            let content = RideDashboardHUD(telemetry: nil, location: nil, track: [],
                authorization: .denied, measurementSystem: .metric, levelMonitor: monitor,
                forceMapRadar: true, opacity: 1, isEditing: true, videoBounds: CGRect(origin: .zero, size: canvas),
                layout: .constant(snapshot), selectedWidget: .constant(.map),
                onBeginEditing: { _ in }, onSelectionChanged: { _ in }, onLayoutChanged: { })
                .frame(width: canvas.width, height: canvas.height).background(.black)
                .environment(\.locale, Locale(identifier: "en_US"))
            let renderer = ImageRenderer(content: content)
            renderer.scale = 3
            let full = try XCTUnwrap(renderer.cgImage)
            let map = RideHUDDashboardLayoutMetrics.frame(for: .map,
                layout: snapshot.exportLayout(style: .dashboard, opacity: 1), in: canvas)
            let badge = CGRect(x: (map.minX + 2) * 3, y: (map.minY + 2) * 3, width: 90 * 3, height: 32 * 3)
            let crop = try XCTUnwrap(full.cropping(to: badge))
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]; request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: crop).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            // Vision can read the rounded zero glyph as O; normalize only the number token.
            let number = text.split(separator: " ").last.map(String.init)?
                .replacingOccurrences(of: "O", with: "0")
            XCTAssertEqual(number, String(step), "Dashboard badge step \(step): \(text)")
            let attachment = XCTAttachment(image: UIImage(cgImage: full))
            attachment.name = "HUDSIZ1009-dashboard-map-step-\(step)"
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testHUDOVL1009ReportedClusterKeepsPaceAltitudeSpeedAccelerationOrder() {
        var snapshot = RideHUDLayoutSnapshot.dashboardDefault
        snapshot.set(.init(normalizedX: 0.206, normalizedY: 0.092), for: .date)
        snapshot.set(.init(normalizedX: 0.206, normalizedY: 0.329), for: .pace)
        snapshot.set(.init(normalizedX: 0.206, normalizedY: 0.371), for: .altitude)
        snapshot.set(.init(normalizedX: 0.206, normalizedY: 0.397), for: .speed)
        snapshot.set(.init(normalizedX: 0.225, normalizedY: 0.434), for: .acceleration)
        snapshot.set(.init(normalizedX: 0.232, normalizedY: 0.704), for: .distance)
        snapshot.set(.init(normalizedX: 0.79, normalizedY: 0.4), for: .grade)
        let resolved = snapshot.resolvingCollisions(in: CGSize(width: 440, height: 780))
        for id in [RideHUDWidgetID.date, .distance, .grade, .map] {
            XCTAssertEqual(resolved.layout(for: id), snapshot.layout(for: id), "Keep valid \(id) placements")
        }
        let ids: [RideHUDWidgetID] = [.pace, .altitude, .speed, .acceleration]
        for index in 0..<(ids.count - 1) {
            XCTAssertLessThan(resolved.layout(for: ids[index]).normalizedY, resolved.layout(for: ids[index + 1]).normalizedY)
        }
    }

    func testHUDOVL1009ClusteredWidgetsSeparateWithoutChangingStoredLayoutOrMap() throws {
        var original = RideHUDLayoutSnapshot.dashboardDefault
        for (index, widget) in RideHUDWidgetID.allCases.filter({ $0 != .map }).enumerated() {
            original.set(.init(normalizedX: 0.16, normalizedY: 0.3 + Double(index) * 0.03,
                               scale: 1.25), for: widget)
        }
        let bytes = try JSONEncoder().encode(original)
        for size in [CGSize(width: 393, height: 698), CGSize(width: 1080, height: 1920),
                     CGSize(width: 1920, height: 1080), CGSize(width: 320, height: 180)] {
            let resolved = original.resolvingCollisions(in: size)
            XCTAssertEqual(resolved.layout(for: .map), original.layout(for: .map))
            XCTAssertEqual(resolved.resolvingCollisions(in: size), resolved, "Layout must not wander on redraw")
            let exported = resolved.exportLayout(style: .dashboard, opacity: 1)
            let ids = RideHUDWidgetID.allCases.filter { $0 != .map }
            for (index, id) in ids.enumerated() {
                XCTAssertEqual(resolved.layout(for: id).scale, original.layout(for: id).scale)
                let frame = RideHUDDashboardLayoutMetrics.frame(for: id, layout: exported, in: size)
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame))
                for other in ids.dropFirst(index + 1) {
                    XCTAssertFalse(frame.intersects(RideHUDDashboardLayoutMetrics.frame(for: other,
                        layout: exported, in: size)), "\(id)/\(other) overlap")
                }
            }
        }
        XCTAssertEqual(try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: bytes), original)
    }

    @MainActor
    func testHUDOVL1009LongPaceIsReadableInsideItsSeparatedSavedWidget() throws {
        let size = CGSize(width: 1080, height: 1920)
        var snapshot = RideHUDLayoutSnapshot.dashboardDefault
        for (index, id) in [RideHUDWidgetID.pace, .altitude, .speed, .acceleration].enumerated() {
            snapshot.set(.init(normalizedX: 0.16, normalizedY: 0.32 + Double(index) * 0.035), for: id)
        }
        let layout = snapshot.exportLayout(style: .dashboard, opacity: 1)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37,
            longitude: 127, speedMetersPerSecond: 0, altitudeMeters: 12, horizontalAccuracy: 4,
            courseDegrees: 0, distanceMeters: 10, gradePercent: nil, elapsedSeconds: 291.24,
            recordingMetrics: .init(distanceMeters: 10, elapsedSeconds: 291.24))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let full = try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image {
            RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                measurementSystem: .metric, layout: layout, accelerationG: 0.09)
        }.cgImage)
        let frame = RideHUDDashboardLayoutMetrics.frame(for: .pace, layout: layout, in: size).integral
        let image = try XCTUnwrap(full.cropping(to: frame))
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]; request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        let digits = text.filter(\.isNumber)
        XCTAssertTrue(digits.hasPrefix("48524"), text)
        let attachment = XCTAttachment(image: UIImage(cgImage: full))
        attachment.name = "HUDOVL1009-separated-long-pace-saved"; attachment.lifetime = .keepAlways; add(attachment)
        print("HUDOVL1009 long Pace OCR: \(text); frame=\(frame)")
    }

    @MainActor
    func testHUDREC1009SavedDistanceAndPaceUseRecordingMetricsInBothUnitSystems() throws {
        let size = CGSize(width: 1080, height: 1920)
        let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let legacy = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.56648,
            longitude: 126.97795, speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4,
            courseDegrees: 90, distanceMeters: 1_620, gradePercent: 3, elapsedSeconds: 628)
        let idle = legacy.applyingRecordingMetrics(.init())
        let recorded = legacy.applyingRecordingMetrics(.init(distanceMeters: 100, elapsedSeconds: 30))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        func render(_ state: RideTelemetryState, _ system: RideMeasurementSystem) throws -> CGImage {
            try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image {
                RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                    measurementSystem: system, layout: layout)
            }.cgImage)
        }
        for (system, distanceDigits, paceDigits) in [(RideMeasurementSystem.metric, "010", "500"), (.imperial, "006", "803")] {
            let full = try render(recorded, system)
            for (widget, digits) in [(RideHUDWidgetID.distance, distanceDigits), (.pace, paceDigits)] {
                let frame = RideHUDDashboardLayoutMetrics.frame(for: widget, layout: layout, in: size).integral
                let image = try XCTUnwrap(full.cropping(to: frame))
                let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
                request.recognitionLanguages = ["en-US"]; request.usesLanguageCorrection = false
                try VNImageRequestHandler(cgImage: image).perform([request])
                let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                // HUDREC1009: Vision can read the unit slash as "1" and a leading zero as the letter O
                // (newer OS builds); inspect the first token that holds a digit, with O read as 0.
                let numericToken = text.replacingOccurrences(of: "O", with: "0")
                    .split(whereSeparator: \.isWhitespace).first { $0.contains(where: \.isNumber) }
                let recognizedDigits = numericToken.map { String($0.filter(\.isNumber)) } ?? ""
                XCTAssertEqual(recognizedDigits, digits, text)
                print("HUDREC1009 saved \(system.rawValue) \(widget): \(text)")
                let idleCrop = try XCTUnwrap(render(idle, system).cropping(to: frame))
                XCTAssertNotEqual(UIImage(cgImage: idleCrop).pngData(), UIImage(cgImage: image).pngData())
            }
            let attachment = XCTAttachment(image: UIImage(cgImage: full))
            attachment.name = "HUDREC1009-saved-recording-" + system.rawValue
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testHUDGRD1009AddsIndependentGradeWithoutMovingSavedSpeedAndMap() throws {
        let legacy = Data(#"{"widgets":["grade",{"normalizedX":0.206,"normalizedY":0.448,"scale":0.7},"map",{"normalizedX":0.5,"normalizedY":1,"scale":0.982}],"mapOrientation":"courseUp","mapBackgroundEnabled":false}"#.utf8)
        var snapshot = try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: legacy)
        let speed = snapshot.layout(for: .speed), map = snapshot.layout(for: .map)
        XCTAssertEqual(snapshot.layout(for: .grade), RideHUDLayoutSnapshot.dashboardDefault.layout(for: .grade))
        XCTAssertNotEqual(RideHUDWidgetID.grade.rawValue, RideHUDWidgetID.speed.rawValue)
        snapshot.set(.init(normalizedX: 0.72, normalizedY: 0.61, scale: 0.6), for: .grade)
        let restored = try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(restored.layout(for: .speed), speed)
        XCTAssertEqual(restored.layout(for: .map), map)
        XCTAssertEqual(restored.layout(for: .grade), .init(normalizedX: 0.72, normalizedY: 0.61, scale: 0.6))
        XCTAssertEqual(restored.mapOrientation, .courseUp); XCTAssertFalse(restored.mapBackgroundEnabled)
        let exported = restored.exportLayout(style: .dashboard, opacity: 0.65)
        XCTAssertEqual(Set(exported.widgets.map(\.id)).count, 8)
        XCTAssertEqual(exported.widgets.first { $0.id == RideHUDWidgetID.speed.rawValue }?.normalizedY, speed.normalizedY)
        XCTAssertEqual(exported.widgets.first { $0.id == RideHUDWidgetID.grade.rawValue }?.normalizedY, 0.61)
        for size in [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080)] {
            let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
            let grade = RideHUDDashboardLayoutMetrics.frame(for: .grade, layout: layout, in: size)
            for id in RideHUDWidgetID.allCases where id != .grade && id != .map {
                XCTAssertFalse(grade.intersects(RideHUDDashboardLayoutMetrics.frame(for: id, layout: layout, in: size)), "Default Grade overlaps \(id)")
            }
        }
    }

    @MainActor
    func testHUDGRD1009SavedGradeShowsSlopeAndLeavesOldJournalsUnchanged() throws {
        let size = CGSize(width: 1080, height: 1920)
        let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let legacy = RideHUDExportLayout(style: layout.style, opacity: layout.opacity,
            widgets: layout.widgets.filter { $0.id != RideHUDWidgetID.grade.rawValue },
            mapOrientation: layout.mapOrientation, mapBackgroundEnabled: layout.mapBackgroundEnabled)
        XCTAssertEqual(try JSONDecoder().decode(RideHUDExportLayout.self, from: JSONEncoder().encode(legacy)), legacy)
        XCTAssertEqual(legacy.widgets.count, 7)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        func render(grade: Double?, layout: RideHUDExportLayout) throws -> CGImage {
            let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.56648,
                longitude: 126.97795, speedMetersPerSecond: 2.58, altitudeMeters: 21, horizontalAccuracy: 4,
                courseDegrees: 90, distanceMeters: 1620, gradePercent: grade, elapsedSeconds: 10)
            return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image {
                RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                    measurementSystem: .metric, layout: layout)
            }.cgImage)
        }
        XCTAssertEqual(UIImage(cgImage: try render(grade: 3, layout: legacy)).pngData(),
                       UIImage(cgImage: try render(grade: -12, layout: legacy)).pngData(),
                       "Adding Grade must not change existing queued layouts")
        let frame = RideHUDDashboardLayoutMetrics.frame(for: .grade, layout: layout, in: size).integral
        for (grade, expected) in [(3.0, "3"), (-12.0, "-12")] {
            let full = try render(grade: grade, layout: layout)
            let image = try XCTUnwrap(full.cropping(to: frame))
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]; request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ").uppercased()
            XCTAssertTrue(text.contains("GRADE"), text)
            XCTAssertTrue(text.contains(expected), text); XCTAssertTrue(text.contains("%"), text)
            print("HUDGRD1009 saved slope=\(grade): \(text)")
            let attachment = XCTAttachment(image: UIImage(cgImage: full))
            attachment.name = "HUDGRD1009-saved-slope-\(Int(grade))"
            attachment.lifetime = .keepAlways; add(attachment)
        }
        let unavailable = try XCTUnwrap(render(grade: nil, layout: layout).cropping(to: frame))
        let level = try XCTUnwrap(render(grade: 0, layout: layout).cropping(to: frame))
        XCTAssertNotEqual(UIImage(cgImage: unavailable).pngData(), UIImage(cgImage: level).pngData(),
                          "Missing slope must not be shown as a real zero grade")
    }

    func testHUDSPD1009LegacyGradeSlotKeepsPositionSizeAndRecordedLayout() throws {
        let data = Data(#"{"widgets":["grade",{"normalizedX":0.73,"normalizedY":0.42,"scale":0.7},"map",{"normalizedX":0.5,"normalizedY":1,"scale":0.55}],"mapOrientation":"courseUp","mapBackgroundEnabled":false}"#.utf8)
        let restored = try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: data)
        XCTAssertEqual(restored.layout(for: .speed), .init(normalizedX: 0.73, normalizedY: 0.42, scale: 0.7))
        XCTAssertEqual(RideHUDWidgetID.speed.rawValue, "grade", "Persisted IDs must not reset existing layouts or queues")
        XCTAssertEqual(RideHUDWidgetID.allCases.count, 8)
        XCTAssertFalse(restored.mapBackgroundEnabled)
        XCTAssertEqual(restored.mapOrientation, .courseUp)
        let exported = restored.exportLayout(style: .dashboard, opacity: 0.65)
        let oldJournal = try JSONDecoder().decode(RideHUDExportLayout.self, from: JSONEncoder().encode(exported))
        XCTAssertEqual(oldJournal, exported)
        let speed = try XCTUnwrap(oldJournal.widgets.first { $0.id == "grade" })
        XCTAssertEqual(speed.normalizedX, 0.73); XCTAssertEqual(speed.normalizedY, 0.42)
        XCTAssertEqual(speed.scale, 0.7)
    }

    @MainActor
    func testHUDSPD1009SavedSpeedUsesGPSAndBothUnitSystems() throws {
        let size = CGSize(width: 1080, height: 1920)
        let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let frame = RideHUDDashboardLayoutMetrics.frame(for: .speed, layout: layout, in: size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        func render(speed: Double?, grade: Double, system: RideMeasurementSystem) throws -> CGImage {
            let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 37.56648,
                longitude: 126.97795, speedMetersPerSecond: speed, altitudeMeters: 21, horizontalAccuracy: 4,
                courseDegrees: 90, distanceMeters: 1620, gradePercent: grade, elapsedSeconds: 10)
            return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image {
                RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                    measurementSystem: system, layout: layout)
            }.cgImage?.cropping(to: frame.integral))
        }
        for (system, expected, unit) in [(RideMeasurementSystem.metric, "9.3", "KM/H"), (.imperial, "5.8", "MPH")] {
            let image = try render(speed: 2.58, grade: 99, system: system)
            let sameSpeed = try render(speed: 2.58, grade: -23, system: system)
            XCTAssertEqual(UIImage(cgImage: image).pngData(), UIImage(cgImage: sameSpeed).pngData(),
                "Changing slope must not change the new speed widget")
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]; request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ").uppercased()
            XCTAssertTrue(text.contains("SPEED"), text)
            XCTAssertTrue(text.contains(expected), "Saved GPS speed must match the preview: \(text)")
            // HUDSPD1009: Vision read the Latin KM glyphs as Cyrillic КМ on device.
            // Normalize these known OCR lookalikes; keep raw text as evidence.
            let recognizedUnit = text.replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "К", with: "K").replacingOccurrences(of: "М", with: "M")
                .replacingOccurrences(of: "Н", with: "H").replacingOccurrences(of: "Р", with: "P")
            XCTAssertTrue(recognizedUnit.contains(unit), text)
            XCTAssertFalse(text.contains("GRADE"), text)
            print("HUDSPD1009 saved \(system.rawValue): \(text)")
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "HUDSPD1009-saved-" + system.rawValue
            attachment.lifetime = .keepAlways; add(attachment)
        }
        let unavailable = try render(speed: nil, grade: 99, system: .metric)
        let stopped = try render(speed: 0, grade: 99, system: .metric)
        XCTAssertNotEqual(UIImage(cgImage: unavailable).pngData(), UIImage(cgImage: stopped).pngData(),
            "Unavailable GPS must not be rendered as a real zero speed")
    }

    func testMAPBGO1009LegacyLayoutsAndJournalsKeepBackgroundOnAndPositions() throws {
        var layout = RideHUDLayoutSnapshot.dashboardDefault
        layout.mapOrientation = .courseUp
        layout.set(.init(normalizedX: 0.31, normalizedY: 0.42, scale: 0.7), for: .map)
        func legacyData<T: Encodable>(_ value: T) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            object.removeValue(forKey: "mapBackgroundEnabled")
            return try JSONSerialization.data(withJSONObject: object)
        }
        let restored = try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: legacyData(layout))
        XCTAssertTrue(restored.mapBackgroundEnabled)
        XCTAssertEqual(restored.widgets, layout.widgets)
        XCTAssertEqual(restored.mapOrientation, .courseUp)
        let exported = layout.exportLayout(style: .dashboard, opacity: 0.65)
        let journal = try JSONDecoder().decode(RideHUDExportLayout.self, from: legacyData(exported))
        XCTAssertTrue(journal.mapBackgroundEnabled)
        XCTAssertEqual(journal.widgets, exported.widgets)
        XCTAssertEqual(journal.mapOrientation, .courseUp)
        XCTAssertEqual(journal.opacity, 0.65)
    }

    func testMAPBGO1009BackgroundOffPersistsAndRecordingSnapshotStaysFrozen() throws {
        let suite = "MAPBGO1009-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var layout = RideHUDLayoutSnapshot.dashboardDefault
        layout.mapBackgroundEnabled = false
        layout.mapOrientation = .courseUp
        layout.set(.init(normalizedX: 0.4, normalizedY: 1, scale: 0.55), for: .map)
        layout.save(defaults: defaults)
        XCTAssertEqual(RideHUDLayoutSnapshot.load(defaults: defaults), layout)
        let recorded = layout.exportLayout(style: .dashboard, opacity: 0.65)
        layout.mapBackgroundEnabled = true
        let journal = try JSONDecoder().decode(RideHUDExportLayout.self, from: JSONEncoder().encode(recorded))
        XCTAssertFalse(journal.mapBackgroundEnabled)
        XCTAssertEqual(journal, recorded)
        XCTAssertEqual(journal.widgets, layout.exportLayout(style: .dashboard, opacity: 0.65).widgets)
        XCTAssertTrue(layout.diagnosticValue.contains("mapBackgroundEnabled=true"))
    }

    func testMAPDIR1005DirectionTicksNeverExtendGPSValidityOrRouteHistory() throws {
        let fix = RideTelemetryState(timestamp: Date(), latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 20, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 100, gradePercent: 0, elapsedSeconds: 1)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: fix))
        timeline.appendMapDirection(atHostSeconds: 100.4, headingDegrees: 270, orientation: .courseUp)
        timeline.appendMapDirection(atHostSeconds: 109.9, headingDegrees: 250, orientation: .courseUp)
        XCTAssertEqual(timeline.samples.count, 1, "Heading events are not geographic fixes")
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.39, commonStartSeconds: 100)?.mapOrientation, nil)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.4, commonStartSeconds: 100)?.mapOrientation, .courseUp)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.4, commonStartSeconds: 100)?.distanceMeters, 100)
        XCTAssertNil(timeline.state(atMediaSeconds: 10.01, commonStartSeconds: 100),
            "A recent compass event must not resurrect an expired GPS fix")
        let restored = try JSONDecoder().decode(RideTelemetryTimeline.self, from: JSONEncoder().encode(timeline))
        XCTAssertEqual(restored, timeline)
        XCTAssertEqual(restored.state(atMediaSeconds: 0.4, commonStartSeconds: 100)?.headingDegrees, 270)
    }

    @MainActor
    func testMAPDIR1005AuthorizedPhysicalCompassPublishesFreshHeading() async throws {
        let service = CameraLocationService()
        try XCTSkipUnless(CLLocationManager.headingAvailable(), "Physical compass is unavailable")
        try XCTSkipUnless(service.authorizationStatus == .authorizedWhenInUse || service.authorizationStatus == .authorizedAlways,
            "Existing location permission is required; this test does not request new permission")
        service.updateMapOrientation(.courseUp)
        var notifications = 0
        service.mapDirectionDidChange = { if service.currentHeadingDegrees() != nil { notifications += 1 } }
        service.update(enabled: false, active: true, rideHUD: true)
        defer { service.update(enabled: false, active: false, rideHUD: false) }
        var actual: Double?
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 100_000_000)
            actual = service.currentHeadingDegrees()
            if actual != nil { break }
        }
        let heading = try XCTUnwrap(actual, "No valid physical compass sample arrived in six seconds")
        XCTAssertTrue((0..<360).contains(heading))
        XCTAssertGreaterThan(notifications, 0)
        print("MAPDIR1005 physical_heading=\(heading) callbacks=\(notifications)")
        service.updateMapOrientation(.northUp)
        XCTAssertNil(service.currentHeadingDegrees())
    }

    func testMAPDIR1005LegacyLayoutsAndJournalsPreserveNorthAndWidgetPositions() throws {
        var layout = RideHUDLayoutSnapshot.dashboardDefault
        layout.set(.init(normalizedX: 0.31, normalizedY: 0.42, scale: 0.7), for: .map)
        func withoutMode<T: Encodable>(_ value: T) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            object.removeValue(forKey: "mapOrientation")
            return try JSONSerialization.data(withJSONObject: object)
        }
        let restored = try JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: withoutMode(layout))
        XCTAssertEqual(restored.mapOrientation, .northUp)
        XCTAssertEqual(restored.widgets, layout.widgets)
        let exported = layout.exportLayout(style: .dashboard, opacity: 0.65)
        let oldJournal = try JSONDecoder().decode(RideHUDExportLayout.self, from: withoutMode(exported))
        XCTAssertEqual(oldJournal.mapOrientation, .northUp)
        XCTAssertEqual(oldJournal.widgets, exported.widgets)
        XCTAssertEqual(oldJournal.opacity, 0.65)
    }

    func testMAPDIR1005DirectionPreferenceRoundTripsWithoutMovingWidgets() throws {
        let suite = "MAPDIR1005-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var layout = RideHUDLayoutSnapshot.dashboardDefault
        layout.mapOrientation = .courseUp
        layout.save(defaults: defaults)
        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)
        XCTAssertEqual(restored, layout)
        XCTAssertEqual(restored.widgets, RideHUDLayoutSnapshot.dashboardDefault.widgets)
        XCTAssertEqual(restored.exportLayout(style: .dashboard, opacity: 0.65).mapOrientation, .courseUp)
    }

    func testMAPDIR1005RecordedModeChangesAtTapTimestampAndOldTelemetryDecodes() throws {
        let first = RideTelemetryState(timestamp: Date(), latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 4, altitudeMeters: 20, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 100, gradePercent: 0, elapsedSeconds: 1)
        let old = try JSONDecoder().decode(RideTelemetryState.self, from: JSONEncoder().encode(first))
        XCTAssertNil(old.mapOrientation)
        XCTAssertNil(old.headingDegrees)
        var north = first
        north.mapOrientation = .northUp
        north.headingDegrees = 270
        var following = north
        following.mapOrientation = .courseUp
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: north))
        timeline.append(.init(hostTimeSeconds: 100.8, state: following))
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.79, commonStartSeconds: 100)?.mapOrientation, .northUp)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.8, commonStartSeconds: 100)?.mapOrientation, .courseUp)
        XCTAssertEqual(timeline.state(atMediaSeconds: 0.79, commonStartSeconds: 100)?.distanceMeters, 100)
    }

    @MainActor
    func testMAPDIR1005DirectionUpdatesPreserveTelemetryAndNeverReviveStaleGPS() throws {
        let now = Date()
        let service = CameraLocationService()
        service.updateMapOrientation(.courseUp)
        let fix = RideLocationSnapshot(latitude: 37.5, longitude: 127, speedMetersPerSecond: 8,
            altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4, courseDegrees: 90,
            isFullAccuracy: true, timestamp: now)
        let telemetry = RideTelemetryState(timestamp: now, latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 321, gradePercent: 4, elapsedSeconds: 27, accelerationG: 0.09)
        let updated = try XCTUnwrap(service.applyingMapDirection(to: fix, telemetry: telemetry, now: now))
        XCTAssertEqual(updated.telemetry?.mapOrientation, .courseUp)
        XCTAssertEqual(updated.telemetry?.speedMetersPerSecond, 5)
        XCTAssertEqual(updated.telemetry?.distanceMeters, 321)
        XCTAssertEqual(updated.telemetry?.gradePercent, 4)
        XCTAssertEqual(updated.telemetry?.elapsedSeconds, 27)
        XCTAssertEqual(updated.telemetry?.accelerationG, 0.09)
        XCTAssertEqual(updated.location.timestamp, now)
        XCTAssertNil(service.applyingMapDirection(to: fix, telemetry: telemetry, now: now.addingTimeInterval(6)))
        XCTAssertNil(service.applyingMapDirection(to: nil, telemetry: telemetry, now: now))
    }

    @MainActor
    func testMAPDIR1005LiveDirectionSwitchPreservesMapCoverageAndUsesStationaryHeading() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 280)
        var fix = RideLocationSnapshot(latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 5, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 90, isFullAccuracy: true, timestamp: Date(), headingDegrees: 270)
        func surface(_ mode: RideHUDMapOrientation) -> RacingHUDMapSurface {
            RacingHUDMapSurface(location: fix, track: [], forceRadar: false,
                layoutAccessibilityValue: nil, orientation: mode)
        }
        let host = UIHostingController(rootView: surface(.northUp))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var originalMap: MLNMapView?
        for (mode, stationary, expected) in [(RideHUDMapOrientation.northUp, false, 0.0),
                                            (.courseUp, false, 90), (.northUp, false, 0),
                                            (.courseUp, true, 270)] {
            if stationary {
                fix = RideLocationSnapshot(latitude: fix.latitude, longitude: fix.longitude,
                    speedMetersPerSecond: 0, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
                    courseDegrees: 90, isFullAccuracy: true, timestamp: fix.timestamp, headingDegrees: 270)
            }
            host.rootView = surface(mode)
            var current: MLNMapView?
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                current = findMap(host.view)
                if let map = current, map.bounds.width > 0, map.style != nil,
                   abs(map.direction - expected) < 0.001,
                   abs(map.zoomLevel - RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond,
                        viewportSize: map.bounds.size)) < 0.001 { break }
            }
            let map = try XCTUnwrap(current)
            if let originalMap { XCTAssertTrue(originalMap === map) } else { originalMap = map }
            XCTAssertEqual(map.direction, expected, accuracy: 0.001)
            XCTAssertEqual(map.centerCoordinate.latitude, fix.latitude, accuracy: 0.000001)
            XCTAssertEqual(map.centerCoordinate.longitude, fix.longitude, accuracy: 0.000001)
            XCTAssertEqual(map.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond,
                viewportSize: map.bounds.size), accuracy: 0.001)
            let east = CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude + 0.0001)
            let pixel = map.convert(east, toPointTo: map)
            let offset = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(latitude: east.latitude,
                longitude: east.longitude, centerLatitude: fix.latitude, centerLongitude: fix.longitude,
                zoomLevel: RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond,
                    viewportSize: map.bounds.size), viewportSize: map.bounds.size))
            let rotated = RideHUDMapDirectionPolicy.rotatedOffset(offset, bearingDegrees: expected)
            XCTAssertEqual(pixel.x - map.bounds.midX, rotated.x, accuracy: 0.05)
            XCTAssertEqual(pixel.y - map.bounds.midY, rotated.y, accuracy: 0.05)
            print("MAPDIR1005 mode=\(mode.rawValue) stationary=\(stationary) direction=\(map.direction) zoom=\(map.zoomLevel)")
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            })
            attachment.name = "MAPDIR1005-live-\(mode.rawValue)-\(Int(expected))"
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    @MainActor
    func testMAPEXP1004LiveViewportResizeUpdatesCoverageWithoutANewFix() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let fix = RideLocationSnapshot(latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 0, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 90, isFullAccuracy: true, timestamp: Date())
        let host = UIHostingController(rootView: RacingHUDMapSurface(location: fix, track: [],
            forceRadar: false, layoutAccessibilityValue: nil))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousKeyWindow?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var firstMap: MLNMapView?
        var logicalZooms: [Double] = []
        for size in [CGSize(width: 390, height: 280), CGSize(width: 844, height: 70), CGSize(width: 390, height: 280)] {
            window.frame = CGRect(origin: .zero, size: size)
            host.view.frame = window.bounds
            window.layoutIfNeeded(); host.view.layoutIfNeeded()
            var currentMap: MLNMapView?
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                currentMap = findMap(host.view)
                if let map = currentMap, map.bounds.width > 0, map.style != nil,
                   abs(map.zoomLevel - RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 0,
                       viewportSize: map.bounds.size)) < 0.001 { break }
            }
            let map = try XCTUnwrap(currentMap)
            if let firstMap { XCTAssertTrue(firstMap === map, "Resize must preserve map and loaded tile identity") }
            else { firstMap = map }
            // IP11V1013A: the clipped card retains its width; the feature renderer
            // includes the deliberate fade overscan introduced by HUDDIM1009.
            XCTAssertEqual(map.bounds.width, HUDMapFadeLayout.featureRenderSize(for: size).width, accuracy: 1)
            XCTAssertEqual(map.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 0,
                viewportSize: map.bounds.size), accuracy: 0.001)
            XCTAssertEqual(map.direction, 0, accuracy: 0.001)
            XCTAssertEqual(map.centerCoordinate.latitude, fix.latitude, accuracy: 0.000001)
            XCTAssertEqual(map.centerCoordinate.longitude, fix.longitude, accuracy: 0.000001)
            logicalZooms.append(RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: 0, viewportSize: map.bounds.size))
        }
        XCTAssertLessThan(logicalZooms[1], logicalZooms[0] - 1)
        XCTAssertEqual(logicalZooms[2], logicalZooms[0], accuracy: 0.001)
    }
    @MainActor
    func testHUDSPD1003LiveMapFollowsPositionAtEverySpeedWithNorthFixed() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 280)
        window.backgroundColor = .black
        func location(_ kmh: Double, _ index: Int) -> RideLocationSnapshot {
            RideLocationSnapshot(latitude: 37.56648 + Double(index) * 0.00003,
                longitude: 126.97795 + Double(index) * 0.00003, speedMetersPerSecond: kmh / 3.6,
                altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
                courseDegrees: Double(index) * 60, isFullAccuracy: true, timestamp: Date())
        }
        func surface(_ location: RideLocationSnapshot) -> RacingHUDMapSurface {
            RacingHUDMapSurface(location: location, track: [], forceRadar: false, layoutAccessibilityValue: nil)
        }
        let host = UIHostingController(rootView: surface(location(0, 0)))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousKeyWindow?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        for (index, kmh) in [0.0, 10, 25, 50, 100, 140].enumerated() {
            let fix = location(kmh, index)
            host.rootView = surface(fix)
            var currentMap: MLNMapView?
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 100_000_000)
                currentMap = findMap(host.view)
                if let map = currentMap, map.style != nil,
                   abs(map.zoomLevel - RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond, viewportSize: map.bounds.size)) < 0.001,
                   abs(map.centerCoordinate.latitude - fix.latitude) < 0.000001,
                   abs(map.centerCoordinate.longitude - fix.longitude) < 0.000001 { break }
            }
            let map = try XCTUnwrap(currentMap)
            XCTAssertEqual(map.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond, viewportSize: map.bounds.size), accuracy: 0.001)
            XCTAssertEqual(map.direction, 0, accuracy: 0.001, "GPS course must not rotate north")
            XCTAssertEqual(map.centerCoordinate.latitude, fix.latitude, accuracy: 0.000001)
            XCTAssertEqual(map.centerCoordinate.longitude, fix.longitude, accuracy: 0.000001)
            XCTAssertEqual(map.maximumZoomLevel, RideHUDMapCameraPolicy.rendererZoomLevel(logicalZoomLevel: 18.6, viewportSize: map.bounds.size), accuracy: 0.001)
            let probe = CLLocationCoordinate2D(latitude: fix.latitude + 0.00002,
                longitude: fix.longitude + 0.00002)
            let point = map.convert(probe, toPointTo: map)
            let offset = try XCTUnwrap(RideHUDMapCameraPolicy.routeOffset(latitude: probe.latitude,
                longitude: probe.longitude, centerLatitude: fix.latitude, centerLongitude: fix.longitude,
                zoomLevel: RideHUDMapCameraPolicy.zoomLevel(speedMetersPerSecond: fix.speedMetersPerSecond, viewportSize: map.bounds.size), viewportSize: map.bounds.size))
            XCTAssertEqual(point.x - map.bounds.midX, offset.x, accuracy: 0.05)
            XCTAssertEqual(point.y - map.bounds.midY, offset.y, accuracy: 0.05,
                "Offline radar and vector map must share the actual centered pixel scale")
            print("HUDSPD1003 live speed_kmh=\(kmh) applied_zoom=\(map.zoomLevel) north=\(map.direction) coordinate=\(map.centerCoordinate)")
            try await Task.sleep(nanoseconds: 600_000_000) // Allow tile rendering before the visual attachment.
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            })
            attachment.name = "HUDSPD1003-live-\(Int(kmh))kmh"; attachment.lifetime = .keepAlways; add(attachment)
        }

        // More than one fix inside the throttle window must still apply the final fix.
        host.rootView = surface(location(20, 6))
        try await Task.sleep(nanoseconds: 40_000_000)
        let finalFix = location(45, 7)
        host.rootView = surface(finalFix)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let finalMap = try XCTUnwrap(findMap(host.view))
        XCTAssertEqual(finalMap.centerCoordinate.latitude, finalFix.latitude, accuracy: 0.000001)
        XCTAssertEqual(finalMap.centerCoordinate.longitude, finalFix.longitude, accuracy: 0.000001)
        XCTAssertEqual(finalMap.zoomLevel, RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: 45 / 3.6, viewportSize: finalMap.bounds.size), accuracy: 0.001)
    }

    func testHUDSPD1003LiveUsesRecordedFilteredSpeedWithoutMovingFix() throws {
        let timestamp = Date()
        let location = RideLocationSnapshot(latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 12, altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 90, isFullAccuracy: true, timestamp: timestamp)
        let telemetry = RideTelemetryState(timestamp: timestamp, latitude: 37.5, longitude: 127,
            speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 90,
            distanceMeters: 20, gradePercent: 0, elapsedSeconds: 1)
        let filtered = try XCTUnwrap(RacingHUDMapStyle.mapLocation(location, telemetry: telemetry))
        XCTAssertEqual(filtered.speedMetersPerSecond, 5)
        XCTAssertEqual(filtered.coordinate.latitude, location.latitude)
        XCTAssertEqual(filtered.coordinate.longitude, location.longitude)
        XCTAssertEqual(filtered.courseDegrees, 90)
        XCTAssertEqual(RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: filtered.speedMetersPerSecond),
            RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: telemetry.speedMetersPerSecond))
        XCTAssertEqual(RacingHUDMapStyle.mapLocation(location, telemetry: nil), location)
        XCTAssertNil(RacingHUDMapStyle.mapLocation(nil, telemetry: telemetry))
    }

    @MainActor
    func testHUDFADE03ASavedDateFollowsBothEdges() throws {
        let size = CGSize(width: 600, height: 1000)
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 1, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 10, gradePercent: 0, elapsedSeconds: 1)
        for center in [0.25, 0.5, 0.75] {
            var snapshot = RideHUDLayoutSnapshot.dashboardDefault
            var date = snapshot.layout(for: .date); date.normalizedX = center
            snapshot.set(date, for: .date)
            let layout = snapshot.exportLayout(style: .dashboard, opacity: 1)
            let frame = RideHUDDashboardLayoutMetrics.frame(for: .date, layout: layout, in: size)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image {
                RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                    measurementSystem: .metric, layout: layout)
            }
            let cg = try XCTUnwrap(image.cgImage)
            var rgba = [UInt8](repeating: 0, count: 600 * 1000 * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: 600, height: 1000, bitsPerComponent: 8,
                bytesPerRow: 600 * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(origin: .zero, size: size))
            var xs: [Int] = []
            for y in Int(frame.minY)..<Int(frame.maxY) {
                for x in max(0, Int(frame.minX) - 2)..<min(600, Int(frame.maxX) + 2) {
                    let offset = (y * 600 + x) * 4
                    if rgba[offset] > 180 && rgba[offset + 1] > 180 && rgba[offset + 2] > 180 { xs.append(x) }
                }
            }
            XCTAssertFalse(xs.isEmpty)
            if center > 0.5 {
                XCTAssertEqual(Double(try XCTUnwrap(xs.max())), frame.maxX, accuracy: 5)
            } else {
                XCTAssertEqual(Double(try XCTUnwrap(xs.min())), frame.minX, accuracy: 5)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "HUDFADE03A-saved-date-\(center)"; attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    @MainActor
    func testHUDTXT1004SavedTextKeepsContrastOnWhiteAtBothEdgesAndRespectsOpacity() throws {
        let size = CGSize(width: 600, height: 1000)
        let widgets: [RideHUDWidgetID] = [.date, .altitude, .speed, .acceleration, .distance, .pace]
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 21, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 260, gradePercent: -2, elapsedSeconds: 1)
        for center in [0.25, 0.75] {
            var snapshot = RideHUDLayoutSnapshot.dashboardDefault
            for (index, widget) in widgets.enumerated() {
                snapshot.set(.init(normalizedX: center, normalizedY: 0.15 + Double(index) * 0.12), for: widget)
            }
            for opacity in [0.0, 0.45, 1.0] {
                let layout = RideHUDExportLayout(style: .dashboard, opacity: opacity,
                    widgets: snapshot.exportLayout(style: .dashboard, opacity: 1).widgets)
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                let image = UIGraphicsImageRenderer(size: size, format: format).image {
                    UIColor.white.setFill(); $0.fill(CGRect(origin: .zero, size: size))
                    RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                        measurementSystem: .metric, layout: layout, accelerationG: 0.08)
                }
                var rgba = [UInt8](repeating: 0, count: 600 * 1000 * 4)
                let context = try XCTUnwrap(CGContext(data: &rgba, width: 600, height: 1000,
                    bitsPerComponent: 8, bytesPerRow: 600 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(try XCTUnwrap(image.cgImage), in: CGRect(origin: .zero, size: size))
                for widget in widgets {
                    let frame = RideHUDDashboardLayoutMetrics.frame(for: widget, layout: layout, in: size)
                    var darkNeutralPixels = 0
                    for y in max(0, Int(frame.minY))..<min(1000, Int(frame.maxY)) {
                        for x in max(0, Int(frame.minX))..<min(600, Int(frame.maxX)) {
                            let offset = (y * 600 + x) * 4
                            let channels = [rgba[offset], rgba[offset + 1], rgba[offset + 2]]
                            let darkest = channels.min()!, brightest = channels.max()!
                            // Exclude the cyan accent; white text alone is invisible on white.
                            if brightest < 250 && brightest - darkest < 10 { darkNeutralPixels += 1 }
                        }
                    }
                    if opacity == 0 {
                        XCTAssertEqual(darkNeutralPixels, 0, "Hidden HUD must not leave a shadow")
                    } else {
                        XCTAssertGreaterThan(darkNeutralPixels, 20,
                            "\(widget.rawValue) needs text contrast at x=\(center), opacity=\(opacity)")
                    }
                    print("HUDTXT1004 widget=\(widget.rawValue) x=\(center) opacity=\(opacity) contrast_pixels=\(darkNeutralPixels)")
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "HUDTXT1004-white-\(center)-\(opacity)"
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }

    @MainActor
    func testMAPNEO1002LiveMapRendersRoads() async throws {
        let location = RideLocationSnapshot(
            latitude: 37.56648, longitude: 126.97795, speedMetersPerSecond: 2.58,
            altitude: 21, horizontalAccuracy: 4, verticalAccuracy: 4,
            courseDegrees: 180, isFullAccuracy: true, timestamp: Date()
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 260)
        let host = UIHostingController(rootView: RacingHUDMapSurface(
            location: location, track: [], forceRadar: false, layoutAccessibilityValue: nil
        ))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var map: MLNMapView?
        var roadCount = 0
        for _ in 0..<150 {
            try await Task.sleep(nanoseconds: 200_000_000)
            map = findMap(host.view)
            if let map {
                roadCount = map.visibleFeatures(in: map.bounds, styleLayerIdentifiers: ["road"]).count
                if roadCount > 0 { break }
            }
        }
        let renderedMap = try XCTUnwrap(map, "Live MapLibre view missing")
        print("MAPNEO1002 center=\(renderedMap.centerCoordinate.latitude),\(renderedMap.centerCoordinate.longitude) zoom=\(renderedMap.zoomLevel) roads=\(roadCount) layers=\(renderedMap.style?.layers.map(\.identifier) ?? [])")
        XCTAssertEqual(renderedMap.centerCoordinate.latitude, location.latitude, accuracy: 0.001)
        XCTAssertEqual(renderedMap.centerCoordinate.longitude, location.longitude, accuracy: 0.001)
        XCTAssertGreaterThan(roadCount, 0, "Expected real vector roads at Seoul City Hall, not a background-only map")
        XCTAssertNotNil(renderedMap.style?.source(withIdentifier: "shotguide-route-source"))
        let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        })
        attachment.name = "MAPNEO1002-native-neon-map"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testMAPNEO1002SavedAccentTracksWidgetSide() throws {
        let size = CGSize(width: 600, height: 1000)
        let state = RideTelemetryState(
            timestamp: Date(), latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 3, altitudeMeters: 21, horizontalAccuracy: 4,
            courseDegrees: 0, distanceMeters: 1620, gradePercent: 3, elapsedSeconds: 10
        )
        for id in [RideHUDWidgetID.altitude, .speed, .grade, .acceleration, .distance, .pace] {
            for center in [0.25, 0.5, 0.75] {
                var snapshot = RideHUDLayoutSnapshot.dashboardDefault
                var position = snapshot.layout(for: id)
                position.normalizedX = center
                // HUDGRD1009: isolate the accent from other widgets while moving sideways.
                position.normalizedY = 0.80
                snapshot.set(position, for: id)
                let layout = snapshot.exportLayout(style: .dashboard, opacity: 1)
                let frame = RideHUDDashboardLayoutMetrics.frame(for: id, layout: layout, in: size)
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                let image = UIGraphicsImageRenderer(size: size, format: format).image {
                    RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                                                  measurementSystem: .metric, layout: layout, accelerationG: 0.08)
                }
                let cg = try XCTUnwrap(image.cgImage)
                var rgba = [UInt8](repeating: 0, count: 600 * 1000 * 4)
                let context = try XCTUnwrap(CGContext(data: &rgba, width: 600, height: 1000,
                    bitsPerComponent: 8, bytesPerRow: 600 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cg, in: CGRect(origin: .zero, size: size))
                var xs: [Int] = []
                for y in Int(frame.minY)..<Int(frame.minY + 4) {
                    for x in max(0, Int(frame.minX))..<min(600, Int(frame.maxX)) {
                        let offset = (y * 600 + x) * 4
                        if rgba[offset] < 70 && rgba[offset + 1] > 150 && rgba[offset + 2] > 150 {
                            xs.append(x)
                        }
                    }
                }
                XCTAssertFalse(xs.isEmpty, "Missing accent: \(id), x=\(center)")
                let expectedX = center > 0.5 ? frame.maxX - frame.width * 0.12 : frame.minX + frame.width * 0.12
                if !xs.isEmpty {
                    XCTAssertEqual(Double(xs.reduce(0, +)) / Double(xs.count), expectedX, accuracy: 2,
                                   "Accent must follow widget center: \(id), x=\(center)")
                }
            }
        }
    }

    func testHKDEL1002ARetiredWidgetDoesNotResetSavedMapAndMetrics() throws {
        let suiteName = "RideHUDLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let legacy = Data(#"{"widgets":["heartRate",{"normalizedX":0.8,"normalizedY":0.5,"scale":1},"map",{"normalizedX":0.73,"normalizedY":0.28,"scale":0.8},"altitude",{"normalizedX":0.37,"normalizedY":0.62,"scale":1.25}]}"#.utf8)
        defaults.set(legacy, forKey: RideHUDLayoutSnapshot.persistenceKey)

        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)
        XCTAssertEqual(restored.layout(for: .map), .init(normalizedX: 0.73, normalizedY: 0.28, scale: 0.8))
        XCTAssertEqual(restored.layout(for: .altitude), .init(normalizedX: 0.37, normalizedY: 0.62, scale: 1.25))
        let exported = restored.exportLayout(style: .dashboard, opacity: 1)
        XCTAssertEqual(exported.widgets.count, 8)
        XCTAssertFalse(exported.widgets.contains { $0.id == "heartRate" })
        restored.save(defaults: defaults)
        XCTAssertEqual(RideHUDLayoutSnapshot.load(defaults: defaults), restored)
        XCTAssertEqual(defaults.data(forKey: RideHUDLayoutSnapshot.persistenceKey).map {
            String(decoding: $0, as: UTF8.self).contains("heartRate")
        }, false)
    }

    func testMAPHUD1001MapCannotCoverDistanceTextInSavedHUD() throws {
        let size = CGSize(width: 390, height: 844)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let map = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image {
            UIColor.black.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let state = RideTelemetryState(
            timestamp: Date(), latitude: 0, longitude: 0, speedMetersPerSecond: 3,
            altitudeMeters: 21, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 1620, gradePercent: 3, elapsedSeconds: 10
        )
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image {
            RideHUDDashboardRenderer.draw(
                in: $0.cgContext, canvasSize: size, state: state,
                measurementSystem: .metric, layout: layout, mapImage: map.cgImage
            )
        }
        let image = try XCTUnwrap(rendered.cgImage)
        XCTAssertEqual(image.bitsPerPixel, 32)
        let data = try XCTUnwrap(image.dataProvider?.data)
        let pixels = try XCTUnwrap(CFDataGetBytePtr(data))
        let frame = RideHUDDashboardLayoutMetrics.frame(for: .distance, layout: layout, in: size)
            .intersection(CGRect(origin: .zero, size: size))
        var visibleTextPixels = 0
        for y in Int(frame.minY)..<Int(frame.maxY) {
            for x in Int(frame.minX)..<Int(frame.maxX) {
                let offset = y * image.bytesPerRow + x * 4
                if pixels[offset] > 200, pixels[offset + 1] > 200, pixels[offset + 2] > 200 {
                    visibleTextPixels += 1
                }
            }
        }
        print("MAPHUD1001 visible distance text pixels: \(visibleTextPixels)")
        XCTAssertGreaterThan(visibleTextPixels, 30, "Opaque map covered the distance label/value")
    }

    func testNormalizedWidgetPositionsAndScaleAreClamped() {
        let layout = RideHUDWidgetLayout(normalizedX: -1, normalizedY: 2, scale: 9)

        XCTAssertEqual(layout.normalizedX, 0)
        XCTAssertEqual(layout.normalizedY, 1)
        XCTAssertEqual(layout.scale, 1.6)
    }

    func testEachWidgetRoundTripsThroughPersistenceAndExport() throws {
        let suiteName = "RideHUDLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var snapshot = RideHUDLayoutSnapshot.dashboardDefault
        snapshot.set(
            RideHUDWidgetLayout(normalizedX: 0.37, normalizedY: 0.62, scale: 1.25),
            for: .altitude
        )
        snapshot.set(
            RideHUDWidgetLayout(normalizedX: 0.73, normalizedY: 0.28, scale: 0.8),
            for: .map
        )
        snapshot.save(defaults: defaults)

        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)
        XCTAssertEqual(restored, snapshot)

        let exported = restored.exportLayout(style: .dashboard, opacity: 1.4)
        XCTAssertEqual(exported.style, .dashboard)
        XCTAssertEqual(exported.opacity, 1)
        XCTAssertEqual(exported.widgets.count, RideHUDWidgetID.allCases.count)
        let altitude = try XCTUnwrap(exported.widgets.first { $0.id == RideHUDWidgetID.altitude.rawValue })
        XCTAssertEqual(altitude.normalizedX, 0.37)
        XCTAssertEqual(altitude.normalizedY, 0.62)
        XCTAssertEqual(altitude.scale, 1.25)
    }

    func testLegacyMapKeysOnlyRestoreMapWidget() throws {
        let suiteName = "RideHUDLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(0.81, forKey: "camera.rideHUD.map.normalizedX")
        defaults.set(0.24, forKey: "camera.rideHUD.map.normalizedY")
        defaults.set(1.35, forKey: "camera.rideHUD.map.scale")

        let restored = RideHUDLayoutSnapshot.load(defaults: defaults)

        XCTAssertEqual(restored.layout(for: .map).normalizedX, 0.81)
        XCTAssertEqual(restored.layout(for: .map).normalizedY, 0.24)
        XCTAssertEqual(restored.layout(for: .map).scale, 1.35)
        XCTAssertEqual(
            restored.layout(for: .altitude),
            RideHUDLayoutSnapshot.dashboardDefault.layout(for: .altitude)
        )
    }

    @MainActor
    func testHUDPOS1004LiveMapReusesViewAndTogglesOnlyNonRoadLayers() async throws {
        final class Presentation: ObservableObject {
            @Published var placement = HUDMapFadeLayout.Placement.bottom
            @Published var backgroundEnabled = true
        }
        struct Surface: View {
            @ObservedObject var presentation: Presentation
            let location: RideLocationSnapshot
            var body: some View {
                RacingHUDMapSurface(location: location, track: [], forceRadar: false,
                    layoutAccessibilityValue: nil, placement: presentation.placement,
                    backgroundEnabled: presentation.backgroundEnabled)
            }
        }
        let presentation = Presentation()
        let location = RideLocationSnapshot(latitude: 37.56648, longitude: 126.97795,
            speedMetersPerSecond: 2.58, altitude: 21, horizontalAccuracy: 4,
            verticalAccuracy: 4, courseDegrees: 90, isFullAccuracy: true, timestamp: Date())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let host = UIHostingController(rootView: Surface(presentation: presentation, location: location))
        host.view.backgroundColor = .clear
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; previousWindow?.makeKeyAndVisible() }
        func findMap(_ view: UIView) -> MLNMapView? {
            if let map = view as? MLNMapView { return map }
            return view.subviews.lazy.compactMap { findMap($0) }.first
        }
        var originalMap: MLNMapView?
        for _ in 0..<60 {
            if let map = findMap(host.view), map.style != nil { originalMap = map; break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let map = try XCTUnwrap(originalMap)
        for (placement, backgroundEnabled) in [(HUDMapFadeLayout.Placement.bottom, true), (.bottom, false),
                                              (.top, false), (.top, true), (.floating, true), (.bottom, true)] {
            presentation.placement = placement
            presentation.backgroundEnabled = backgroundEnabled
            try await Task.sleep(nanoseconds: 250_000_000)
            XCTAssertTrue(findMap(host.view) === map, "Dragging must preserve the MapLibre view and tiles")
            let style = try XCTUnwrap(map.style)
            for id in ["background", "water", "landuse", "building", "road-label"] {
                XCTAssertEqual(try XCTUnwrap(style.layer(withIdentifier: id)).isVisible,
                               backgroundEnabled && placement.hasBackground, "Layer: " + id)
            }
            for id in ["road-casing", "road-glow", "road", "shotguide-route-line"] {
                XCTAssertTrue(try XCTUnwrap(style.layer(withIdentifier: id)).isVisible, "Road layer: " + id)
            }
            XCTAssertEqual(map.direction, 0, accuracy: 0.001)
            XCTAssertEqual(map.centerCoordinate.latitude, location.latitude, accuracy: 0.001)
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            })
            attachment.name = "MAPBGO1009-live-" + placement.rawValue + (backgroundEnabled ? "-on" : "-off")
            attachment.lifetime = .keepAlways; add(attachment)
        }
        print("MAPBGO1009 native live: On/Off at both docks and floating; same MapLibre view; roads, route, camera preserved")
    }

    func testHUDPOS1004DefaultDockAndExportClassificationPreserveCustomPositions() throws {
        let defaultLayout = RideHUDLayoutSnapshot.dashboardDefault
        XCTAssertEqual(defaultLayout.layout(for: .map).normalizedY, 1)
        for canvas in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390)] {
            for scale in [0.55, 1.0, 1.6] {
                for (y, expected) in [(0.0, HUDMapFadeLayout.Placement.top), (0.45, .floating), (1.0, .bottom)] {
                    var snapshot = defaultLayout
                    snapshot.set(.init(normalizedX: 0.5, normalizedY: y, scale: scale), for: .map)
                    let export = snapshot.exportLayout(style: .dashboard, opacity: 1)
                    let frame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: export, in: canvas)
                    XCTAssertGreaterThanOrEqual(frame.minY, -0.000001)
                    XCTAssertLessThanOrEqual(frame.maxY, canvas.height + 0.000001)
                    XCTAssertEqual(RideHUDDashboardLayoutMetrics.mapPlacement(layout: export, in: canvas), expected)
                    XCTAssertEqual(export.mapPlacement(snapshotSize: frame.size), expected)
                    // HUDEDG1008: docked media must leave no camera strip at either edge.
                    if expected == .top {
                        XCTAssertEqual(frame.minY, 0, accuracy: 0.000001)
                    } else if expected == .bottom {
                        XCTAssertEqual(frame.maxY, canvas.height, accuracy: 0.000001)
                    } else {
                        XCTAssertEqual(frame.midY / canvas.height, y, accuracy: 0.000001)
                    }
                    let restored = try JSONDecoder().decode(RideHUDLayoutSnapshot.self,
                        from: JSONEncoder().encode(snapshot))
                    XCTAssertEqual(restored.layout(for: .map), snapshot.layout(for: .map))
                }
            }
        }
    }

    func testMapAndFontMetricsStayProportionalAcrossCanvasSizes() {
        let small = CGSize(width: 390, height: 844)
        let large = CGSize(width: 1920, height: 1080)

        let smallMap = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: small)
        let largeMap = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: large)
        XCTAssertEqual(smallMap.width / small.width, largeMap.width / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallMap.height / small.height, largeMap.height / large.height, accuracy: 0.0001)

        let smallValueFont = RideHUDDashboardLayoutMetrics.fontSize(for: .value, in: small)
        let largeValueFont = RideHUDDashboardLayoutMetrics.fontSize(for: .value, in: large)
        XCTAssertEqual(smallValueFont / small.width, largeValueFont / (large.height * 540 / 960), accuracy: 0.0001)
        XCTAssertLessThan(largeValueFont, large.height * 0.083,
            "Landscape values must fit the widget height instead of growing with width")

        let exported = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let smallFrame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: exported, in: small)
        let largeFrame = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: exported, in: large)
        // MAPHUD1001: default map fills both portrait and landscape canvases.
        XCTAssertEqual(smallFrame.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.maxX, small.width, accuracy: 0.0001)
        XCTAssertEqual(largeFrame.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(largeFrame.maxX, large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.midX / small.width, largeFrame.midX / large.width, accuracy: 0.0001)
        XCTAssertEqual(RideHUDDashboardLayoutMetrics.mapPlacement(layout: exported, in: small), .bottom)
        XCTAssertEqual(RideHUDDashboardLayoutMetrics.mapPlacement(layout: exported, in: large), .bottom)
        XCTAssertEqual(smallFrame.width / small.width, largeFrame.width / large.width, accuracy: 0.0001)
        XCTAssertEqual(smallFrame.height / small.height, largeFrame.height / large.height, accuracy: 0.0001)
    }
}

#endif
