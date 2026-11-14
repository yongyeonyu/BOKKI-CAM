import Foundation

/// RFTOP1013A: photo and video queues share the retry contract, while each
/// queue owns its counters. Reserving an attempt happens before suspension.
public struct CaptureProcessingRetryState<Key: Hashable & Sendable>: Sendable {
    public struct Attempt: Equatable, Sendable {
        public let number: Int
        public var delaySeconds: Int { 2 * number }
    }

    public static var maximumAttempts: Int { 3 }
    private var attempts: [Key: Int] = [:]

    public init() {}

    public func count(for key: Key) -> Int { attempts[key, default: 0] }

    public func canRetry(_ key: Key) -> Bool { count(for: key) < Self.maximumAttempts }

    public mutating func reserveAttempt(for key: Key) -> Attempt? {
        guard canRetry(key) else { return nil }
        let number = count(for: key) + 1
        attempts[key] = number
        return Attempt(number: number)
    }

    public mutating func reset(_ key: Key) { attempts[key] = nil }

    public static func failureStage(after attempts: Int) -> String {
        attempts < maximumAttempts ? "Retrying (\(attempts)/\(maximumAttempts))" : "Failed"
    }
}

// MARK: - AUDIT1113 B1: a job that kills the process must not run again on every launch

/// AUDIT1113 B1: what survives a process death about one queued job's processing. It lives in a small sidecar next to
/// the job's own manifest or journal, so an older manifest/journal never has to change shape and a manifest rewrite
/// by a stage that loaded it earlier cannot erase the marker. Every field decodes with a default.
public struct CaptureProcessingAttemptRecord: Codable, Equatable, Sendable {
    /// Processing starts since the record was created or a manual retry reset it.
    public var attempts: Int
    /// Starts that ended with the process dying (marker still set at a later launch).
    public var interruptions: Int
    /// "Started, not finished": the launch that started the run in progress. nil when no run is in progress.
    public var inFlightLaunchID: String?
    public var startedAt: Date?
    /// When the job was last parked, for diagnostics.
    public var parkedAt: Date?

    public init(attempts: Int = 0, interruptions: Int = 0, inFlightLaunchID: String? = nil,
                startedAt: Date? = nil, parkedAt: Date? = nil) {
        self.attempts = max(0, attempts)
        self.interruptions = max(0, interruptions)
        self.inFlightLaunchID = inFlightLaunchID
        self.startedAt = startedAt
        self.parkedAt = parkedAt
    }

    private enum CodingKeys: String, CodingKey { case attempts, interruptions, inFlightLaunchID, startedAt, parkedAt }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            attempts: (try? values.decodeIfPresent(Int.self, forKey: .attempts)) ?? 0,
            interruptions: (try? values.decodeIfPresent(Int.self, forKey: .interruptions)) ?? 0,
            inFlightLaunchID: try? values.decodeIfPresent(String.self, forKey: .inFlightLaunchID),
            startedAt: try? values.decodeIfPresent(Date.self, forKey: .startedAt),
            parkedAt: try? values.decodeIfPresent(Date.self, forKey: .parkedAt))
    }
}

public enum CaptureProcessingAttemptDecision: Equatable, Sendable {
    case run
    /// Not run automatically again: kept, shown as failed, and run only when the user retries it.
    case park
}

/// AUDIT1113 B1: the pure part of the crash guard. The queues persist `CaptureProcessingAttemptRecord` with
/// `CaptureProcessingAttemptStore`; this type only decides.
public enum CaptureProcessingCrashGuard {
    /// After this many runs that ended in a process death, the job is parked.
    public static let maximumInterruptedAttempts = 2

    /// One value per process. A marker carrying another launch's ID was left by a process that died mid-run.
    public static let currentLaunchID = UUID().uuidString

    /// Accounts for a marker left by an earlier launch and decides whether this launch may run the job.
    /// A launch that died for an unrelated reason (the user swiped the app away, iOS reclaimed it while suspended)
    /// while this job happened to be running also counts as an interruption. That is accepted: the cost is one
    /// manual Retry, and telling those deaths apart from a crash the job caused is not possible from the next launch.
    public static func evaluate(_ record: CaptureProcessingAttemptRecord, launchID: String = currentLaunchID)
        -> (record: CaptureProcessingAttemptRecord, decision: CaptureProcessingAttemptDecision, interruptedNow: Bool) {
        var updated = record
        var interruptedNow = false
        if let marker = record.inFlightLaunchID, marker != launchID {
            updated.interruptions += 1
            updated.inFlightLaunchID = nil
            updated.startedAt = nil
            interruptedNow = true
        }
        return (updated, isParked(updated) ? .park : .run, interruptedNow)
    }

    public static func isParked(_ record: CaptureProcessingAttemptRecord) -> Bool {
        record.interruptions >= maximumInterruptedAttempts
    }

    /// The record to persist right before processing starts.
    public static func begin(_ record: CaptureProcessingAttemptRecord, launchID: String = currentLaunchID,
                             now: Date = Date()) -> CaptureProcessingAttemptRecord {
        var updated = record
        updated.attempts += 1
        updated.inFlightLaunchID = launchID
        updated.startedAt = now
        return updated
    }

    /// The record to persist when processing ended in a way the code caught (success, error or cancellation).
    public static func finish(_ record: CaptureProcessingAttemptRecord) -> CaptureProcessingAttemptRecord {
        var updated = record
        updated.inFlightLaunchID = nil
        updated.startedAt = nil
        return updated
    }

    /// The record after the user asked for the job again (Retry / Start / Finish).
    public static func resetForManualRetry() -> CaptureProcessingAttemptRecord { CaptureProcessingAttemptRecord() }
}

/// AUDIT1113 B1: the sidecar file. Written atomically (write to a temporary file, then rename).
public enum CaptureProcessingAttemptStore {
    public static let fileName = "processing-attempts.json"

    public static func url(in directory: URL) -> URL { directory.appendingPathComponent(fileName) }

    /// A missing or unreadable sidecar reads as a fresh record (older jobs have none).
    public static func read(in directory: URL) -> CaptureProcessingAttemptRecord {
        guard let data = try? Data(contentsOf: url(in: directory)) else { return CaptureProcessingAttemptRecord() }
        return decode(data) ?? CaptureProcessingAttemptRecord()
    }

    public static func decode(_ data: Data) -> CaptureProcessingAttemptRecord? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CaptureProcessingAttemptRecord.self, from: data)
    }

    public static func encode(_ record: CaptureProcessingAttemptRecord) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(record)
    }

    public static func write(_ record: CaptureProcessingAttemptRecord, in directory: URL) throws {
        try encode(record).write(to: url(in: directory), options: .atomic)
    }

    public static func remove(in directory: URL) {
        try? FileManager.default.removeItem(at: url(in: directory))
    }
}
