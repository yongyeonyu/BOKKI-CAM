import CameraMediaProcessing
import CoreImage
import SwiftUI
import UIKit

/// CALIB1101 (user): calibrate this camera against the BOKKI Chart screen over Bluetooth /
/// peer-to-peer Wi-Fi. Follows docs/calibration/CALIB1101-checker-link.md. Every shot is one
/// handshake round: CAM `show` → Checker `shown` → CAM waits for the picture to settle, shoots,
/// keeps the photo → CAM `captured` → Checker `ack` → next. The profile is then applied before
/// every look.
@MainActor
final class CameraCalibrationRunner: ObservableObject {
    enum Phase: Equatable {
        case idle, running(String), finished(CameraMediaProcessing.CameraCalibrationProfile), failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    private var task: Task<Void, Never>?
    private var link: CameraCalibrationLink?
    /// Time for the screen change to reach the sensor before each shot.
    static let settle: Duration = .seconds(1)

    var isRunning: Bool { if case .running = phase { true } else { false } }

    /// `token` comes from the Checker's QR code: connect to that Checker only.
    func start(camera: CameraCaptureController, token: String? = nil) {
        guard !isRunning else { return }
        task = Task { await run(camera: camera, token: token) }
    }

    func cancel(camera: CameraCaptureController) {
        task?.cancel()
        task = nil
        link?.end()
        link = nil
        Task { try? await camera.setCalibrationLocks(false) }
        phase = .idle
    }

    private func status(_ text: String) {
        phase = .running(text)
        CameraDiagnostics.shared.record("calibration_step", fields: ["step": text])
    }

