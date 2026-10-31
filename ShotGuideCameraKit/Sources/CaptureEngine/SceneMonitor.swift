import CameraModesKit

/// What the scene monitor reads and writes on one camera, beyond the exposure ceiling. The
/// caller holds the device's configuration lock while the monitor runs.
public protocol SceneMonitorDevice: NightExposureDevice {
    /// `AVCaptureDevice.exposureTargetBias` (the applied value, in EV).
    var exposureBias: Double { get }
    var minimumExposureBias: Double { get }
    var maximumExposureBias: Double { get }
    /// `setExposureTargetBias`.
    func setExposureBias(_ bias: Double)
    /// ISO, exposure duration, aperture and applied bias right now, or nil before the first
    /// auto-exposure result.
    func sceneMeasurement() -> NightSceneMeasurement?
}

public enum SceneMonitorEvent: Equatable, Sendable {
    case enteredNight(ev100: Double)
    case leftNight(ev100: Double)
}

/// ARCHHW1031 / ENGV2SCN01: the one night watch for every camera in the engine. The single
/// camera service and the MultiCam service each had their own loop (EV hysteresis, bias lift,
/// exposure ceiling) and they disagreed: the single-camera cancel dropped the saved ceiling
/// without writing it back. One `SceneMonitor` belongs to one device; every exit — leaving
/// night, turning the watch off, sharpness priority, cancel, device change — restores both
/// the ceiling and the user's bias.
public struct SceneMonitor: Sendable {
    public private(set) var state = NightScenePolicy.State()
    public private(set) var userBias: Double
    private var exposure = NightExposureController()
    private var liftedBias = false

    public init(userBias: Double = 0) {
        self.userBias = userBias
    }

    public var isNight: Bool { state.isNight }
    public var holdsDeviceChanges: Bool { liftedBias || exposure.holdsLengthenedCeiling }

    /// The user moved the exposure bias. Night adds its lift on top of it.
    public mutating func setUserBias(_ bias: Double, device: some SceneMonitorDevice) {
        userBias = bias
        applyBias(device: device)
    }

    /// One sample (every `NightScenePolicy.sampleInterval`). `enabled` is false when the
    /// mode or the user's setting turns automatic night off; that restores the device.
    @discardableResult
    public mutating func sample(
        device: some SceneMonitorDevice,
        enabled: Bool,
        sharpnessPriority: Bool
    ) -> SceneMonitorEvent? {
        guard enabled else {
            cancel(device: device)
            return nil
        }
        let ev100 = device.sceneMeasurement().flatMap(NightScenePolicy.sceneEV100)
        let wasNight = state.isNight
        state = NightScenePolicy.update(state, ev100: ev100)
        exposure.apply(eligible: state.isNight, sharpnessPriority: sharpnessPriority, device: device)
        applyBias(device: device)
        guard wasNight != state.isNight, let ev100 else { return nil }
        return state.isNight ? .enteredNight(ev100: ev100) : .leftNight(ev100: ev100)
    }

    /// Stops the watch: the ceiling and the bias go back to what they were before night.
    public mutating func cancel(device: some SceneMonitorDevice) {
        state = NightScenePolicy.State()
        exposure.restore(device: device)
        applyBias(device: device)
    }

    private mutating func applyBias(device: some SceneMonitorDevice) {
        let target = NightScenePolicy.exposureBias(
            userBias: userBias,
            isNight: state.isNight,
            minimum: device.minimumExposureBias,
            maximum: device.maximumExposureBias
        )
        liftedBias = state.isNight
        if abs(device.exposureBias - target) > 1e-6 {
            device.setExposureBias(target)
        }
    }
}
