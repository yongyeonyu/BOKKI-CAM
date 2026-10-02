import Foundation
import Testing
@testable import CameraOverlayCore

private func readingPlan(_ script: String, columns: Int = 20, lines: Int = 2, speed: Double = 20) -> TeleprompterReadingPlan {
    TeleprompterReadingPlan(script: script, charactersPerLine: columns, visibleLines: lines,
                           lineHeight: 36, pointsPerSecond: speed)
}

@Test func readingPlanKeepsSentenceOrderAndParagraphs() {
    let plan = readingPlan("첫 문장입니다. 다음 문장입니다!\n마지막 줄입니다")
    #expect(plan.passages.map(\.text) == ["첫 문장입니다.", "다음 문장입니다!", "마지막 줄입니다"])
    #expect(readingPlan(" \n\t").passages.isEmpty)
}

@Test func longReadingPassagesFitWithoutLosingUnicodeText() {
    let source = String(repeating: "가족👨‍👩‍👧‍👦과 함께 읽는 긴 문장입니다 ", count: 500)
    let plan = readingPlan(source, columns: 10, lines: 2)
    #expect(plan.passages.allSatisfy { !$0.text.isEmpty && $0.text.count <= 20 })
    #expect(plan.passages.map(\.text).joined().filter { !$0.isWhitespace } == source.filter { !$0.isWhitespace })
}

@Test func readingSpeedChangesDurationWithFiniteMinimum() {
    let slow = readingPlan("안녕하세요.", speed: 12)
    let fast = readingPlan("안녕하세요.", speed: 100)
    #expect(slow.passages[0].duration > fast.passages[0].duration)
    #expect(fast.passages[0].duration >= 1.2)
    #expect(readingPlan("안녕하세요.", speed: .nan).passages[0].duration.isFinite)
}

@Test func playbackPausesResumesAndHoldsLastPassage() {
    let passages = readingPlan("첫 문장.\n둘째 문장.\n마지막 문장.").passages
    var playback = TeleprompterPlayback()
    playback.advance(by: 100, passages: passages)
    #expect(playback.index == 0)
    playback.toggle()
    playback.advance(by: passages[0].duration / 2, passages: passages)
    playback.pause()
    let paused = playback
    playback.advance(by: 100, passages: passages)
    #expect(playback == paused)
    playback.toggle()
    playback.advance(by: passages[0].duration / 2, passages: passages)
    #expect(playback.index == 1)
    playback.advance(by: 100, passages: passages)
    #expect(playback.index == 2 && playback.isFinished && !playback.isPlaying)
    playback.toggle()
    #expect(playback.index == 0 && playback.isPlaying && !playback.isFinished)
}

@Test func manualReadingNavigationClampsAndResetsElapsed() {
    var playback = TeleprompterPlayback()
    playback.restart(playing: true)
    playback.move(by: 20, count: 3)
    #expect(playback.index == 2 && playback.elapsed == 0 && !playback.isPlaying)
    playback.move(by: -20, count: 3)
    #expect(playback.index == 0)
    playback.restart(playing: false)
    #expect(playback == TeleprompterPlayback())
}

@Test func reflowReusesDocumentWithoutChangingTextOrTiming() {
    let script = "한글과 가족👨‍👩‍👧‍👦 긴 대본입니다. This is a longer English sentence.\n마지막 단락입니다."
    let document = TeleprompterDocument(script: script)
    for columns in [3, 12, 28] {
        let reused = TeleprompterReadingPlan(document: document, charactersPerLine: columns,
            visibleLines: 1, lineHeight: 28, pointsPerSecond: 12)
        let fresh = TeleprompterReadingPlan(script: script, charactersPerLine: columns,
            visibleLines: 1, lineHeight: 28, pointsPerSecond: 12)
        #expect(reused == fresh)
        #expect(reused.passages.allSatisfy { $0.text.count <= columns })
    }
}

@Test func swipingKeepsPlaybackAndResetsTheSelectedLineTimer() {
    let passages = readingPlan("하나. 둘. 셋. 넷. 다섯. 여섯. 일곱.").passages
    var playback = TeleprompterPlayback()
    #expect(playback.remainingDuration(in: passages) == nil)
    playback.toggle()
    playback.advance(by: passages[0].duration / 2, passages: passages)
    #expect(playback.remainingDuration(in: passages) == passages[0].duration / 2)
    playback.move(by: 3, count: passages.count, preservingPlayback: true)
    #expect(playback.index == 3 && playback.isPlaying && playback.elapsed == 0)
    #expect(playback.remainingDuration(in: passages) == passages[3].duration)
    playback.move(by: -1, count: passages.count, preservingPlayback: true)
    #expect(playback.index == 2 && playback.isPlaying)
    playback.advance(by: passages[2].duration, passages: passages)
    #expect(playback.index == 3 && playback.isPlaying)
    playback.pause()
    playback.move(by: -100, count: passages.count, preservingPlayback: true)
    #expect(playback.index == 0 && !playback.isPlaying)
    playback.move(by: 100, count: passages.count, preservingPlayback: true)
    #expect(playback.index == passages.count - 1 && !playback.isPlaying)
    playback.move(by: 1, count: 0, preservingPlayback: true)
    #expect(playback.index == 0 && playback.remainingDuration(in: []) == nil)
}
