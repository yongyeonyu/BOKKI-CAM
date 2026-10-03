import Foundation

// PRMCEN1002: pure reading policy, shared by rehearsal and recording.
public struct TeleprompterPassage: Equatable, Sendable {
    public let text: String
    public let duration: TimeInterval
    public let cues: [TeleprompterCharacterCue]
    public let sourceRange: Range<Int>

    public init(text: String, duration: TimeInterval) {
        self.text = text
        self.duration = duration
        cues = []
        sourceRange = 0..<0
    }

    public init(text: String, cues: [TeleprompterCharacterCue], sourceRange: Range<Int>) {
        self.text = text
        self.cues = cues
        self.sourceRange = sourceRange
        duration = cues.reduce(0) { $0 + $1.duration }
    }

    public func progress(at time: TimeInterval) -> TeleprompterKaraokeProgress {
        guard !cues.isEmpty else {
            return TeleprompterKaraokeProgress(completedCharacterCount: 0,
                activeCharacterIndex: nil, activeCharacterFraction: 0)
        }
        var remaining = time.isFinite ? max(0, time) : 0
        for (index, cue) in cues.enumerated() {
            let cueDuration = cue.duration.isFinite ? max(0, cue.duration) : 0
            if cueDuration == 0 { continue }
            let boundaryTolerance = max(1e-12, cueDuration * 1e-12)
            if remaining + boundaryTolerance < cueDuration {
                let fraction = remaining / cueDuration
                return TeleprompterKaraokeProgress(completedCharacterCount: index,
                    activeCharacterIndex: index,
                    activeCharacterFraction: fraction < 1e-9 ? 0 : min(1, max(0, fraction)))
            }
            remaining -= cueDuration
        }
        return TeleprompterKaraokeProgress(completedCharacterCount: cues.count,
            activeCharacterIndex: nil, activeCharacterFraction: 0)
    }
}

public struct TeleprompterCharacterCue: Equatable, Sendable {
    public let text: String
    public let sourceOffset: Int
    public let startTime: TimeInterval
    public let duration: TimeInterval

    public init(text: String, sourceOffset: Int, startTime: TimeInterval, duration: TimeInterval) {
        self.text = text
        self.sourceOffset = sourceOffset
        self.startTime = startTime
        self.duration = duration
    }
}

public struct TeleprompterKaraokeProgress: Equatable, Sendable {
    public let completedCharacterCount: Int
    public let activeCharacterIndex: Int?
    public let activeCharacterFraction: Double

    public init(completedCharacterCount: Int, activeCharacterIndex: Int?, activeCharacterFraction: Double) {
        self.completedCharacterCount = completedCharacterCount
        self.activeCharacterIndex = activeCharacterIndex
        self.activeCharacterFraction = activeCharacterFraction
    }
}

public struct TeleprompterCadence: Equatable, Sendable {
    public static let defaultSecondsPerCharacter = 1.0 / 6.0
    public static let minimumSecondsPerCharacter = 0.05
    public static let maximumSecondsPerCharacter = 1.0

    public let secondsPerCharacter: Double

    public init(secondsPerCharacter: Double) {
        let value = secondsPerCharacter.isFinite ? secondsPerCharacter : Self.defaultSecondsPerCharacter
        self.secondsPerCharacter = min(Self.maximumSecondsPerCharacter,
                                       max(Self.minimumSecondsPerCharacter, value))
    }
}

public struct TeleprompterScriptStatistics: Equatable, Sendable {
    public let characterCount: Int
    public let whitespaceCount: Int
    public let duration: TimeInterval

    public init(script: String, secondsPerCharacter: Double) {
        self.init(document: TeleprompterDocument(script: script), secondsPerCharacter: secondsPerCharacter)
    }

    public init(document: TeleprompterDocument, secondsPerCharacter: Double) {
        let cadence = TeleprompterCadence(secondsPerCharacter: secondsPerCharacter).secondsPerCharacter
        var count = 0
        var spaces = 0
        var duration: TimeInterval = 0
        for character in document.normalizedText {
            guard character != "\n" else { continue }
            count += 1
            if character.isWhitespace { spaces += 1 }
            duration += character.isWhitespace ? cadence * 0.5 : cadence
        }
        characterCount = count
        whitespaceCount = spaces
        self.duration = duration
    }
}

