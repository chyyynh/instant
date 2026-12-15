import Foundation

public struct Line: Identifiable, Sendable, Equatable {
    /// Position in the transcript; stable while a provisional segment keeps its place.
    public let id: Int
    public let source: String
    public var translation: String?
    /// False while the segment is still part of the recognizer's in-progress result and may be revised.
    public var isFinal: Bool
    /// Where the line was spoken, in seconds since the session began. Exact for final results;
    /// estimated to about a second for in-progress ones (see `AppleProvider`).
    public var start: TimeInterval = 0
    public var end: TimeInterval = 0
    /// What it was recognized as, piece by piece with their times, when the recognizer's times
    /// for it are exact (`Word.words` makes its words of them).
    public var pieces: [Word]?
}

public extension Line {
    /// A caption from elsewhere, such as a saved listening that a session continues.
    init(id: Int, source: String, translation: String?, start: TimeInterval, end: TimeInterval, pieces: [Word]? = nil) {
        self.init(id: id, source: source, translation: translation, isFinal: true)
        self.start = start
        self.end = end
        self.pieces = pieces
    }

    /// Its words and when each was said, if that's known.
    var words: [Word]? { pieces.flatMap { Word.words(of: source, from: $0) } }
}

/// The running transcript, split into segments.
///
/// Apple's recognizer can go 10+ seconds between final results, so segments that are already
/// complete inside the volatile result (ended by punctuation or a pause, see `Segmenter`) are
/// surfaced as provisional lines right away. A line is shown as a caption once translated and
/// is then locked: later results never change it. Translations are cached by segment text, so a
/// provisional line that survives into the final isn't translated twice.
///
/// Every update touches only the lines that can still change (from `mutableStart` on), so the
/// cost per recognizer event doesn't grow with the length of the session.
///
/// Pure state so the event handling can be tested without audio or models.
public struct Transcript: Sendable {
    /// Captions (`lines[..<shownCount]`), then lines waiting for translation, then provisional lines.
    public private(set) var lines: [Line] = []
    /// The segment still being spoken.
    public var volatile: String { tail?.text ?? "" }
    private var tail: Segment?
    /// How many leading lines are captions: translated, in order, never changing again.
    public private(set) var shownCount = 0

    public var segmenter = Segmenter()

    /// Lines before this are final (from earlier recognizer results).
    private var finalCount = 0
    /// Lines of the current recognizer result that must not change any more: shown captions and
    /// lines settled after a pause. Later results — revisions, and the final with its own
    /// segmentation — only affect the text after them.
    private var locked: [Segment] = []
    private var translations: [String: String] = [:]
    private var inFlight: Set<String> = []
    /// Shown lines that got their exact times after they were shown, in the order they did: their
    /// text and place are as shown, only `start`, `end` and `pieces` changed. Only added to, so
    /// whoever copied the shown lines can keep count of how far it has caught up.
    public private(set) var retimed: [Int] = []

    public init() {}

    /// Index of the first line that can still change in any way.
    public var mutableStart: Int { min(finalCount, shownCount) }

    public var shownLines: ArraySlice<Line> { lines[..<shownCount] }

    /// Recognized text not yet shown as a caption: lines awaiting translation plus the segment
    /// still being spoken.
    public var pendingText: String {
        Segmenter.join(lines[shownCount...].map(\.source) + [volatile])
    }

    /// Lines with no translation and none in flight.
    public var untranslated: [Line] {
        lines[shownCount...].filter { $0.translation == nil && !inFlight.contains($0.source) }
    }

    public func line(_ id: Line.ID) -> Line? {
        lines.indices.contains(id) ? lines[id] : nil
    }

    // MARK: - Recognizer events

    public mutating func apply(_ event: TranscriptEvent) {
        switch event {
        case .volatile(let tokens):
            let (segments, tail) = segmenter.split(unlocked(tokens), isFinal: false)
            replaceCurrentResult(with: locked + segments, isFinal: false)
            self.tail = tail
        case .final(let tokens, let translation?):
            // The provider translated it as one line: shown as is.
            let text = Segmenter.text(tokens)
            if !text.isEmpty {
                translations[text] = translation
                replaceCurrentResult(with: [Segment(text: text, start: tokens.first?.start ?? 0, end: tokens.last?.end ?? 0,
                                                    pieces: Segmenter.pieces(tokens))],
                                     isFinal: true)
            } else {
                replaceCurrentResult(with: [], isFinal: true)
            }
            finalCount = lines.count
            locked = []
            tail = nil
        case .final(let tokens, nil):
            timeLocked(from: tokens)
            let (segments, _) = segmenter.split(unlocked(tokens), isFinal: true)
            replaceCurrentResult(with: locked + segments, isFinal: true)
            finalCount = lines.count
            locked = []
            tail = nil
        }
    }

