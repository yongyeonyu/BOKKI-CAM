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

@Test func cadenceSanitizesSpeedAndCountsNormalizedGraphemesAndSpaces() {
    let cadence = TeleprompterCadence(secondsPerCharacter: .infinity)
    #expect(cadence.secondsPerCharacter == TeleprompterCadence.defaultSecondsPerCharacter)
    #expect(TeleprompterCadence(secondsPerCharacter: 0).secondsPerCharacter == 0.05)
    #expect(TeleprompterCadence(secondsPerCharacter: 5).secondsPerCharacter == 1)

    let script = "e\u{301}👨‍👩‍👧‍👦 A\r\n\r\n나  다"
    let stats = TeleprompterScriptStatistics(script: script, secondsPerCharacter: 0.2)
    #expect(stats.characterCount == 7)
    #expect(stats.whitespaceCount == 2)
    #expect(abs(stats.duration - 1.2) < 0.000_001)
}

@Test func cadencePlanKeepsEveryInlineSpaceAndWeightsItHalfOnceAcrossWraps() {
    let plan = TeleprompterReadingPlan(script: "가 나\n다", charactersPerLine: 2,
        visibleLines: 1, secondsPerCharacter: 0.2)
    let cues = plan.passages.flatMap(\.cues)
    #expect(cues.map(\.text) == ["가", " ", "나", "다"])
    #expect(cues.map(\.sourceOffset) == [0, 1, 2, 4])
    #expect(abs(plan.passages.reduce(0) { $0 + $1.duration } - 0.7) < 0.000_001)
    #expect(plan.passages[0].text == "가") // The timed wrap space stays in cues, not visible text.
    #expect(plan.passages[0].progress(at: 0.2).activeCharacterIndex == 1)
    #expect(abs(plan.passages[0].progress(at: 0.2).activeCharacterFraction) < 0.000_001)
    #expect(plan.passages[0].progress(at: 0.3).completedCharacterCount == 2)
}

@Test func cadenceCuesUseNFCExtendedGraphemesAndMatchStatisticsDuration() {
    let script = "e\u{301}👨‍👩‍👧‍👦 국기🇰🇷. 다음 문장입니다."
    let stats = TeleprompterScriptStatistics(script: script, secondsPerCharacter: 0.25)
    let plan = TeleprompterReadingPlan(script: script, charactersPerLine: 4,
        visibleLines: 1, secondsPerCharacter: 0.25)
    let cues = plan.passages.flatMap(\.cues)
    #expect(cues.first?.text == "é")
    #expect(cues.contains { $0.text == "👨‍👩‍👧‍👦" })
    #expect(cues.contains { $0.text == "🇰🇷" })
    #expect(abs(plan.passages.reduce(0) { $0 + $1.duration } - stats.duration) < 0.000_001)
    #expect(plan.passages.allSatisfy { $0.text.count <= 4 })
}

@Test func cadenceDoesNotCreateBlankRowsForTimedWrapSpaces() {
    let script = "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다."
    for columns in [1, 4, 8, 9, 10] {
        let plan = TeleprompterReadingPlan(script: script, charactersPerLine: columns,
            visibleLines: 1, secondsPerCharacter: 0.2)
        #expect(plan.passages.allSatisfy { !$0.text.isEmpty && $0.text.count <= columns })
        let stats = TeleprompterScriptStatistics(script: script, secondsPerCharacter: 0.2)
        #expect(abs(plan.passages.reduce(0) { $0 + $1.duration } - stats.duration) < 0.000_001)
    }
}

