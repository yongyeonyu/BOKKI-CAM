import CameraContracts
import Foundation
import Observation
import Security
import StoreKit
import UIKit

/// PAY1120 (user): 7 days free, then everything stops until the one-time unlock is bought.
/// One paid non-consumable unlock. RELPAY1123 (user, guideline 3.1.1): the trial is a 0-price non-consumable that never
/// becomes a charge; its start is the App Store's purchase date. When that product cannot be had (not registered yet,
/// offline) the trial falls back to a start date the app keeps itself. Either start is kept in the keychain (it survives
/// deleting and reinstalling the app), the earliest known start wins, and the latest clock reading the app has seen is kept.
@MainActor @Observable
final class PurchaseStore {
    /// Must match App Store Connect and `Products.storekit`.
    static let unlockID = "com.taption.shotguide.unlock"
    /// The free 7-day trial (0-price non-consumable). Never an unlock.
    static let trialID = "com.taption.shotguide.trial7"

    private(set) var access: AccessState = .unknown
    private(set) var unlockProduct: Product?
    private(set) var trialProduct: Product?
    private(set) var loadingProducts = true
    private var productLoads = 0
    /// A purchase or a restore is running.
    private(set) var busy = false
    var message: String?

    /// New captures start only while this is true.
    var allowsUse: Bool { access.allowsUse }
    /// A take was running when use ended (trial over, purchase refunded): the camera stays up until it is saved.
    private(set) var holdingForCapture = false
    /// The camera screen stays built while use is allowed or a running take is finishing; the lock replaces it after that.
    var keepsCameraOpen: Bool { access.allowsUse || holdingForCapture }

    private var trialStartedAt: Date?
    private var unlocked = false
    private var didReadEntitlements = false
    private var updatesTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var holdTask: Task<Void, Never>?
    private var publishedDeadline: Date??
    private let captureRunning: @MainActor () -> Bool
    private let trialStore: KeychainDateStore
    private let floor: TimeFloor
    private let clock: () -> Date
    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    /// `-ShotGuideAccess notStarted|trial|expired|unlocked` fixes the state for screen checks (development builds only).
    private var forced: AccessState?
    #endif

    init(clock: @escaping () -> Date = Date.init,
         trialStore: KeychainDateStore = KeychainDateStore(account: "trialStart"),
         floorStore: KeychainDateStore = KeychainDateStore(account: "clockFloor"),
         captureRunning: @escaping @MainActor () -> Bool = { CameraProcessingActivity.shared.isRecording },
         honorsLaunchArguments: Bool = true) {
        self.clock = clock
        self.captureRunning = captureRunning
        self.trialStore = trialStore
        self.floor = TimeFloor(load: { floorStore.load() }, save: { floorStore.save($0) })
        trialStartedAt = trialStore.load()
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        // Unit tests of the real clock logic pass false: the device test script itself runs with `-ShotGuideAccess unlocked`.
        let arguments = honorsLaunchArguments ? ProcessInfo.processInfo.arguments : []
        if let index = arguments.firstIndex(of: "-ShotGuideAccess"), arguments.indices.contains(index + 1) {
            switch arguments[index + 1] {
            case "notStarted": forced = .notStarted
            case "trial": forced = .trial(endsAt: clock().addingTimeInterval(3 * 24 * 60 * 60))
            case "expired": forced = .expired
            case "unlocked": forced = .unlocked
            default: break
            }
        }
        #endif
        recompute()
    }

    // MARK: Loading

    /// The App Store's purchases and, from now on, its changes (Ask to Buy approvals, refunds, other devices).
    func load() async {
        listenForUpdates()
        await refreshEntitlements()
        await loadProducts()
    }

    private static let unreachableMessage = "Could not reach the App Store. Check your connection and try again."

    func loadProducts() async {
        // RELPAY1123: a retry shows its spinner again; overlapping loads (launch and paywall) end it only when both are done.
        productLoads += 1
        loadingProducts = true
        defer {
            productLoads -= 1
            loadingProducts = productLoads > 0
        }
        do {
            let products = try await Product.products(for: [Self.unlockID, Self.trialID])
            unlockProduct = products.first { $0.id == Self.unlockID }
            trialProduct = products.first { $0.id == Self.trialID }
            if unlockProduct == nil {
                message = "The App Store has nothing to offer right now. Please try again later."
            } else if message == Self.unreachableMessage || message?.hasPrefix("The App Store has nothing") == true {
                message = nil   // RELQA1121: the error stayed beside a priced button after a retry worked
            }
        } catch {
            message = Self.unreachableMessage
        }
    }

