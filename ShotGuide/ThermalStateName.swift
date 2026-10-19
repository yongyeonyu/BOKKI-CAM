import Foundation

// RFTOP1019A: single diagnostic name for ProcessInfo.ThermalState (was copied in
// CameraDiagnostics twice and CameraCaptureController once).
extension ProcessInfo.ThermalState {
    var shotGuideName: String {
        switch self {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}
