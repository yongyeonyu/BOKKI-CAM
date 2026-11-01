import CameraMediaProcessing
import CoreImage
import SwiftUI
import UIKit

/// CALIB1101 (user): calibrate this camera against the BOKKI Checker screen over Bluetooth /
/// peer-to-peer Wi-Fi. Follows docs/calibration/CALIB1101-checker-link.md: white flat → lock
/// exposure and white balance → chart × 3 shots → fit → save. The profile is then applied before
/// every look.
@MainActor
final class CameraCalibrationRunner: ObservableObject {
    enum Phase: Equatable {
        case idle, running(String), finished(CameraMediaProcessing.CameraCalibrationProfile), failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    private var task: Task<Void, Never>?
    private var link: CameraCalibrationLink?
    static let shots = 3

    var isRunning: Bool { if case .running = phase { true } else { false } }

    func start(camera: CameraCaptureController) {
        guard !isRunning else { return }
        task = Task { await run(camera: camera) }
    }

    func cancel(camera: CameraCaptureController) {
        task?.cancel()
        task = nil
        link?.end()
        link = nil
        Task { try? await camera.setCalibrationLocks(false) }
        phase = .idle
    }

    private func step(_ text: String) {
        phase = .running(text)
        CameraDiagnostics.shared.record("calibration_step", fields: ["step": text])
    }

    private func run(camera: CameraCaptureController) async {
        guard camera.canCalibrate else {
            phase = .failed(CameraCalibrationRunError.notPhotoMode.localizedDescription)
            return
        }
        let link = CameraCalibrationLink(displayName: UIDevice.current.name)
        self.link = link
        var locked = false
        do {
            step("Looking for BOKKI Checker…")
            let checker = try await link.connect(device: CameraCalibrationStore.deviceModel)
            guard checker.charts.contains(CalibrationProtocol.defaultChartID) else {
                throw CameraCalibrationLink.LinkError.refused("chart \(CalibrationProtocol.defaultChartID) unavailable")
            }

            step("Metering on the white screen…")
            _ = try await link.show(.flat(p3: [1, 1, 1]))
            try await Task.sleep(for: .seconds(1.5))      // let exposure and white balance settle
            try await camera.setCalibrationLocks(true)
            locked = true

            step("Showing the chart…")
            let chart = try await link.show(.chart(id: CalibrationProtocol.defaultChartID))
            guard let layout = chart.layout, !chart.patches.isEmpty else {
                throw CameraCalibrationAnalysis.Failure.notEnoughPatches
            }
            try await Task.sleep(for: .seconds(0.6))
            let sensorFields = await camera.calibrationSensorFields()
            var sums = [SIMD3<Double>](repeating: .zero, count: chart.patches.count)
            for shot in 1...Self.shots {
                step("Shooting \(shot) of \(Self.shots)…")
                let photo = try await camera.captureCalibrationPhoto()
                let measured = try await Self.measure(photo, display: checker.display, layout: layout,
                                                      patches: chart.patches)
                for i in sums.indices { sums[i] += measured[i] }
            }
            let average = sums.map { $0 / Double(Self.shots) }

            // CALIB1101 (user): then each chart colour alone, full screen, as CAM asks for it — the
            // whole sensor sees one colour, free of neighbouring patches, glare edges and geometry.
            var flats: [SIMD3<Double>] = []
            for (i, patch) in chart.patches.enumerated() {
                step("Colour \(i + 1) of \(chart.patches.count)…")
                _ = try await link.show(.flat(p3: patch.p3))
                try await Task.sleep(for: .seconds(0.35))
                let photo = try await camera.captureCalibrationPhoto()
                flats.append(try await Self.measureFlat(photo))
            }
            let flatPatches = chart.patches.map { patch -> CalibrationPatch in
                var flat = patch
                flat.name = "flat: " + patch.name
                return flat
            }

            step("Calculating…")
            link.end()
            self.link = nil
            try await camera.setCalibrationLocks(false)
            locked = false
            guard let cameraID = await camera.calibrationCameraID(),
                  let profile = CameraMediaProcessing.CameraCalibrationProfile.fit(
                    measured: average + flats, patches: chart.patches + flatPatches,
                    deviceModel: CameraCalibrationStore.deviceModel,
                    cameraID: cameraID, chartID: CalibrationProtocol.defaultChartID, checkerDevice: checker.device,
                    display: checker.display, sensorFields: sensorFields) else {
                throw CameraCalibrationAnalysis.Failure.notEnoughPatches
            }
            try CameraCalibrationStore.shared.save(profile)
            CameraDiagnostics.shared.record("calibration_saved", fields: [
                "camera": cameraID, "checker": checker.device,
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
            CameraDiagnostics.shared.record("calibration_failed", fields: ["error": error.localizedDescription])
            phase = .failed(error.localizedDescription)
        }
        if locked { try? await camera.setCalibrationLocks(false) }
    }

    private nonisolated static func measure(_ photo: CIImage, display: CalibrationDisplayInfo,
                                            layout: CalibrationLayout, patches: [CalibrationPatch]) async throws -> [SIMD3<Double>] {
        try await Task.detached(priority: .userInitiated) {
            // Measuring needs only the patch areas; a ≤ 2000 px copy keeps the bitmap small.
            let scale = min(1, 2000 / max(photo.extent.width, photo.extent.height))
            let small = photo.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return try CameraCalibrationAnalysis.measure(photo: small, display: display, layout: layout, patches: patches)
        }.value
    }

    private nonisolated static func measureFlat(_ photo: CIImage) async throws -> SIMD3<Double> {
        try await Task.detached(priority: .userInitiated) {
            try CameraCalibrationAnalysis.measureFlat(photo: photo)
        }.value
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
            Text("Open BOKKI Checker on the iPad nearby. Turn off True Tone and Night Shift, dim the room, then fill the frame with the whole iPad screen and hold still.")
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
