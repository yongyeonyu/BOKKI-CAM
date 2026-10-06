import CameraCore
import ImagePipeline
import ImageIO
import Photos
import SwiftUI
import UIKit

/// QRPHOTO106: one active photo owns its analysis, original request and results.
@MainActor
final class PhotoQRCodeModel: ObservableObject {
    enum Phase: Equatable {
        case idle, scanning, found, notFound, requiresDownload, failed
    }

    typealias Scan = @Sendable (PhotoQRCodeScanner.Source) async throws -> [String]
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var contents: [PhotoQRCodePayload] = []
    private let scan: Scan
    private let imageManager: PHImageManager
    private var task: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var requestID: PHImageRequestID?
    private var generation = 0
    private var started = 0.0

    init(imageManager: PHImageManager = PHImageManager.default(),
         scan: @escaping Scan = { try await PhotoQRCodeScanner.shared.scan($0) }) {
        self.imageManager = imageManager
        self.scan = scan
    }

    func scanPreview(_ image: UIImage) {
        let ticket = begin()
        let orientation = image.imageOrientation.exifOrientation
        if let cgImage = image.cgImage {
            analyze(.image(cgImage, orientation), ticket: ticket)
        } else if let ciImage = image.ciImage {
            analyze(.coreImage(ciImage, orientation), ticket: ticket)
        } else {
            phase = .failed
        }
    }

    func scanOriginal(asset: PHAsset?, fileURL: URL?, image: UIImage, allowNetwork: Bool = false) {
        guard let asset else {
            if let fileURL {
                let ticket = begin()
                analyze(.file(fileURL), ticket: ticket)
            } else {
                scanPreview(image)
            }
            return
        }
        let ticket = begin()
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.isSynchronous = false
        requestID = imageManager.requestImageDataAndOrientation(for: asset, options: options) {
            [weak self] data, _, orientation, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let cloudOnly = (info?[PHImageResultIsInCloudKey] as? Bool) == true
            let hasError = info?[PHImageErrorKey] != nil
            Task { @MainActor [weak self] in
                guard let self, self.generation == ticket else { return }
                self.requestID = nil
                if cancelled { self.cancel(); return }
                if let data {
                    self.analyze(.data(data, orientation), ticket: ticket)
                } else {
                    self.deadline?.cancel()
                    self.deadline = nil
                    self.phase = cloudOnly && !allowNetwork && !hasError ? .requiresDownload : .failed
                }
            }
        }
    }

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
        deadline?.cancel()
        deadline = nil
        if let requestID { imageManager.cancelImageRequest(requestID) }
        requestID = nil
        phase = .idle
        contents = []
    }

    private func begin() -> Int {
        cancel()
        let ticket = generation
        phase = .scanning
        started = ProcessInfo.processInfo.systemUptime
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.generation == ticket, self.phase == .scanning else { return }
            self.cancel()
            self.phase = .failed
        }
        return ticket
    }

    private func analyze(_ source: PhotoQRCodeScanner.Source, ticket: Int) {
        let scan = scan
        task = Task { [weak self] in
            do {
                let payloads = try await scan(source)
                try Task.checkCancellation()
                guard let self, self.generation == ticket else { return }
                self.contents = PhotoQRCodePayload.unique(payloads)
                self.phase = self.contents.isEmpty ? .notFound : .found
                self.finish()
                CameraDiagnostics.shared.record("photo_qr_analyzed", fields: [
                    "code_count": String(self.contents.count),
                    "link_count": String(self.contents.filter { $0.url != nil }.count),
                    "elapsed_ms": String(Int((ProcessInfo.processInfo.systemUptime - self.started) * 1_000))
                ])
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.generation == ticket else { return }
                self.phase = .failed
                self.finish()
                CameraDiagnostics.shared.record("photo_qr_analysis_failed")
            }
        }
    }

    private func finish() {
        deadline?.cancel()
        deadline = nil
        task = nil
    }

    deinit {
        task?.cancel()
        deadline?.cancel()
        if let requestID { imageManager.cancelImageRequest(requestID) }
    }
}

