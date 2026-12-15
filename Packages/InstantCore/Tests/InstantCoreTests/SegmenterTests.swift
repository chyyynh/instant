import Foundation
import Testing
@testable import InstantCore

/// One token a character, each `step` long, one after the other from `start`: as Apple times them.
private func contiguous(_ text: String, from start: TimeInterval = 0, step: TimeInterval = 0.1) -> [Token] {
    text.enumerated().map { Token(String($1), start: start + step * Double($0), end: start + step * Double($0 + 1)) }
}

@Suite struct SegmenterTests {
    let segmenter = Segmenter()

    @Test func sentencesEndAtTheirPunctuation() {
        let (segments, tail) = segmenter.split(contiguous("行きますか。はい、行きます"), isFinal: false)
        #expect(segments.map(\.text) == ["行きますか。"])
        #expect(tail?.text == "はい、行きます")
    }

    @Test func aFinalResultHasNoTail() {
        let (segments, tail) = segmenter.split(contiguous("行きますか。はい、行きます"), isFinal: true)
        #expect(segments.map(\.text) == ["行きますか。", "はい、行きます"])
        #expect(tail == nil)
    }

    /// Apple's times are contiguous: the silence before a word is in that word's duration.
    @Test func aLongTokenIsAPauseBeforeIt() {
        var tokens = contiguous("そうですね")
        tokens.append(Token("で", start: 0.5, end: 1.4))
        tokens += contiguous("も行きます", from: 1.4)
        #expect(segmenter.split(tokens, isFinal: true).segments.map(\.text) == ["そうですね", "でも行きます"])
    }

    /// Other recognizers time the sound alone: the silence is between two tokens.
    @Test func aGapBetweenTokensIsAPause() {
        let tokens = contiguous("そうですね") + contiguous("でも行きます", from: 1.3)
        let segments = segmenter.split(tokens, isFinal: true).segments
        #expect(segments.map(\.text) == ["そうですね", "でも行きます"])
        #expect(segments[1].start == 1.3)
    }

    /// A word timed as a whole says nothing of pauses inside it, however long it is.
    @Test func aLongWordIsNotAPause() {
        let tokens = [Token("However, ", start: 1.0, end: 1.5), Token("communication ", start: 1.5, end: 2.4), Token("matters.", start: 2.4, end: 2.9)]
        #expect(segmenter.split(tokens, isFinal: true).segments.map(\.text) == ["However, communication matters."])
    }

    @Test func aPeriodInsideANumberEndsNothing() {
        let tokens = contiguous("It costs 3.5 dollars. Fine")
        #expect(segmenter.split(tokens, isFinal: true).segments.map(\.text) == ["It costs 3.5 dollars.", "Fine"])
    }

    @Test func longSpeechIsCutButNotInsideAWord() {
        let text = String(repeating: "アメリカの唐辛子を持って帰ってきたけど", count: 4)
        let segments = segmenter.split(contiguous(text), isFinal: true).segments
        #expect(segments.count > 1)
        #expect(segments.map(\.text).joined() == text)
        #expect(segments.allSatisfy { $0.text.count <= segmenter.maxLength })
        for segment in segments.dropLast() {
            #expect(!segment.text.hasSuffix("アメ") && !segment.text.hasSuffix("唐"))
        }
    }

    @Test func exactTokensComeThroughAsPieces() {
        let segments = segmenter.split(contiguous("行きます。"), isFinal: true).segments
        #expect(segments[0].pieces?.map(\.text).joined() == "行きます。")
        #expect(segments[0].pieces?.first?.start == 0)
    }

    @Test func guessedTimesAreNotPieces() {
        let tokens = "行きます。".map { Token(String($0), start: 0, end: 1, isTimed: false, isExact: false) }
        #expect(segmenter.split(tokens, isFinal: true).segments[0].pieces == nil)
    }
}