    /// Treats the in-progress segment as complete, e.g. after the speaker has been silent a while
    /// but the recognizer hasn't finalized yet. Locks all lines of the current result.
    public mutating func settleTail() {
        guard let tail else { return }
        lines.append(Line(id: lines.count, source: tail.text, translation: translations[tail.text], isFinal: false,
                          start: tail.start, end: tail.end, pieces: tail.pieces))
        locked = lines[finalCount...].map(Self.segment)
        self.tail = nil
        advanceShown()
    }

    // MARK: - Translation

    public mutating func beginTranslation(forSource source: String) {
        inFlight.insert(source)
    }

    public mutating func setTranslation(_ translation: String, forSource source: String) {
        inFlight.remove(source)
        translations[source] = translation
        var lastMatch: Int?
        for index in lines.indices.dropFirst(shownCount) where lines[index].source == source {
            lines[index].translation = translation
            lastMatch = index
        }
        // A line about to be shown gets locked, along with everything before it in this result.
        if let index = lastMatch, index >= finalCount, index - finalCount + 1 > locked.count {
            locked = lines[finalCount...index].map(Self.segment)
        }
        advanceShown()
    }

    /// Lets a failed line be requested again on the next event.
    public mutating func translationFailed(forSource source: String) {
        inFlight.remove(source)
    }

    /// Up to `limit` translated lines immediately before `id`, oldest first.
    public func context(before id: Line.ID, limit: Int) -> [TranslatedLine] {
        var result: [TranslatedLine] = []
        var index = min(id, lines.count) - 1
        while index >= 0, result.count < limit {
            if let translation = lines[index].translation {
                result.append(TranslatedLine(source: lines[index].source, translation: translation))
            }
            index -= 1
        }
        return result.reversed()
    }

    // MARK: - Internals

    /// Replaces the lines of the current recognizer result, in place.
    private mutating func replaceCurrentResult(with segments: [Segment], isFinal: Bool) {
        lines.removeSubrange(finalCount...)
        for (offset, segment) in segments.enumerated() {
            lines.append(Line(id: finalCount + offset, source: segment.text, translation: translations[segment.text],
                              isFinal: isFinal, start: segment.start, end: segment.end, pieces: segment.pieces))
        }
        if shownCount > lines.count {
            // Shown captions are locked, so this shouldn't happen; if it does, the UI loses lines.
            Trace.shared.event("seg.shown_lost", ["shown": shownCount, "lines": lines.count])
            shownCount = lines.count
        }
        advanceShown()
    }

    private mutating func advanceShown() {
        while shownCount < lines.count, lines[shownCount].translation != nil {
            shownCount += 1
        }
        // Whatever is shown must be locked, including lines shown straight from the cache.
        if shownCount - finalCount > locked.count {
            locked = lines[finalCount..<shownCount].map(Self.segment)
        }
    }

    private static func segment(_ line: Line) -> Segment {
        Segment(text: line.source, start: line.start, end: line.end, pieces: line.pieces)
    }

    /// Locked lines were cut from results in progress, whose times are guesses. The final result
    /// has the exact ones, and each locked line takes those of its part of it: found as the
    /// later results' text is (`unlocked`), then matched character by character, since the final
    /// often reads a little differently than the line that was shown.
    private mutating func timeLocked(from tokens: [Token]) {
        guard !locked.isEmpty, tokens.allSatisfy(\.isExact) else { return }
        var rest = Segmenter.characters(tokens)
        for index in locked.indices {
            let text = locked[index].text
            let after = Self.dropPrefix(text, from: rest) ?? Self.dropThroughEnding(of: text, from: rest)
                ?? Self.drop(count: text.filter { !$0.isWhitespace }.count, from: rest)
            let own = Array(rest.prefix(rest.count - after.count))
            rest = after
            guard locked[index].pieces == nil, let pieces = Self.pieces(of: text, timedBy: own),
                  let first = pieces.first,
                  let last = pieces.last(where: { $0.text.contains { $0.isLetter || $0.isNumber } }) ?? pieces.last else { continue }
            locked[index] = Segment(text: text, start: first.start, end: last.end, pieces: pieces)
            let line = finalCount + index
            guard lines.indices.contains(line), lines[line].source == text else { continue }
            lines[line].start = first.start
            lines[line].end = last.end
            lines[line].pieces = pieces
            if line < shownCount { retimed.append(line) }
        }
    }

