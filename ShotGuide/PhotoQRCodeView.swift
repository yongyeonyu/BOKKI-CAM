import CameraCore
import ImagePipeline
import ImageIO
import SwiftUI
import UIKit

/// QRLIVE1018A: chip over the live preview; one web link opens directly, otherwise the list.
struct LiveQRCodeChip: View {
    let codes: [PhotoQRCodePayload]
    @State private var showsContents = false
    @State private var cannotOpenLink = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if codes.count == 1, let item = codes.first, item.url != nil { open(item) } else { showsContents = true }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "qrcode")
                VStack(spacing: 2) {
                    if codes.count == 1, let item = codes.first, let url = item.url {
                        Text("Open QR Link")
                        Text(verbatim: url.host ?? url.absoluteString).font(.caption).foregroundStyle(.white.opacity(0.8))
                    } else if codes.count > 1 {
                        Text("QR Codes") + Text(verbatim: " · \(codes.count)")
                    } else {
                        Text("View QR Code")
                    }
                }
                .lineLimit(1)
                if codes.contains(where: { $0.url != nil }) { Image(systemName: "arrow.up.right") }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.yellow)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(.black.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.camera.qr.action")
        .accessibilityValue(codes.first?.text ?? "")
        .sheet(isPresented: $showsContents) {
            PhotoQRCodeContentsView(contents: codes, open: open)
                .presentationDetents([.medium, .large])
                .preferredColorScheme(.dark)
        }
        .alert("Could not open link", isPresented: $cannotOpenLink) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Please try again or copy the link from the QR code.")
        }
    }

    private func open(_ item: PhotoQRCodePayload) {
        guard let url = item.url else { return }
        CameraDiagnostics.shared.record("live_qr_open_requested", fields: ["host": url.host ?? ""])
        openURL(url) { accepted in
            CameraDiagnostics.shared.record("live_qr_open_result", fields: ["accepted": String(accepted)])
            if !accepted { cannotOpenLink = true }
        }
    }
}

private struct PhotoQRCodeContentsView: View {
    let contents: [PhotoQRCodePayload]
    let open: (PhotoQRCodePayload) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(contents) { item in
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: item.text).font(.body).textSelection(.enabled)
                    HStack {
                        if item.url != nil {
                            Button("Open QR Link") { open(item) }
                                .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
                        }
                        Button("Copy") { UIPasteboard.general.string = item.text }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 6)
            }
            .navigationTitle("QR Codes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
