#if canImport(Vision)
import CoreImage
import ImageIO
import Vision

/// QRPHOTO106: serialize local analysis off the UI actor; cancelled pages never
/// start another Vision request or publish a previous photo's contents.
public actor PhotoQRCodeScanner {
    public static let shared = PhotoQRCodeScanner()

    public enum Source: Sendable {
        case image(CGImage, CGImagePropertyOrientation)
        case coreImage(CIImage, CGImagePropertyOrientation)
        case data(Data, CGImagePropertyOrientation)
        case file(URL)
    }

    public init() {}

    public func scan(_ source: Source) async throws -> [String] {
        try Task.checkCancellation()
        let pending = CancellableQRCodeRequest()
        return try await withTaskCancellationHandler {
          try Task.checkCancellation()
          return try autoreleasepool {
            let request = pending.request
            let handler: VNImageRequestHandler
            switch source {
            case .image(let image, let orientation):
                handler = VNImageRequestHandler(cgImage: image, orientation: orientation)
            case .coreImage(let image, let orientation):
                handler = VNImageRequestHandler(ciImage: image, orientation: orientation)
            case .data(let data, let orientation):
                handler = VNImageRequestHandler(data: data, orientation: orientation)
            case .file(let url):
                handler = VNImageRequestHandler(url: url)
            }
            do { try handler.perform([request]) }
            catch { try Task.checkCancellation(); throw error }
            try Task.checkCancellation()
            // Reading order is deterministic even when Vision returns several codes.
            return (request.results ?? []).sorted {
                let firstRow = Int(($0.boundingBox.midY * 20).rounded())
                let secondRow = Int(($1.boundingBox.midY * 20).rounded())
                if firstRow != secondRow { return firstRow > secondRow }
                return $0.boundingBox.midX < $1.boundingBox.midX
            }.compactMap(\.payloadStringValue)
          }
        } onCancel: {
            pending.request.cancel()
        }
    }
}

// VNRequest.cancel explicitly aborts an in-progress request. Configuration is
// immutable before sharing; cancellation is the only concurrent mutation.
private final class CancellableQRCodeRequest: @unchecked Sendable {
    let request: VNDetectBarcodesRequest
    init() {
        request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
    }
}
#endif
