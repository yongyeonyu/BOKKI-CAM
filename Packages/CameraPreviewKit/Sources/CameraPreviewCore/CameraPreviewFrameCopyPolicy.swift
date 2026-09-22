import Foundation

public enum CameraPreviewFrameCopyPolicy: Equatable, Sendable {
    case fullRate
    case thermalLimitedPreview

    public func shouldCopyBuffer(
        isAppOwnedBuffer: Bool,
        cadence: CameraPreviewProcessingCadence,
        at uptime: TimeInterval,
        activeCadence: inout CameraPreviewProcessingCadence?,
        nextEligibleUptime: inout TimeInterval?
    ) -> Bool {
        guard self == .thermalLimitedPreview, !isAppOwnedBuffer else { return true }
        if activeCadence != cadence {
            activeCadence = cadence
            nextEligibleUptime = nil
        }
        return cadence.acceptsFrame(
            at: uptime,
            nextEligibleUptime: &nextEligibleUptime
        )
    }
}
