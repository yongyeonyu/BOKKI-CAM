import CameraModesKit

/// The device facts night exposure reads and the one value it writes
/// (`AVCaptureDevice.activeMaxExposureDuration`). The caller holds the configuration lock.
public protocol NightExposureDevice: AnyObject {
    /// Changes whenever the active format changes; a format change resets the ceiling.
    var formatIdentity: ObjectIdentifier { get }
    var maxExposureSeconds: Double { get set }
    var frameDurationSeconds: Double { get }
    var formatMinimumExposureSeconds: Double { get }
    var formatMaximumExposureSeconds: Double { get }
}

/// ARCHHW1031: one implementation of the night exposure ceiling for every camera in the
/// engine. The single-camera service and the MultiCam service had two copies that disagreed:
/// the single-camera cancel and its sharpness-priority branch forgot the saved ceiling
/// without writing it back, so the device kept the lengthened ceiling after night ended.
/// Here every path that drops the saved ceiling restores it first.
public struct NightExposureController: Sendable {
    private var baseline: (format: ObjectIdentifier, seconds: Double)?

    public init() {}

    public var holdsLengthenedCeiling: Bool { baseline != nil }

    /// Lengthens the ceiling to the frame interval while `eligible`, otherwise restores it.
    /// `sharpnessPriority` (Horizon Lock video) keeps the short ceiling.
    public mutating func apply(eligible: Bool, sharpnessPriority: Bool, device: some NightExposureDevice) {
        if let saved = baseline, saved.format != device.formatIdentity {
            // A format change already reset the ceiling to that format's default.
            baseline = nil
        }
        guard eligible, !sharpnessPriority else {
            restore(device: device)
            return
        }
        let baselineSeconds = baseline?.seconds ?? device.maxExposureSeconds
        guard let ceiling = NightScenePolicy.maximumExposureDuration(
            isNight: true,
            frameDurationSeconds: device.frameDurationSeconds,
            baselineSeconds: baselineSeconds,
            formatMinimumSeconds: device.formatMinimumExposureSeconds,
            formatMaximumSeconds: device.formatMaximumExposureSeconds
        ) else { return }
        if baseline == nil {
            baseline = (device.formatIdentity, device.maxExposureSeconds)
        }
        device.maxExposureSeconds = ceiling
    }

    /// Writes the saved ceiling back, when there is one for the current format.
    public mutating func restore(device: some NightExposureDevice) {
        guard let saved = baseline else { return }
        baseline = nil
        guard saved.format == device.formatIdentity else { return }
        device.maxExposureSeconds = saved.seconds
    }
}
