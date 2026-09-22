import CameraContracts
import CoreGraphics
import Foundation

/// An orientation sample recorded for one shared-sensor take.
///
/// The source format and output cadence are fixed when recording starts;
/// orientation is the only value that may change while the take is running.
public struct DualAspectRecordingOrientationSample: Codable, Equatable, Sendable {
    public let timeSeconds: Double
    public let physicalOrientation: CameraPhysicalOrientation

    public init(timeSeconds: Double, physicalOrientation: CameraPhysicalOrientation) {
        self.timeSeconds = max(0, timeSeconds.isFinite ? timeSeconds : 0)
        self.physicalOrientation = physicalOrientation
    }
}

public struct DualAspectRecordingRotationTimeline: Codable, Equatable, Sendable {
    public let startPhysicalOrientation: CameraPhysicalOrientation
    public let samples: [DualAspectRecordingOrientationSample]

    public init(
        startPhysicalOrientation: CameraPhysicalOrientation,
        samples: [DualAspectRecordingOrientationSample] = []
    ) {
        self.startPhysicalOrientation = startPhysicalOrientation
        self.samples = samples
            .sorted { $0.timeSeconds < $1.timeSeconds }
    }

    public func physicalOrientation(at timeSeconds: Double) -> CameraPhysicalOrientation {
        let time = max(0, timeSeconds.isFinite ? timeSeconds : 0)
        var lowerBound = 0
        var upperBound = samples.count
        while lowerBound < upperBound {
            let midpoint = lowerBound + (upperBound - lowerBound) / 2
            if samples[midpoint].timeSeconds <= time {
                lowerBound = midpoint + 1
            } else {
                upperBound = midpoint
            }
        }
        guard lowerBound > 0 else { return startPhysicalOrientation }
        return samples[lowerBound - 1].physicalOrientation
    }

    public func rotationDegrees(
        at timeSeconds: Double,
        paneOrientation: CameraPhysicalOrientation,
        defaultPaneOrientation: CameraPhysicalOrientation
    ) -> Double {
        let current = physicalOrientation(at: timeSeconds)
        return DualAspectRecordingRotation.presentationDegrees(
            paneOrientation: paneOrientation,
            defaultPaneOrientation: defaultPaneOrientation,
            startPhysicalOrientation: startPhysicalOrientation,
            currentPhysicalOrientation: current
        )
    }
}

public struct DualAspectRecordingFramePlacement: Equatable, Sendable {
    public let frame: CGRect
    public let rotationDegrees: Double

    public init(frame: CGRect, rotationDegrees: Double) {
        self.frame = frame
        self.rotationDegrees = rotationDegrees
    }
}

public enum DualAspectRecordingRotation {
    public static func presentationDegrees(
        paneOrientation: CameraPhysicalOrientation,
        defaultPaneOrientation: CameraPhysicalOrientation,
        startPhysicalOrientation: CameraPhysicalOrientation,
        currentPhysicalOrientation: CameraPhysicalOrientation
    ) -> Double {
        let paneOffset = DualAspectFrameRotation.offset(
            orientation: paneOrientation,
            defaultOrientation: defaultPaneOrientation
        )
        let physicalDelta = DualAspectFrameRotation.offset(
            orientation: currentPhysicalOrientation,
            defaultOrientation: startPhysicalOrientation
        )
        return normalized(paneOffset - physicalDelta)
    }

    /// Returns the centered aspect-fit bounds for a frame in a fixed output
    /// canvas. The unused area is intentionally left for the caller to fill
    /// with black; no crop or file split is implied by an orientation change.
    public static func aspectFitPlacement(
        sourceSize: CGSize,
        canvasSize: CGSize,
        rotationDegrees: Double,
        mirrored: Bool = false
    ) -> DualAspectRecordingFramePlacement {
        guard sourceSize.width > 0, sourceSize.height > 0,
              canvasSize.width > 0, canvasSize.height > 0 else {
            return DualAspectRecordingFramePlacement(frame: .zero, rotationDegrees: 0)
        }
        let radians = CGFloat(normalized(rotationDegrees) * .pi / 180)
        let cosine = abs(cos(radians))
        let sine = abs(sin(radians))
        let rotatedWidth = cosine * sourceSize.width + sine * sourceSize.height
        let rotatedHeight = sine * sourceSize.width + cosine * sourceSize.height
        let scale = min(
            canvasSize.width / max(rotatedWidth, 1),
            canvasSize.height / max(rotatedHeight, 1)
        )
        let frame = CGRect(
            x: (canvasSize.width - rotatedWidth * scale) / 2,
            y: (canvasSize.height - rotatedHeight * scale) / 2,
            width: rotatedWidth * scale,
            height: rotatedHeight * scale
        )
        return DualAspectRecordingFramePlacement(
            frame: frame,
            rotationDegrees: mirrored ? -normalized(rotationDegrees) : normalized(rotationDegrees)
        )
    }

    private static func normalized(_ degrees: Double) -> Double {
        let value = degrees.isFinite ? degrees.truncatingRemainder(dividingBy: 360) : 0
        return value < 0 ? value + 360 : value
    }
}
