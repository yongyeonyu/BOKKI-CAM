import CoreGraphics
import Foundation

// UIFMT1020E: the sensor table behind the Video format menu. Aspect ratio, resolution and frame rate
// filter each other: a value the user pins in one list narrows the other two lists to the combinations
// that exist on the camera's real sensors, and tapping a pinned value again releases the pin.
struct VideoFormatTable: Equatable {
    struct Row: Hashable {
        let width: Int
        let height: Int
        let frameRate: Double

        var resolution: CaptureVideoResolution { CaptureVideoResolution(width: width, height: height) }
        var pixels: Int { width * height }
    }

    struct Pins: Equatable {
        var aspect: CameraAspectRatio?
        var resolution: CaptureVideoResolution?
        var frameRate: Double?
    }

    let rows: [Row]

    init(options: [DualCaptureVideoOption]) {
        rows = Array(Set(options.map { Row(width: $0.width, height: $0.height, frameRate: $0.frameRate) }))
    }

    init(rows: [Row]) { self.rows = rows }

    // MARK: matching

    static func sameRaster(_ a: CaptureVideoResolution, width: Int, height: Int) -> Bool {
        max(a.width, a.height) == max(width, height) && min(a.width, a.height) == min(width, height)
    }

    private static func sameRate(_ a: Double, _ b: Double) -> Bool { Int(a.rounded()) == Int(b.rounded()) }

    private func matching(aspect: CameraAspectRatio?, resolution: CaptureVideoResolution?, frameRate: Double?) -> [Row] {
        rows.filter { row in
            if let resolution, !Self.sameRaster(resolution, width: row.width, height: row.height) { return false }
            if let frameRate, !Self.sameRate(frameRate, row.frameRate) { return false }
            if let aspect, !VideoCombinationFormatPolicy.isNativeAspect(width: row.width, height: row.height, aspect: aspect) {
                return false
            }
            return true
        }
    }

    /// Rows for the pinned aspect/resolution/rate; a pinned aspect with no native raster on this camera
    /// (for example 1:1) is cropped from any raster, so it then stops narrowing the rows.
    private func rowsAllowing(aspect: CameraAspectRatio?, resolution: CaptureVideoResolution?, frameRate: Double?) -> [Row] {
        let strict = matching(aspect: aspect, resolution: resolution, frameRate: frameRate)
        if !strict.isEmpty || aspect == nil { return strict }
        return matching(aspect: nil, resolution: resolution, frameRate: frameRate)
    }

    // MARK: lists

    func resolutions(pins: Pins) -> [CaptureVideoResolution] {
        let list = rowsAllowing(aspect: pins.aspect, resolution: nil, frameRate: pins.frameRate).map(\.resolution)
        return Array(CaptureVideoResolution.sortedUnique(list).reversed())
    }

    func frameRates(pins: Pins) -> [Double] {
        let rates = rowsAllowing(aspect: pins.aspect, resolution: pins.resolution, frameRate: nil).map(\.frameRate)
        return Array(Set(rates)).sorted(by: >)
    }

    /// Aspect ratios that exist for the pinned resolution / frame rate. Without those pins every aspect is
    /// offered, because any raster can be cropped to it.
    func aspects(pins: Pins, including current: CameraAspectRatio) -> [CameraAspectRatio] {
        guard pins.resolution != nil || pins.frameRate != nil else { return CameraAspectRatio.allCases }
        let candidates = matching(aspect: nil, resolution: pins.resolution, frameRate: pins.frameRate)
        let available = CameraAspectRatio.allCases.filter { aspect in
            aspect == current || candidates.contains {
                VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: aspect)
            }
        }
        return available
    }

    // MARK: selection after a tap

    struct Selection: Equatable {
        var resolution: CaptureVideoResolution
        var frameRate: Double
        var aspect: CameraAspectRatio
    }

    private func best(of candidates: [Row]) -> Row? {
        candidates.max {
            $0.pixels == $1.pixels ? $0.frameRate < $1.frameRate : $0.pixels < $1.pixels
        }
    }

    /// The aspect to record with: the current one while the raster has it, otherwise the raster's own.
    private func aspect(for row: Row, current: CameraAspectRatio, cropAllowed: Bool) -> CameraAspectRatio {
        if cropAllowed { return current }
        if VideoCombinationFormatPolicy.isNativeAspect(width: row.width, height: row.height, aspect: current) { return current }
        return CameraAspectRatio.allCases.first {
            VideoCombinationFormatPolicy.isNativeAspect(width: row.width, height: row.height, aspect: $0)
        } ?? current
    }

    func selecting(aspect newAspect: CameraAspectRatio, current: Selection) -> Selection {
        let native = matching(aspect: newAspect, resolution: nil, frameRate: nil)
        guard !native.isEmpty else {
            // No native raster: the take is cropped from the current one.
            return Selection(resolution: current.resolution, frameRate: current.frameRate, aspect: newAspect)
        }
        let sameResolution = native.filter { Self.sameRaster(current.resolution, width: $0.width, height: $0.height) }
        if !sameResolution.isEmpty {
            let rate = sameResolution.first { Self.sameRate($0.frameRate, current.frameRate) }?.frameRate
                ?? sameResolution.map(\.frameRate).max() ?? current.frameRate
            return Selection(resolution: current.resolution, frameRate: rate, aspect: newAspect)
        }
        guard let row = best(of: native) else {
            return Selection(resolution: current.resolution, frameRate: current.frameRate, aspect: newAspect)
        }
        return Selection(resolution: row.resolution, frameRate: row.frameRate, aspect: newAspect)
    }

    func selecting(resolution newResolution: CaptureVideoResolution, current: Selection) -> Selection {
        let candidates = matching(aspect: nil, resolution: newResolution, frameRate: nil)
        guard let anyRow = candidates.first else { return current }
        let rate = candidates.first { Self.sameRate($0.frameRate, current.frameRate) }?.frameRate
            ?? candidates.map(\.frameRate).max() ?? current.frameRate
        return Selection(resolution: newResolution, frameRate: rate,
                         aspect: aspect(for: anyRow, current: current.aspect, cropAllowed: false))
    }

    func selecting(frameRate newRate: Double, current: Selection) -> Selection {
        let candidates = matching(aspect: nil, resolution: nil, frameRate: newRate)
        guard !candidates.isEmpty else { return current }
        let kept = candidates.first { Self.sameRaster(current.resolution, width: $0.width, height: $0.height) }
        let nativeToAspect = candidates.filter {
            VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: current.aspect)
        }
        guard let row = kept ?? best(of: nativeToAspect.isEmpty ? candidates : nativeToAspect) else { return current }
        return Selection(resolution: row.resolution, frameRate: newRate,
                         aspect: aspect(for: row, current: current.aspect, cropAllowed: kept != nil))
    }
}
