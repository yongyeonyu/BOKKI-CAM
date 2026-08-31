import Foundation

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
    private var latestSampleDate: Date?

    func update(active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            authorizationTask = Task { [weak self] in
                await self?.startQuery()
            }
        } else {
            stopQuery()
        }
    }

    private func startQuery() async {
        guard HKHealthStore.isHealthDataAvailable(),
              let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            publish(nil, state: "unavailable")
            return
        }
        do {
            try await store.requestAuthorization(toShare: [], read: [heartRateType])
        } catch {
            publish(nil, state: "authorization_error")
            return
        }
        guard isActive, !Task.isCancelled else { return }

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
        ) { [weak self] _, samples, _, _, error in
            Task { @MainActor [weak self] in
                self?.consume(samples: samples, error: error)
            }
        }
        query.updateHandler = { [weak self] _, samples, _, _, error in
            Task { @MainActor [weak self] in
                self?.consume(samples: samples, error: error)
            }
        }
        self.query = query
        store.execute(query)
    }

    private func consume(samples: [HKSample]?, error: Error?) {
        guard isActive else { return }
        guard error == nil else {
            publish(nil, state: "query_error")
            return
        }
        let unit = HKUnit.count().unitDivided(by: .minute())
        let accepted = samples?
            .compactMap { $0 as? HKQuantitySample }
            .sorted { $0.endDate > $1.endDate }
            .compactMap { sample -> (Double, Date)? in
                let bpm = sample.quantity.doubleValue(for: unit)
                guard let acceptedBPM = RideHeartRateSamplePolicy.acceptedBPM(
                    bpm: bpm,
                    timestamp: sample.endDate,
                    productType: sample.sourceRevision.productType,
                    now: Date()
                ) else { return nil }
                return (acceptedBPM, sample.endDate)
            }
            .first
        guard let accepted else {
            publish(nil, state: "no_recent_watch_sample")
            return
        }
        latestSampleDate = accepted.1
        onHeartRateChange?(accepted.0)
        CameraDiagnostics.shared.record("ride_heart_rate_state", fields: [
            "state": "recent_watch_sample"
        ])
        scheduleExpiration(for: accepted.1)
    }

    private func scheduleExpiration(for sampleDate: Date) {
        expirationTask?.cancel()
        let delay = max(
            0,
            RideHeartRateSamplePolicy.maximumAge - Date().timeIntervalSince(sampleDate)
        )
        expirationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self,
                  !Task.isCancelled,
                  self.isActive,
                  self.latestSampleDate == sampleDate else { return }
            self.publish(nil, state: "sample_expired")
        }
    }

    private func stopQuery() {
        authorizationTask?.cancel()
        authorizationTask = nil
        expirationTask?.cancel()
        expirationTask = nil
        if let query { store.stop(query) }
        query = nil
        latestSampleDate = nil
        onHeartRateChange?(nil)
    }

    private func publish(_ bpm: Double?, state: String) {
        latestSampleDate = nil
        onHeartRateChange?(bpm)
        CameraDiagnostics.shared.record("ride_heart_rate_state", fields: ["state": state])
    }
}
#endif
