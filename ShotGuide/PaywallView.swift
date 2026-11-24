import SwiftUI

/// PAY1120 (user): shown instead of the camera on a first launch and after the 7 days end.
/// Same text, same buttons both times, except that a finished trial has no trial button.
struct PaywallView: View {
    let store: PurchaseStore
    @State private var showingPrivacy = false

    private var canStartTrial: Bool { store.access == .notStarted }
    private var price: String? { store.unlockProduct?.displayPrice }

    var body: some View {
        ZStack {
            background
            ScrollView {
                VStack(spacing: 0) {
                    hero.padding(.top, 36)
                    Text(canStartTrial ? "Try it free for 7 days" : "Your 7-day free trial has ended")
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .multilineTextAlignment(.center)
                        .padding(.top, 22)
                        .accessibilityIdentifier("shotguide.paywall.title")
                    actions.padding(.top, 44)
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.62))
                        .multilineTextAlignment(.center)
                        .padding(.top, 14)
                        .accessibilityIdentifier("shotguide.paywall.summary")
                    if let message = store.message {
                        Text(message)
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .padding(.top, 12)
                            .accessibilityIdentifier("shotguide.paywall.message")
                    }
                    if store.unlockProduct == nil, !store.loadingProducts {
                        Button("Try Again") { Task { await store.loadProducts() } }
                            .padding(.top, 8)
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

    private var background: some View {
        ZStack {
            Color(red: 0.03, green: 0.03, blue: 0.05)
            RadialGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.2).opacity(0.34), .clear],
                           center: .init(x: 0.5, y: 0.0), startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color(red: 0.35, green: 0.3, blue: 1.0).opacity(0.22), .clear],
                           center: .init(x: 1.0, y: 0.55), startRadius: 0, endRadius: 380)
        }
        .ignoresSafeArea()
    }

    /// A glass tile with the shutter mark and the name, in place of a flat title.
    private var hero: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 44, weight: .light))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color(red: 1.0, green: 0.62, blue: 0.3))
                .frame(width: 92, height: 92)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: Color(red: 1.0, green: 0.5, blue: 0.2).opacity(0.35), radius: 24, y: 8)
                .accessibilityHidden(true)
            Text("BOKKI CAM")
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .tracking(4)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            // RELQA1121: only the priced button waits for the App Store. The trial needs no product and
            // Restore must always be there, so a slow connection no longer leaves a spinner alone.
            if store.loadingProducts && store.unlockProduct == nil {
                ProgressView().frame(minHeight: 56)
            } else {
                Button { Task { await store.buyUnlock() } } label: {
                    label(price.map { "Unlock Unlimited · \($0)" } ?? "Unlock Unlimited", filled: true)
                }
                .accessibilityIdentifier("shotguide.paywall.unlock")
            }
            if canStartTrial {
                // RELPAY1123: buys the free trial product when the App Store offers it, else starts the local trial.
                Button { Task { await store.startTrial() } } label: { label("Free Trial · 7 Days", filled: false) }
                    .accessibilityIdentifier("shotguide.paywall.trial")
            }
            Button("Restore Purchases") { Task { await store.restore() } }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(minHeight: 44)
                .accessibilityIdentifier("shotguide.paywall.restore")
            // RELREVIEW1123 (user decision): once the trial ends About cannot be reached (App Review 5.1.1).
            Button("Privacy Policy") { showingPrivacy = true }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
                .frame(minHeight: 32)
                .accessibilityIdentifier("shotguide.paywall.privacy")
        }
        .disabled(store.busy)
        .sheet(isPresented: $showingPrivacy) {
            NavigationStack {
                PrivacyPolicyPage()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingPrivacy = false } } }
            }
        }
    }

    /// The trial text says exactly what happens: no charge, no renewal, an end after 7 days.
    private var summary: String {
        if canStartTrial {
            return "The free trial never charges you and never renews. After 7 days the camera stops until you unlock. \(oneTime)"
        }
        return "The camera and every other feature are locked. \(oneTime)"
    }

    /// The same sentence both times; with a price from the App Store it names the amount.
    private var oneTime: String {
        price.map { "Unlock is a one-time purchase of \($0), not a subscription." } ?? "Unlock is a one-time purchase, not a subscription."
    }

    private func label(_ title: String, filled: Bool) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(filled ? Color.black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background {
                if filled {
                    Capsule().fill(LinearGradient(colors: [.white, Color(red: 1.0, green: 0.88, blue: 0.74)],
                                                  startPoint: .leading, endPoint: .trailing))
                } else {
                    Capsule().fill(.white.opacity(0.14))
                }
            }
            .overlay(Capsule().strokeBorder(.white.opacity(filled ? 0 : 0.12)))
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
            // RELPAY1123 (user): during the trial the unlock can be bought here too; gone once unlocked.
            if isTrial {
                Button(store.unlockProduct.map { "Unlock · \($0.displayPrice)" } ?? "Unlock") {
                    Task { await store.buyUnlock() }
                }
                .disabled(store.busy)
                .accessibilityIdentifier("shotguide.purchase.unlock")
            }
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

    private var isTrial: Bool {
        if case .trial = store.access { return true }
        return false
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
