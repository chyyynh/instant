import AVFoundation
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

    /// Apple times the 。 through the silence after the sentence.
    @Test func aSentenceEndsWithItsLastWord() {
        let tokens = contiguous("行きます") + [Token("。", start: 0.4, end: 1.1)]
        let segment = segmenter.split(tokens, isFinal: true).segments[0]
        #expect(segment.text == "行きます。")
        #expect(abs(segment.end - 0.4) < 0.001)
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
        // Its last word's end: the 。 is no part of when it was said.
        #expect(abs(transcript.lines[0].end - 0.5) < 0.001)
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
        #expect(abs(transcript.lines[0].end - 10.5) < 0.001)
        #expect(abs(transcript.lines[1].start - 10.6) < 0.001 && abs(transcript.lines[1].end - 10.8) < 0.001)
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

    /// ゆ was left where its stretch of the recording begins, against the sentence before; the
    /// rest of ゆっくり comes after the silence.
    @Test func aSoundStrandedBeforeASilenceGoesWithWhatFollows() {
        let words = [Word(text: "ました", start: 1, end: 1.5), Word(text: "ゆ", start: 1.5, end: 1.66), Word(text: "っ", start: 2.9, end: 3), Word(text: "くり", start: 3, end: 3.4)]
        let segments = Segmenter().split(Segmenter.tokens(of: "ました。ゆっくり", words: words), isFinal: true).segments
        #expect(segments.map(\.text) == ["ました。", "ゆっくり"])
        #expect(abs(segments[1].start - 2.74) < 0.001)
        #expect(segments[0].end == 1.5)
    }

    /// A word said on its own after a sentence, with a pause after it, stays where it is.
    @Test func aWordOnItsOwnIsNotStranded() {
        let words = [Word(text: "です", start: 1, end: 1.5), Word(text: "はい", start: 1.5, end: 1.7), Word(text: "そう", start: 2.4, end: 2.8)]
        let tokens = Segmenter.tokens(of: "です。はい、そう", words: words)
        #expect(tokens.first { $0.text == "はい" }?.start == 1.5)
    }

    /// The recognizer has no times for 窓: it was said just before を, not with the sentence before.
    @Test func speechWithoutTimesGoesBeforeTheNextWord() throws {
        let words = [Word(text: "です", start: 42.12, end: 42.44), Word(text: "を", start: 44.2, end: 44.28), Word(text: "開けて", start: 44.28, end: 44.68)]
        let segments = Segmenter().split(Segmenter.tokens(of: "です。窓を開けて", words: words), isFinal: true).segments
        #expect(segments.map(\.text) == ["です。", "窓を開けて"])
        #expect(segments[0].end == 42.44)
        #expect(abs(segments[1].start - 44.04) < 0.001)
        let line = Line(id: 0, source: segments[1].text, translation: nil, start: 0, end: 0, pieces: segments[1].pieces)
        #expect(try #require(line.words).map(\.text).joined() == "窓を開けて")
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

@Suite struct SilenceDetectorTests {
    /// A tone from `from` to `to` seconds in a quiet buffer, at 16 kHz.
    private func buffer(seconds: Double, voiced: [ClosedRange<Double>]) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let frames = AVAudioFrameCount(seconds * 16_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for index in 0..<Int(frames) {
            let time = Double(index) / 16_000
            let loud = voiced.contains { $0.contains(time) }
            samples[index] = Float(sin(time * 2 * .pi * 220)) * (loud ? 0.3 : 0.0005)
        }
        return buffer
    }

    /// Apple's word after a pause begins, by its times, when the word before ended: the voice
    /// says when it really did.
    @Test func findsWhereTheVoiceCameBack() throws {
        let detector = SilenceDetector()
        detector.feed(buffer(seconds: 4, voiced: [0.5...1.5, 2.6...3.4]))
        let onset = try #require(detector.onset(in: 1.8...3.4, quietFrom: 1.75))
        #expect(abs(onset - 2.6) < 0.03)
        // Not the one before, and not when the quiet began after the word did.
        #expect(detector.onset(in: 2.8...3.4, quietFrom: 2.75) == nil)
        #expect(detector.onset(in: 1.8...3.4, quietFrom: 1.2) == nil)
        #expect(abs(detector.state.lastVoice - 3.4) < 0.03)
    }
}
