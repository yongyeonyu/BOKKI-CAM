import Foundation

/// OMNASP1009: mix only PCM shared by the configured routes; bound a missing route's wait.
public enum AudioRouteMixWindow {
    public static func endFrame(routeEnds: [Int64?], maximumEnd: Int64,
                                origin: Int64, maximumLag: Int64, final: Bool) -> Int64 {
        guard !final, !routeEnds.isEmpty else { return maximumEnd }
        let earliest = routeEnds.map { $0 ?? origin }.min() ?? maximumEnd
        // A disconnected input must not block finishing or grow the buffer forever.
        return maximumEnd - earliest >= maximumLag ? maximumEnd : min(earliest, maximumEnd)
    }
}