    private func run(camera: CameraCaptureController, token: String?) async {
        guard let look = camera.calibrationLook, camera.canCalibrate else {
            phase = .failed((camera.calibrationBlocker ?? .notPhotoMode).localizedDescription)
            return
        }
        let focus = CalibrationFocus(rawValue: UserDefaults.standard.string(forKey: Self.focusKey) ?? "") ?? .balanced
        let link = CameraCalibrationLink(displayName: UIDevice.current.name)
        self.link = link
        let shots = CameraCalibrationShotFolder()
        let log = shots.linkLog
        link.onEvent = { text in
            log.append(text)
            if text.contains("not connected") || text.contains("rejoin") || text.contains("timed out") {
                CameraDiagnostics.shared.record("calibration_link", fields: ["event": text])
            }
        }
        log.append("look \(look.id) focus \(focus.rawValue)")
        var locked = false
        log.append("raw prepare " + (await camera.prepareCalibrationRAW(true)))
        defer { Task { _ = await camera.prepareCalibrationRAW(false) } }
        do {
            guard await camera.calibrationRAWAvailable() else { throw CameraCalibrationRunError.noRAW }
            status(token == nil ? "Looking for BOKKI Chart…" : "Connecting to the BOKKI Chart from the QR code…")
            let checker = try await link.connect(device: CameraCalibrationStore.deviceModel, token: token)
            guard checker.charts.contains(CalibrationProtocol.defaultChartID) else {
                throw CameraCalibrationLink.LinkError.refused("chart \(CalibrationProtocol.defaultChartID) unavailable")
            }
            // The chart's own colour list (names and P3); the chart itself is not measured in v2.
            let chart = try await link.show(.chart(id: CalibrationProtocol.defaultChartID),
                                            step: CalibrationStep(index: 0, total: 0, label: "Colour list", phase: .setup))
            try await link.captured(seq: chart.seq, ok: true)
            let patches = chart.patches.filter(\.isReliable)   // CALIB1102: clipped colours are not measured
            guard patches.count >= 6 else { throw CameraCalibrationAnalysis.Failure.notEnoughPatches }
            let skinTones = focus == .skin ? CalibrationSkinTones.tones : []
            let verifyNames = ["dark skin", "light skin", "neutral 5 (.70 D)", "red", "green", "blue"]
            let verifyPatches = patches.filter { verifyNames.contains($0.name) }

            status("Metering on the white screen…")
            _ = try await link.show(.flat(p3: [1, 1, 1]), step: CalibrationStep(index: 0, total: 0, label: "Metering", phase: .setup))
            try await Task.sleep(for: .seconds(2))      // let exposure and white balance settle
            try await camera.setCalibrationLocks(true)
            locked = true
            let sensorFields = await camera.calibrationSensorFields()

            let total = 4 + patches.count + skinTones.count + verifyPatches.count
            var index = 0
            var lockedExposure: (iso: Double, duration: Double)?
            var field: CameraCalibrationAnalysis.FlatField?
            // One round per colour; a shot taken while the phone moved is repeated (twice at most).
            func shoot(_ p3: [Double], _ label: String, _ phase: CalibrationStep.Phase) async throws
                -> CameraCalibrationAnalysis.LinearBitmap {
                index += 1
                for attempt in 0..<3 {
                    let step = CalibrationStep(index: index, total: total, label: label, phase: phase,
                                               retake: attempt > 0 ? true : nil)
                    status("Step \(index) of \(total) · \(label)" + (attempt > 0 ? " · retake" : ""))
                    log.append("step \(index)/\(total) \(label)" + (attempt > 0 ? " retake \(attempt)" : ""))
                    let shown = try await link.show(.flat(p3: p3), step: step)
                    try await Task.sleep(for: Self.settle)
                    let raw = try await camera.captureCalibrationRAW()
                    shots.keep(raw.data, index: index, label: label, fileExtension: "dng")
                    let bitmap = try await Self.linearBitmap(raw.data)
                    if let lockedExposure {
                        guard abs(raw.iso - lockedExposure.iso) <= max(1, lockedExposure.iso * 0.02),
                              abs(raw.duration - lockedExposure.duration) <= lockedExposure.duration * 0.02 else {
                            log.append("exposure moved: iso \(raw.iso) \(raw.duration)s")
                            try await link.captured(seq: shown.seq, ok: false, step: step)
                            throw CameraCalibrationRunError.exposureNotLocked
                        }
                    } else {
                        lockedExposure = (raw.iso, raw.duration)
                        log.append("locked iso \(raw.iso) \(raw.duration)s")
                    }
                    if let field {
                        let uneven = CameraCalibrationAnalysis.flatStats(bitmap, field: field).unevenness
                        log.append("uneven \(String(format: "%.3f", uneven))")
                        if uneven > 0.06 {
                            try await link.captured(seq: shown.seq, ok: false, step: step)
                            continue
                        }
                    }
                    try await link.captured(seq: shown.seq, ok: true, step: step)
                    return bitmap
                }
                throw CameraCalibrationRunError.holdStill
            }

            let white = try await shoot([1, 1, 1], "White", .setup)
            let black = try await shoot([0, 0, 0], "Black", .setup)
            let screen = try CameraCalibrationAnalysis.screenCorners(white: white, black: black)
            let flatField = CameraCalibrationAnalysis.flatField(white: white, black: black, corners: screen)
            field = flatField
            let whiteLinear = CameraCalibrationAnalysis.flatStats(white, corners: screen).mean
            let blackLinear = CameraCalibrationAnalysis.flatStats(black, corners: screen).mean
            guard CameraCalibrationAnalysis.luminanceOf(whiteLinear - blackLinear) > 1e-4 else {
                throw CameraCalibrationRunError.exposureNotLocked
            }
            /// Linear P3 with the white screen at luminance 1 and the black screen at 0, per position.
            func normalised(_ bitmap: CameraCalibrationAnalysis.LinearBitmap) -> SIMD3<Double> {
                CameraCalibrationAnalysis.flatStats(bitmap, field: flatField).mean
            }

            // The RAW must follow the screen: greys land near their linear share of white.
            for (level, label) in [(0.5, "Grey 50 %"), (0.2, "Grey 20 %")] {
                let grey = try await shoot([level, level, level], label, .exposure)
                let expected = CameraCalibrationAnalysis.linear(SIMD3(level, level, level)).x
                let measured = CameraCalibrationAnalysis.luminanceOf(normalised(grey))
                log.append("\(label) measured \(String(format: "%.3f", measured)) expected \(String(format: "%.3f", expected))")
                guard abs(measured - expected) <= expected * 0.35 else { throw CameraCalibrationRunError.exposureNotLocked }
            }

            var samples: [CameraMediaProcessing.CameraCalibrationProfile.Sample] = []
            for patch in patches {
                let flat = try await shoot(patch.p3, patch.name, .measure)
                let skin = CalibrationSkinTones.chartSkinNames.contains(patch.name)
                let neutral = abs(patch.p3[0] - patch.p3[1]) < 0.02 && abs(patch.p3[1] - patch.p3[2]) < 0.02
                samples.append(.init(name: patch.name, p3: patch.p3, measured: normalised(flat),
                                     weight: focus.weight(skin: skin, neutral: neutral), skin: skin))
            }
            for tone in skinTones {
                let flat = try await shoot(tone.p3, tone.name, .skin)
                samples.append(.init(name: tone.name, p3: tone.p3, measured: normalised(flat),
                                     weight: focus.weight(skin: true, neutral: false), skin: true))
            }
            var verify: [CameraMediaProcessing.CameraCalibrationProfile.Sample] = []
            for patch in verifyPatches {
                let flat = try await shoot(patch.p3, "Verify · " + patch.name, .verify)
                verify.append(.init(name: patch.name, p3: patch.p3, measured: normalised(flat), weight: 1,
                                    skin: CalibrationSkinTones.chartSkinNames.contains(patch.name)))
            }

            status("Calculating…")
            try await camera.setCalibrationLocks(false)
            locked = false
            guard let cameraID = await camera.calibrationCameraID(),
                  let profile = CameraMediaProcessing.CameraCalibrationProfile.fit(
                    samples: samples, verify: verify, focus: focus, lutID: look.id,
                    deviceModel: CameraCalibrationStore.deviceModel, cameraID: cameraID,
                    checkerDevice: checker.device, display: checker.display, sensorFields: sensorFields) else {
                throw CameraCalibrationAnalysis.Failure.notEnoughPatches
            }
            try CameraCalibrationStore.shared.save(profile)
            let skinNames = Set(samples.filter(\.skin).map(\.name))
            if link.features.contains(CalibrationProtocol.resultsFeature) {
                try? await link.showResult(profile.result(look: look.name, skinNames: skinNames))
            }
            link.end()
            self.link = nil
            let summary = profile.result(look: look.name, skinNames: skinNames)
            log.append(String(format: "saved: before %.2f after %.2f skin %.2f verify %.2f",
                              summary.averageBefore, summary.averageAfter, summary.skinAverageAfter, summary.verifyAverageAfter))
            CameraDiagnostics.shared.record("calibration_saved", fields: [
                "camera": cameraID, "lut": look.id, "focus": focus.rawValue, "checker": checker.device,
                "delta_e_before": String(format: "%.2f", summary.averageBefore),
                "delta_e_after": String(format: "%.2f", summary.averageAfter),
                "delta_e_skin_after": String(format: "%.2f", summary.skinAverageAfter),
                "delta_e_verify_after": String(format: "%.2f", summary.verifyAverageAfter)
            ])
            phase = .finished(profile)
        } catch is CancellationError {
            phase = .idle
        } catch {
            log.append("failed: \(error.localizedDescription)")
            link.end()
            self.link = nil
            CameraDiagnostics.shared.record("calibration_failed", fields: [
                "error": error.localizedDescription, "shots_folder": shots.url.path
            ])
            phase = .failed(error.localizedDescription)
        }
        if locked { try? await camera.setCalibrationLocks(false) }
    }

