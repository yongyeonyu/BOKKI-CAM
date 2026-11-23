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

    /// The moment the Lock Screen capture extension must stop opening its camera: nothing for a state that does not allow use,
    /// the trial's end for a trial, never for an unlock. The extension has no keychain or StoreKit state of its own, so the
    /// app hands it this date through the camera intent's app context (see `ShotGuideCameraContext.accessAllowedUntil`).
    public var lockScreenDeadline: Date? {
        switch self {
        case .unlocked: .distantFuture
        case .trial(let end): end
        case .unknown, .notStarted, .expired: nil
        }
    }
}

public enum AccessPolicy {
    public static let trialLength: TimeInterval = 7 * 24 * 60 * 60

    /// RELREVIEW1122: how far the device clock may read before the trial's start before the start counts as made up.
    /// A real start is the clock at the moment of the tap, so a clock well before it was set forward for the tap.
    public static let futureStartTolerance: TimeInterval = 60 * 60

    /// An unlock beats everything. Otherwise the trial runs from its start until it is exactly seven days old.
    /// A clock earlier than the start never stretches the trial.
    /// RELREVIEW1122: `deviceClock` is the device's own clock before the time floor. A trial started with the clock set
    /// ahead (2099, say) and the clock then set back would otherwise run until 2099, because the floor keeps 2099; such a
    /// start is ended instead.
    public static func resolve(trialStartedAt: Date?, unlocked: Bool, now: Date, deviceClock: Date? = nil) -> AccessState {
        if unlocked { return .unlocked }
        guard let start = trialStartedAt else { return .notStarted }
        if let deviceClock, deviceClock < start.addingTimeInterval(-futureStartTolerance) { return .expired }
        let end = start.addingTimeInterval(trialLength)
        return max(now, start) < end ? .trial(endsAt: end) : .expired
    }
}

/// RELPAY1123: one verified App Store transaction, reduced to what access needs. The app builds these from
/// `Transaction.currentEntitlements` so the decision below stays free of StoreKit.
public struct StoreEntitlement: Equatable, Sendable {
    public var productID: String
    public var purchaseDate: Date
    public var originalPurchaseDate: Date?
    public var revoked: Bool

    public init(productID: String, purchaseDate: Date, originalPurchaseDate: Date? = nil, revoked: Bool = false) {
        self.productID = productID
        self.purchaseDate = purchaseDate
        self.originalPurchaseDate = originalPurchaseDate
        self.revoked = revoked
    }
}

extension AccessPolicy {
    /// RELPAY1123: what the App Store's transactions grant. Only the unlock product unlocks; the free trial product
    /// (a 0-price non-consumable, guideline 3.1.1) only gives a start date: the earliest purchase date of its
    /// unrevoked transactions. A revoked transaction counts for nothing.
    public static func entitlements(_ transactions: [StoreEntitlement], unlockID: String,
                                    trialID: String) -> (unlocked: Bool, trialStart: Date?) {
        let live = transactions.filter { !$0.revoked }
        let unlocked = live.contains { $0.productID == unlockID }
        let trialDates = live.filter { $0.productID == trialID && $0.productID != unlockID }
            .flatMap { [$0.purchaseDate, $0.originalPurchaseDate] }
        return (unlocked, earliestTrialStart(trialDates))
    }

    /// RELPAY1123: the trial start when several sources know one (the App Store's trial purchase, the keychain, this run):
    /// the earliest wins, so a second source can never restart or lengthen a trial.
    public static func earliestTrialStart(_ candidates: [Date?]) -> Date? {
        candidates.compactMap { $0 }.min()
    }
}

extension AccessPolicy {
    /// Whether the camera screen may stay up. A take that is running when the trial ends (or a purchase is refunded) is never
    /// cut: it is saved to its end and only then does the lock appear, so only the next start is blocked.
    /// `.unknown` is the launch state before the App Store has answered and never holds anything.
    public static func keepsCameraOpen(_ access: AccessState, captureRunning: Bool) -> Bool {
        if access.allowsUse { return true }
        return access != .unknown && captureRunning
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
