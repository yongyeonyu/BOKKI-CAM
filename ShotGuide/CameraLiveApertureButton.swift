import CameraHardwareKit
import CameraUI
import SwiftUI

/// APRAUT1007: only this small surface observes live aperture changes.
struct CameraLiveApertureButton: View {
    @Environment(\.scenePhase) private var scenePhase
    @Binding var settings: ShotGuideCaptureSettings
    @Binding var isPresented: Bool
    let isRecording: Bool
    let capability: CaptureCapability
    let editingBinding: Binding<Double>
    let editingRange: ClosedRange<Double>
    let cinematicDefault: Float
    let rotationDegrees: Double
    let source: CameraApertureReadbackSource?
    let graph: ActiveCaptureGraph
    let alignLens: () -> Void
    let notifySettingsChanged: () -> Void
    var portraitEffectsAvailable = false
    var onTogglePortraitEffects: ((Bool) -> Void)?

    private struct PollKey: Hashable {
        let request: CameraApertureReadbackRequest
        let graph: ActiveCaptureGraph
        let active: Bool
    }
    @State private var reading: CameraDeviceApertureReading?
    @State private var readingKey: PollKey?
    private var key: PollKey {
        PollKey(request: CameraApertureReadbackRequest(settings: settings), graph: graph,
                active: scenePhase == .active)
    }
    private var liveReading: CameraDeviceApertureReading? { readingKey == key ? reading : nil }
    private var isCinematic: Bool { settings.mode == .cinematic }
    private var automatic: Bool {
        guard !isCinematic else { return false }
        // APRFIX1015: keep the top control in sync with Portrait's renderer.
        return settings.mode == .portrait && !capability.hardwareApertureStatus.isSupported
            ? !settings.portraitEffects.backgroundBlurEnabled : !settings.softwareApertureEnabled
    }
    private var applied: Double? {
        if let liveReading { return liveReading.fNumber }
        if source == nil, isCinematic, capability.cinematicStatus.appliedAperture > 0 {
            return Double(capability.cinematicStatus.appliedAperture)
        }
        return nil
    }
    private var iconValue: Double {
        if automatic || isCinematic || capability.hardwareApertureStatus.isSupported {
            return applied ?? (automatic ? editingRange.lowerBound : editingBinding.wrappedValue)
        }
        return editingBinding.wrappedValue
    }
    private var iconRange: ClosedRange<Double> {
        guard let liveReading, !isCinematic, automatic,
              liveReading.range.upperBound > liveReading.range.lowerBound else { return editingRange }
        return liveReading.range
    }
    private var readbackTitle: String {
        if automatic {
            let title = cameraUIString("camera.value.automatic")
            return applied.map { "\(title) \(ApertureControlScale.title($0))" } ?? title
        }
        let requested = editingBinding.wrappedValue
        let title = ApertureControlScale.title(requested)
        if isCinematic || capability.hardwareApertureStatus.isSupported,
           let applied, abs(applied - requested) >= 0.005 {
            return "\(title) → \(ApertureControlScale.title(applied))"
        }
        return title
    }

    var body: some View {
        Button { isPresented.toggle() } label: {
            CameraApertureIris(value: iconValue, range: iconRange)
                .frame(width: 20, height: 20)
                .foregroundStyle(automatic || isCinematic ? .white : .yellow)
                .opacity(automatic && applied == nil ? 0.4 : 1)
                .overlay(alignment: .bottomTrailing) {
                    // APRICO1008: automatic aperture needs only the live iris icon.
                    if !isCinematic && !automatic {
                        Text(capability.hardwareApertureStatus.isSupported ? "HW" : "SW")
                            .font(.system(size: 7, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 2)
                            .background(.yellow,
                                in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                            .offset(x: 6, y: 5)
                    }
                }
                .rotationEffect(.degrees(rotationDegrees))
                .frame(width: 32, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -6)
        .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            CameraBoundedScrollContent(maxHeight: max(260, CameraSettingsUIStyle.boundedPopoverMinimumHeight)) {
                CameraApertureSettingsPanel(settings: $settings, isCinematic: isCinematic,
                    isRecording: isRecording, capability: capability,
                    cinematicDefaultAperture: cinematicDefault,
                    cinematicApertureBinding: editingBinding, cinematicApertureRange: editingRange,
                    cinematicAppliedAperture: Float(applied ?? editingBinding.wrappedValue),
                    softwareApertureBinding: editingBinding, softwareApertureRange: editingRange,
                    alignLensForHardwareAperture: alignLens, notifySettingsChanged: notifySettingsChanged,
                    automaticAperture: automatic ? applied : nil,
                    liveAppliedAperture: capability.hardwareApertureStatus.isSupported ? applied : nil,
                    portraitEffectsAvailable: portraitEffectsAvailable,
                    onTogglePortraitEffects: onTogglePortraitEffects)
            }
            .cameraTopPopoverSurface()
        }
        .accessibilityLabel(cameraUIString("camera.control.aperture"))
        .accessibilityValue(readbackTitle)
        .accessibilityIdentifier("shotguide.camera.aperture")
        .disabled(isRecording)
        .task(id: key) { await poll(key) }
    }

    private func poll(_ expected: PollKey) async {
        reading = nil
        readingKey = expected
        guard expected.active, let source, expected.graph != .none else { return }
        while !Task.isCancelled {
            let next = await source.read(graph: expected.graph, request: expected.request)
            guard !Task.isCancelled, key == expected else { return }
            if reading?.deviceID != next?.deviceID || reading?.range != next?.range
                || reading.map({ ($0.fNumber * 100).rounded() }) != next.map({ ($0.fNumber * 100).rounded() }) {
                reading = next
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
    }
}
