import CameraContracts
import Foundation
import Observation
import Security
import StoreKit
import UIKit

/// PAY1120 (user): 7 days free, then everything stops until the one-time unlock is bought.
/// One non-consumable product. The trial is not a product and never becomes a charge: it is a start date kept in the
/// keychain (it survives deleting and reinstalling the app) plus the latest clock reading the app has seen.
@MainActor @Observable
final class PurchaseStore {
    /// Must match App Store Connect and `Products.storekit`.
    static let unlockID = "com.taption.shotguide.unlock"

    private(set) var access: AccessState = .unknown
    private(set) var unlockProduct: Product?
    private(set) var loadingProducts = true
    /// A purchase or a restore is running.
    private(set) var busy = false
    var message: String?

    var allowsUse: Bool { access.allowsUse }

    private var trialStartedAt: Date?
    private var unlocked = false
    private var didReadEntitlements = false
    private var updatesTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private let trialStore: KeychainDateStore
    private let floor: TimeFloor
    private let clock: () -> Date
    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    /// `-ShotGuideAccess notStarted|trial|expired|unlocked` fixes the state for screen checks (development builds only).
    private var forced: AccessState?
    #endif

    init(clock: @escaping () -> Date = Date.init,
         trialStore: KeychainDateStore = KeychainDateStore(account: "trialStart"),
         floorStore: KeychainDateStore = KeychainDateStore(account: "clockFloor")) {
        self.clock = clock
        self.trialStore = trialStore
        self.floor = TimeFloor(load: { floorStore.load() }, save: { floorStore.save($0) })
        trialStartedAt = trialStore.load()
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        let arguments = ProcessInfo.processInfo.arguments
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

    func loadProducts() async {
        defer { loadingProducts = false }
        do {
            unlockProduct = try await Product.products(for: [Self.unlockID]).first
            if unlockProduct == nil { message = "The App Store has nothing to offer right now. Please try again later." }
        } catch {
            message = "Could not reach the App Store. Check your connection and try again."
        }
    }

    /// A refunded or revoked purchase is not among the current entitlements, so access goes away.
    func refreshEntitlements() async {
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.unlockID, transaction.revocationDate == nil {
                owned = true
            }
        }
        unlocked = owned
        didReadEntitlements = true
        recompute()
    }

    /// The state for the clock as it is now. Cheap; the trial's end calls it on time.
    func recompute() {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if let forced { access = forced; return }
        #endif
        let now = floor.advance(clock())
        var next = AccessPolicy.resolve(trialStartedAt: trialStartedAt, unlocked: unlocked, now: now)
        // Until the App Store has answered once, "no trial" may only mean "not asked yet": do not flash the purchase screen
        // at someone who already owns the unlock.
        if next == .notStarted || next == .expired, !didReadEntitlements { next = .unknown }
        if next != access { access = next }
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

    /// Starts the 7 days. Once only: a start date already in the keychain is kept, so a reinstall does not give a new trial.
    func startTrial() {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        forced = nil   // a launch-argument state must not swallow a real tap
        #endif
        if trialStore.load() == nil { trialStore.save(clock()) }
        trialStartedAt = trialStore.load() ?? clock()
        message = nil
        recompute()
    }

    func buyUnlock() async {
        guard !busy else { return }
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        forced = nil
        #endif
        message = nil
        guard let product = unlockProduct else {
            await loadProducts()
            if message == nil { message = "This is not available right now. Please try again later." }
            return
        }
        busy = true
        defer { busy = false }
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

    func load() -> Date? {
        lock.withLock {
            var query = identity
            query[kSecReturnData as String] = true
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
                  let text = String(data: data, encoding: .utf8), let seconds = Double(text) else { return fallback }
            return Date(timeIntervalSince1970: seconds)
        }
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
