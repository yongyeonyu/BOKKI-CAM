import Foundation

extension EngineHeatLevel {
    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .critical
        }
    }
}

/// ENGV2GOV01: holds the latest heat, camera pressure, low power and memory facts, and tells
/// subscribers only when the resulting plan changes. The app feeds memory warnings (UIKit);
/// the engine feeds camera pressure; heat and low power are read from `ProcessInfo`.
///
/// CRITFL1005: the plan has no quality field. Subscribers may change buffer counts, the
/// analysis cadence and background work order, nothing else.
public final class ResourceGovernorMonitor: @unchecked Sendable {
    public typealias Subscriber = @Sendable (EngineResourcePlan, EngineResourceInputs) -> Void

    private let lock = NSLock()
    private var inputs: EngineResourceInputs
    private var plan: EngineResourcePlan
    private var subscribers: [UUID: Subscriber] = [:]
    private let diagnostics: any EngineDiagnostics

    public init(inputs: EngineResourceInputs, diagnostics: any EngineDiagnostics = SilentEngineDiagnostics()) {
        self.inputs = inputs
        plan = ResourceGovernor.plan(inputs)
        self.diagnostics = diagnostics
    }

    public convenience init(processInfo: ProcessInfo = .processInfo, diagnostics: any EngineDiagnostics = SilentEngineDiagnostics()) {
        self.init(
            inputs: EngineResourceInputs(
                heat: EngineHeatLevel(processInfo.thermalState),
                cameraPressure: .nominal,
                lowPowerMode: processInfo.isLowPowerModeEnabled,
                memoryWarning: false
            ),
            diagnostics: diagnostics
        )
    }

    public var current: (plan: EngineResourcePlan, inputs: EngineResourceInputs) {
        lock.withLock { (plan, inputs) }
    }

    /// Calls `subscriber` now with the current plan and again on every change.
    @discardableResult
    public func subscribe(_ subscriber: @escaping Subscriber) -> UUID {
        let id = UUID()
        let snapshot = lock.withLock { () -> (EngineResourcePlan, EngineResourceInputs) in
            subscribers[id] = subscriber
            return (plan, inputs)
        }
        subscriber(snapshot.0, snapshot.1)
        return id
    }

    public func unsubscribe(_ id: UUID) {
        lock.withLock { subscribers[id] = nil }
    }

    public func update(_ change: (inout EngineResourceInputs) -> Void) {
        let notify: (EngineResourcePlan, EngineResourceInputs, [Subscriber])? = lock.withLock {
            var next = inputs
            change(&next)
            guard next != inputs else { return nil }
            inputs = next
            let nextPlan = ResourceGovernor.plan(next)
            guard nextPlan != plan else { return nil }
            plan = nextPlan
            return (nextPlan, next, Array(subscribers.values))
        }
        guard let (plan, inputs, subscribers) = notify else { return }
        diagnostics.record("engine_resource_plan_changed", fields: [
            "heat": "\(inputs.heat)",
            "camera_pressure": "\(inputs.cameraPressure)",
            "low_power": "\(inputs.lowPowerMode)",
            "memory_warning": "\(inputs.memoryWarning)",
            "retained_preview_frames": "\(plan.retainedPreviewFrames)",
            "analysis_interval_seconds": "\(plan.analysisIntervalSeconds)",
            "pauses_background_processing": "\(plan.pausesBackgroundProcessing)",
            "stops_recording_safely": "\(plan.stopsRecordingSafely)"
        ])
        for subscriber in subscribers { subscriber(plan, inputs) }
    }

    /// Re-reads heat and low power from `ProcessInfo` (call from its notifications).
    public func refreshProcessState(_ processInfo: ProcessInfo = .processInfo) {
        update {
            $0.heat = EngineHeatLevel(processInfo.thermalState)
            $0.lowPowerMode = processInfo.isLowPowerModeEnabled
        }
    }
}