    /// The `UserDefaults` key of the card's Balanced / Skin choice.
    static let focusKey = "camera.calibration.focus"

    /// A RAW developed without tone mapping, as linear floats (≤ 1200 px is plenty for screen areas).
    nonisolated static func linearBitmap(_ data: Data) async throws -> CameraCalibrationAnalysis.LinearBitmap {
        try await Task.detached(priority: .userInitiated) {
            guard let image = CameraCalibrationAnalysis.developRAW(data),
                  let bitmap = CameraCalibrationAnalysis.LinearBitmap(image: image) else {
                throw CameraCalibrationRunError.noPhoto
            }
            return bitmap
        }.value
    }
}

/// CALIB1101: the latest run's photos, kept in the app (Documents/CALIB1101/latest) for checking a
/// failed or odd calibration; never saved to Photos. Each run replaces the previous one.
struct CameraCalibrationShotFolder {
    let url: URL

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        url = documents.appendingPathComponent("CALIB1101/latest", isDirectory: true)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func keep(_ data: Data, index: Int, label: String, fileExtension: String = "heic") {
        let safe = String(label.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        try? data.write(to: url.appendingPathComponent(String(format: "%02d-", index) + safe + "." + fileExtension))
    }

    /// CALIBDROP1101: `link.log` beside the photos — small enough to copy off the device.
    var linkLog: CameraCalibrationLinkLog { CameraCalibrationLinkLog(url: url.appendingPathComponent("link.log")) }
}

/// Appends timestamped link events; called from MultipeerConnectivity's queues.
final class CameraCalibrationLinkLog: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private let start = Date()

