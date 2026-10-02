import Foundation

// PRMCEN1002: pure reading policy, shared by rehearsal and recording.
public struct TeleprompterPassage: Equatable, Sendable {
    public let text: String
    public let duration: TimeInterval
}

// Tokenize only when the script changes; rotation/font changes reuse this document.
public struct TeleprompterDocument: Equatable, Sendable {
    let sentences: [String]

    public init(script: String) {
        var result: [String] = []
        for paragraph in script.components(separatedBy: .newlines) {
            paragraph.enumerateSubstrings(in: paragraph.startIndex..<paragraph.endIndex,
                                          options: .bySentences) { sentence, _, _, _ in
                let text = (sentence ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { result.append(text) }
            }
        }
        sentences = result
    }
}

public struct TeleprompterReadingPlan: Equatable, Sendable {
    public let passages: [TeleprompterPassage]

    public init(script: String, charactersPerLine: Int, visibleLines: Int,
                lineHeight: Double, pointsPerSecond: Double) {
        self.init(document: TeleprompterDocument(script: script), charactersPerLine: charactersPerLine,
                  visibleLines: visibleLines, lineHeight: lineHeight, pointsPerSecond: pointsPerSecond)
    }

    public init(document: TeleprompterDocument, charactersPerLine: Int, visibleLines: Int,
                lineHeight: Double, pointsPerSecond: Double) {
        let columns = min(120, max(1, charactersPerLine))
        let capacity = columns * min(8, max(1, visibleLines))
        let speed = pointsPerSecond.isFinite ? max(1, pointsPerSecond) : 38
        let height = lineHeight.isFinite ? max(1, lineHeight) : 36
        var result: [TeleprompterPassage] = []
        for content in document.sentences {
            var start = content.startIndex
            while start < content.endIndex {
                var end = content.index(start, offsetBy: capacity, limitedBy: content.endIndex) ?? content.endIndex
                if end != content.endIndex,
                   let space = content[start..<end].lastIndex(where: { $0.isWhitespace }),
                   content.distance(from: start, to: space) >= capacity / 2 {
                    end = space
                }
                let text = String(content[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    let lines = max(1, ceil(Double(text.count) / Double(columns)))
                    result.append(TeleprompterPassage(text: text, duration: max(1.2, (lines + 0.6) * height / speed)))
                }
                start = end
                while start < content.endIndex, content[start].isWhitespace { content.formIndex(after: &start) }
            }
        }
        passages = result
    }
}

public struct TeleprompterPlayback: Equatable, Sendable {
    public private(set) var index = 0
    public private(set) var elapsed: TimeInterval = 0
    public private(set) var isPlaying = false
    public private(set) var isFinished = false

    public init() {}

    public mutating func restart(playing: Bool) {
        index = 0; elapsed = 0; isFinished = false; isPlaying = playing
    }

    public mutating func pause() { isPlaying = false }

    public mutating func toggle() {
        if isFinished { restart(playing: true) }
        else { isPlaying.toggle() }
    }

    public mutating func move(by delta: Int, count: Int, preservingPlayback: Bool = false) {
        index = min(max(0, index + delta), max(0, count - 1))
        elapsed = 0; isFinished = false
        isPlaying = preservingPlayback && isPlaying && count > 0
    }

    public func remainingDuration(in passages: [TeleprompterPassage]) -> TimeInterval? {
        guard isPlaying, passages.indices.contains(index) else { return nil }
        return max(0.001, passages[index].duration - elapsed)
    }

    public mutating func advance(by seconds: TimeInterval, passages: [TeleprompterPassage]) {
        guard isPlaying, seconds.isFinite, seconds > 0, !passages.isEmpty else { return }
        index = min(index, passages.count - 1)
        elapsed += seconds
        while elapsed >= passages[index].duration {
            elapsed -= passages[index].duration
            guard index + 1 < passages.count else {
                elapsed = 0; isPlaying = false; isFinished = true
                return
            }
            index += 1
        }
    }
}
