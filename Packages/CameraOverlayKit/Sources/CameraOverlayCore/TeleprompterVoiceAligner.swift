import Foundation

// Follow-my-voice: maps recognized speech to a reading position in the script.
// Pure and bounded: every update looks only at the transcript tail and a fixed window around the cursor.
public struct TeleprompterVoiceAligner: Sendable {
    static let windowBehind = 20
    static let windowAhead = 300
    static let maximumBackwardCharacters = 20
    static let longestQuery = 16
    static let middleQuery = 11
    static let shortestQuery = 6
    static let transcriptCharacterLimit = 48
    static let committedUnitLimit = 32
    /// Jumps further than this (normalized units) need a longer, more certain query.
    static let nearJumpUnits = 40

    /// Normalized script units (Unicode scalars) and, per unit, its Character offset in `normalizedText`.
    let units: [UInt32]
    let unitSource: [Int]
    let sourceLength: Int
    /// Units of the cursor: everything before this index has been read.
    private(set) var cursorUnit: Int
    /// Tail of committed (final) speech, prepended to the next results so short segments still match.
    private var committedTail: [UInt32] = []
    /// Character comparisons in the last update (test hook for the per-update cost bound).
    private(set) var lastComparisonCount = 0

    /// Character offset into the document's normalizedText just after the last spoken character matched.
    public private(set) var sourceOffset: Int

    public init(document: TeleprompterDocument, startOffset: Int = 0) {
        var units: [UInt32] = []
        var unitSource: [Int] = []
        var offset = 0
        for character in document.normalizedText {
            let before = units.count
            Self.appendUnits(of: character, to: &units)
            if units.count > before {
                unitSource.append(contentsOf: repeatElement(offset, count: units.count - before))
            }
            offset += 1
        }
        self.units = units
        self.unitSource = unitSource
        sourceLength = offset
        sourceOffset = 0
        cursorUnit = 0
        reset(to: startOffset)
    }

    public mutating func reset(to sourceOffset: Int) {
        let clamped = min(sourceLength, max(0, sourceOffset))
        self.sourceOffset = clamped
        cursorUnit = unitIndex(atOrAfterSource: clamped)
        committedTail.removeAll(keepingCapacity: true)
    }

    /// `transcript` is the text of the current recognition result (volatile or final; volatile text
    /// is replaced by later updates for the same range). `isFinal` marks committed text.
    /// Returns the new sourceOffset when the reading position moved forward (or a small, confident
    /// re-read backward), nil when nothing confident matched or the position did not change.
    public mutating func update(transcript: String, isFinal: Bool) -> Int? {
        lastComparisonCount = 0
        var spoken: [UInt32] = []
        for character in transcript.suffix(Self.transcriptCharacterLimit) {
            Self.appendUnits(of: character, to: &spoken)
        }
        let query = committedTail + spoken
        if isFinal {
            committedTail = Array(query.suffix(Self.committedUnitLimit))
        }
        guard !units.isEmpty, !spoken.isEmpty, let match = bestMatch(query: query) else { return nil }
        let newOffset = match > 0 ? unitSource[match - 1] + 1 : 0
        cursorUnit = match
        guard newOffset != sourceOffset else { return nil }
        sourceOffset = newOffset
        return newOffset
    }

    // MARK: - Matching

    /// Returns the new cursor (unit index just after the matched speech), or nil.
    private mutating func bestMatch(query: [UInt32]) -> Int? {
        let minimum = min(Self.shortestQuery, units.count)
        guard query.count >= minimum else { return nil }
        let longest = min(Self.longestQuery, query.count, max(minimum, units.count))
        var lengths: [Int] = []
        for length in [longest, Self.middleQuery, minimum] where length <= longest && length >= minimum {
            if !lengths.contains(length) { lengths.append(length) }
        }
        let windowStart = max(0, cursorUnit - Self.windowBehind)
        let windowEnd = min(units.count, cursorUnit + Self.windowAhead)
        guard windowEnd > windowStart else { return nil }
        // Longest tail first: a shorter tail only wins when the earlier speech was improvised.
        for length in lengths {
            let tail = Array(query.suffix(length))
            if let end = match(tail: tail, windowStart: windowStart, windowEnd: windowEnd) {
                return end
            }
        }
        return nil
    }

