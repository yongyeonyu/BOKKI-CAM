/// CINALB1006: local decoding/preparation is distinct from an actual Photos
/// download. Only a Photos cloud-only result or download progress establishes it.
public enum PhotoLibraryLoadPhase: Equatable, Sendable {
    case idle
    case preparing
    case downloading(progress: Double?)
    case requiresDownload
    case loaded
    case failed(String)
    case cancelled

    public var isLoading: Bool {
        switch self {
        case .preparing, .downloading: true
        default: false
        }
    }

    public var canReuseRequest: Bool {
        isLoading || self == .loaded
    }

    public static func downloadProgress(_ value: Double) -> Self {
        .downloading(progress: value.isFinite ? min(1, max(0, value)) : nil)
    }
}
