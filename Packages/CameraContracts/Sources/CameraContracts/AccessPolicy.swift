import Foundation

/// PAY1120 (user): 7 days of free use, then every feature stops until the one-time unlock is bought.
/// The trial is only a start date kept on the device; it never turns into a charge.
public enum AccessState: Equatable, Sendable {
    /// Before the first answer: no running trial was found and the App Store has not been asked yet.
    case unknown
    case notStarted
    case trial(endsAt: Date)
    case expired
    case unlocked

    /// Everything in the app works only in these two states.
    public var allowsUse: Bool {
        switch self {
        case .trial, .unlocked: true
        case .unknown, .notStarted, .expired: false
        }
    }
}

public enum AccessPolicy {
    public static let trialLength: TimeInterval = 7 * 24 * 60 * 60

    /// An unlock beats everything. Otherwise the trial runs from its start until it is exactly seven days old.
    /// A clock earlier than the start never stretches the trial.
    public static func resolve(trialStartedAt: Date?, unlocked: Bool, now: Date) -> AccessState {
        if unlocked { return .unlocked }
        guard let start = trialStartedAt else { return .notStarted }
        let end = start.addingTimeInterval(trialLength)
        return max(now, start) < end ? .trial(endsAt: end) : .expired
    }
}

/// The latest moment the app has seen, so that setting the clock back cannot bring an ended trial back.
/// The store behind `load`/`save` must outlive a reinstall (the app uses the keychain).
public struct TimeFloor {
    public var load: () -> Date?
    public var save: (Date) -> Void

    public init(load: @escaping () -> Date?, save: @escaping (Date) -> Void) {
        self.load = load
        self.save = save
    }

    /// The time to decide with: `now`, or the remembered floor when the clock has gone backwards.
    @discardableResult
    public func advance(_ now: Date) -> Date {
        if let seen = load(), seen >= now { return seen }
        save(now)
        return now
    }

    /// For tests and for runs where nothing can be stored.
    public static func memory(_ start: Date? = nil) -> TimeFloor {
        var value = start
        return TimeFloor(load: { value }, save: { value = $0 })
    }
}