    private mutating func match(tail: [UInt32], windowStart: Int, windowEnd: Int) -> Int? {
        let length = tail.count
        let allowedErrors = length >= 8 ? length / 4 : 0
        // Sellers approximate matching: tail fully aligned, free start in the window.
        // ends[j] = fewest edits for the tail ending just before window offset j.
        let width = windowEnd - windowStart
        var ends = [Int](repeating: Int.max, count: width + 1)
        // One column of the DP, updated in place (diagonal carried in a register).
        var column = Array(0...length)
        units.withUnsafeBufferPointer { script in
            tail.withUnsafeBufferPointer { pattern in
                column.withUnsafeMutableBufferPointer { cell in
                    ends.withUnsafeMutableBufferPointer { out in
                        for j in 1...width {
                            let unit = script[windowStart + j - 1]
                            var diagonal = cell[0] // previous column, row i - 1
                            cell[0] = 0
                            for i in 1...length {
                                let up = cell[i]   // previous column, row i
                                var value = diagonal + (pattern[i - 1] == unit ? 0 : 1)
                                if up + 1 < value { value = up + 1 }
                                if cell[i - 1] + 1 < value { value = cell[i - 1] + 1 }
                                diagonal = up
                                cell[i] = value
                            }
                            out[j] = cell[length]
                        }
                    }
                }
            }
        }
        lastComparisonCount += width * length

        guard let best = ends.dropFirst().min(), best <= allowedErrors else { return nil }
        let threshold = min(allowedErrors, best + (length >= 12 ? 1 : 0))

        // Each contiguous run under the threshold is one occurrence; its lowest (earliest) end wins.
        var candidates: [(end: Int, errors: Int)] = []
        var j = 1
        while j <= width {
            guard ends[j] <= threshold else { j += 1; continue }
            var runBest = j
            while j <= width, ends[j] <= threshold {
                if ends[j] < ends[runBest] { runBest = j }
                j += 1
            }
            candidates.append((windowStart + runBest, ends[runBest]))
        }

        var chosen: (end: Int, score: Int)?
        for candidate in candidates {
            let delta = candidate.end - cursorUnit
            if delta < 0 {
                // Re-read: only a long, near-exact tail may pull back, and never far.
                guard length >= 8, candidate.errors <= 1 else { continue }
                let back = sourceOffset - (unitSource[candidate.end - 1] + 1)
                guard back <= Self.maximumBackwardCharacters else { continue }
            } else if delta > Self.nearJumpUnits, length < 10 {
                continue
            }
            let score = delta >= 0 ? delta : -delta * 2
            if chosen == nil || score < chosen!.score { chosen = (candidate.end, score) }
        }
        return chosen?.end
    }

    private func unitIndex(atOrAfterSource offset: Int) -> Int {
        var low = 0
        var high = unitSource.count
        while low < high {
            let mid = (low + high) / 2
            if unitSource[mid] < offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    // MARK: - Normalization

    /// NFKC, case- and width-folded, Latin/Greek/Cyrillic diacritics removed (Japanese voicing marks and
    /// Hangul kept), punctuation/symbols/whitespace dropped. Emits Unicode scalars.
    static func appendUnits(of character: Character, to units: inout [UInt32]) {
        if let ascii = character.asciiValue {
            switch ascii {
            case 48...57, 97...122: units.append(UInt32(ascii))
            case 65...90: units.append(UInt32(ascii + 32))
            default: break
            }
            return
        }
        // Fast path: Hangul syllables, kana and CJK ideographs are already NFKC-stable and caseless.
        let scalars = character.unicodeScalars
        if scalars.count == 1, let scalar = scalars.first {
            switch scalar.value {
            case 0xAC00...0xD7A3, 0x3041...0x3096, 0x30A1...0x30FA, 0x4E00...0x9FFF:
                units.append(scalar.value)
                return
            default:
                break
            }
        }
        let folded = String(character).precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .decomposedStringWithCanonicalMapping
        var kept = String.UnicodeScalarView()
        var baseTakesDiacritics = false
        for scalar in folded.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark:
                if !baseTakesDiacritics { kept.append(scalar) }
            default:
                baseTakesDiacritics = scalar.value < 0x0530
                kept.append(scalar)
            }
        }
        // A mark counts only after a base that counted: emoji presentation selectors (U+FE0F),
        // keycaps (U+20E3) and marks on symbols are never spoken, so they would only cost matches.
        var baseKept = false
        for scalar in String(kept).precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                units.append(scalar.value)
                baseKept = true
            case .nonspacingMark, .spacingMark, .enclosingMark:
                let presentation = (0xFE00...0xFE0F).contains(scalar.value) || (0xE0100...0xE01EF).contains(scalar.value)
                    || scalar.value == 0x20E3
                if baseKept && !presentation { units.append(scalar.value) }
            default:
                baseKept = false
            }
        }
    }
}
