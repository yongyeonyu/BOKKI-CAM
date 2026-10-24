import CameraUI
import CameraHardwareKit
import CameraCore
import CameraContracts
import MultiPhotoModeRuntime
import AVFoundation
import SwiftUI
import UIKit
import XCTest
@testable import ShotGuide

final class ApertureControlRenderTests: XCTestCase {
    // APRAUT1007: absent/invalid device values must never become a requested f-number.
    func testAPRAUT1007RejectsInvalidReadbacksAndKeepsFixedLensValue() throws {
        for value in [Double.nan, .infinity, 0, -1] {
            XCTAssertNil(CameraDeviceApertureReading(fNumber: value, range: 1.4...16, deviceID: "lens"))
        }
        let fixed = try XCTUnwrap(CameraDeviceApertureReading(fNumber: 1.8, range: 1.8...1.8, deviceID: "fixed"))
        XCTAssertEqual(fixed.fNumber, 1.8)
        XCTAssertEqual(fixed.range, 1.8...1.8)
        XCTAssertFalse(fixed.isSimulated)
    }

    func testAPRAUT1007ReadsActualNativeLensValuesWithoutSettingExposure() throws {
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera,
            .builtInUltraWideCamera, .builtInTelephotoCamera], mediaType: .video, position: .unspecified).devices
        try XCTSkipIf(devices.isEmpty, "No native camera available")
        var rows: [String] = []
        var readable = 0
        for device in devices {
            // 2026-10-24: 아이폰 18 Pro Max에는 lensAperture를 0으로 보고하는 장치가 있어
            // 타입 계약(0이면 nil)과 충돌한다. 0인 장치는 근거에만 남기고 판독 대상에서 뺀다.
            let raw = Double(device.lensAperture)
            guard raw.isFinite, raw > 0 else {
                rows.append("\(device.deviceType.rawValue);aperture=\(raw);no-reading")
                continue
            }
            let reading = try XCTUnwrap(CameraDeviceApertureReading(device: device),
                                        "\(device.deviceType.rawValue) reported aperture \(raw)")
            XCTAssertEqual(reading.fNumber, raw, accuracy: 0.01)
            XCTAssertEqual(reading.deviceID, device.uniqueID)
            XCTAssertGreaterThan(reading.range.lowerBound, 0)
            readable += 1
            rows.append("\(device.deviceType.rawValue);f=\(reading.fNumber);range=\(reading.range)")
        }
        print("APRAUT1007\n" + rows.joined(separator: "\n"))
        XCTAssertGreaterThan(readable, 0, "At least one lens must expose a usable aperture reading")
        let evidence = XCTAttachment(string: rows.joined(separator: "\n"))
        evidence.name = "APRAUT1007-native-lens-readback"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    // APRAUT1007: exercise the live actor bridge, without taking or saving media.
    func testAPRAUT1007LiveReadbackTracksModeAndLensAndRejectsOldSelection() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestApertureReadback"))
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        let wide = try XCTUnwrap(AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        let ultra = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
        let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        let plans: [(CameraMode, AVCaptureDevice)] = [(.photo, wide), (.video, wide), (.creator, wide)]
            + [ultra, front].compactMap { $0.map { (.photo, $0) } }
        let service = CameraCaptureService()
        var previous: CameraApertureReadbackRequest?
        var rows: [String] = []
        do {
            for (mode, device) in plans {
                var settings = ShotGuideCaptureSettings.default
                settings.mode = mode
                settings.creatorSingleSensor = true
                settings.position = device.position == .front ? .front : .back
                settings.lensID = device.uniqueID
                settings.videoResolution = .hd1080
                settings.frameRate = 30
                settings.horizonLockMode = .off
                settings.includeAudio = false
                settings.saveToPhotos = false
                settings.softwareApertureEnabled = false
                settings.simulatedAperture = 8
                let request = CameraApertureReadbackRequest(settings: settings)
                let stopped = await service.apertureReading(for: request)
                XCTAssertNil(stopped)
                _ = try await service.start(settings: settings)
                if let previous, previous != request {
                    let stale = await service.apertureReading(for: previous)
                    XCTAssertNil(stale, "Old mode/lens must not supply the visible control")
                }
                for _ in 0..<3 {
                    let value = await service.apertureReading(for: request)
                    let reading = try XCTUnwrap(value)
                    XCTAssertEqual(reading.deviceID, device.uniqueID)
                    XCTAssertEqual(reading.fNumber, Double(device.lensAperture), accuracy: 0.01)
                    XCTAssertFalse(reading.isSimulated)
                    try await Task.sleep(for: .milliseconds(250))
                }
                let retained = await service.currentCaptureSettings()
                XCTAssertFalse(retained.softwareApertureEnabled)
                XCTAssertEqual(retained.simulatedAperture, 8, "Native readback must preserve the manual request")
                rows.append("mode=\(mode.rawValue);lens=\(device.deviceType.rawValue);position=\(device.position.rawValue);f=\(device.lensAperture);manual=\(retained.simulatedAperture)")
                previous = request
                await service.stop()
                let ended = await service.apertureReading(for: request)
                XCTAssertNil(ended)
            }
        } catch {
            await service.stop()
            throw error
        }
        let evidence = XCTAttachment(string: rows.joined(separator: "\n"))
        evidence.name = "APRAUT1007-live-session-lens-readback"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    // APRGRP1007: validate the real router and each graph owner, without capture.
    func testAPRGRP1007MultiCamUsesCurrentRearLensAndRejectsOldSelection() async throws {
        try requireAPRGRP1007Device(needsMicrophone: true)
        let source = apertureGraphSource()
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualCapture
        settings.dualFrontLensID = nil
        settings.dualBackLensID = nil
        var rows: [String] = []
        do {
            let report = try await source.multi.start(configuration: .default1080p30)
            XCTAssertTrue(report.isSupported)
            XCTAssertEqual(report.appliedVideoConfiguration?.applied.processingMode, .hardwareOnly)
            let front = try nativeApertureDevice(id: report.frontCameraID)
            let rear = try nativeApertureDevice(id: report.backCameraID)
            let defaultRequest = CameraApertureReadbackRequest(settings: settings)
            rows.append(try await assertLiveAperture(graph: .multiCam, request: defaultRequest,
                source: source, expected: rear, label: "default-pair"))

            settings.dualFrontLensID = front.uniqueID
            settings.dualBackLensID = rear.uniqueID
            _ = try await source.multi.start(configuration: .default1080p30,
                frontDeviceID: front.uniqueID, backDeviceID: rear.uniqueID)
            let explicitRequest = CameraApertureReadbackRequest(settings: settings)
            rows.append(try await assertLiveAperture(graph: .multiCam, request: explicitRequest,
                source: source, expected: rear, label: "explicit-pair"))
            var mismatched = settings
            mismatched.dualBackLensID = "APRGRP1007-unavailable-lens"
            let rejected = await source.read(graph: .multiCam, request: .init(settings: mismatched))
            XCTAssertNil(rejected)
            mismatched = settings
            mismatched.dualFrontLensID = "APRREV1007-unavailable-front-lens"
            let rejectedFront = await source.read(graph: .multiCam, request: .init(settings: mismatched))
            XCTAssertNil(rejectedFront)

            let discovery = apertureDeviceDiscovery()
            if let alternate = discovery.devices.first(where: { candidate in
                candidate.position == .back && candidate.uniqueID != rear.uniqueID && !candidate.isVirtualDevice
                    && discovery.supportedMultiCamDeviceSets.contains { set in
                        set.contains { $0.uniqueID == front.uniqueID }
                            && set.contains { $0.uniqueID == candidate.uniqueID }
                    }
            }) {
                // APRREV1007: switching physical inputs requires graph teardown;
                // the explicit same-pair start above intentionally tests warm reuse.
                try await source.multi.reset()
                await assertStoppedApertureGraphs(source: source, request: explicitRequest)
                settings.dualBackLensID = alternate.uniqueID
                _ = try await source.multi.start(configuration: .default1080p30,
                    frontDeviceID: front.uniqueID, backDeviceID: alternate.uniqueID)
                let stale = await source.read(graph: .multiCam, request: explicitRequest)
                XCTAssertNil(stale, "Previous selected rear lens must not supply the control")
                rows.append(try await assertLiveAperture(graph: .multiCam, request: .init(settings: settings),
                    source: source, expected: alternate, label: "changed-rear-pair"))
            } else {
                rows.append("changed-rear-pair=SDK_UNSUPPORTED")
            }
            try await source.multi.stop()
            await assertStoppedApertureGraphs(source: source, request: .init(settings: settings))
        } catch { try? await source.multi.stop(); throw error }
        attachApertureGraphEvidence(rows, name: "APRGRP1007-multiCam")
    }

    func testAPRGRP1007DualAspectTracksVerticalPrimaryWhenPanesSwap() async throws {
        try requireAPRGRP1007Device(needsMicrophone: true)
        let source = apertureGraphSource()
        let pair = await source.multi.capabilityReport()
        let rear = try nativeApertureDevice(id: pair.backCameraID)
        let front = try nativeApertureDevice(id: pair.frontCameraID)
        let support = await source.dualAspect.supportReport(verticalLensID: rear.uniqueID,
            horizontalLensID: front.uniqueID, sourcePolicy: .independentSensors)
        try XCTSkipUnless(support.isSupported, support.reason ?? "Independent Dual Aspect pair unsupported")
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .dualAspect
        let request = CameraApertureReadbackRequest(settings: settings)
        var rows: [String] = []
        do {
            for (label, vertical, horizontal) in [("rear-primary", rear, front), ("front-primary", front, rear)] {
                let report = try await source.dualAspect.start(verticalLensID: vertical.uniqueID,
                    horizontalLensID: horizontal.uniqueID, verticalResolution: .hd1080,
                    horizontalResolution: .hd1080, verticalFrameRate: 30, horizontalFrameRate: 30,
                    verticalCropCenter: .init(x: 0.5, y: 0.5), horizontalCropCenter: .init(x: 0.5, y: 0.5),
                    rotationAngle: 0, physicalOrientation: .landscapeRight, sourcePolicy: .independentSensors)
                XCTAssertTrue(report.isSupported)
                XCTAssertEqual(report.verticalLensID, vertical.uniqueID)
                XCTAssertEqual(report.horizontalLensID, horizontal.uniqueID)
                rows.append(try await assertLiveAperture(graph: .dualAspect, request: request,
                    source: source, expected: vertical, label: label))
                try await source.dualAspect.stop()
                await assertStoppedApertureGraphs(source: source, request: request)
            }
        } catch { try? await source.dualAspect.stop(); throw error }
        attachApertureGraphEvidence(rows, name: "APRGRP1007-dualAspect")
    }

    func testAPRGRP1007MultiPhotoTracksWideAndFrontPreviewPrimary() async throws {
        try requireAPRGRP1007Device()
        let source = apertureGraphSource()
        let capability = source.multiPhoto.discoverCapability()
        let wide = try nativeApertureDevice(id: capability.deviceID(for: .backWide))
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .multiPhoto
        let request = CameraApertureReadbackRequest(settings: settings)
        var rows: [String] = []
        do {
            for roles: [MultiCameraRole] in [[.backWide], [.backWide, .front], [.front]] {
                let preparation = try await source.multiPhoto.preparePreview(roles: roles, previewCyclingEnabled: false)
                XCTAssertTrue(preparation.previewPlan.unavailableRoles.isEmpty)
                let inputs = source.multiPhoto.session.inputs.compactMap { $0 as? AVCaptureDeviceInput }
                    .map(\.device).filter { $0.hasMediaType(.video) }
                XCTAssertFalse(inputs.isEmpty)
                // APRREV1007: front Wide/TrueDepth availability differs by pair.
                // Validate requested roles and read the actual graph's SDK value.
                XCTAssertTrue(inputs.allSatisfy {
                    (roles.contains(.backWide) && $0.uniqueID == wide.uniqueID)
                        || (roles.contains(.front) && $0.position == .front)
                })
                let expected = try XCTUnwrap(inputs.first { $0.uniqueID == wide.uniqueID }
                    ?? inputs.first { $0.position == .front })
                rows.append(try await assertLiveAperture(graph: .multiPhoto, request: request,
                    source: source, expected: expected,
                    label: "roles=\(roles.map(\.rawValue).joined(separator: ","));strategy=\(preparation.capturePlan.strategy?.rawValue ?? "legacy");allLive=\(preparation.previewPlan.isExactAllLive);inputs=\(inputs.map { $0.deviceType.rawValue }.joined(separator: ","))"))
                try await source.multiPhoto.stop()
                await assertStoppedApertureGraphs(source: source, request: request)
            }
        } catch { try? await source.multiPhoto.stop(); throw error }
        attachApertureGraphEvidence(rows, name: "APRGRP1007-multiPhoto")
    }

    private func requireAPRGRP1007Device(needsMicrophone: Bool = false) throws {
        let arguments = ProcessInfo.processInfo.arguments
        try XCTSkipUnless(arguments.contains("-ShotGuideUITestApertureGraphs")
            && arguments.contains("-ShotGuideUITestNoPreferencePersistence")
            && arguments.contains("-ShotGuideUITestRecordingRepeat"))
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureMultiCamSession.isMultiCamSupported, "Native MultiCam unsupported")
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        if needsMicrophone {
            try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                              "Existing microphone permission required; do not prompt during this probe")
        }
    }

    private func apertureGraphSource() -> CameraApertureReadbackSource {
        CameraApertureReadbackSource(single: CameraCaptureService(), multi: MultiCamCaptureService(),
            dualAspect: DualAspectLensCaptureService(), multiPhoto: MultiPhotoCaptureService())
    }

    private func apertureDeviceDiscovery() -> AVCaptureDevice.DiscoverySession {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera,
            .builtInTelephotoCamera, .builtInTrueDepthCamera], mediaType: .video, position: .unspecified)
    }

    private func nativeApertureDevice(id: String?) throws -> AVCaptureDevice {
        let id = try XCTUnwrap(id)
        return try XCTUnwrap(apertureDeviceDiscovery().devices.first { $0.uniqueID == id })
    }

    private func assertLiveAperture(graph: ActiveCaptureGraph, request: CameraApertureReadbackRequest,
        source: CameraApertureReadbackSource, expected: AVCaptureDevice, label: String) async throws -> String {
        var values: [Double] = []
        for _ in 0..<4 {
            let value = await source.read(graph: graph, request: request)
            let reading = try XCTUnwrap(value)
            XCTAssertEqual(reading.deviceID, expected.uniqueID)
            XCTAssertEqual(reading.fNumber, Double(expected.lensAperture), accuracy: 0.01)
            XCTAssertFalse(reading.isSimulated)
            values.append(reading.fNumber)
            try await Task.sleep(for: .milliseconds(250))
        }
        return "graph=\(graph.rawValue);\(label);primary=\(expected.deviceType.rawValue);position=\(expected.position.rawValue);f=\(values)"
    }

    private func assertStoppedApertureGraphs(source: CameraApertureReadbackSource,
        request: CameraApertureReadbackRequest) async {
        for graph in [ActiveCaptureGraph.none, .single, .multiCam, .dualAspect, .multiPhoto] {
            let value = await source.read(graph: graph, request: request)
            XCTAssertNil(value, "Stopped \(graph.rawValue) must not expose a stale lens value")
        }
    }

    private func attachApertureGraphEvidence(_ rows: [String], name: String) {
        let evidence = XCTAttachment(string: rows.joined(separator: "\n"))
        evidence.name = name
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    @MainActor
    func testAPRDET1006DepthOfFieldIrisPixelsCloseAsFNumberIncreases() throws {
        try assertIrisPixels(range: 1.4...16, name: "depth-of-field")
    }

    @MainActor
    func testAPRDET1006HardwareRangeIrisPixelsCloseAsFNumberIncreases() throws {
        try assertIrisPixels(range: 1.48...4, name: "hardware-range")
    }

    @MainActor
    func testAPRDET1006FineEditorRendersRequestedAndAppliedValues() throws {
        let image = try XCTUnwrap(ImageRenderer(content:
            CameraApertureEditor(value: .constant(2.21), range: 1.48...4, appliedValue: 2.20,
                title: "Aperture", accessibilityPrefix: "test.aperture")
                .padding(16).frame(width: 328).background(.black)
        ).uiImage)
        XCTAssertEqual(image.size.width, 328)
        XCTAssertGreaterThan(image.size.height, 100)
        XCTAssertLessThan(image.size.height, 240)
        attach(image, name: "APRDET1006-fine-editor")
    }

    @MainActor
    private func assertIrisPixels(range: ClosedRange<Double>, name: String) throws {
        var litPixels: [Int] = []
        for (label, value) in [("open", range.lowerBound), ("middle", (range.lowerBound + range.upperBound) / 2),
                               ("closed", range.upperBound)] {
            let image = try XCTUnwrap(ImageRenderer(content:
                CameraApertureIris(value: value, range: range).foregroundStyle(.yellow)
                    .frame(width: 96, height: 96).background(.black)
            ).uiImage)
            let cgImage = try XCTUnwrap(image.cgImage)
            XCTAssertEqual(cgImage.width, 96)
            XCTAssertEqual(cgImage.height, 96)
            var bytes = [UInt8](repeating: 0, count: 96 * 96 * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 96, height: 96,
                    bitsPerComponent: 8, bytesPerRow: 96 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 96, height: 96))
            }
            litPixels.append(stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] > 20 }.count)
            attach(image, name: "APRDET1006-\(name)-\(label)")
        }
        XCTAssertGreaterThan(litPixels[1], litPixels[0] + 200)
        XCTAssertGreaterThan(litPixels[2], litPixels[1] + 50)
        let readback = XCTAttachment(string: "range=\(range);blade-lit-pixels=open/middle/closed:\(litPixels)")
        readback.name = "APRDET1006-\(name)-pixel-readback"
        readback.lifetime = .keepAlways
        add(readback)
    }

    private func attach(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