// Tokenize only when the script changes; rotation/font changes reuse this document.
public struct TeleprompterDocument: Equatable, Sendable {
    let sentences: [String]
    let normalizedText: String
    let cadenceSentenceRanges: [Range<Int>]

    public init(script: String) {
        let normalized = script.precomposedStringWithCanonicalMapping
        let paragraphs = normalized
            .components(separatedBy: .newlines)
            .map(Self.normalizeInlineWhitespace)
            .filter { !$0.isEmpty }
        normalizedText = paragraphs.joined(separator: "\n")

        var cadenceRanges: [Range<Int>] = []
        var sourceOffset = 0
        for paragraph in paragraphs {
            var sentenceOffset = 0
            paragraph.enumerateSubstrings(in: paragraph.startIndex..<paragraph.endIndex,
                                          options: .bySentences) { sentence, _, _, _ in
                guard let sentence else { return }
                let count = sentence.count
                if count > 0 {
                    cadenceRanges.append((sourceOffset + sentenceOffset)..<(sourceOffset + sentenceOffset + count))
                    sentenceOffset += count
                }
            }
            sourceOffset += paragraph.count + 1
        }
        cadenceSentenceRanges = cadenceRanges

        // Preserve the old point-speed document tokenization byte-for-byte for its callers.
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

    private static func normalizeInlineWhitespace(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        var pendingSpace = false
        for character in trimmed {
            if character == " " || character == "\t" {
                pendingSpace = !result.isEmpty
            } else {
                if pendingSpace { result.append(" ") }
                pendingSpace = false
                result.append(character)
            }
        }
        return result
    }
}

public struct TeleprompterReadingPlan: Equatable, Sendable {
    public let passages: [TeleprompterPassage]

    // PRMKAR1003: preserve the legacy point-speed behavior for existing callers.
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

    // PRMKAR1003: character cadence is independent of typography and keeps cursor offsets stable on reflow.
    public init(script: String, charactersPerLine: Int, visibleLines: Int, secondsPerCharacter: Double) {
        self.init(document: TeleprompterDocument(script: script), charactersPerLine: charactersPerLine,
                  visibleLines: visibleLines, secondsPerCharacter: secondsPerCharacter)
    }