    init(url: URL) {
        self.url = url
        FileManager.default.createFile(atPath: url.path, contents: nil)
    }

    func append(_ text: String) {
        let line = String(format: "%7.2f  ", Date().timeIntervalSince(start)) + text + "\n"
        lock.withLock {
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}

/// The calibration card shown over the camera preview.
struct CameraCalibrationPanel: View {
    let camera: CameraCaptureController
    @ObservedObject var runner: CameraCalibrationRunner
    let onClose: () -> Void
    /// CALIBV2-1101 (user): Balanced, or skin tones first.
    @AppStorage(CameraCalibrationRunner.focusKey) private var focus = CalibrationFocus.balanced.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("BOKKI Chart Calibration", systemImage: "checkerboard.rectangle")
                    .font(.headline)
                Spacer()
                Button {
                    runner.cancel(camera: camera)
                    onClose()
                } label: {
                    Image(systemName: "xmark").frame(width: 32, height: 32)
                }
                .accessibilityIdentifier("shotguide.calibration.close")
            }
            content
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var content: some View {
        switch runner.phase {
        case .idle:
            Text("Open BOKKI Chart on the iPad nearby and point the camera at its QR code, or tap Start. Turn off True Tone and Night Shift, dim the room, then fill most of the frame with the iPad screen and hold still.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.8))
            if let look = camera.calibrationLook {
                Text("Look: \(look.name)").font(.subheadline.weight(.semibold))
            }
            Picker("Focus", selection: $focus) {
                Text("Balanced").tag(CalibrationFocus.balanced.rawValue)
                Text("Skin").tag(CalibrationFocus.skin.rawValue)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("shotguide.calibration.focus")
            if let blocker = camera.calibrationBlocker {
                Text(blocker.localizedDescription)
                    .font(.subheadline).foregroundStyle(.orange)
            }
            startButton("Start")
        case .running(let text):
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text(text).font(.subheadline)
            }
        case .finished(let profile):
            Text("Saved for \(camera.availableLUTs.first { $0.id == profile.lutID }?.name ?? "this look") on this camera.")
                .font(.subheadline.weight(.semibold))
            Text(String(format: "Average ΔE %.1f → %.1f  ·  worst %.1f",
                        profile.averageDeltaEBefore, profile.averageDeltaEAfter, profile.maxDeltaEAfter))
                .font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
            let summary = profile.result(look: "", skinNames: Set(profile.patches.map(\.name).filter {
                CalibrationSkinTones.chartSkinNames.contains($0) || $0.hasPrefix("Skin tone") }))
            Text(String(format: "Skin ΔE %.1f  ·  verify ΔE %.1f", summary.skinAverageAfter, summary.verifyAverageAfter))
                .font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
            Button("Done", action: onClose)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
        case .failed(let message):
            Text(message).font(.subheadline).foregroundStyle(.orange)
            startButton("Try Again")
        }
    }

    private func startButton(_ title: String) -> some View {
        Button(title) { runner.start(camera: camera) }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
            .disabled(!camera.canCalibrate)
            .accessibilityIdentifier("shotguide.calibration.start")
    }
}
