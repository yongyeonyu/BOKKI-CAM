import Foundation

/// 녹화 경과 시간 계산기 — UXOPT03.
///
/// 기존 구현은 0.25초 타이머가 틱마다 `recordingDuration += 0.25`를 수행했다.
/// 메인 스레드가 바쁘거나 런루프가 트래킹 모드(스크롤·드래그)에 들어가면 틱이 유실되고,
/// 유실분은 다시 계산되지 않아 표시가 실제보다 느려졌다.
/// 저장본 메타데이터는 asset readback을 쓰므로 **화면과 저장본이 서로 다른 시간을 말했다.**
///
/// 이 타입은 "언제 시작했는가"만 기억하고, 표시할 때 현재 시각으로 계산한다.
/// 틱 수와 무관하므로 유실이 누적되지 않는다.
///
/// 사용 규칙:
/// - 녹화 시작: `reset(at:)`
/// - 일시정지: `pause(at:)`
/// - 재개: `resume(at:)`
/// - 표시 갱신: `elapsed(at:)` (타이머 주기는 표시 주기일 뿐, 정확도와 무관)
///
/// 시각은 `ProcessInfo.processInfo.systemUptime`처럼 **단조 증가** 값을 넣는다.
/// `Date()`는 사용자가 시각을 바꾸거나 NTP 보정이 일어나면 뒤로 갈 수 있다.
public struct RecordingElapsedClock: Equatable, Sendable {
    /// 이전 구간들의 누적 시간.
    private var accumulated: TimeInterval
    /// 현재 구간 시작 시각. 일시정지·정지 상태에서는 nil.
    private var runStart: TimeInterval?

    public init() {
        accumulated = 0
        runStart = nil
    }

    public var isRunning: Bool { runStart != nil }

    /// 현재 구간 이전까지의 누적 시간(일시정지 구간 포함, 진행 중 구간 제외).
    public var accumulatedBeforeCurrentRun: TimeInterval { accumulated }

    /// 새 녹화 시작. 누적을 버리고 지금부터 센다.
    public mutating func reset(at now: TimeInterval) {
        accumulated = 0
        runStart = now
    }

    /// 일시정지. 이미 멈춰 있으면 아무 일도 하지 않는다(중복 호출 안전).
    public mutating func pause(at now: TimeInterval) {
        guard let start = runStart else { return }
        accumulated += max(0, now - start)
        runStart = nil
    }

    /// 재개. 이미 진행 중이면 아무 일도 하지 않는다(중복 호출 안전).
    public mutating func resume(at now: TimeInterval) {
        guard runStart == nil else { return }
        runStart = now
    }

    /// 정지. 마지막 구간을 누적에 확정한다.
    public mutating func stop(at now: TimeInterval) {
        pause(at: now)
    }

    /// `now` 기준 경과 시간. 시계가 뒤로 가도 음수를 반환하지 않는다.
    public func elapsed(at now: TimeInterval) -> TimeInterval {
        guard let start = runStart else { return max(0, accumulated) }
        return max(0, accumulated + max(0, now - start))
    }
}
