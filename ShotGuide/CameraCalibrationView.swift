import CameraMediaProcessing
import CoreImage
import SwiftUI
import UIKit

/// CALIB1101 (user): calibrate this camera against the BOKKI Checker screen over Bluetooth /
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
    static let chartShots = 3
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
        guard camera.canCalibrate else {
            phase = .failed(CameraCalibrationRunError.notPhotoMode.localizedDescription)
            return
        }
        let link = CameraCalibrationLink(displayName: UIDevice.current.name)
        self.link = link
        let shots = CameraCalibrationShotFolder()
        var locked = false
        do {
            status(token == nil ? "Looking for BOKKI Checker…" : "Connecting to the BOKKI Checker from the QR code…")
            let checker = try await link.connect(device: CameraCalibrationStore.deviceModel, token: token)
            guard checker.charts.contains(CalibrationProtocol.defaultChartID) else {
                throw CameraCalibrationLink.LinkError.refused("chart \(CalibrationProtocol.defaultChartID) unavailable")
            }

            status("Metering on the white screen…")
            _ = try await link.show(.flat(p3: [1, 1, 1]))
            try await Task.sleep(for: .seconds(2))      // let exposure and white balance settle
            try await camera.setCalibrationLocks(true)
            locked = true
            let sensorFields = await camera.calibrationSensorFields()

            // White, black, 3 × chart, then each chart colour full screen.
            var index = 0
            var total = 2 + Self.chartShots + 24
            func shoot(_ target: CalibrationTarget, _ label: String)
                async throws -> (shown: (seq: Int, layout: CalibrationLayout?, patches: [CalibrationPatch]), bitmap: CameraCalibrationAnalysis.Bitmap) {
                index += 1
                let step = CalibrationStep(index: index, total: total, label: label)
                status("Step \(index) of \(total) · \(label)")
                let shown = try await link.show(target, step: step)
                try await Task.sleep(for: Self.settle)
                let photo = try await camera.captureCalibrationPhoto()
                shots.keep(photo.data, index: index, label: label)
                let bitmap = try await Self.bitmap(photo.image)
                try await link.captured(seq: shown.seq, ok: true, step: step)
                return (shown, bitmap)
            }

            let white = try await shoot(.flat(p3: [1, 1, 1]), "White")
            let black = try await shoot(.flat(p3: [0, 0, 0]), "Black")
            let corners = try CameraCalibrationAnalysis.screenCorners(white: white.bitmap, black: black.bitmap)

            var chartPatches: [CalibrationPatch] = []
            var sums: [SIMD3<Double>] = []
            for n in 1...Self.chartShots {
                let chart = try await shoot(.chart(id: CalibrationProtocol.defaultChartID), "Chart \(n) of \(Self.chartShots)")
                guard let layout = chart.shown.layout, !chart.shown.patches.isEmpty else {
                    throw CameraCalibrationAnalysis.Failure.notEnoughPatches
                }
                if chartPatches.isEmpty {
                    chartPatches = chart.shown.patches
                    sums = Array(repeating: .zero, count: chartPatches.count)
                    total = 2 + Self.chartShots + chartPatches.count
                }
                let measured = try CameraCalibrationAnalysis.measure(
                    chart: chart.bitmap, corners: corners, display: checker.display, layout: layout, patches: chartPatches)
                for i in sums.indices { sums[i] += measured[i] }
            }
            let average = sums.map { $0 / Double(Self.chartShots) }

            // CALIB1101 (user): each chart colour alone, full screen, as CAM asks for it — the whole
            // screen is one colour, free of neighbouring patches and glare at patch edges.
            var flats: [SIMD3<Double>] = []
            for patch in chartPatches {
                let flat = try await shoot(.flat(p3: patch.p3), patch.name)
                flats.append(CameraCalibrationAnalysis.measureFlat(flat.bitmap, corners: corners))
            }
            let flatPatches = chartPatches.map { patch -> CalibrationPatch in
                var flat = patch
                flat.name = "flat: " + patch.name
                return flat
            }

            status("Calculating…")
            link.end()
            self.link = nil
            try await camera.setCalibrationLocks(false)
            locked = false
            guard let cameraID = await camera.calibrationCameraID(),
                  let profile = CameraMediaProcessing.CameraCalibrationProfile.fit(
                    measured: average + flats, patches: chartPatches + flatPatches,
                    deviceModel: CameraCalibrationStore.deviceModel,
                    cameraID: cameraID, chartID: CalibrationProtocol.defaultChartID, checkerDevice: checker.device,
                    display: checker.display, sensorFields: sensorFields) else {
                throw CameraCalibrationAnalysis.Failure.notEnoughPatches
            }
            try CameraCalibrationStore.shared.save(profile)
            CameraDiagnostics.shared.record("calibration_saved", fields: [
                "camera": cameraID, "checker": checker.device, "handshake": String(link.handshake),
                "delta_e_before": String(format: "%.2f", profile.averageDeltaEBefore),
                "delta_e_after": String(format: "%.2f", profile.averageDeltaEAfter),
                "delta_e_after_max": String(format: "%.2f", profile.maxDeltaEAfter)
            ])
            phase = .finished(profile)
        } catch is CancellationError {
            phase = .idle
        } catch {
            link.end()
            self.link = nil
            CameraDiagnostics.shared.record("calibration_failed", fields: [
                "error": error.localizedDescription, "shots_folder": shots.url.path
            ])
            phase = .failed(error.localizedDescription)
        }
        if locked { try? await camera.setCalibrationLocks(false) }
    }

    /// The photo as a bitmap for measuring; a ≤ 2000 px copy is plenty for screen-sized areas.
    private nonisolated static func bitmap(_ photo: CIImage) async throws -> CameraCalibrationAnalysis.Bitmap {
        try await Task.detached(priority: .userInitiated) {
            let scale = min(1, 2000 / max(photo.extent.width, photo.extent.height))
            let small = photo.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let bitmap = CameraCalibrationAnalysis.Bitmap(image: small) else {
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

    func keep(_ data: Data, index: Int, label: String) {
        let safe = String(label.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        try? data.write(to: url.appendingPathComponent(String(format: "%02d-", index) + safe + ".heic"))
    }
}

/// The calibration card shown over the camera preview.
struct CameraCalibrationPanel: View {
    let camera: CameraCaptureController
    @ObservedObject var runner: CameraCalibrationRunner
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("BOKKI Checker Calibration", systemImage: "checkerboard.rectangle")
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
            Text("Open BOKKI Checker on the iPad nearby and point the camera at its QR code, or tap Start. Turn off True Tone and Night Shift, dim the room, then fill most of the frame with the iPad screen and hold still.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.8))
            if !camera.canCalibrate {
                Text(CameraCalibrationRunError.notPhotoMode.localizedDescription)
                    .font(.subheadline).foregroundStyle(.orange)
            }
            startButton("Start")
        case .running(let text):
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text(text).font(.subheadline)
            }
        case .finished(let profile):
            Text("Saved for this camera.").font(.subheadline.weight(.semibold))
            Text(String(format: "Average ΔE %.1f → %.1f  ·  worst %.1f",
                        profile.averageDeltaEBefore, profile.averageDeltaEAfter, profile.maxDeltaEAfter))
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
