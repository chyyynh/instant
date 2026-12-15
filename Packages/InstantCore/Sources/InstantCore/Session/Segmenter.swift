import Foundation

/// A recognized character (or short run) and where it sits in the audio.
public struct Token: Sendable, Equatable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval
    /// Whether a long duration means a pause before it. Apple's times are contiguous, so silence
    /// goes into the token after it; false for a recognizer whose times are the sound alone, and
    /// when the time range was spread evenly over a multi-character run.
    public let isTimed: Bool
    /// False when the times are a guess (those of speech still in progress are, to about a
    /// second): enough to order lines by, not to say when a word was spoken.
    public let isExact: Bool
    /// Silence between the token before and this one, where their times leave some. Found by
    /// `Segmenter.characters`.
    var gap: TimeInterval = 0

    public init(_ text: String, start: TimeInterval, end: TimeInterval, isTimed: Bool = true, isExact: Bool = true) {
        self.text = text
        self.start = start
        self.end = end
        self.isTimed = isTimed
        self.isExact = isExact
    }

    var duration: TimeInterval { end - start }
    /// How long the speaker paused before it, as far as its times say.
    var pauseEvidence: TimeInterval { (isTimed ? duration : 0) + gap }
}

/// A piece of recognized speech and where it sits in the audio (seconds since the session began).
public struct Segment: Sendable, Equatable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval
    /// What it was recognized as, piece by piece with their times, when those are exact.
    public var pieces: [Word]?
}

/// Splits recognized speech into readable segments.
///
/// Apple's recognizer often omits punctuation in fast conversation, so punctuation alone yields
/// paragraph-long lines. Its token time ranges are contiguous — silence is absorbed into the
/// duration of the token that follows it — so a pause shows up as one unusually long token.
/// Measured on a podcast clip: median token 0.12s, p95 0.36s; pauses run 0.5–1s. Other
/// recognizers time the sound alone, and a pause is the gap between two tokens.
public struct Segmenter: Sendable, Equatable {
    /// A token after a pause longer than this starts a new segment.
    public var pauseThreshold: TimeInterval = 0.45
    /// Segments longer than this are split again at their longest internal pause. Doubled for
    /// languages written with spaces, whose words are several characters long.
    public var maxLength = 40
    /// Never split this close to either end of a long segment, to avoid one- or two-character scraps.
    public var minPieceLength = 6

    static let terminators: Set<String> = ["。", "！", "？", "!", "?", "．"]

    public init() {}

