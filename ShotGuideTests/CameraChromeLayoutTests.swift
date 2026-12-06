import CameraUI
import SwiftUI
import UIKit
import XCTest
@testable import ShotGuide

/// CRLAYT1006: mounted production views; fixtures do not operate the camera.
@MainActor
final class CameraChromeLayoutTests: XCTestCase {
    func testCreatorLayoutMenuLeavesMicrophoneRoomOnNarrowPhones() async throws {
        let bar = DualPreviewLayoutBar(isCreator: true, isRecording: false, selected: .singleSensor,
            includesAspectLayouts: false, lutStatus: nil, mask: .roundedRectangle, onSelect: { _ in },
            customLayoutMenu: nil, onToggleMask: {}, rideHUDEnabled: false, rideHUDStyle: .dashboard,
            rideHUDDerivedOutput: .synchronizedHUD, rideHUDMapBackgroundEnabled: true,
            isRideHUDEditing: false, isCustomLayoutEditing: false,
            onToggleRideHUD: {}, onSelectRideHUDStyle: { _ in }, onToggleRideHUDDerivedOutput: {},
            rideHUDOpacity: 1, onSetRideHUDOpacity: { _ in }, onSetRideHUDMapBackgroundEnabled: { _ in },
            creatorPromptPresentation: .overlay, onSelectCreatorPromptPresentation: { _ in },
            prompterAvailable: true, onTogglePrompter: {})
        try await withMountedView(bar.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, CameraUIControlMetrics.secondaryMenuTopPadding)
            .padding(.leading, CameraUIControlMetrics.secondaryMenuAudioLeadingInset)
            .padding(.trailing, CameraUIControlMetrics.topBarOuterMargin).ignoresSafeArea()) { host in
            let image = renderedSnapshot(host.view)
            attach(image, readback: "production Creator mode row", name: "CRLAYT1006-creator-row")
            let pixels = try Raster(image)
            let bar = try XCTUnwrap(pixels.darkBounds(in: CGRect(x: 0, y: 48, width: pixels.width, height: 52)))
            XCTAssertGreaterThanOrEqual(bar.minX, CameraUIControlMetrics.secondaryMenuAudioLeadingInset - 1)
            XCTAssertEqual(bar.minY, CameraUIControlMetrics.secondaryMenuTopPadding, accuracy: 2)
            attach(image, readback: "bar=\(bar)", name: "CRLAYT1006-creator-row-pixels")
        }
    }

    func testTrailingGroupRendersCompactStatusAndGear() async throws {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .creator
        for codec in [CaptureVideoCodec.hevc, .h264] {
            settings.videoCodec = codec
            try await withMountedView(CameraControlsView(mode: .constant(.creator), settings: .constant(settings),
                isRecording: .constant(false), isExpanded: .constant(false)).padding(.top, 46).ignoresSafeArea()) { host in
                let image = renderedSnapshot(host.view)
                attach(image, readback: "production controls", name: "CRLAYT1006-\(codec.rawValue)-capsule")
                let pixels = try Raster(image)
                let barMaxX = Self.controlsBarEdges(screenWidth: CGFloat(pixels.width)).maxX
                let capsule = try XCTUnwrap(pixels.darkBounds(in:
                    CGRect(x: barMaxX - 170, y: 0, width: 170, height: 38)))
                // FMTLEFT1101: the save format moved to its own left capsule; status + settings are two
                // 28 pt buttons hugging the right edge, clear of a notch.
                let expectedWidth = 2 * CameraControlsView.compactStatusItemSize + 2 + 2 * 4
                XCTAssertEqual(capsule.width, expectedWidth, accuracy: 2)
                XCTAssertEqual(barMaxX - capsule.maxX, 2, accuracy: 1)
                let glyphs = pixels.brightColumnGroups(in: capsule.insetBy(dx: 3, dy: 3))
                XCTAssertEqual(glyphs.count, 2, "Status/gear must render as two distinct groups: \(glyphs)")
                if glyphs.count == 2 {
                    XCTAssertGreaterThan(glyphs[0].minX - capsule.minX, 3)
                    XCTAssertGreaterThan(capsule.maxX - glyphs[1].maxX, 3)
                }
                attach(image, readback: "capsule=\(capsule);glyphs=\(glyphs)", name: "CRLAYT1006-\(codec.rawValue)-pixels")
            }
        }
    }

    /// AUDIT1113 (C2): with no notch/Island ear (inset 0: iPhone SE, iPad compatibility mode) the status + settings
    /// capsule and the save-format capsule are drawn on screen in their own row, at least 44 pt tall, and the
    /// action row starts below that row.
    func testCapsulesGetOwnRowWithoutTopInset() async throws {
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .photo
        let placement = CameraTopChromePlacement.resolve(topInset: 0)
        try await withMountedView(CameraControlsView(mode: .constant(.photo), settings: .constant(settings),
            isRecording: .constant(false), isExpanded: .constant(false),
            topChromePlacement: placement).ignoresSafeArea()) { host in
            let image = renderedSnapshot(host.view)
            attach(image, readback: "own capsule row", name: "AUDIT1113-own-row")
            let pixels = try Raster(image)
            let rowHeight = placement.addedChromeHeight
            let bar = Self.controlsBarEdges(screenWidth: CGFloat(pixels.width))
            let trailing = try XCTUnwrap(pixels.darkBounds(in:
                CGRect(x: bar.maxX - 170, y: 0, width: 170, height: rowHeight - 2)))
            let leading = try XCTUnwrap(pixels.darkBounds(in: CGRect(x: bar.minX, y: 0, width: 120, height: rowHeight - 2)))
            let actionRow = try XCTUnwrap(pixels.darkBounds(in:
                CGRect(x: 0, y: rowHeight - 2, width: CGFloat(pixels.width), height: 60)))
            attach(image, readback: "trailing=\(trailing);leading=\(leading);actionRow=\(actionRow)",
                   name: "AUDIT1113-own-row-pixels")
            for capsule in [trailing, leading] {
                XCTAssertGreaterThanOrEqual(capsule.minY, 0)
                XCTAssertEqual(capsule.height, BokkiHitTarget.minimum, accuracy: 2)
            }
            // Same order as the lifted layout: format on the left, status + settings on the right.
            XCTAssertLessThan(leading.maxX, trailing.minX)
            XCTAssertEqual(leading.minX - bar.minX, CameraUIControlMetrics.topBarOuterMargin, accuracy: 1)
            XCTAssertEqual(bar.maxX - trailing.maxX, CameraUIControlMetrics.topBarOuterMargin, accuracy: 1)
            XCTAssertEqual(actionRow.minY, rowHeight, accuracy: 2)
            XCTAssertEqual(actionRow.height, CameraUIControlMetrics.topActionRowHeight, accuracy: 2)
        }
    }

    /// AUDIT1113 (C2): chrome frames for a simulated screen with the given insets, in screen points.
    /// With 44 / 34 (iPhone 11 Pro) every value must equal the code before AUDIT1113; with 0 / 0 (iPhone SE)
    /// the capsules take their own row and the bottom group is lifted so the shutter ends on screen.
    func testChromeFramesForTopAndBottomInsets() async throws {
        final class Frames { var topBar = CGRect.null; var lensStrip = CGRect.null }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let screen = scene.screen.bounds.size
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .photo
        for (top, bottom) in [(CGFloat(44), CGFloat(34)), (0, 0)] {
            let frames = Frames()
            let canvas = CGSize(width: screen.width, height: screen.height - top - bottom)
            let lift = CameraBottomControlsLift.lift(bottomInset: bottom)
            let placement = CameraTopChromePlacement.resolve(topInset: top)
            let view = ZStack(alignment: .topLeading) {
                Color(white: 0.7)
                CameraControlsView(mode: .constant(.photo), settings: .constant(settings),
                    isRecording: .constant(false), isExpanded: .constant(false), layoutSize: canvas,
                    topChromePlacement: placement, bottomControlsLift: lift,
                    onLensStripFrameChanged: { frames.lensStrip = $0 },
                    onTopBarFrameChanged: { frames.topBar = $0 })
                    .frame(width: canvas.width, height: canvas.height)
                    .padding(.top, top)
            }
            .frame(width: screen.width, height: screen.height, alignment: .topLeading)
            .coordinateSpace(name: SensorPreviewMenuLayout.coordinateSpace)
            .ignoresSafeArea()
            try await withMountedView(view) { host in
                let image = renderedSnapshot(host.view)
                let pixels = try Raster(image)
                let canvasBottom = top + canvas.height
                // Shutter: the photo shutter's 68 pt white disc shares the 82 pt ring's centre.
                let expectedCenter = canvasBottom - 27 - lift
                let shutter = try XCTUnwrap(pixels.whiteBounds(in: CGRect(x: screen.width / 2 - 8,
                    y: expectedCenter - 45, width: 16, height: 90)))
                let ring = CGRect(x: screen.width / 2 - 41, y: shutter.midY - 41, width: 82, height: 82)
                attach(image, readback: "top=\(top);bottom=\(bottom);topBar=\(frames.topBar);"
                    + "lensStrip=\(frames.lensStrip);shutterDisc=\(shutter);ring=\(ring)",
                    name: "AUDIT1113-chrome-\(Int(top))-\(Int(bottom))")
                XCTAssertEqual(shutter.height, CameraUIControlMetrics.photoShutterInnerDiameter, accuracy: 2)
                XCTAssertEqual(shutter.midY, expectedCenter, accuracy: 2)
                // Fully on screen (with a home indicator the ring may use the indicator band, as before).
                XCTAssertLessThanOrEqual(ring.maxY, screen.height)
                // Lens strip as reported to the preview layout (`onLensStripFrameChanged`, read by
                // `singlePreviewViewport` and the QR chip). Derivation from the pre-AUDIT1113 code (HEAD):
                // `bottomControls` is a VStack(spacing: 16) of lensStrip (50) + rail (160) = 226 pt in a 218 pt
                // frame at the canvas bottom, so it starts 4 pt above the frame: canvasBottom - 222. The group's
                // `.offset(y: 57 + 14)` is reflected (canvasBottom - 151); the strip's own `.offset(y: 12)` sits
                // before `onGeometryChange` in the same chain and is NOT reflected. iPhone 11 Pro: 44 + 734 - 151
                // = 627 (unchanged by AUDIT1113: lift 0).
                XCTAssertEqual(frames.lensStrip.minY, canvasBottom - 151 - lift, accuracy: 1)
                XCTAssertEqual(frames.lensStrip.height, 50, accuracy: 1)
                // Drawn strip = reported frame + its own 12 pt offset (a render translation). Observed through the
                // selected zoom label, drawn in yellow at the centre of its 42 pt button, i.e. the strip's centre.
                let selectedZoom = try XCTUnwrap(pixels.yellowBounds(in: CGRect(x: 0, y: frames.lensStrip.minY,
                    width: screen.width, height: 80)))
                XCTAssertEqual(selectedZoom.midY, frames.lensStrip.midY + 12, accuracy: 3)
                XCTAssertEqual(frames.topBar.minY, top, accuracy: 1)
                XCTAssertEqual(frames.topBar.height, 60 + placement.addedChromeHeight, accuracy: 1)
                if top == 44 {
                    // Pre-AUDIT1113 values (iPhone 11 Pro): no own row, no lift; shutter ring 20 pt above the screen
                    // edge (ends at canvas bottom + 14), lens strip reported at canvas bottom - 151 and drawn at
                    // - 139, top bar 60 pt. On the iPhone 11 Pro screen: shutter 710..792, strip 627 / 639, bar 44..104.
                    XCTAssertEqual(placement.addedChromeHeight, 0)
                    XCTAssertEqual(lift, 0)
                    XCTAssertEqual(ring.maxY, canvasBottom + 14, accuracy: 2)
                } else {
                    XCTAssertEqual(ring.maxY, screen.height - CameraBottomControlsLift.minimumClearance, accuracy: 2)
                }
            }
        }
    }

    /// AIRIPH1107: a take that records AirPods and the iPhone microphone as separate tracks shows both cards.
    func testAirPodsTakeShowsIPhoneTrackCard() {
        func card(_ id: String, _ label: String) -> AudioWaveformSnapshot {
            AudioWaveformSnapshot(routeID: id, label: label, samples: [], rmsDecibels: -40, peakDecibels: -30,
                peakHoldDecibels: -30, isClipping: false, isShared: false, presentationTime: 0, updateSequence: 1)
        }
        let back = card("single.back", "Back")
        let liveAirPods = card("single.airpods.mic", "AirPods")
        let takeAirPods = card("airpods", "AirPods")
        let iPhoneTrack = card("airpods.iphone", "iPhone")
        // Dual-route take: AirPods plus the iPhone track, no camera route card.
        XCTAssertEqual(AdjustableAudioWaveformOverlay.visibleCards([back, takeAirPods, iPhoneTrack]).map(\.routeID),
                       ["airpods", "airpods.iphone"])
        XCTAssertEqual(AdjustableAudioWaveformOverlay.visibleCards([liveAirPods, takeAirPods, iPhoneTrack]).map(\.routeID),
                       ["airpods", "airpods.iphone"])
        // Outside a take, AirPods as the camera's live input keep their one card.
        XCTAssertEqual(AdjustableAudioWaveformOverlay.visibleCards([liveAirPods]).map(\.routeID), ["single.airpods.mic"])
        // No separate iPhone track (AirPods only, or before the take): one AirPods card (AIRONE1029).
        XCTAssertEqual(AdjustableAudioWaveformOverlay.visibleCards([back, takeAirPods]).map(\.routeID), ["airpods"])
        XCTAssertEqual(AdjustableAudioWaveformOverlay.visibleCards([back]).map(\.routeID), ["single.back"])
    }

    func testMicrophoneRendersAtSecondaryMenuBaseline() async throws {
        let snapshot = AudioWaveformSnapshot(routeID: "back.CRLAYT1006", label: "Back",
            samples: [], rmsDecibels: -47, peakDecibels: -38, peakHoldDecibels: -35,
            isClipping: false, isShared: false, presentationTime: 0, updateSequence: 1)
        // MICGRP1031: the set's drag offset is a stored preference; measure the docked position.
        let defaults = UserDefaults.standard
        let offsetKeys = ["camera.waveform.group.offsetX", "camera.waveform.group.offsetY"]
        let savedOffsets = offsetKeys.map { defaults.object(forKey: $0) }
        offsetKeys.forEach { defaults.removeObject(forKey: $0) }
        defer { zip(offsetKeys, savedOffsets).forEach { defaults.set($1, forKey: $0) } }
        try await withMountedView(AdjustableAudioWaveformOverlay(snapshots: [snapshot], readiness: .live,
            isGlobalEditing: false, minimumTop: 0, safeTop: 46, safeLeading: 0, orientation: .portrait)) { host in
            let image = renderedSnapshot(host.view)
            attach(image, readback: "production microphone", name: "CRLAYT1006-microphone")
            let pixels = try Raster(image)
            let card = try XCTUnwrap(pixels.darkBounds(in: CGRect(x: 0, y: 70, width: 60, height: 150)))
            XCTAssertEqual(card.minY, 46 + CameraUIControlMetrics.secondaryMenuTopPadding, accuracy: 2)
            XCTAssertEqual(card.minX, CameraUIControlMetrics.audioWidgetVisualMargin, accuracy: 1)
            XCTAssertEqual(card.width, 42, accuracy: 2)
            attach(image, readback: "card=\(card)", name: "CRLAYT1006-microphone-pixels")
        }
    }

    func testFloatingMenuRendersAbovePromptAndCaptureRail() async throws {
        let clearCamera = CGRect(x: 0, y: 140, width: 350, height: 280)
        try await withMountedView(SensorPreviewFrameMenuOverlay(
            frame: CGRect(x: 0, y: 0, width: 350, height: 800),
            menu: AnyView(Button {} label: {
                Image(systemName: "slider.horizontal.3").foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.black.opacity(0.55), in: Circle())
            }.accessibilityIdentifier("CRLAYT1006.sensorMenu")), availableFrame: clearCamera).ignoresSafeArea()) { host in
            let image = renderedSnapshot(host.view)
            attach(image, readback: "production preview menu placement", name: "CRLAYT1006-floatingMenu")
            let pixels = try Raster(image)
            let button = try XCTUnwrap(pixels.darkBounds(in: CGRect(x: 280, y: 350, width: 70, height: 70)))
            XCTAssertTrue(clearCamera.contains(button))
            XCTAssertEqual(button.maxY, clearCamera.maxY - 4, accuracy: 2)
            XCTAssertEqual(button.maxX, clearCamera.maxX - 4, accuracy: 2)
            attach(image, readback: "camera=\(clearCamera);button=\(button)", name: "CRLAYT1006-floatingMenu-pixels")
        }
    }

    /// IPADMAC1206: on screens wider than a phone the controls keep `maxControlsWidth`, centred; on a phone
    /// these are the screen edges.
    private static func controlsBarEdges(screenWidth: CGFloat) -> (minX: CGFloat, maxX: CGFloat) {
        let inset = max(0, (screenWidth - CameraControlsView.maxControlsWidth) / 2)
        return (inset, screenWidth - inset)
    }

    private func withMountedView<V: View>(_ content: V,
        verify: (UIHostingController<V>) throws -> Void) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: content)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        host.view.backgroundColor = UIColor(white: 0.7, alpha: 1)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        try verify(host)
    }

    private func renderedSnapshot(_ view: UIView) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
    }

    private func attach(_ image: UIImage, readback: String, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let geometry = XCTAttachment(string: readback)
        geometry.name = name + "-readback"
        geometry.lifetime = .keepAlways
        add(geometry)
    }

    private struct Raster {
        let width: Int
        let height: Int
        let rgba: [UInt8]

        init(_ image: UIImage) throws {
            let cg = try XCTUnwrap(image.cgImage)
            let w = cg.width, h = cg.height
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            try bytes.withUnsafeMutableBytes { storage in
                let context = try XCTUnwrap(CGContext(data: storage.baseAddress, width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            width = w; height = h; rgba = bytes
        }

        func darkBounds(in roi: CGRect) -> CGRect? {
            var xs: [Int] = []; var ys: [Int] = []
            for y in max(0, Int(roi.minY))..<min(height, Int(roi.maxY)) {
                for x in max(0, Int(roi.minX))..<min(width, Int(roi.maxX)) {
                    let i = (y * width + x) * 4
                    if max(rgba[i], rgba[i + 1], rgba[i + 2]) < 150 { xs.append(x); ys.append(y) }
                }
            }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
            return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        }

        /// AUDIT1113: bounds of the yellow (selected) text, e.g. the selected zoom label.
        func yellowBounds(in roi: CGRect) -> CGRect? {
            var xs: [Int] = []; var ys: [Int] = []
            for y in max(0, Int(roi.minY))..<min(height, Int(roi.maxY)) {
                for x in max(0, Int(roi.minX))..<min(width, Int(roi.maxX)) {
                    let i = (y * width + x) * 4
                    if rgba[i] > 200, rgba[i + 1] > 170, rgba[i + 2] < 90 { xs.append(x); ys.append(y) }
                }
            }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
            return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        }

        /// AUDIT1113: bounds of near-pure white pixels (the photo shutter's disc), ignoring dimmed white text.
        func whiteBounds(in roi: CGRect) -> CGRect? {
            var xs: [Int] = []; var ys: [Int] = []
            for y in max(0, Int(roi.minY))..<min(height, Int(roi.maxY)) {
                for x in max(0, Int(roi.minX))..<min(width, Int(roi.maxX)) {
                    let i = (y * width + x) * 4
                    if min(rgba[i], rgba[i + 1], rgba[i + 2]) >= 250 { xs.append(x); ys.append(y) }
                }
            }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
            return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        }

        func brightColumnGroups(in roi: CGRect) -> [CGRect] {
            var groups: [CGRect] = []
            for x in max(0, Int(roi.minX))..<min(width, Int(roi.maxX)) {
                let lit = (max(0, Int(roi.minY))..<min(height, Int(roi.maxY))).contains { y in
                    let i = (y * width + x) * 4
                    return min(rgba[i], rgba[i + 1], rgba[i + 2]) > 190
                        || (rgba[i + 1] > 150 && rgba[i] < 120 && rgba[i + 2] < 120)
                }
                guard lit else { continue }
                if let last = groups.last, CGFloat(x) - last.maxX <= 5 {
                    groups[groups.count - 1].size.width = CGFloat(x + 1) - last.minX
                } else {
                    groups.append(CGRect(x: x, y: Int(roi.minY), width: 1, height: Int(roi.height)))
                }
            }
            return groups
        }
    }

    /// WIDTHFIT1025: every preview surface matches the slot width and lets the height follow the
    /// aspect, so a 16:9 or 4:3 frame never shrinks into side bars.
    func testWIDTHFIT1025PreviewRectMatchesSlotWidthForEveryAspect() {
        let slot = CGRect(x: 0, y: 0, width: 393, height: 400)
        for aspect in [CGFloat(0.5625), 0.75, 1, 16.0 / 9.0] {
            let rect = cameraPreviewWidthFitRect(aspectRatio: aspect, in: slot)
            XCTAssertEqual(rect.width, slot.width, accuracy: 0.01, "\(aspect) must match the width")
            XCTAssertEqual(rect.midX, slot.midX, accuracy: 0.01, "\(aspect) stays centred horizontally")
            XCTAssertEqual(rect.midY, slot.midY, accuracy: 0.01, "\(aspect) stays centred vertically")
            XCTAssertEqual(rect.height, slot.width / aspect, accuracy: 0.01)
        }
        // A tall frame overflows and is clipped; a short one leaves vertical margins.
        XCTAssertGreaterThan(cameraPreviewWidthFitRect(aspectRatio: 0.5625, in: slot).height, slot.height)
        XCTAssertLessThan(cameraPreviewWidthFitRect(aspectRatio: 16.0 / 9.0, in: slot).height, slot.height)
        // Unknown or degenerate facts fall back to the slot instead of an empty rect.
        XCTAssertEqual(cameraPreviewWidthFitRect(aspectRatio: nil, in: slot), slot)
        XCTAssertEqual(cameraPreviewWidthFitRect(aspectRatio: 0, in: slot), slot)
    }

    /// GRIDNIGHT1112: a Multi Photo tile's picture is fitted inside its target frame (the Metal draw takes the
    /// smaller scale), so with the phone held sideways a taller picture is pillarboxed. The grid, overlay, focus
    /// taps and reticle use this rectangle, so it must be the picture, not a frame overflowing the tile.
    func testGRIDNIGHT1112MultiPhotoContentIsThePictureAsDrawn() {
        let tile = CGRect(x: 0, y: 0, width: 300, height: 400)
        // Same shape as the target: the whole target.
        XCTAssertEqual(multiPhotoContentRect(sourceAspectRatio: 0.75, targetAspectRatio: 0.75, in: tile), tile)
        // Taller picture (sideways phone): full height, centred, narrower.
        let tall = multiPhotoContentRect(sourceAspectRatio: 0.5, targetAspectRatio: 0.75, in: tile)
        XCTAssertEqual(tall.height, 400, accuracy: 0.01)
        XCTAssertEqual(tall.width, 200, accuracy: 0.01)
        XCTAssertEqual(tall.midX, tile.midX, accuracy: 0.01)
        // Wider picture: full width, shorter, centred.
        let wide = multiPhotoContentRect(sourceAspectRatio: 1, targetAspectRatio: 0.75, in: tile)
        XCTAssertEqual(wide.width, 300, accuracy: 0.01)
        XCTAssertEqual(wide.height, 300, accuracy: 0.01)
        XCTAssertEqual(wide.midY, tile.midY, accuracy: 0.01)
        // Unknown picture shape: the target.
        XCTAssertEqual(multiPhotoContentRect(sourceAspectRatio: nil, targetAspectRatio: 0.75, in: tile), tile)
    }
}