@Suite struct WordTests {
    @Test func japaneseCharactersBecomeWords() throws {
        let text = "東京に行きます。"
        let pieces = text.enumerated().map { Word(text: String($1), start: Double($0), end: Double($0) + 1) }
        let words = try #require(Word.words(of: text, from: pieces))
        #expect(words.map(\.text).joined() == text)
        #expect(words.count < text.count)
        #expect(words[0].text == "東京")
        #expect(words[0].start == 0 && words[0].end == 2)
        // The full stop goes with the last word, whose time is the word's own.
        #expect(words.last?.text.hasSuffix("。") == true)
        #expect(words.last?.end == 7)
    }

    @Test func aWordSpreadOverItsLettersIsWholeAgain() throws {
        let pieces = [Word(text: " However,", start: 1.05, end: 1.52), Word(text: " due", start: 2.04, end: 2.15), Word(text: " to", start: 2.18, end: 2.27)]
        let words = try #require(Word.words(of: "However, due to", from: pieces))
        #expect(words.map(\.text) == ["However, ", "due ", "to"])
        #expect(abs(words[1].end - 2.15) < 0.001)
        #expect(words[2].start > 2.18 && words[2].end == 2.27)
    }

    @Test func piecesOfOtherTextGiveNothing() {
        #expect(Word.words(of: "行きます", from: [Word(text: "行きました", start: 0, end: 1)]) == nil)
        #expect(Word.words(of: "行きます", from: []) == nil)
    }

    @Test func wordsAreStoredAsShortArrays() throws {
        let data = try JSONEncoder().encode([Word(text: "東京", start: 1.234, end: 2)])
        #expect(String(decoding: data, as: UTF8.self) == #"[["東京",1.23,2]]"#)
        #expect(try JSONDecoder().decode([Word].self, from: data) == [Word(text: "東京", start: 1.23, end: 2)])
    }
}

@Suite struct TranscriptTests {
    @Test func aTranslatedFinalKeepsItsPieces() {
        var transcript = Transcript()
        transcript.apply(.final([Token("こんにちは", start: 1, end: 2), Token("。", start: 2, end: 2)], translation: "你好。"))
        #expect(transcript.shownCount == 1)
        #expect(transcript.lines[0].translation == "你好。")
        #expect(transcript.lines[0].words?.map(\.text).joined() == "こんにちは。")
    }

    /// A line shown while its times were still a guess stays as shown when the final comes.
    @Test func aShownLineIsLocked() {
        var transcript = Transcript()
        let guess = "行きますか。はい".map { Token(String($0), start: 0, end: 1, isTimed: false, isExact: false) }
        transcript.apply(.volatile(guess))
        #expect(transcript.lines.map(\.source) == ["行きますか。"])
        transcript.setTranslation("要去嗎？", forSource: "行きますか。")
        #expect(transcript.shownCount == 1)
        let final = "行きますか。はい、行きます。".enumerated().map { Token(String($1), start: Double($0) * 0.1, end: Double($0 + 1) * 0.1) }
        #expect(transcript.retimed.isEmpty)
        transcript.apply(.final(final))
        #expect(transcript.lines.map(\.source) == ["行きますか。", "はい、行きます。"])
        // As shown, with the final result's times for it.
        #expect(transcript.lines[0].translation == "要去嗎？")
        #expect(transcript.lines[0].words?.map(\.text).joined() == "行きますか。")
        #expect(abs(transcript.lines[0].end - 0.6) < 0.001)
        #expect(transcript.retimed == [0])
        #expect(transcript.lines[1].pieces != nil)
        #expect(abs(transcript.lines[1].start - 0.6) < 0.001)
    }

