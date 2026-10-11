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

    // CINALB1006: local Cinematic preparation can report progress too. A
    // request that cannot download must never be presented as an iCloud transfer.
    public static func requestProgress(_ value: Double, networkAllowed: Bool) -> Self {
        networkAllowed ? downloadProgress(value) : .preparing
    }
}

/// RVWFIX1006: only forward, finite download progress extends request activity.
/// Use monotonic uptime so a wall-clock change cannot abort an active transfer.
public struct PhotoLibraryRequestActivity: Sendable {
    public private(set) var lastActivity: Double
    private var greatestProgress = 0.0

    public init(startedAt uptime: Double) {
        lastActivity = uptime
    }

    public mutating func recordProgress(_ progress: Double, at uptime: Double) {
        guard progress.isFinite, (0...1).contains(progress), progress > greatestProgress,
              uptime.isFinite, uptime >= lastActivity else { return }
        greatestProgress = progress
        lastActivity = uptime
    }

    public func remainingTime(at uptime: Double, timeout: Double) -> Double {
        max(0, timeout - max(0, uptime - lastActivity))
    }
}