@Test func cadencePlanKeepsSentenceRowsAndTimesBoundarySpaceOnce() {
    let script = "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다."
    let plan = TeleprompterReadingPlan(script: script, charactersPerLine: 12,
        visibleLines: 1, secondsPerCharacter: 0.2)
    let stats = TeleprompterScriptStatistics(script: script, secondsPerCharacter: 0.2)
    #expect(plan.passages.map(\.text) == ["첫 문장입니다.", "다음 문장입니다.", "마지막 문장입니다."])
    #expect(plan.passages.flatMap(\.cues).filter { $0.text == " " }.count == stats.whitespaceCount)
    #expect(abs(plan.passages.reduce(0) { $0 + $1.duration } - stats.duration) < 0.000_001)

    var playback = TeleprompterPlayback()
    playback.startCurrentLine(count: plan.passages.count)
    playback.advance(by: 0.37, passages: plan.passages)
    let cursor = playback.position(in: plan.passages)
    #expect(cursor != nil)
    let reflow = TeleprompterReadingPlan(script: script, charactersPerLine: 40,
        visibleLines: 1, secondsPerCharacter: 0.35)
    playback.restore(position: cursor!, in: reflow.passages, playing: true)
    let restored = playback.position(in: reflow.passages)
    #expect(restored?.sourceOffset == cursor?.sourceOffset)
    #expect(abs((restored?.characterFraction ?? -1) - (cursor?.characterFraction ?? 0)) < 1e-12)
}

@Test func cadenceNormalizationDropsUnicodeWhitespaceOnlyParagraphs() {
    let plan = TeleprompterReadingPlan(script: "\u{2003}\t\n실제 문장입니다.\n\u{00A0}",
        charactersPerLine: 24, visibleLines: 1, secondsPerCharacter: 0.2)
    #expect(plan.passages.map(\.text) == ["실제 문장입니다."])
    #expect(plan.passages.flatMap(\.cues).contains { $0.text == "\u{2003}" || $0.text == "\u{00A0}" } == false)
}

@Test func cadencePlaybackRestoresAbsoluteCursorAcrossReflowAndSpeedChanges() {
    let document = TeleprompterDocument(script: "한글 대본은 여러 줄로 나뉘어도 읽던 글자를 보존합니다.\n두 번째 단락입니다.")
    let narrow = TeleprompterReadingPlan(document: document, charactersPerLine: 4,
        visibleLines: 1, secondsPerCharacter: 0.2)
    let wide = TeleprompterReadingPlan(document: document, charactersPerLine: 12,
        visibleLines: 2, secondsPerCharacter: 0.4)
    var playback = TeleprompterPlayback()
    playback.startCurrentLine(count: narrow.passages.count)
    playback.advance(by: 1.1, passages: narrow.passages)
    let saved = playback.position(in: narrow.passages)
    #expect(saved != nil)
    playback.restore(position: saved!, in: wide.passages, playing: true)
    let restored = playback.position(in: wide.passages)
    #expect(restored?.sourceOffset == saved?.sourceOffset)
    #expect(restored?.characterFraction == saved?.characterFraction)
    #expect(playback.isPlaying && !playback.isFinished)

    playback.startCurrentLine(count: wide.passages.count)
    #expect(playback.index == 0 && playback.elapsed == 0 && playback.isPlaying && !playback.isFinished)
    playback.startCurrentLine(count: 0)
    #expect(!playback.isPlaying && playback.index == 0 && playback.elapsed == 0 && !playback.isFinished)
}

@Test func cadenceProgressAndPlaybackPauseResumeFinishAtBoundaries() {
    let plan = TeleprompterReadingPlan(script: "한글", charactersPerLine: 8,
        visibleLines: 1, secondsPerCharacter: 0.2)
    let passage = plan.passages[0]
    #expect(passage.progress(at: -1).completedCharacterCount == 0)
    #expect(passage.progress(at: 0.1).activeCharacterFraction == 0.5)
    #expect(passage.progress(at: passage.duration).completedCharacterCount == 2)

    var playback = TeleprompterPlayback()
    playback.startCurrentLine(count: plan.passages.count)
    playback.advance(by: 0.1, passages: plan.passages)
    playback.pause()
    let paused = playback
    playback.advance(by: 10, passages: plan.passages)
    #expect(playback == paused)
    playback.toggle()
    playback.advance(by: 10, passages: plan.passages)
    #expect(playback.isFinished && !playback.isPlaying && playback.elapsed == 0)

    let corrupt = [TeleprompterPassage(text: "", duration: .nan)]
    playback.startCurrentLine(count: 1)
    playback.advance(by: .greatestFiniteMagnitude, passages: corrupt)
    #expect(playback.isFinished && !playback.isPlaying)
}
