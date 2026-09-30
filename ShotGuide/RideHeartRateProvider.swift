import Foundation
import CameraContracts

@MainActor
protocol RideHeartRateProviding: AnyObject {
    var onHeartRateChange: ((Double?) -> Void)? { get set }
    func update(active: Bool)
}

@MainActor
enum RideHeartRateProviderFactory {
    static func make() -> any RideHeartRateProviding {
        #if SHOTGUIDE_HEALTHKIT
        HealthKitRideHeartRateProvider()
        #else
        UnavailableRideHeartRateProvider()
        #endif
    }
}

@MainActor
private final class UnavailableRideHeartRateProvider: RideHeartRateProviding {
    var onHeartRateChange: ((Double?) -> Void)?
    private var isActive = false

    func update(active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if !active { onHeartRateChange?(nil) }
    }
}

#if SHOTGUIDE_HEALTHKIT
@preconcurrency import HealthKit

@MainActor
private final class HealthKitRideHeartRateProvider: RideHeartRateProviding {
    var onHeartRateChange: ((Double?) -> Void)?

    private let store = HKHealthStore()
    private var query: HKAnchoredObjectQuery?
    private var authorizationTask: Task<Void, Never>?
    private var expirationTask: Task<Void, Never>?
    private var isActive = false
    private var generation: UInt64 = 0
    private var samples = RideHeartRateSamples()
    private var selectedSample: RideHeartRateSamples.Sample?
    private var lastDiagnosticState: String?

    func update(active: Bool) {
        guard active != isActive else { return }
        isActive = active
        // HKGEN3001A: invalidate authorization, callbacks and expiry on every lifecycle change.
        generation &+= 1
        let expectedGeneration = generation
        if active {
            authorizationTask = Task { [weak self] in
                await self?.startQuery(generation: expectedGeneration)
            }
        } else {
            stopQuery()
        }
    }

    private func startQuery(generation expectedGeneration: UInt64) async {
        guard isCurrent(expectedGeneration), !Task.isCancelled else { return }
        guard HKHealthStore.isHealthDataAvailable(),
              let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            publish(nil, state: "unavailable", generation: expectedGeneration)
            return
        }
        do {
            try await store.requestAuthorization(toShare: [], read: [heartRateType])
        } catch {
            guard !Task.isCancelled else { return }
            publish(nil, state: "authorization_error", generation: expectedGeneration)
            return
        }
        guard isCurrent(expectedGeneration), !Task.isCancelled else { return }

        let predicate = HKQuery.predicateForSamples(
            withStart: Date().addingTimeInterval(-RideHeartRateSamplePolicy.maximumAge),
            end: nil,
            options: .strictStartDate
        )
        let query = HKAnchoredObjectQuery(
            type: heartRateType,
            predicate: predicate,
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { [weak self] query, samples, deleted, _, error in
            Task { @MainActor [weak self] in
                self?.consume(query: query, samples: samples, deleted: deleted,
                              error: error, generation: expectedGeneration)
            }
        }
        query.updateHandler = { [weak self] query, samples, deleted, _, error in
            Task { @MainActor [weak self] in
                self?.consume(query: query, samples: samples, deleted: deleted,
                              error: error, generation: expectedGeneration)
            }
        }
        self.query = query
        store.execute(query)
    }

    private func isCurrent(_ expectedGeneration: UInt64) -> Bool {
        isActive && generation == expectedGeneration
    }

    private func consume(query: HKAnchoredObjectQuery, samples added: [HKSample]?,
                         deleted: [HKDeletedObject]?, error: Error?, generation expectedGeneration: UInt64) {
        guard isCurrent(expectedGeneration), self.query === query else { return }
        guard error == nil else {
            samples = RideHeartRateSamples()
            publish(nil, state: "query_error", generation: expectedGeneration)
            return
        }
        let unit = HKUnit.count().unitDivided(by: .minute())
        let additions = (added ?? [])
            .compactMap { $0 as? HKQuantitySample }
            .map { sample in
                RideHeartRateSamples.Sample(
                    id: sample.uuid,
                    bpm: sample.quantity.doubleValue(for: unit),
                    timestamp: sample.endDate,
                    productType: sample.sourceRevision.productType
                )
            }
        let accepted = samples.merge(added: additions, deleted: Set((deleted ?? []).map(\.uuid)), now: Date())
        publish(accepted, state: accepted == nil ? "no_recent_watch_sample" : "recent_watch_sample",
                generation: expectedGeneration)
    }

    private func scheduleExpiration(for sample: RideHeartRateSamples.Sample, generation expectedGeneration: UInt64) {
        expirationTask?.cancel()
        let delay = max(
            0,
            RideHeartRateSamplePolicy.maximumAge - Date().timeIntervalSince(sample.timestamp)
        )
        expirationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self,
                  !Task.isCancelled,
                  self.isCurrent(expectedGeneration),
                  self.selectedSample == sample else { return }
            let next = self.samples.merge(added: [], deleted: [], now: Date())
            // If the wall clock moved, reschedule the still-valid sample as well.
            self.publish(next, state: next == nil ? "sample_expired" : "recent_watch_sample",
                         generation: expectedGeneration, reschedule: true)
        }
    }

    private func stopQuery() {
        authorizationTask?.cancel()
        authorizationTask = nil
        expirationTask?.cancel()
        expirationTask = nil
        if let query { store.stop(query) }
        query = nil
        samples = RideHeartRateSamples()
        selectedSample = nil
        lastDiagnosticState = nil
        onHeartRateChange?(nil)
    }

    private func publish(_ sample: RideHeartRateSamples.Sample?, state: String,
                         generation expectedGeneration: UInt64, reschedule: Bool = false) {
        guard isCurrent(expectedGeneration) else { return }
        let previous = selectedSample
        selectedSample = sample
        if previous?.bpm != sample?.bpm { onHeartRateChange?(sample?.bpm) }
        if previous != sample || reschedule {
            expirationTask?.cancel()
            expirationTask = nil
            if let sample { scheduleExpiration(for: sample, generation: expectedGeneration) }
        }
        if lastDiagnosticState != state {
            lastDiagnosticState = state
            CameraDiagnostics.shared.record("ride_heart_rate_state", fields: ["state": state])
        }
    }
}
#endif