    /// Returns complete segments and the trailing in-progress text.
    /// - Parameter isFinal: When true, the trailing text is complete too and is returned as a segment.
    public func split(_ tokens: [Token], isFinal: Bool) -> (segments: [Segment], tail: Segment?) {
        var groups: [[Token]] = []
        var current: [Token] = []
        let characters = Self.characters(tokens)
        for (index, token) in characters.enumerated() {
            if token.pauseEvidence > pauseThreshold, !current.isEmpty, !Self.continues(token.text) {
                groups.append(current)
                current = []
            }
            current.append(token)
            if Self.endsSentence(characters, at: index) {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }

        var pieces = groups.flatMap(splitLong)
        // The last piece is still being spoken unless the recognizer finalized it or it ended a sentence.
        var tail: [Token] = []
        if !isFinal, let last = pieces.last, !Self.endsSentence(last, at: last.count - 1) {
            tail = pieces.removeLast()
        }
        return (pieces.compactMap(Self.segment), Self.segment(tail))
    }

    /// Whether nothing begins with this character, whatever pause its times show before it: the
    /// small kana and the long vowel mark are the middle of a word (よ｜っしゃー), and a mark
    /// that closes belongs to what it closes.
    static func continues(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        return "っゃゅょぁぃぅぇぉゎッャュョァィゥェォヮー々、。，．！？!?,.」』）)".contains(first)
    }

    /// Whether the character at `index` ends a sentence: 。！？ and the like, or a period after a
    /// word of a language written with spaces ("light. Things"), but not inside "3.5".
    static func endsSentence(_ characters: [Token], at index: Int) -> Bool {
        guard characters.indices.contains(index) else { return false }
        let text = characters[index].text
        if terminators.contains(text) { return true }
        guard text == ".", index > 0, isSpacedLetter(characters[index - 1].text) else { return false }
        return index + 1 == characters.count || characters[index + 1].text.allSatisfy(\.isWhitespace)
    }

    static func segment(_ tokens: [Token]) -> Segment? {
        let text = text(tokens)
        guard !text.isEmpty, let first = tokens.first, let last = tokens.last else { return nil }
        // It ends with its last word: a 。 after it is timed, by Apple, through the silence
        // that follows (half a second and more), which isn't the sentence's.
        let spoken = tokens.last { $0.text.contains { $0.isLetter || $0.isNumber } } ?? last
        return Segment(text: text, start: first.start, end: spoken.end, pieces: pieces(tokens))
    }

    /// The tokens as timed pieces of a line, if their times are when they were spoken.
    static func pieces(_ tokens: [Token]) -> [Word]? {
        guard !tokens.isEmpty, tokens.allSatisfy(\.isExact) else { return nil }
        return tokens.map { Word(text: $0.text, start: $0.start, end: $0.end) }
    }

    /// Cuts left to right, choosing each cut only from the first `maxLength` characters, so a cut
    /// never moves as more speech is appended — otherwise every growth would re-split (and
    /// re-translate) the earlier pieces.
    private func splitLong(_ group: [Token]) -> [[Token]] {
        let spaced = group.count(where: { Self.isSpacedLetter($0.text) }) * 2 > group.count
        let (maxLength, minPieceLength) = spaced ? (maxLength * 2, minPieceLength * 2) : (maxLength, minPieceLength)
        guard group.count > maxLength else { return [group] }
        let window = minPieceLength...min(maxLength, group.count - minPieceLength)
        guard !window.isEmpty else { return [group] }
        // Best cut: the longest pause, nudged toward commas and casual sentence-final particles;
        // ties (e.g. untimed volatile text) go to the latest position, keeping pieces long.
        let cut = window.max { a, b in
            let (scoreA, scoreB) = (cutScore(group, before: a), cutScore(group, before: b))
            return scoreA != scoreB ? scoreA < scoreB : a < b
        }!
        return [Array(group[..<cut])] + splitLong(Array(group[cut...]))
    }

    static let clauseEndings = ["けど", "ので", "から", "さ", "ね", "よ", "、"]

    private func cutScore(_ group: [Token], before index: Int) -> Double {
        let preceding = group[max(0, index - 2)..<index].map(\.text).joined()
        let next = group[index].text
        let endsClause = Self.clauseEndings.contains { preceding.hasSuffix($0) }
            && !["ん", "い", "う", "っ"].contains(next) // さん, ない, よう, よっ… are inside words
        // Never inside a katakana or kanji word (アメ|リカ, 唐|辛子).
        let insideWord = Self.wordScript(group[index - 1].text) != nil
            && Self.wordScript(group[index - 1].text) == Self.wordScript(next)
        // Languages written with spaces: at a space, never inside a word, best after a comma or
        // a sentence's end.
        let insideSpacedWord = Self.isSpacedLetter(group[index - 1].text) && Self.isSpacedLetter(next)
        let endsSpacedClause = [", ", ". ", "; ", ": "].contains { preceding.hasSuffix($0) }
        return group[index].pauseEvidence + (endsClause || endsSpacedClause ? 0.25 : 0)
            - (insideWord || insideSpacedWord ? 1 : 0)
    }

    /// A letter, digit or apostrophe of a script written with spaces between words (Latin,
    /// Cyrillic, Hangul…): not CJK, kana or punctuation.
    static func isSpacedLetter(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return false }
        if scalar == "'" || scalar == "’" || scalar == "-" { return true }
        guard CharacterSet.alphanumerics.contains(scalar) else { return false }
        return !isUnspaced(scalar)
    }

