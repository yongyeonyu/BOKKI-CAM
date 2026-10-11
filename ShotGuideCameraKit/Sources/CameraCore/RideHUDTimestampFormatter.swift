import Foundation

// PERF1011A1: HUD frames share one formatter and one second of rendered text.
// A timezone/UTC-offset change also invalidates the text (including DST).
public final class RideHUDTimestampFormatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter: DateFormatter
    private var lastSecond: Double?
    private var lastZone: String?
    private var lastOffset: Int?
    private var text = ""

    public init() {
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
    }

    public func string(from date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let second = floor(date.timeIntervalSince1970)
        let zone = timeZone.identifier
        let offset = timeZone.secondsFromGMT(for: date)
        return lock.withLock {
            if second == lastSecond, zone == lastZone, offset == lastOffset { return text }
            if zone != lastZone || offset != lastOffset { formatter.timeZone = timeZone }
            text = formatter.string(from: date)
            lastSecond = second
            lastZone = zone
            lastOffset = offset
            return text
        }
    }
}
