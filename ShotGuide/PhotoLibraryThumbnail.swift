import Combine
import Photos
import UIKit

// ALBUI1014A: thumbnail browsing never downloads full-size or cloud resources.
@MainActor
final class PhotoLibraryThumbnailLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var isCloudOnly = false
    private static let sharedManager = PHCachingImageManager()
    private let manager: PHImageManager
    private var requestID: PHImageRequestID?
    private var generation = 0

    init(manager: PHImageManager? = nil) {
        self.manager = manager ?? Self.sharedManager
    }

    func load(_ asset: PHAsset, pixelSize: CGFloat) {
        cancel()
        let ticket = generation
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        options.isSynchronous = false
        let side = min(max(pixelSize, 1), 512)
        requestID = manager.requestImage(for: asset,
            targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
            options: options) { [weak self] image, info in
                let cloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
                let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
                Task { @MainActor [weak self] in
                    guard let self, self.generation == ticket, !cancelled else { return }
                    self.image = image
                    self.isCloudOnly = image == nil && cloud
                }
            }
    }

    func cancel() {
        generation &+= 1
        if let requestID { manager.cancelImageRequest(requestID) }
        requestID = nil
        image = nil
        isCloudOnly = false
    }

    deinit {
        if let requestID { manager.cancelImageRequest(requestID) }
    }
}
