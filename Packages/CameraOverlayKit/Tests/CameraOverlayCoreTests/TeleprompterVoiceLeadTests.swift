import Foundation
import Testing
@testable import CameraOverlayCore

/// Four 10-character passages: 0..<10, 10..<20, 20..<30, 30..<40.
private let passages = (0..<4).map { index in
    TeleprompterPassage(text: String(repeating: "a", count: 10), cues: [], sourceRange: (index * 10)..<(index * 10 + 10))
}

@Test func voiceLeadShowsRecognizedOffsetUntilThereIsARate() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 4, at: 10)
    #expect(lead.rate == nil)
    #expect(lead.displayOffset(at: 10.2, in: passages) == 4)
}

@Test func voiceLeadMovesAheadBySpeakingRateAndLatency() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 0, at: 0)
    lead.observe(offset: 5, at: 1)   // 5 characters a second
    #expect(lead.rate == 5)
    // 5 x 0.8 s latency = 4 characters ahead right after the move.
    #expect(lead.displayOffset(at: 1, in: passages) == 9)
    // Half a second later without a new word: 5 x 1.3 = 6.5 -> 7 ahead, into the next passage.
    #expect(lead.displayOffset(at: 1.5, in: passages) == 12)
}

@Test func voiceLeadStopsGrowingWhenTheSpeakerPauses() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 0, at: 0)
    lead.observe(offset: 5, at: 1)
    // Capped at latency + 1 s of extrapolation: 5 x 1.8 = 9 ahead, however long the pause.
    #expect(lead.displayOffset(at: 2, in: passages) == 14)
    #expect(lead.displayOffset(at: 30, in: passages) == 14)
}

@Test func voiceLeadNeverPassesTwoPassagesAhead() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 0, at: 0)
    lead.observe(offset: 25, at: 2.0) // 12.5 characters a second, recognized in passage 2
    // 25 + 12.5 x 1.8 = 47.5 is past the script; the script ends with passage 3 (at 40).
    #expect(lead.displayOffset(at: 5, in: passages) == 40)
}

@Test func voiceLeadStopsTwoPassagesPastTheRecognizedOne() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 0, at: 0)
    lead.observe(offset: 8, at: 1)    // 8 characters a second, recognized in passage 0
    // 8 + 8 x 1.8 = 22.4 -> 22 is inside passage 2 (the limit, ending at 30), so it is not cut.
    #expect(lead.displayOffset(at: 5, in: passages) == 22)
    lead.observe(offset: 9, at: 1.1)
    // Five passages: the limit is two past the recognized one.
    let five = (0..<5).map { TeleprompterPassage(text: "", cues: [], sourceRange: ($0 * 4)..<($0 * 4 + 4)) }
    // Recognized 9 is in passage 2 (8..<12); two ahead is passage 4, ending at 20.
    #expect(lead.displayOffset(at: 5, in: five) == 20)
}

@Test func voiceLeadRestartsTheRateAfterAReread() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 0, at: 0)
    lead.observe(offset: 10, at: 1)
    lead.observe(offset: 1, at: 1.5)   // the speaker went back
    #expect(lead.rate == nil)
    #expect(lead.displayOffset(at: 1.6, in: passages) == 1)
}

@Test func voiceLeadRateFollowsTheRecentWindow() {
    var lead = TeleprompterVoiceLead()
    // Slow for 6 s (2 characters a second), then fast for 4 s (8 a second).
    for second in 0...6 { lead.observe(offset: second * 2, at: Double(second)) }
    for second in 7...10 { lead.observe(offset: 12 + (second - 6) * 8, at: Double(second)) }
    // Only the last 4 s count: (44 - 12) / 4 = 8.
    #expect(lead.rate == 8)
}

@Test func voiceLeadIgnoresImpossibleJumps() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 0, at: 0)
    lead.observe(offset: 200, at: 1)
    #expect(lead.rate == TeleprompterVoiceLead.maximumRate)
}

@Test func voiceLeadIgnoresASmallStepBack() {
    var lead = TeleprompterVoiceLead()
    lead.observe(offset: 0, at: 0)
    lead.observe(offset: 5, at: 1)
    // Recognition settles a word two characters back: not a re-read, and the rate and lead stay.
    #expect(lead.observe(offset: 3, at: 1.1) == false)
    #expect(lead.recognizedOffset == 5)
    #expect(lead.rate == 5)
    // A real step back (more than the jitter) is a re-read.
    lead.observe(offset: 20, at: 2)
    #expect(lead.observe(offset: 10, at: 2.1) == true)
    #expect(lead.rate == nil)
}
