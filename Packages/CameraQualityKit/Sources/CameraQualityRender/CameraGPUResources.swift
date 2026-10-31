import CoreImage
import CoreVideo
import Metal

/// ARCHHW1031 (decided 2026-10-31: capture engine rewrite, Option B): the app created a
/// Metal device in 12 places and a Core Image context in 60, so no feature shared caches
/// with another and every photo built a fresh context. This is the one device, Core Image
/// context and texture cache the app shares.
///
/// Each feature still makes its own command queue (`makeCommandQueue`), so one feature's
/// command buffers never wait behind another's.
public final class CameraGPUResources: @unchecked Sendable {
    public static let shared: CameraGPUResources? = CameraGPUResources()

    public let device: any MTLDevice
    public let ciContext: CIContext
    public let textureCache: CVMetalTextureCache

    public init?(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        guard let device else { return nil }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else { return nil }
        self.device = device
        textureCache = cache
        // Intermediates are not kept between renders: camera frames never repeat, so a cache
        // of them only costs memory.
        ciContext = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
    }

    public func makeCommandQueue(label: String) -> (any MTLCommandQueue)? {
        let queue = device.makeCommandQueue()
        queue?.label = label
        return queue
    }

    /// Compiles the kernel library and every pipeline before the first photo needs them.
    /// The library was compiled from source on first use, on the capture path. Returns the
    /// number of pipelines ready.
    @discardableResult
    public func warmUpKernels() throws -> Int {
        for function in CameraMetalImageFunction.allCases {
            _ = try CameraMetalPipelineCache.shared.pipeline(for: function, device: device)
        }
        return CameraMetalImageFunction.allCases.count
    }
}
