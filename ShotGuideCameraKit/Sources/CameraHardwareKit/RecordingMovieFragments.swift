@preconcurrency import AVFoundation
import CoreMedia

/// AUDIT1113 (A1): every real-time `AVAssetWriter` the app owns writes QuickTime movie
/// fragments, so a take whose writer never finishes (crash, memory kill, power loss,
/// disk full, media-services reset) still opens and plays up to its last complete
/// fragment instead of losing the whole file to a missing `moov`.
///
/// Measured on macOS 26 / AVFoundation (see `RecordingMovieFragmentsTests`): a fragmented
/// writer that finishes normally rewrites the file in place into an ordinary movie
/// (`ftyp, wide, mdat, moov`; `AVAsset.containsFragments == false`), with the same
/// duration, tracks and finish latency as an unfragmented one. Later stages (Photos,
/// LUT grade, PiP composition, segment merge, `AVAssetExportSession`) therefore read the
/// same kind of file as before. Only an abandoned file is fragmented.
public enum RecordingMovieFragments {
    /// Real-time capture interval in media (= wall) seconds. Apple's capture output uses 10 s;
    /// 5 s halves the worst-case loss. A fragment only adds one small `moof` sample table
    /// (a few KB per 5 s at 60 fps) to the `mdat` stream the writer already writes
    /// sequentially, negligible against 4K60 HEVC (tens of MB per 5 s) on internal flash.
    /// The header's "10 s or greater" advice is for external storage devices only.
    public static let realTimeIntervalSeconds: Double = 5

    public static var realTimeInterval: CMTime {
        CMTime(seconds: realTimeIntervalSeconds, preferredTimescale: 600)
    }

    /// The first fragment carries the movie header (`moov`); until it is written nothing is
    /// playable. Writing it after 1 s keeps a 1-5 s take that is killed from being lost whole
    /// (measured: a 4 s take killed with a 5 s initial fragment had no `moov`; with 1 s it
    /// plays 1 s).
    public static let initialIntervalSeconds: Double = 1

    /// Time-lapse fragments are counted in MEDIA time, while one media frame stands for
    /// `captureIntervalSeconds` of real time. Bound the real time lost to the same 5 s as the
    /// real-time writers; at capture intervals of 5 s and longer this becomes one fragment per
    /// frame (never shorter than one frame).
    public static func timeLapseInterval(captureIntervalSeconds: Double, playbackFrameRate: Double) -> CMTime {
        let frameRate = playbackFrameRate.isFinite && playbackFrameRate >= 1 ? playbackFrameRate : 30
        let capture = captureIntervalSeconds.isFinite && captureIntervalSeconds > 0 ? captureIntervalSeconds : 1
        let frameDuration = 1 / frameRate
        let framesPerBound = max(1, (realTimeIntervalSeconds / capture).rounded(.down))
        let timescale = CMTimeScale(max(600, Int32(frameRate.rounded()) * 20))
        return CMTime(seconds: framesPerBound * frameDuration, preferredTimescale: timescale)
    }

    /// File types whose writer supports `movieFragmentInterval`. WAV stems have no fragments.
    public static func supportsFragments(_ fileType: AVFileType) -> Bool {
        fileType == .mov || fileType == .mp4 || fileType == .m4v
    }

    /// Call before `startWriting()`. Leaves other writer properties alone; no app writer sets
    /// `shouldOptimizeForNetworkUse`, segmented output or `movieTimeScale`.
    public static func apply(to writer: AVAssetWriter, interval: CMTime = realTimeInterval) {
        guard writer.status == .unknown, supportsFragments(writer.outputFileType),
              interval.isNumeric, interval.seconds > 0 else { return }
        writer.movieFragmentInterval = interval
        let initial = CMTime(seconds: initialIntervalSeconds, preferredTimescale: 600)
        if CMTimeCompare(initial, interval) < 0 { writer.initialMovieFragmentInterval = initial }
    }
}
