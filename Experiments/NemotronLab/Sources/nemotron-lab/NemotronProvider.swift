@preconcurrency import AVFoundation
import Foundation
import InstantCore
import NemotronStreamingASR

/// Nemotron 3.5 streaming recognition as a `SpeechProvider`. The model decodes greedily, so text it
/// has emitted never changes; each update is the whole session's text. What's new since the last
/// sentence end goes out as a volatile; each sentence, once its punctuation arrives, as a final.
@MainActor
final class NemotronProvider: SpeechProvider {
    let level = LevelMeter()
    let translates = false
    private let model: NemotronStreamingASRModel
    private let language: String
    private var task: Task<Void, Never>?

    init(model: NemotronStreamingASRModel, language: String) {
        self.model = model
        self.language = language
    }

    func start(audio: AsyncStream<AudioChunk>) async throws -> AsyncThrowingStream<TranscriptEvent, Error> {
        let session = try model.createSession(language: language)
        let (events, continuation) = AsyncThrowingStream<TranscriptEvent, Error>.makeStream()
        nonisolated(unsafe) let unsafeSession = session
        Trace.shared.event("asr.start", ["engine": "nemotron", "locale": language])
        task = Task.detached(priority: .userInitiated) {
            let resampler = Resampler()
            var splitter = SentenceSplitter()
            var fed = 0.0
            do {
                for await chunk in audio {
                    let samples = resampler.convert(chunk.buffer)
                    fed += Double(samples.count) / 16_000
                    for partial in try unsafeSession.pushAudio(samples) {
                        for event in splitter.events(for: partial.text, through: fed) { continuation.yield(event) }
                        Trace.shared.event("asr.result", ["kind": "volatile", "text": partial.text, "end": fed, "lag": 0])
                    }
                }
                for partial in try unsafeSession.finalize() {
                    for event in splitter.events(for: partial.text, through: fed, final: true) { continuation.yield(event) }
                    Trace.shared.event("asr.result", ["kind": "final", "text": partial.text, "end": fed, "lag": 0])
                }
                Trace.shared.event("audio.end", ["audio": fed])
                continuation.finish()
            } catch {
                Trace.shared.event("asr.error", ["error": "\(error)"])
                continuation.finish(throwing: error)
            }
        }
        return events
    }

    func stop() async { await task?.value }
    func cancel() async { task?.cancel() }
}

/// Turns the session's growing text into events: sentences up to their final punctuation as
/// finals, the rest as a volatile. Characters are tokens timed only roughly (when they arrived),
/// so they're marked untimed and never count as pauses.
struct SentenceSplitter {
    private var committed = 0
    private var lastTime = 0.0
    private static let terminators: Set<Character> = ["。", "！", "？", "!", "?", "．"]

    mutating func events(for text: String, through time: TimeInterval, final: Bool = false) -> [TranscriptEvent] {
        let characters = Array(text)
        guard characters.count > committed else { return [] }
        let new = Array(characters[committed...])
        var events: [TranscriptEvent] = []
        var cut = final ? new.count : 0
        if !final, let last = new.lastIndex(where: { Self.terminators.contains($0) }) { cut = last + 1 }
        if cut > 0 {
            events.append(.final(tokens(new[..<cut], to: time)))
            committed += cut
        }
        let rest = new[cut...]
        if !final { events.append(.volatile(tokens(rest, to: time))) }
        lastTime = time
        return events
    }

    private func tokens(_ characters: ArraySlice<Character>, to time: TimeInterval) -> [Token] {
        characters.map { Token(String($0), start: lastTime, end: time, isTimed: false) }
    }
}

/// Any capture format to 16 kHz mono Float32, the model's input.
final class Resampler {
    private let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?

    func convert(_ input: AVAudioPCMBuffer) -> [Float] {
        if converter?.inputFormat != input.format { converter = AVAudioConverter(from: input.format, to: output) }
        guard let converter else { return [] }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * 16_000 / input.format.sampleRate) + 32
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
        var consumed = false
        var error: NSError?
        converter.convert(to: buffer, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return input
        }
        guard let data = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }
}
