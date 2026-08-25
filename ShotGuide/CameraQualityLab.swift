import CoreImage
import CoreVideo
import Foundation

enum CameraQualityLabLifecycle: String, Codable, Hashable {
    case disabled
    case enabled
    case recording
    case exported
    case deleting
}

struct CameraQualityEvidenceSummary: Codable, Equatable {
    let schemaVersion: Int
    let sessionIdentifier: UUID?
    let recordCount: Int
    let lifecycle: CameraQualityLabLifecycle
}

/// Local-only quality evidence storage. Nothing is recorded unless the caller
/// explicitly enables opt-in, and this type has no network or CloudKit code.
final class CameraQualityLab {
    private let fileManager: FileManager
    private let context: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let lock = NSLock()
    private let rootURL: URL
    private var optedIn = false
    private var sessionIdentifier: UUID?
    private var recordCount = 0
    private var lifecycle: CameraQualityLabLifecycle = .disabled

    init(
        rootURL: URL? = nil,
        fileManager: FileManager = .default,
        context: CIContext = CIContext(options: [.cacheIntermediates: false])
    ) {
        self.fileManager = fileManager
        self.context = context
        self.rootURL = rootURL ?? Self.defaultRootURL(fileManager: fileManager)
    }

    /// The default is false. Call this only as the result of a visible,
    /// deliberate user action in a quality-testing screen.
    var isOptedIn: Bool {
        lock.lock()
        defer { lock.unlock() }
        return optedIn
    }

    var currentLifecycle: CameraQualityLabLifecycle {
        lock.lock()
        defer { lock.unlock() }
        return lifecycle
    }

    var evidenceSummary: CameraQualityEvidenceSummary {
        lock.lock()
        defer { lock.unlock() }
        return CameraQualityEvidenceSummary(
            schemaVersion: 1,
            sessionIdentifier: sessionIdentifier,
            recordCount: recordCount,
            lifecycle: lifecycle
        )
    }

    func setOptIn(_ enabled: Bool) {
        lock.lock()
        optedIn = enabled
        if enabled {
            sessionIdentifier = sessionIdentifier ?? UUID()
            lifecycle = .enabled
        } else {
            lifecycle = .disabled
            sessionIdentifier = nil
        }
        lock.unlock()
    }

    /// Stores two JPEG representations and one JSON sidecar under Application
    /// Support. Returns nil when opt-in is disabled, without touching disk.
    @discardableResult
    func record(
        original pixelBuffer: CVPixelBuffer,
        processed result: FrameProcessingResult,
        metrics: CameraQualityMetrics? = nil
    ) throws -> URL? {
        lock.lock()
        let enabled = optedIn
        if enabled {
            sessionIdentifier = sessionIdentifier ?? UUID()
            lifecycle = .recording
        }
        lock.unlock()
        guard enabled else { return nil }

        defer {
            lock.lock()
            lifecycle = optedIn ? .enabled : .disabled
            lock.unlock()
        }

        guard let originalData = jpegData(from: CIImage(cvPixelBuffer: pixelBuffer)),
              let processedData = jpegData(from: result.image) else {
            throw CameraQualityLabError.unableToEncodeImage
        }

        let recordURL = rootURL.appendingPathComponent(result.metadata.identifier.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: recordURL, withIntermediateDirectories: true)
        try originalData.write(to: recordURL.appendingPathComponent("original.jpg"), options: [.atomic])
        try processedData.write(to: recordURL.appendingPathComponent("processed.jpg"), options: [.atomic])

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let metadata = try encoder.encode(result.metadata)
        try metadata.write(to: recordURL.appendingPathComponent("metadata.json"), options: [.atomic])
        if let metrics {
            let metricsData = try encoder.encode(metrics)
            try metricsData.write(to: recordURL.appendingPathComponent("metrics.json"), options: [.atomic])
        }
        lock.lock()
        recordCount += 1
        lock.unlock()
        return recordURL
    }

    /// Returns a local file URL suitable for a user-selected share/export
    /// flow. It does not upload or copy data outside Application Support.
    func exportURL() -> URL? {
        guard fileManager.fileExists(atPath: rootURL.path) else { return nil }
        lock.lock()
        lifecycle = optedIn ? .exported : .disabled
        lock.unlock()
        return rootURL
    }

    func deleteAll() throws {
        guard fileManager.fileExists(atPath: rootURL.path) else { return }
        lock.lock()
        lifecycle = .deleting
        lock.unlock()
        try fileManager.removeItem(at: rootURL)
        lock.lock()
        recordCount = 0
        lifecycle = optedIn ? .enabled : .disabled
        lock.unlock()
    }

    func deleteRecord(identifier: UUID) throws {
        let recordURL = rootURL.appendingPathComponent(identifier.uuidString, isDirectory: true)
        guard fileManager.fileExists(atPath: recordURL.path) else { return }
        try fileManager.removeItem(at: recordURL)
        lock.lock()
        recordCount = max(0, recordCount - 1)
        lock.unlock()
    }

    private func jpegData(from image: CIImage) -> Data? {
        context.jpegRepresentation(of: image, colorSpace: colorSpace, options: [:])
    }

    private static func defaultRootURL(fileManager: FileManager) -> URL {
        let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        return applicationSupport
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("QualityLab", isDirectory: true)
    }
}

enum CameraQualityLabError: LocalizedError {
    case unableToEncodeImage

    var errorDescription: String? {
        switch self {
        case .unableToEncodeImage:
            return "The quality sample could not be encoded as a local image."
        }
    }
}
