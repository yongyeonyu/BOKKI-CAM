import Foundation
import Testing
@testable import CameraOverlayCore

/// Character offset in `normalizedText` just after the `occurrence`-th match of `phrase`.
private func offset(after phrase: String, in document: TeleprompterDocument, occurrence: Int = 1) -> Int {
    let text = document.normalizedText
    var searchStart = text.startIndex
    var found: Range<String.Index>?
    for _ in 0..<occurrence {
        found = text.range(of: phrase, range: searchStart..<text.endIndex)
        searchStart = found!.upperBound
    }
    return text.distance(from: text.startIndex, to: found!.upperBound)
}

private let koreanScript = "안녕하세요 여러분. 오늘은 새로운 카메라 앱을 소개하겠습니다.\n이 앱은 목소리를 따라 대본을 넘겨 줍니다. 마지막으로 구독 부탁드립니다."

@Test func voiceAlignerFollowsKoreanSpeech() {
    let document = TeleprompterDocument(script: koreanScript)
    var aligner = TeleprompterVoiceAligner(document: document)
    let expected = offset(after: "오늘은", in: document)
    #expect(aligner.update(transcript: "안녕하세요 여러분 오늘은", isFinal: false) == expected)
    #expect(aligner.sourceOffset == expected)
}

@Test func voiceAlignerFollowsEnglishIncrementalVolatileUpdates() {
    let document = TeleprompterDocument(script: "Hello everyone, and welcome back. Today we are testing a brand new camera app.")
    var aligner = TeleprompterVoiceAligner(document: document)
    #expect(aligner.update(transcript: "Hello", isFinal: false) == nil) // too short to be confident
    #expect(aligner.update(transcript: "Hello everyone and", isFinal: false) == offset(after: "and", in: document))
    #expect(aligner.update(transcript: "Hello everyone and welcome back today", isFinal: false)
            == offset(after: "Today", in: document))
    #expect(aligner.update(transcript: "HELLO, everyone and welcome back. Today we are testing", isFinal: false)
            == offset(after: "testing", in: document))
}

@Test func voiceAlignerFollowsJapaneseSpeech() {
    let document = TeleprompterDocument(script: "皆さん、こんにちは。今日は新しいカメラを紹介します。とても簡単に使えます。")
    var aligner = TeleprompterVoiceAligner(document: document)
    #expect(aligner.update(transcript: "皆さんこんにちは今日は", isFinal: false) == offset(after: "今日は", in: document))
    #expect(aligner.update(transcript: "新しいカメラを紹介します", isFinal: true) == offset(after: "紹介します", in: document))
}

@Test func voiceAlignerIgnoresSpanishDiacriticsAndCase() {
    let document = TeleprompterDocument(script: "Mañana será un día increíble. ¡Vamos a grabar!")
    var aligner = TeleprompterVoiceAligner(document: document)
    #expect(aligner.update(transcript: "manana sera un dia increible", isFinal: false)
            == offset(after: "increíble", in: document))
}

@Test func voiceAlignerFinalAfterVolatileDoesNotDoubleAdvance() {
    let document = TeleprompterDocument(script: koreanScript)
    var aligner = TeleprompterVoiceAligner(document: document)
    let first = offset(after: "오늘은", in: document)
    #expect(aligner.update(transcript: "안녕하세요 여러분 오늘은", isFinal: false) == first)
    #expect(aligner.update(transcript: "안녕하세요 여러분. 오늘은", isFinal: true) == nil)
    #expect(aligner.sourceOffset == first)
    // The next result carries only new speech; the committed tail keeps it anchored.
    #expect(aligner.update(transcript: "새로운", isFinal: false) == offset(after: "새로운", in: document))
    #expect(aligner.update(transcript: "새로운 카메라 앱을", isFinal: false) == offset(after: "앱을", in: document))
}

@Test func voiceAlignerImprovisationDoesNotMoveCursor() {
    let document = TeleprompterDocument(script: koreanScript)
    var aligner = TeleprompterVoiceAligner(document: document)
    let start = offset(after: "오늘은", in: document)
    aligner.reset(to: start)
    #expect(aligner.update(transcript: "잠깐만요 물 좀 마시고 올게요", isFinal: true) == nil)
    #expect(aligner.update(transcript: "아 날씨가 정말 덥네요 그쵸", isFinal: false) == nil)
    #expect(aligner.sourceOffset == start)
    // Back on script after improvising: the improvised committed speech does not block the match.
    #expect(aligner.update(transcript: "새로운 카메라 앱을 소개하겠습니다", isFinal: false)
            == offset(after: "소개하겠습니다", in: document))
}

@Test func voiceAlignerJumpsForwardOverSkippedSentences() {
    let document = TeleprompterDocument(script: koreanScript)
    var aligner = TeleprompterVoiceAligner(document: document)
    _ = aligner.update(transcript: "안녕하세요 여러분", isFinal: true)
    #expect(aligner.update(transcript: "마지막으로 구독 부탁드립니다", isFinal: false)
            == offset(after: "부탁드립니다", in: document))
}

@Test func voiceAlignerPrefersNearestRepeatedPhrase() {
    let script = "Say thank you to everyone. Then wait for the applause. Say thank you to everyone again."
    let document = TeleprompterDocument(script: script)
    var aligner = TeleprompterVoiceAligner(document: document)
    #expect(aligner.update(transcript: "say thank you to everyone", isFinal: true)
            == offset(after: "everyone", in: document))
    #expect(aligner.update(transcript: "then wait for the applause", isFinal: true)
            == offset(after: "applause", in: document))
    #expect(aligner.update(transcript: "say thank you to everyone", isFinal: false)
            == offset(after: "everyone", in: document, occurrence: 2))
}