    /// Scripts written without spaces between words: CJK ideographs, kana, Thai.
    static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
             0xFF66...0xFF9F, 0x0E00...0x0E7F, 0x3000...0x303F, 0xFF00...0xFF65:
            return true
        default:
            return false
        }
    }

    /// Pieces of speech run together for display, with a space between them where the
    /// language puts one ("…mechanics. Quantum…", but "…ですか。じゃあ…").
    public static func join(_ pieces: some Sequence<String>) -> String {
        var result = ""
        for piece in pieces where !piece.isEmpty {
            if let last = result.unicodeScalars.last, let first = piece.unicodeScalars.first,
               !isUnspaced(last), !isUnspaced(first),
               !CharacterSet.whitespaces.contains(last), !CharacterSet.whitespaces.contains(first) {
                result += " "
            }
            result += piece
        }
        return result
    }

    private enum Script { case katakana, kanji }

    private static func wordScript(_ text: String) -> Script? {
        guard let scalar = text.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x30A0...0x30FF, 0x31F0...0x31FF: return .katakana // includes ー
        case 0x4E00...0x9FFF, 0x3400...0x4DBF: return .kanji
        default: return nil
        }
    }

    /// One token per character. Multi-character runs (volatile results carry a single time range
    /// for the whole text) are spread evenly, which carries no pause information but keeps
    /// punctuation and length handling working.
    static func characters(_ tokens: [Token]) -> [Token] {
        var result = tokens.flatMap { token -> [Token] in
            let characters = Array(token.text)
            guard characters.count > 1 else { return [token] }
            // Volatile results come as one run spanning everything since the last final (seen:
            // 13 characters over 34s); spreading that would make every character look like a pause.
            let step = token.duration / Double(characters.count)
            return characters.enumerated().map { offset, character in
                let start = token.start + step * Double(offset)
                return Token(String(character), start: start, end: start + step, isTimed: false, isExact: token.isExact)
            }
        }
        // Silence the times leave between two tokens (none in Apple's, which are contiguous).
        for index in result.indices.dropFirst() where result[index].isExact && result[index - 1].isExact {
            result[index].gap = max(0, result[index].start - result[index - 1].end)
        }
        return result
    }

    static func text(_ tokens: [Token]) -> String {
        let joined = tokens.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop segments that are nothing but punctuation.
        return joined.allSatisfy { terminators.contains(String($0)) } ? "" : joined
    }
}

public extension Segmenter {
    /// Tokens for a transcript whose recognizer times its words apart from its text, as one that
    /// transcribes a whole recording does: `words` are the timed ones, in order, and `text` has
    /// them with whatever stands between, which has no times of its own.
    ///
    /// Between two words, the marks that close what was said (。、 and spaces) take the moment the
    /// word before them ends, so the silence up to the next word stays a gap, which is how a
    /// pause shows. Anything else there is speech the recognizer couldn't time (it has no times
    /// for some kanji: 窓, 荷), said just before the word after it. A word not found in the text
    /// soon after the one before it is left out.
    static func tokens(of text: String, words: [Word]) -> [Token] {
        // Where each word is in the text.
        var found: [(range: Range<String.Index>, start: TimeInterval, end: TimeInterval)] = []
        var cursor = text.startIndex
        for word in words {
            let wanted = word.text.trimmingCharacters(in: .whitespaces)
            // Not far on: a word the text doesn't have must not be found in a later sentence.
            let limit = text.index(cursor, offsetBy: wanted.count + 24, limitedBy: text.endIndex) ?? text.endIndex
            guard !wanted.isEmpty, let range = text.range(of: wanted, range: cursor..<limit) else { continue }
            found.append((range, word.start, max(word.end, word.start)))
            cursor = range.upperBound
        }
        // A recording is aligned a stretch at a time, and a stretch's first sound can be left
        // where the stretch begins, on the far side of the silence before the speech: against
        // the word before it, then nothing for a while, then the rest of its own word (ゆ … っくり).
        // It was said with what follows.
        for index in found.indices.dropLast() where found[index].range.upperBound == found[index + 1].range.lowerBound {
            let length = found[index].end - found[index].start
            let after = found[index + 1].start - found[index].end
            let before = index > 0 ? found[index].start - found[index - 1].end : 0
            if length <= 0.24, before < 0.05, after >= 0.3 {
                found[index].start = found[index + 1].start - length
                found[index].end = found[index + 1].start
            }
        }

        var tokens: [Token] = []
        cursor = text.startIndex
        var last = found.first?.start ?? 0
        /// What stands before the next word (or the end): closing marks at `last`, then untimed
        /// speech up against `next`, at about the pace of speech.
        func fill(to end: String.Index, next: TimeInterval?) {
            guard cursor < end else { return }
            let between = text[cursor..<end]
            let split = between.firstIndex { !$0.isWhitespace && !Self.continues(String($0)) } ?? between.endIndex
            if between.startIndex < split {
                tokens.append(Token(String(between[..<split]), start: last, end: last, isTimed: false))
            }
            guard split < between.endIndex else { return }
            let unsaid = String(between[split...])
            let from = next.map { max(last, $0 - 0.16 * Double(unsaid.count)) } ?? last
            tokens.append(Token(unsaid, start: from, end: next ?? last, isTimed: false))
        }
        for word in found {
            fill(to: word.range.lowerBound, next: word.start)
            // Timed as a whole: how long a word lasts says nothing of a pause before it.
            tokens.append(Token(String(text[word.range]), start: word.start, end: word.end, isTimed: false))
            cursor = word.range.upperBound
            last = word.end
        }
        fill(to: text.endIndex, next: nil)
        return tokens
    }
}