    /// A refunded or revoked purchase is not among the current entitlements, so access goes away.
    /// RELPAY1123: the trial product's purchase date becomes the trial start (earliest known start wins).
    func refreshEntitlements() async {
        var verified: [StoreEntitlement] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result { verified.append(Self.entitlement(transaction)) }
        }
        let owned = AccessPolicy.entitlements(verified, unlockID: Self.unlockID, trialID: Self.trialID)
        unlocked = owned.unlocked
        if let storeStart = owned.trialStart { adoptTrialStart(storeStart) }
        didReadEntitlements = true
        recompute()
    }

    private static func entitlement(_ transaction: Transaction) -> StoreEntitlement {
        StoreEntitlement(productID: transaction.productID, purchaseDate: transaction.purchaseDate,
                         originalPurchaseDate: transaction.originalPurchaseDate,
                         revoked: transaction.revocationDate != nil)
    }

    /// Keeps the earliest start in memory and in the keychain. A keychain that cannot be read right now is left alone.
    /// RELREVIEW1123: a store date ahead of a slow device clock is taken at the clock, or `resolve` would read it as a
    /// made-up future start and end the trial at once.
    private func adoptTrialStart(_ storeDate: Date) {
        let date = min(storeDate, clock())
        var keychainStart: Date?
        switch trialStore.read() {
        case .found(let stored) where stored <= date: keychainStart = stored
        case .found, .notFound: trialStore.save(date)
        case .failed: break
        }
        trialStartedAt = AccessPolicy.earliestTrialStart([trialStartedAt, keychainStart, date])
    }

    /// The state for the clock as it is now. Cheap; the trial's end calls it on time.
    func recompute() {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if let forced { access = forced; return }
        #endif
        let deviceClock = clock()
        let now = floor.advance(deviceClock)
        var next = AccessPolicy.resolve(trialStartedAt: trialStartedAt, unlocked: unlocked, now: now, deviceClock: deviceClock)
        // Until the App Store has answered once, "no trial" may only mean "not asked yet": do not flash the purchase screen
        // at someone who already owns the unlock.
        if next == .notStarted || next == .expired, !didReadEntitlements { next = .unknown }
        if next != access { access = next }
        // PAY1120: use ended while a take is running. Never lose the take: keep the camera up (isRecording stays true
        // through finalizing and saving) and lock only when it is over. A new start is already refused (`allowsUse`).
        let hold = !next.allowsUse && AccessPolicy.keepsCameraOpen(next, captureRunning: captureRunning())
        if hold != holdingForCapture { holdingForCapture = hold }
        holdTask?.cancel()
        holdTask = nil
        if hold {
            holdTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.recompute()
            }
        }
        publishLockScreenAccess(next)
        expiryTask?.cancel()
        expiryTask = nil
        if case .trial(let end) = next {
            expiryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(end.timeIntervalSince(now), 0) + 0.5))
                guard !Task.isCancelled else { return }
                self?.recompute()
            }
        }
    }

    /// The Lock Screen capture extension (and the Controls button that opens it) cannot read this app's keychain or StoreKit
    /// state and no app group is set up, so the app hands it the date until which capture is allowed through the camera
    /// intent's app context. A trial ends by itself at its date; a refund or an expiry the extension has not heard of is
    /// corrected the next time the app opens. `.unknown` publishes nothing (the previous value stays).
    private func publishLockScreenAccess(_ state: AccessState) {
        guard state != .unknown else { return }
        let deadline = state.lockScreenDeadline
        if let published = publishedDeadline, published == deadline { return }
        publishedDeadline = .some(deadline)
        // RELREVIEW1124: only a write that really landed counts as published; a failed one is tried again next time.
        let write = ShotGuideCameraContextPublisher.shared.setAccess(until: deadline)
        Task { [weak self] in
            guard await write.value == false, let self, self.publishedDeadline == .some(deadline) else { return }
            self.publishedDeadline = nil
        }
    }

    private func listenForUpdates() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { return }
                if case .verified(let transaction) = result { await transaction.finish() }
                await self?.refreshEntitlements()
            }
        }
    }

    // MARK: Trial and buying

    /// Starts the 7 days. RELPAY1123: through the free trial product when the App Store offers it (its purchase date is the
    /// start), otherwise with a start date the app keeps itself. Once only: a start already known is kept, so a reinstall
    /// does not give a new trial.
    func startTrial() async {
        guard !busy else { return }
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        forced = nil   // a launch-argument state must not swallow a real tap
        #endif
        message = nil
        busy = true
        defer { busy = false }
        if trialProduct == nil { await loadProducts() }
        // RELREVIEW1123: a phone that may not buy (Screen Time, no Apple Account) gets the local trial too.
        guard let product = trialProduct, AppStore.canMakePayments else {
            // Not registered in App Store Connect yet, or offline: the local trial keeps the app usable.
            message = nil   // the failed product load's error does not belong beside a running trial
            startLocalTrial()
            return
        }
        do {
            switch try await purchaseResult(product) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                if transaction.productID == Self.trialID, transaction.revocationDate == nil {
                    adoptTrialStart(AccessPolicy.earliestTrialStart([transaction.purchaseDate,
                                                                     transaction.originalPurchaseDate]) ?? clock())
                }
                await refreshEntitlements()
            case .success(.unverified):
                message = "The App Store could not verify the free trial."
            case .pending:
                message = "Waiting for approval. The free trial starts as soon as it comes through."
            case .userCancelled:
                break
            @unknown default:
                message = "The free trial did not start. Please try again."
            }
        } catch StoreKitError.userCancelled {
            // The person backed out; nothing to say.
        } catch {
            message = "The free trial did not start. Please try again."
        }
    }

    /// RELPAY1123 (P2): add only. A keychain read that fails for a moment no longer looks like "no trial yet" and
    /// overwrites the real start; an item that is already there keeps its date.
    private func startLocalTrial() {
        let stored = trialStore.addIfAbsent(clock())
        trialStartedAt = AccessPolicy.earliestTrialStart([trialStartedAt, stored])
        recompute()
    }

    func buyUnlock() async {
        guard !busy else { return }
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        forced = nil
        #endif
        message = nil
        busy = true
        defer { busy = false }
        // RELPAY1123 (P2): no product yet (slow or failed first load): load again and go on to the purchase if it came.
        if unlockProduct == nil { await loadProducts() }
        guard let product = unlockProduct else {
            if message == nil { message = "This is not available right now. Please try again later." }
            return
        }
        do {
            switch try await purchaseResult(product) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refreshEntitlements()
            case .success(.unverified):
                message = "The App Store could not verify this purchase."
            case .pending:
                message = "Waiting for approval. Access starts as soon as it comes through."
            case .userCancelled:
                break
            @unknown default:
                message = "The purchase did not go through. Please try again."
            }
        } catch StoreKitError.userCancelled {
            // The person backed out; nothing to say.
        } catch {
            message = "The purchase did not go through. Please try again."
        }
    }

    /// "Restore Purchases": asks the App Store for this Apple Account's purchases again.
    func restore() async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message = "Could not restore purchases. Please try again."
            return
        }
        await refreshEntitlements()
        message = unlocked ? "Your purchase was restored." : "No purchase was found for this Apple Account."
    }

    /// On iPad with several windows the App Store sheet must belong to the window the person is using.
    private func purchaseResult(_ product: Product) async throws -> Product.PurchaseResult {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first {
            return try await product.purchase(confirmIn: scene)
        }
        return try await product.purchase()
    }
}

