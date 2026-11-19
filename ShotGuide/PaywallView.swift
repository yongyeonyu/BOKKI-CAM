import SwiftUI

/// PAY1120 (user): shown instead of the camera on a first launch and after the 7 days end.
/// Same text, same buttons both times, except that a finished trial has no trial button.
struct PaywallView: View {
    let store: PurchaseStore

    private var canStartTrial: Bool { store.access == .notStarted }
    private var price: String? { store.unlockProduct?.displayPrice }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    Text("BOKKI CAM")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .padding(.top, 48)
                    Text(canStartTrial ? "Try it free for 7 days" : "Your 7-day free trial has ended")
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("shotguide.paywall.title")
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("shotguide.paywall.summary")
                    VStack(spacing: 12) {
                        if store.loadingProducts && store.unlockProduct == nil {
                            ProgressView().frame(minHeight: 54)
                        } else {
                            if canStartTrial {
                                Button { store.startTrial() } label: { label("Start 7-Day Free Trial", filled: true) }
                                    .accessibilityIdentifier("shotguide.paywall.trial")
                            }
                            Button { Task { await store.buyUnlock() } } label: {
                                label(price.map { "Unlock for \($0)" } ?? "Unlock", filled: !canStartTrial)
                            }
                            .accessibilityIdentifier("shotguide.paywall.unlock")
                            Button("Restore Purchases") { Task { await store.restore() } }
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("shotguide.paywall.restore")
                        }
                    }
                    .disabled(store.busy)
                    .padding(.top, 10)
                    if let message = store.message {
                        Text(message)
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("shotguide.paywall.message")
                    }
                    if store.unlockProduct == nil, !store.loadingProducts {
                        Button("Try Again") { Task { await store.loadProducts() } }
                            .accessibilityIdentifier("shotguide.paywall.retry")
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.paywall")
        .task { await store.loadProducts() }
    }

    /// The trial text says exactly what happens: no charge, no renewal, an end after 7 days.
    private var summary: String {
        let cost = price.map { "a one-time purchase of \($0)" } ?? "a one-time purchase"
        if canStartTrial {
            return "Use every feature free for 7 days. The trial is not a subscription: it never charges you and never renews. After 7 days the camera stops working until you buy the unlock, \(cost). No subscription."
        }
        return "The camera and every other feature are locked. Unlock BOKKI CAM with \(cost) to keep using it. No subscription."
    }

    private func label(_ title: String, filled: Bool) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(filled ? Color.black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(filled ? Color.white : Color.white.opacity(0.14), in: Capsule())
    }
}

/// PAY1120 (user): the About sheet's purchase section: status, price, Restore Purchases and the refund route.
struct PurchaseInfoSection: View {
    let store: PurchaseStore

    var body: some View {
        Section("Purchase") {
            LabeledContent("Status", value: status)
                .accessibilityIdentifier("shotguide.purchase.status")
            LabeledContent("Price", value: price)
                .accessibilityIdentifier("shotguide.purchase.price")
            Button("Restore Purchases") { Task { await store.restore() } }
                .disabled(store.busy)
                .accessibilityIdentifier("shotguide.purchase.restore")
            if let message = store.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Refunds").font(.headline)
                Text("Apple handles refunds, not the BOKKI CAM team. To ask for one, open reportaproblem.apple.com, sign in with the Apple Account that bought BOKKI CAM, choose Report a Problem, then Request a refund. Apple decides each request. If a refund is granted, the unlock is removed and BOKKI CAM locks again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let url = URL(string: "https://reportaproblem.apple.com") {
                    Link("Open reportaproblem.apple.com", destination: url).font(.footnote)
                }
            }
            .accessibilityIdentifier("shotguide.purchase.refund")
        }
    }

    private var price: String {
        let base = store.unlockProduct?.displayPrice ?? "Unavailable"
        return store.unlockProduct == nil ? base : "\(base), one time"
    }

    private var status: String {
        switch store.access {
        case .unlocked: "Unlocked"
        case .trial(let end): "Free trial until \(end.formatted(date: .abbreviated, time: .shortened))"
        case .expired: "Trial ended"
        case .notStarted: "Trial not started"
        case .unknown: "Checking…"
        }
    }
}
