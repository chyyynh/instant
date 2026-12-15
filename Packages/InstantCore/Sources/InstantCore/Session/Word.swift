import Foundation
import NaturalLanguage

/// A word of a caption and when it was said, in seconds on the listening's clock. In a language
/// written without spaces it's what the system takes for a word (行っ, ちゃっ, て). Punctuation and
/// spaces go with the word they follow, so a caption's words, joined, are its text.
public struct Word: Hashable, Sendable {
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval

    public init(text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// On disk as `["word", 1.23, 1.5]`: a listening has thousands.
extension Word: Codable {
    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        text = try container.decode(String.self)
        start = try container.decode(TimeInterval.self)
        end = try container.decode(TimeInterval.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(text)
        try container.encode((start * 100).rounded() / 100)
        try container.encode((end * 100).rounded() / 100)
    }
}

public extension Word {
    /// The words of `text`, timed from what a recognizer timed: `pieces` are its characters, word
    /// pieces or words, which joined are `text` (but for spaces at its ends). Nil if they aren't,
    /// so times never land on the wrong words.
    static func words(of text: String, from pieces: [Word]) -> [Word]? {
        // A time for each character: a piece of several is spread over them, which is exact
        // again once they're back in one word.
        var characters: [(character: Character, start: TimeInterval, end: TimeInterval)] = []
        for piece in pieces {
            let count = piece.text.count
            let step = (piece.end - piece.start) / Double(max(count, 1))
            for (offset, character) in piece.text.enumerated() {
                characters.append((character, piece.start + step * Double(offset), piece.start + step * Double(offset + 1)))
            }
        }
        while let first = characters.first, first.character.isWhitespace { characters.removeFirst() }
        while let last = characters.last, last.character.isWhitespace { characters.removeLast() }
        guard !characters.isEmpty, String(characters.map(\.character)) == text else { return nil }

        // Where the words are: for 日本語 and 中文 too, which have no spaces to go by.
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var ranges: [Range<Int>] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            ranges.append(text.distance(from: text.startIndex, to: range.lowerBound)..<text.distance(from: text.startIndex, to: range.upperBound))
            return true
        }
        guard !ranges.isEmpty else {
            return [Word(text: text, start: characters[0].start, end: characters[characters.count - 1].end)]
        }
        return ranges.enumerated().map { index, range in
            // With what's before the first word (「), and what follows each (、。 and spaces).
            let from = index == 0 ? 0 : range.lowerBound
            let to = index + 1 < ranges.count ? ranges[index + 1].lowerBound : characters.count
            return Word(text: String(characters[from..<to].map(\.character)),
                        start: characters[range.lowerBound].start, end: characters[range.upperBound - 1].end)
        }
    }
}