    public init(document: TeleprompterDocument, charactersPerLine: Int, visibleLines: Int,
                secondsPerCharacter: Double) {
        let cadence = TeleprompterCadence(secondsPerCharacter: secondsPerCharacter).secondsPerCharacter
        let columns = min(120, max(1, charactersPerLine))
        let capacity = columns * min(8, max(1, visibleLines))
        let allCharacters = Array(document.normalizedText)
        var result: [TeleprompterPassage] = []
        for sentenceRange in document.cadenceSentenceRanges {
            var start = sentenceRange.lowerBound
            while start < sentenceRange.upperBound {
                var end = min(start + capacity, sentenceRange.upperBound)
                if end < sentenceRange.upperBound,
                   let breakOffset = (start..<end).last(where: { allCharacters[$0].isWhitespace }),
                   breakOffset - start >= capacity / 2 {
                    end = breakOffset + 1
                }
                // A timed wrap separator belongs to the preceding line, never to an empty reading row.
                while end < sentenceRange.upperBound, allCharacters[end].isWhitespace { end += 1 }
                var passageCues: [TeleprompterCharacterCue] = []
                var passageTime: TimeInterval = 0
                for offset in start..<end {
                    let character = allCharacters[offset]
                    let duration = character.isWhitespace ? cadence * 0.5 : cadence
                    passageCues.append(TeleprompterCharacterCue(text: String(character), sourceOffset: offset,
                        startTime: passageTime, duration: duration))
                    passageTime += duration
                }
                let passageText = String(allCharacters[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                result.append(TeleprompterPassage(text: passageText, cues: passageCues, sourceRange: start..<end))
                start = end
            }
        }
        passages = result
    }
}

public struct TeleprompterReadingPosition: Equatable, Sendable {
    public let sourceOffset: Int
    public let characterFraction: Double

    public init(sourceOffset: Int, characterFraction: Double) {
        self.sourceOffset = sourceOffset
        self.characterFraction = characterFraction.isFinite ? min(1, max(0, characterFraction)) : 0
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

    public mutating func startCurrentLine(count: Int) {
        index = count > 0 ? min(index, count - 1) : 0
        elapsed = 0
        isFinished = false
        isPlaying = count > 0
    }

    public func position(in passages: [TeleprompterPassage]) -> TeleprompterReadingPosition? {
        guard passages.indices.contains(index), !passages[index].cues.isEmpty else { return nil }
        if isFinished, let last = passages.last?.cues.last {
            return TeleprompterReadingPosition(sourceOffset: last.sourceOffset, characterFraction: 1)
        }
        let progress = passages[index].progress(at: elapsed)
        let cueIndex = progress.activeCharacterIndex ?? max(0, passages[index].cues.count - 1)
        let cue = passages[index].cues[cueIndex]
        let fraction = progress.activeCharacterIndex == nil ? 1 : progress.activeCharacterFraction
        return TeleprompterReadingPosition(sourceOffset: cue.sourceOffset, characterFraction: fraction)
    }

    public mutating func restore(position: TeleprompterReadingPosition, in passages: [TeleprompterPassage], playing: Bool) {
        guard !passages.isEmpty else {
            index = 0; elapsed = 0; isPlaying = false; isFinished = false
            return
        }
        // Passage ranges and their cue offsets are ordered, so cursor restoration stays logarithmic
        // in passage count and allocates nothing proportional to the full script.
        var low = 0
        var high = passages.count
        while low < high {
            let middle = low + (high - low) / 2
            if passages[middle].sourceRange.upperBound <= position.sourceOffset { low = middle + 1 }
            else { high = middle }
        }
        let passageIndex = min(low, passages.count - 1)
        let cues = passages[passageIndex].cues
        guard !cues.isEmpty else {
            index = 0; elapsed = 0; isPlaying = false; isFinished = false
            return
        }
        low = 0
        high = cues.count
        while low < high {
            let middle = low + (high - low) / 2
            if cues[middle].sourceOffset < position.sourceOffset { low = middle + 1 }
            else { high = middle }
        }
        let cueIndex = min(low, cues.count - 1)
        let cue = cues[cueIndex]
        index = passageIndex
        elapsed = cue.startTime + cue.duration * position.characterFraction
        isPlaying = playing
        isFinished = false
    }

    public func remainingDuration(in passages: [TeleprompterPassage]) -> TimeInterval? {
        guard isPlaying, passages.indices.contains(index) else { return nil }
        let duration = passages[index].duration
        guard duration.isFinite, duration > 0 else { return 0.001 }
        return max(0.001, duration - (elapsed.isFinite ? max(0, elapsed) : 0))
    }

    public mutating func advance(by seconds: TimeInterval, passages: [TeleprompterPassage]) {
        guard isPlaying, seconds.isFinite, seconds > 0, !passages.isEmpty else { return }
        index = min(index, passages.count - 1)
        var remaining = seconds + (elapsed.isFinite ? max(0, elapsed) : 0)
        guard remaining.isFinite else {
            index = passages.count - 1; elapsed = 0; isPlaying = false; isFinished = true
            return
        }
        var traversed = 0
        while index < passages.count, traversed < passages.count {
            let rawDuration = passages[index].duration
            let duration = rawDuration.isFinite ? max(0, rawDuration) : 0
            if duration > 0, remaining < duration {
                elapsed = remaining
                return
            }
            if duration > 0 { remaining -= duration }
            elapsed = 0
            if index + 1 == passages.count {
                isPlaying = false; isFinished = true
                return
            }
            index += 1
            traversed += 1
        }
        // PRMKAR1003: bound corrupt zero/nonfinite duration traversal; no runaway timing loop.
        index = passages.count - 1; elapsed = 0; isPlaying = false; isFinished = true
    }
}