private extension UIImage.Orientation {
    var exifOrientation: CGImagePropertyOrientation {
        switch self {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}

struct PhotoQRCodeImageView: View {
    let image: UIImage
    var isActive = true
    var isReady = true
    var asset: PHAsset?
    var originalFileURL: URL?
    @StateObject private var model = PhotoQRCodeModel()
    @State private var showsContents = false
    @State private var cannotOpenLink = false
    @State private var requestedOriginalScan = false
    @Environment(\.openURL) private var openURL

    private struct ScanIdentity: Hashable {
        let image: ObjectIdentifier
        let isActive: Bool
        let isReady: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if isActive && isReady {
                        actions
                            .padding(.horizontal, 20)
                            .padding(.bottom, max(proxy.safeAreaInsets.bottom, 30) + 12)
                    }
                }
        }
        .task(id: ScanIdentity(image: ObjectIdentifier(image), isActive: isActive, isReady: isReady)) {
            showsContents = false
            requestedOriginalScan = false
            if isActive && isReady { model.scanPreview(image) } else { model.cancel() }
        }
        .onDisappear { model.cancel() }
        .sheet(isPresented: $showsContents) {
            PhotoQRCodeContentsView(contents: model.contents, open: open)
                .presentationDetents([.medium, .large])
                .preferredColorScheme(.dark)
        }
        .alert("Could not open link", isPresented: $cannotOpenLink) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Please try again or copy the link from the QR code.")
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if model.phase == .failed && requestedOriginalScan {
                Text("Could not scan QR code").font(.footnote).foregroundStyle(.white)
            } else if model.phase == .notFound && requestedOriginalScan {
                Text("No QR code found").font(.footnote).foregroundStyle(.white)
            }
            Button {
                if model.contents.count == 1, let item = model.contents.first, item.url != nil {
                    open(item)
                } else if !model.contents.isEmpty {
                    showsContents = true
                } else {
                    requestedOriginalScan = true
                    model.scanOriginal(asset: asset, fileURL: originalFileURL, image: image,
                                       allowNetwork: model.phase == .requiresDownload)
                }
            } label: {
                HStack(spacing: 10) {
                    if model.phase == .scanning { ProgressView().tint(.yellow) }
                    else { Image(systemName: model.contents.isEmpty ? "qrcode.viewfinder" : "qrcode") }
                    VStack(spacing: 3) {
                        if model.phase == .scanning { Text("Scanning QR code") }
                        else if model.phase == .requiresDownload { Text("Download photo to scan QR") }
                        else if model.contents.count == 1, let item = model.contents.first, let url = item.url {
                            Text("Open QR Link")
                            Text(verbatim: url.host ?? url.absoluteString).font(.caption).foregroundStyle(.white.opacity(0.8))
                        } else if model.contents.count > 1 {
                            Text("QR Codes") + Text(verbatim: " · \(model.contents.count)")
                        } else if !model.contents.isEmpty { Text("View QR Code") }
                        else { Text("Scan QR Code") }
                    }
                    .lineLimit(1)
                    if model.contents.contains(where: { $0.url != nil }) { Image(systemName: "arrow.up.right") }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.yellow)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(minHeight: 48)
                .background(.black.opacity(0.85), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(model.phase == .scanning)
            .accessibilityIdentifier("shotguide.photo.qr.action")
            // Copy/view is also available for a single web code without opening it.
            if model.contents.count == 1, model.contents.first?.url != nil {
                Button("QR Details") { showsContents = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(.black.opacity(0.7), in: Capsule())
                    .accessibilityIdentifier("shotguide.photo.qr.details")
            }
        }
    }

    private func open(_ item: PhotoQRCodePayload) {
        guard let url = item.url else { return }
        openURL(url) { accepted in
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
