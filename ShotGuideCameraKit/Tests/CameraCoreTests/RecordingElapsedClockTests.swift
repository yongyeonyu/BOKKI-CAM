import XCTest
@testable import CameraCore

/// UXOPT03 — 녹화 경과 시간은 틱 수가 아니라 시계를 따라가야 한다.
///
/// 기존 구현(0.25초 타이머 누적)은 틱 유실 시 표시가 실제보다 느려졌고,
/// 저장본 메타데이터(asset readback)와 화면이 서로 다른 시간을 말했다.
final class RecordingElapsedClockTests: XCTestCase {

    func testElapsedFollowsWallClockNotTickCount() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 100)
        // 틱이 한 번도 오지 않아도 600초가 지났으면 600초다.
        XCTAssertEqual(clock.elapsed(at: 700), 600, accuracy: 0.0001)
    }

    func testPauseFreezesElapsed() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 0)
        clock.pause(at: 10)
        XCTAssertEqual(clock.elapsed(at: 10), 10, accuracy: 0.0001)
        XCTAssertEqual(clock.elapsed(at: 60), 10, accuracy: 0.0001, "일시정지 중에는 시간이 흐르면 안 된다")
    }

    func testResumeContinuesInsteadOfRestarting() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 0)
        clock.pause(at: 10)
        clock.resume(at: 60)
        XCTAssertEqual(clock.elapsed(at: 70), 20, accuracy: 0.0001, "재개는 누적을 이어야 한다(00:00으로 돌아가면 회귀)")
        XCTAssertEqual(clock.elapsed(at: 100), 50, accuracy: 0.0001)
    }

    func testMultiplePauseCyclesAccumulate() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 0)
        clock.pause(at: 5)      // 5
        clock.resume(at: 15)
        clock.pause(at: 20)     // +5 = 10
        clock.resume(at: 30)
        XCTAssertEqual(clock.elapsed(at: 40), 20, accuracy: 0.0001)
    }

    func testOutOfOrderTimestampsNeverProduceNegativeElapsed() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 100)
        XCTAssertEqual(clock.elapsed(at: 50), 0, accuracy: 0.0001)

        clock.pause(at: 50) // 시작보다 이른 시각
        XCTAssertEqual(clock.elapsed(at: 50), 0, accuracy: 0.0001)
        XCTAssertEqual(clock.elapsed(at: 10), 0, accuracy: 0.0001)
    }

    func testResetClearsAccumulatedTime() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 0)
        clock.pause(at: 100)
        clock.reset(at: 200)
        XCTAssertEqual(clock.elapsed(at: 200), 0, accuracy: 0.0001)
        XCTAssertEqual(clock.elapsed(at: 205), 5, accuracy: 0.0001)
    }

    func testDuplicatePauseAndResumeAreIdempotent() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 0)
        clock.pause(at: 10)
        clock.pause(at: 30)     // 무시되어야 한다
        XCTAssertEqual(clock.elapsed(at: 40), 10, accuracy: 0.0001)

        clock.resume(at: 40)
        clock.resume(at: 50)    // 무시되어야 한다
        XCTAssertEqual(clock.elapsed(at: 60), 30, accuracy: 0.0001)
    }

    func testJitteryTicksDoNotAccumulateDrift() {
        // 0.25초 틱을 흉내내되 중간에 3초 동안 틱이 오지 않는 상황.
        var clock = RecordingElapsedClock()
        let start: TimeInterval = 1_000
        clock.reset(at: start)

        var now = start
        var ticks = 0
        while now < start + 600 {
            now += 0.25
            if ticks == 120 { now += 3 }   // 메인 스레드 정지
            _ = clock.elapsed(at: now)
            ticks += 1
        }
        XCTAssertEqual(clock.elapsed(at: start + 600), 600, accuracy: 0.0001)
        XCTAssertGreaterThan(ticks, 2_000)
    }

    func testStopFinalizesCurrentRun() {
        var clock = RecordingElapsedClock()
        clock.reset(at: 0)
        clock.stop(at: 42)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(clock.elapsed(at: 100), 42, accuracy: 0.0001, "정지 후에는 값이 늘어나면 안 된다")
    }

    func testStateTransitionsAreReported() {
        var clock = RecordingElapsedClock()
        XCTAssertFalse(clock.isRunning)
        clock.reset(at: 0)
        XCTAssertTrue(clock.isRunning)
        clock.pause(at: 1)
        XCTAssertFalse(clock.isRunning)
        clock.resume(at: 2)
        XCTAssertTrue(clock.isRunning)
    }
}
