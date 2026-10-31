import CoreImage
import CoreVideo
import Foundation
import Metal

/// ENGV2GPU01: which shared Core Image context a feature renders with. Every role is one
/// context for the whole app; a feature picks the role, never builds its own context.
public enum CameraCIContextRole: String, CaseIterable, Sendable {
    /// GPU, normal priority: live preview, shutter-path photo work.
    case realtime
    /// GPU, `priorityRequestLow`: deferred LUT/denoise/HUD exports, so they yield to the
    /// preview and the shutter.
    case background
    /// CPU (`useSoftwareRenderer`), low priority: the app is in the background (no GPU) or a
    /// caller explicitly needs the CPU path.
    case software
    /// GPU with color management off (`workingColorSpace`/`outputColorSpace` = NSNull):
    /// masks and depth maps whose values must not be converted.
    case unmanagedColor
}

/// ARCHHW1031 (decided 2026-10-31: capture engine rewrite, Option B): the app created a
/// Metal device in 12 places and a Core Image context in 60, so no feature shared caches
/// with another and every photo built a fresh context. This is the one device, the one
/// Core Image context per role, the one texture cache and the one precompiled kernel
/// library the app shares.
///
/// Each feature still makes its own command queue (`makeCommandQueue`), so one feature's
/// command buffers never wait behind another's.
///
/// ENGV2GPU01: this public API is frozen for the S2 migration. Add, don't change.
public final class CameraGPUResources: @unchecked Sendable {
    public static let shared: CameraGPUResources? = CameraGPUResources()

    public let device: any MTLDevice
    /// The `.realtime` context. Kept as a property because most call sites want this one.
    public let ciContext: CIContext
    public let textureCache: CVMetalTextureCache

    private let backgroundContext: CIContext
    private let softwareContext: CIContext
    private let unmanagedColorContext: CIContext
    private let warmUpLock = NSLock()
    private var warmUpStarted = false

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
        backgroundContext = CIContext(mtlDevice: device, options: [
            .cacheIntermediates: false, .priorityRequestLow: true
        ])
        softwareContext = Self.makeSoftwareContext()
        unmanagedColorContext = CIContext(mtlDevice: device, options: [
            .cacheIntermediates: false, .workingColorSpace: NSNull(), .outputColorSpace: NSNull()
        ])
    }

    public func ciContext(_ role: CameraCIContextRole) -> CIContext {
        switch role {
        case .realtime: ciContext
        case .background: backgroundContext
        case .software: softwareContext
        case .unmanagedColor: unmanagedColorContext
        }
    }

    /// The shared context for `role`, or — only on a host without Metal — one CPU context
    /// per role. Never nil, so call sites need no fallback `CIContext(...)` of their own.
    public static func context(_ role: CameraCIContextRole) -> CIContext {
        if let shared { return shared.ciContext(role) }
        return CPUFallback.contexts[role] ?? CPUFallback.contexts[.software]!
    }

    public func makeCommandQueue(label: String) -> (any MTLCommandQueue)? {
        let queue = device.makeCommandQueue()
        queue?.label = label
        return queue
    }

    /// Wraps one plane of `pixelBuffer` as a Metal texture through the shared cache, without
    /// copying. Keep the returned `CVMetalTexture` alive until the GPU work that reads the
    /// texture completes.
    public func makeTexture(
        from pixelBuffer: CVPixelBuffer,
        pixelFormat: MTLPixelFormat,
        planeIndex: Int = 0
    ) -> (texture: any MTLTexture, backing: CVMetalTexture)? {
        let planar = CVPixelBufferGetPlaneCount(pixelBuffer) > 0
        let width = planar ? CVPixelBufferGetWidthOfPlane(pixelBuffer, planeIndex) : CVPixelBufferGetWidth(pixelBuffer)
        let height = planar ? CVPixelBufferGetHeightOfPlane(pixelBuffer, planeIndex) : CVPixelBufferGetHeight(pixelBuffer)
        var backing: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, pixelBuffer, nil,
            pixelFormat, width, height, planeIndex, &backing
        ) == kCVReturnSuccess,
            let backing,
            let texture = CVMetalTextureGetTexture(backing) else { return nil }
        return (texture, backing)
    }

    /// Releases cached textures nobody holds (memory warning, leaving the camera screen).
    public func flushTextureCache() {
        CVMetalTextureCacheFlush(textureCache, 0)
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

    /// Starts `warmUpKernels` once on a utility queue (call at launch). Later calls do
    /// nothing. `completion` gets the pipeline count or the compile error, off the main
    /// thread.
    public func warmUpKernelsInBackground(completion: (@Sendable (Result<Int, any Error>) -> Void)? = nil) {
        warmUpLock.lock()
        let first = !warmUpStarted
        warmUpStarted = true
        warmUpLock.unlock()
        guard first else { return }
        DispatchQueue.global(qos: .utility).async { [self] in
            let result = Result { try warmUpKernels() }
            completion?(result)
        }
    }

    private static func makeSoftwareContext() -> CIContext {
        CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true, .priorityRequestLow: true])
    }

    private enum CPUFallback {
        static let contexts: [CameraCIContextRole: CIContext] = [
            .realtime: CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true]),
            .background: makeSoftwareContext(),
            .software: makeSoftwareContext(),
            .unmanagedColor: CIContext(options: [
                .cacheIntermediates: false, .useSoftwareRenderer: true,
                .workingColorSpace: NSNull(), .outputColorSpace: NSNull()
            ])
        ]
    }
}
