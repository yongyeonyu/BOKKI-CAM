import SwiftUI

/// PAY1120 (user): shown instead of the camera on a first launch and after the 7 days end.
/// Same text, same buttons both times, except that a finished trial has no trial button.
struct PaywallView: View {
    let store: PurchaseStore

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
                    features.padding(.top, 26)
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.62))
                        .multilineTextAlignment(.center)
                        .padding(.top, 22)
                        .accessibilityIdentifier("shotguide.paywall.summary")
                    actions.padding(.top, 20)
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

    private var features: some View {
        VStack(alignment: .leading, spacing: 16) {
            feature("camera.on.rectangle", "Multi Camera", "Record with two lenses at once")
            feature("level", "Horizon leveling", "Level shots at any angle")
            feature("camera.filters", "City looks", "Film looks applied live while you shoot")
            feature("waveform", "Pro video tools", "Waveform, HUD and Action mode")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color(red: 1.0, green: 0.68, blue: 0.4))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        VStack(spacing: 10) {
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
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("shotguide.paywall.restore")
            }
        }
        .disabled(store.busy)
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