/// One date in the keychain. When the keychain refuses (for example an unsigned build) the value lives in memory for this run:
/// nothing crashes and nobody is locked out.
final class KeychainDateStore: @unchecked Sendable {
    private let identity: [String: Any]
    private let lock = NSLock()
    private var fallback: Date?

    init(service: String = "com.taption.shotguide.access", account: String) {
        identity = [kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account]
    }

    /// RELPAY1123 (P2): "nothing stored" and "could not read" are different answers. Only `.notFound` may lead to a write.
    enum ReadResult: Equatable {
        case found(Date)
        case notFound
        /// The keychain refused or the item could not be decoded (for example before the first unlock after a restart).
        case failed(OSStatus)
    }

    func read() -> ReadResult {
        lock.withLock { readLocked() }
    }

    /// The stored date, or this run's in-memory value when nothing could be read.
    func load() -> Date? {
        if case .found(let date) = read() { return date }
        return lock.withLock { fallback }
    }

    /// Writes `date` only when no item exists and never replaces one (`errSecDuplicateItem` keeps the stored date).
    /// Returns the date now in effect: the stored one, the new one, or the new one in memory when the keychain refuses.
    func addIfAbsent(_ date: Date) -> Date {
        lock.withLock {
            var item = identity
            item[kSecValueData as String] = Data(String(date.timeIntervalSince1970).utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            switch SecItemAdd(item as CFDictionary, nil) {
            case errSecSuccess:
                fallback = date
                return date
            case errSecDuplicateItem:
                if case .found(let stored) = readLocked() { return stored }
                return fallback ?? date   // there but unreadable right now: leave it, use this run's value
            default:
                if fallback == nil { fallback = date }
                return fallback ?? date
            }
        }
    }

    private func readLocked() -> ReadResult {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status != errSecItemNotFound else { return .notFound }
        guard status == errSecSuccess else { return .failed(status) }
        guard let data = item as? Data, let text = String(data: data, encoding: .utf8),
              let seconds = Double(text) else { return .failed(errSecDecode) }
        return .found(Date(timeIntervalSince1970: seconds))
    }

    func save(_ date: Date) {
        lock.withLock {
            fallback = date
            let data = Data(String(date.timeIntervalSince1970).utf8)
            let status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return }
            var item = identity
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            _ = SecItemAdd(item as CFDictionary, nil)
        }
    }
}

/// RELREVIEW1122: whether a new photo or take may start. The camera screen stays up after the trial ends or a purchase is
/// refunded while a take is still saving (`holdingForCapture`); without this, a restart queued during that save, the Action
/// button or the Watch remote started the next take anyway. Set only by the app's own store (`ShotGuideApp`), so stores
/// built in tests do not change it and a camera built without a store keeps working.
@MainActor
enum CameraAccessGate {
    static var allowsNewCapture = true
}
