import CoreGraphics
import CoreImage
import Foundation
import Metal

/// RELFIX1123 (user: a 4K take keeps its resolution; 24 and 48 MP stills take the cinema techniques): the full-size
/// step of `CameraCinemaProcessor`'s reduced path, as a Core Image processor kernel so the picture never needs a
/// full-size half-float buffer of its own and a take pays no extra GPU wait: Core Image draws it, tile by tile when
/// the picture is large, in the render that writes the frame or the still. Kernel: `cinemaComposite`.
///
/// Inputs: the full-size picture (in its own encoding), then optionally the layers' result and the reduced copy they
/// started from (both at the origin, `Plan.layerSize`). Needs a Metal-backed context: a CPU context cannot draw it
/// and its render fails (the caller keeps its own picture).
final class CameraCinemaCompositeKernel: CIImageProcessorKernel {
    struct Failure: Error {}

    /// What the composite draws; `arguments` is what `apply` takes.
    struct Plan {
        var canvas: CGRect
        /// nil when no layer was drawn (the print alone).
        var layerSize: CGSize?
        var keepInAlpha = false
        /// The anamorphic lens warp and fringe and the scope guide's bars, as `CameraAnamorphic.encode` draws them.
        var lensWarp: Float = 0, lensFringe: Float = 0, aspect: Float = 1, visibleHalf: Float = 0.5, barDarkness: Float = 0
        /// The print's curve, split tone and bleach bypass, as `CameraCinemaPrint.encode` passes them.
        var print: (Float, Float, Float) = (0, 0, 0)

        init(canvas: CGRect) { self.canvas = canvas }

        /// The same numbers `CameraAnamorphic.encode` gives `cinemaAnamorphic`; kept in step with it.
        mutating func setLens(_ value: CameraAnamorphic, load: CameraCinemaLoad, aspect: Double) {
            let on = value.drawsLens && load < .minimal
            let strength = value.intensity
            lensWarp = on && load == .full ? Float(0.016 * value.edgeDistortion * strength) : 0
            lensFringe = on && load == .full ? Float(0.005 * value.chromaticAberration * strength) : 0
            self.aspect = Float(aspect)
            visibleHalf = value.scope == .guide ? Float(min(0.5, 0.5 * aspect / CameraAnamorphic.scopeAspect)) : 0.5
            barDarkness = value.scope == .guide ? 0.88 : 0
        }

        /// How far the lens moves a pixel at most, in full-size pixels, plus the bilinear footprint.
        var margin: Double {
            0.5 * Double(abs(lensWarp) + abs(lensFringe)) * Double(max(canvas.width, canvas.height)) + 2
        }

        var arguments: [String: Any] {
            let size = layerSize ?? .zero
            let values: [Float] = [layerSize == nil ? 0 : 1, keepInAlpha ? 1 : 0, lensWarp, lensFringe, aspect, visibleHalf,
                                   barDarkness, print.0, print.1, print.2, Float(size.width), Float(size.height)]
            return ["p": values.map { NSNumber(value: $0) }, "canvas": CIVector(cgRect: canvas),
                    "low": CIVector(x: size.width, y: size.height), "margin": NSNumber(value: margin)]
        }
    }

    override class var outputFormat: CIFormat { .RGBAh }

    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAh }

    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        if input == 0 {
            let margin = CGFloat((arguments?["margin"] as? NSNumber)?.doubleValue ?? 2)
            return outputRect.insetBy(dx: -margin, dy: -margin)
        }
        // The layers are small: the whole of each, whatever tile is drawn.
        guard let low = arguments?["low"] as? CIVector else { return outputRect }
        return CGRect(x: 0, y: 0, width: low.x, height: low.y)
    }

    override class func process(with inputs: [any CIImageProcessorInput]?, arguments: [String: Any]?,
                                output: any CIImageProcessorOutput) throws {
        guard let gpu = CameraCinemaGPU.shared, let inputs, let full = inputs.first, let fullTexture = full.metalTexture,
              let target = output.metalTexture, (target.device as AnyObject) === (gpu.device as AnyObject),
              let commands = output.metalCommandBuffer, let pipeline = gpu.pipeline("cinemaComposite"),
              let canvas = arguments?["canvas"] as? CIVector,
              let tail = (arguments?["p"] as? [NSNumber])?.map(\.floatValue), tail.count == 12 else { throw Failure() }
        let hasLayers = tail[0] > 0.5 && inputs.count >= 3
        let layer = hasLayers ? inputs[1] : full, before = hasLayers ? inputs[2] : full
        guard let layerTexture = layer.metalTexture, let beforeTexture = before.metalTexture else { throw Failure() }
        func rect(_ r: CGRect) -> [Float] { [Float(r.minX), Float(r.minY), Float(r.width), Float(r.height)] }
        var values = rect(output.region) + rect(full.region) + rect(before.region)
            + [Float(canvas.x), Float(canvas.y), Float(canvas.z), Float(canvas.w)] + tail
        if !hasLayers { values[16] = 0 }
        guard let encoder = commands.makeComputeCommandEncoder() else { throw Failure() }
        encoder.setComputePipelineState(pipeline)
        for (index, texture) in [fullTexture, layerTexture, beforeTexture, target].enumerated() {
            encoder.setTexture(texture, index: index)
        }
        values.withUnsafeMutableBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.dispatchThreads(MTLSize(width: target.width, height: target.height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
    }
}