    /// The final result reads differently under a shown line: the line stays as shown, timed by
    /// the characters the two have in common, and the lines after it are timed all the same.
    @Test func aRevisedLineIsTimedByWhatItShares() throws {
        var transcript = Transcript()
        transcript.apply(.volatile("後悔します。はい。そう".map { Token(String($0), start: 3, end: 4, isTimed: false, isExact: false) }))
        transcript.setTranslation("後悔。", forSource: "後悔します。")
        transcript.setTranslation("是。", forSource: "はい。")
        #expect(transcript.shownCount == 2)
        transcript.apply(.final("航海します。はい。そうです。".enumerated().map { Token(String($1), start: 10 + Double($0) * 0.1, end: 10 + Double($0 + 1) * 0.1) }))
        #expect(transcript.lines.map(\.source) == ["後悔します。", "はい。", "そうです。"])
        let pieces = try #require(transcript.lines[0].pieces)
        #expect(pieces.map(\.text).joined() == "後悔します。")
        // 後悔 isn't in the final: it shares the time before し, which is.
        #expect(abs(pieces[0].start - 10) < 0.001 && abs(pieces[1].end - 10.2) < 0.001)
        #expect(abs(pieces[2].start - 10.2) < 0.001)
        #expect(abs(transcript.lines[0].end - 10.6) < 0.001)
        #expect(abs(transcript.lines[1].start - 10.6) < 0.001 && abs(transcript.lines[1].end - 10.9) < 0.001)
        #expect(transcript.retimed == [0, 1])
    }

    @Test func otherSpeechTimesNothing() {
        let tokens = "まったく別の話です".enumerated().map { Token(String($1), start: Double($0), end: Double($0) + 1) }
        #expect(Transcript.pieces(of: "後悔しますか", timedBy: tokens) == nil)
        #expect(Transcript.pieces(of: "後悔します", timedBy: []) == nil)
    }
}

/// A whole recording's transcript, whose words are timed apart from its text.
@Suite struct RecordingTokenTests {
    @Test func punctuationKeepsThePauseAfterIt() {
        let words = [Word(text: "正解", start: 1, end: 1.4), Word(text: "よっしゃ", start: 2.2, end: 2.8), Word(text: "です", start: 2.8, end: 3)]
        let tokens = Segmenter.tokens(of: "正解、よっしゃです。", words: words)
        #expect(Segmenter.text(tokens) == "正解、よっしゃです。")
        let segments = Segmenter().split(tokens, isFinal: true).segments
        #expect(segments.map(\.text) == ["正解、", "よっしゃです。"])
        #expect(segments[0].end == 1.4)
        #expect(segments[1].start == 2.2)
        #expect(segments[1].pieces != nil)
    }

    @Test func aWordTheTextLacksIsLeftOut() {
        let words = [Word(text: "行き", start: 0, end: 0.4), Word(text: "そう", start: 0.4, end: 0.6), Word(text: "ます", start: 0.6, end: 1)]
        #expect(Segmenter.text(Segmenter.tokens(of: "行きます。", words: words)) == "行きます。")
    }

    /// 栄 was put a frame after the word before, then silence, then 養価: one word, said after it.
    @Test func aSoundStrandedBeforeASilenceGoesWithWhatFollows() {
        let words = [Word(text: "思う", start: 1, end: 1.5), Word(text: "栄", start: 1.5, end: 1.5), Word(text: "養", start: 2.3, end: 2.5), Word(text: "価", start: 2.5, end: 2.7)]
        let segments = Segmenter().split(Segmenter.tokens(of: "思う栄養価", words: words), isFinal: true).segments
        #expect(segments.map(\.text) == ["思う", "栄養価"])
        #expect(segments[1].start == 2.3)
    }

    /// Nothing begins with っ, whatever the times say.
    @Test func aPauseBeforeASmallKanaCutsNothing() {
        let words = [Word(text: "よ", start: 1, end: 1.2), Word(text: "っしゃー", start: 1.9, end: 2.4)]
        let segments = Segmenter().split(Segmenter.tokens(of: "よっしゃー", words: words), isFinal: true).segments
        #expect(segments.map(\.text) == ["よっしゃー"])
    }

    @Test func englishWordsKeepTheirSpaces() throws {
        let words = [Word(text: "However,", start: 1.05, end: 1.52), Word(text: "due", start: 2.04, end: 2.15), Word(text: "to", start: 2.18, end: 2.27)]
        let segments = Segmenter().split(Segmenter.tokens(of: "However, due to", words: words), isFinal: true).segments
        #expect(segments.map(\.text) == ["However,", "due to"])
        let line = Line(id: 0, source: segments[1].text, translation: nil, start: 0, end: 0, pieces: segments[1].pieces)
        #expect(try #require(line.words).map(\.text) == ["due ", "to"])
    }
}