@Test func voiceAlignerRepeatedPhraseNeverJumpsFarAhead() {
    let chorus = "우리 함께 노래해요"
    let filler = String(repeating: "가나다라마바사아자차카타파하 ", count: 8)
    let document = TeleprompterDocument(script: "\(chorus). \(filler) \(chorus).")
    var aligner = TeleprompterVoiceAligner(document: document)
    #expect(aligner.update(transcript: chorus, isFinal: false) == offset(after: "노래해요", in: document))
}

@Test func voiceAlignerReReadMovesBackOnlySlightly() {
    let document = TeleprompterDocument(script: koreanScript)
    var aligner = TeleprompterVoiceAligner(document: document)
    let read = offset(after: "소개하겠습니다", in: document)
    #expect(aligner.update(transcript: "오늘은 새로운 카메라 앱을 소개하겠습니다", isFinal: true) == read)
    // Re-reading the same words keeps the position.
    #expect(aligner.update(transcript: "카메라 앱을 소개하겠습니다", isFinal: false) == nil)
    #expect(aligner.sourceOffset == read)

    // Cursor ran a little ahead; re-reading the last words pulls it back to them.
    var ahead = TeleprompterVoiceAligner(document: document, startOffset: read + 8)
    #expect(ahead.update(transcript: "새로운 카메라 앱을 소개하겠습니다", isFinal: false) == read)

    // Never further back than ~20 characters.
    let early = offset(after: "여러분", in: document)
    var far = TeleprompterVoiceAligner(document: document, startOffset: read + 10)
    #expect(far.update(transcript: "안녕하세요 여러분", isFinal: false) == nil)
    #expect(far.sourceOffset == read + 10)
    #expect(read + 10 - early > 20)
}

@Test func voiceAlignerSpokenNumbersNeverMisJump() {
    let document = TeleprompterDocument(script: "3시에 만나요. 그리고 10분 뒤에 출발합니다. We sold 1500 units this year.")
    var aligner = TeleprompterVoiceAligner(document: document)
    #expect(aligner.update(transcript: "세 시에 만나요", isFinal: true) == nil)
    #expect(aligner.sourceOffset == 0)

    aligner.reset(to: offset(after: "출발합니다.", in: document))
    let before = aligner.sourceOffset
    let result = aligner.update(transcript: "we sold fifteen hundred units", isFinal: false)
    #expect(result == nil || result! <= offset(after: "units", in: document))
    #expect(aligner.sourceOffset >= before)
}

@Test func voiceAlignerLongScriptHasBoundedCostPerUpdate() {
    // Distinct pseudo-random Korean sentences (deterministic LCG) so each one is findable.
    let syllables = Array("가나다라마바사아자차카타파하고노도로모보소오조초코토포호구누두루무부수우주추")
    var seed: UInt64 = 0x5EED
    func next(_ bound: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(bound))
    }
    let sentences = (0..<700).map { _ in
        (0..<7).map { _ in String((0..<(2 + next(3))).map { _ in syllables[next(syllables.count)] }) }
            .joined(separator: " ") + "."
    }
    let script = sentences.joined(separator: " ")
    #expect(script.count >= 15_000)
    let document = TeleprompterDocument(script: script)
    var aligner = TeleprompterVoiceAligner(document: document)
    let perUpdateBound = 3 * TeleprompterVoiceAligner.longestQuery
        * (TeleprompterVoiceAligner.windowBehind + TeleprompterVoiceAligner.windowAhead)

    var maximumComparisons = 0
    do {
        for index in stride(from: 0, to: sentences.count, by: 2) {
            _ = aligner.update(transcript: sentences[index], isFinal: true)
            maximumComparisons = max(maximumComparisons, aligner.lastComparisonCount)
            _ = aligner.update(transcript: "전혀 관계없는 이야기를 잠시 합니다", isFinal: false)
            maximumComparisons = max(maximumComparisons, aligner.lastComparisonCount)
        }
    }
    // Deterministic bound instead of wall-clock time (host load makes timing flaky).
    #expect(maximumComparisons <= perUpdateBound)
    // It kept following the reader to the far end of the script.
    #expect(aligner.sourceOffset > document.normalizedText.count - 200)
}

@Test func voiceAlignerHandlesEmptyScriptAndTranscript() {
    var empty = TeleprompterVoiceAligner(document: TeleprompterDocument(script: " \n "))
    #expect(empty.update(transcript: "hello there everyone", isFinal: true) == nil)
    #expect(empty.sourceOffset == 0)
    empty.reset(to: 50)
    #expect(empty.sourceOffset == 0)

    var aligner = TeleprompterVoiceAligner(document: TeleprompterDocument(script: koreanScript), startOffset: 3)
    #expect(aligner.update(transcript: "", isFinal: false) == nil)
    #expect(aligner.update(transcript: " ...!? ", isFinal: true) == nil)
    #expect(aligner.sourceOffset == 3)
}

@Test func voiceAlignerIgnoresEmojiPresentationMarks() {
    let plain = TeleprompterDocument(script: "I love this camera 1 time")
    let decorated = TeleprompterDocument(script: "I love ❤️ this camera 1️⃣ time")
    #expect(TeleprompterVoiceAligner(document: decorated).units == TeleprompterVoiceAligner(document: plain).units)
}