    /// `text`, character by character, with the times of the tokens that say the same: those of
    /// its characters the tokens have (the longest run of them in common, in order) take theirs,
    /// and the ones between share the time between. Nil if less than half are in common, when
    /// the tokens are other speech.
    static func pieces(of text: String, timedBy tokens: [Token]) -> [Word]? {
        let characters = Array(text)
        let spoken = tokens.filter { !$0.text.allSatisfy(\.isWhitespace) }
        guard !characters.isEmpty, let firstToken = spoken.first, let lastToken = spoken.last else { return nil }
        // Longest common subsequence, by length of the rest from each pair of positions on.
        var common = Array(repeating: Array(repeating: 0, count: spoken.count + 1), count: characters.count + 1)
        for a in characters.indices.reversed() {
            for b in spoken.indices.reversed() {
                common[a][b] = String(characters[a]) == spoken[b].text ? common[a + 1][b + 1] + 1 : max(common[a + 1][b], common[a][b + 1])
            }
        }
        let voiced = characters.filter { !$0.isWhitespace }.count
        guard common[0][0] * 2 >= voiced else { return nil }
        var times: [(start: TimeInterval, end: TimeInterval)?] = Array(repeating: nil, count: characters.count)
        var a = 0, b = 0
        while a < characters.count, b < spoken.count {
            if String(characters[a]) == spoken[b].text, common[a][b] == common[a + 1][b + 1] + 1 {
                times[a] = (spoken[b].start, spoken[b].end)
                a += 1
                b += 1
            } else if common[a + 1][b] >= common[a][b + 1] {
                a += 1
            } else {
                b += 1
            }
        }
        // The characters the tokens don't have, between two that they do, share the time between.
        var index = 0
        while index < times.count {
            guard times[index] == nil else {
                index += 1
                continue
            }
            let next = times[index...].firstIndex { $0 != nil } ?? times.count
            let from = index > 0 ? times[index - 1]!.end : firstToken.start
            let to = max(from, next < times.count ? times[next]!.start : lastToken.end)
            let step = (to - from) / Double(next - index)
            for gap in index..<next {
                times[gap] = (from + step * Double(gap - index), from + step * Double(gap - index + 1))
            }
            index = next
        }
        return zip(characters, times).map { Word(text: String($0), start: $1!.start, end: $1!.end) }
    }

    /// The tokens after the locked lines.
    private func unlocked(_ tokens: [Token]) -> [Token] {
        let characters = Segmenter.characters(tokens)
        guard !locked.isEmpty else { return characters }
        let prefix = locked.map(\.text).joined()
        if let rest = Self.dropPrefix(prefix, from: characters) { return rest }
        // The recognizer revised text under the locked captions. Revisions are usually earlier in
        // the segment, so find where the locked text *ends* in the new hypothesis and continue
        // after that; only if its ending can't be found, skip the same number of characters.
        let (rest, method) = Self.dropThroughEnding(of: prefix, from: characters)
            .map { ($0, "ending") } ?? (Self.drop(count: prefix.filter { !$0.isWhitespace }.count, from: characters), "count")
        Trace.shared.event("seg.realign", [
            "method": method,
            "locked": prefix,
            "revised": Segmenter.text(Array(characters.prefix(characters.count - rest.count))),
        ])
        return rest
    }

    /// The tokens after the occurrence of `prefix`'s last few characters nearest to where `prefix`
    /// would end, or nil if no such occurrence exists.
    static func dropThroughEnding(of prefix: String, from tokens: [Token]) -> [Token]? {
        let target = Array(prefix.filter { !$0.isWhitespace })
        // Non-whitespace characters of the new hypothesis, with their token indices.
        let indexed = tokens.enumerated().compactMap { index, token -> (Character, Int)? in
            guard let character = token.text.first, !token.text.allSatisfy(\.isWhitespace) else { return nil }
            return (character, index)
        }
        let text = indexed.map(\.0)
        for length in [8, 5, 3] where target.count >= length {
            let ending = Array(target.suffix(length))
            let matches = text.indices.dropLast(length - 1).filter { Array(text[$0..<$0 + length]) == ending }
            guard let start = matches.min(by: { abs($0 + length - target.count) < abs($1 + length - target.count) })
            else { continue }
            return Array(tokens[(indexed[start + length - 1].1 + 1)...])
        }
        return nil
    }

    static func drop(count: Int, from tokens: [Token]) -> [Token] {
        var remaining = count
        var index = 0
        while remaining > 0, index < tokens.count {
            if !tokens[index].text.allSatisfy(\.isWhitespace) { remaining -= 1 }
            index += 1
        }
        return Array(tokens[index...])
    }

    /// The tokens after `prefix`, ignoring whitespace (segments are trimmed), or nil if they don't start with it.
    static func dropPrefix(_ prefix: String, from tokens: [Token]) -> [Token]? {
        var expected = prefix.filter { !$0.isWhitespace }.makeIterator()
        var next = expected.next()
        var index = 0
        while let character = next {
            guard index < tokens.count else { return nil }
            let text = tokens[index].text
            index += 1
            if text.allSatisfy(\.isWhitespace) { continue }
            guard text == String(character) else { return nil }
            next = expected.next()
        }
        return Array(tokens[index...])
    }
}
