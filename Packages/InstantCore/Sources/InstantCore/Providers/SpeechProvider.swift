import Foundation

/// What a provider is asked to do: recognize `source`, and translate into `target` if it translates.
public struct ProviderOptions: Sendable {
    public var source: Locale
    public var target: Locale.Language
    public var apiKey: String

    public init(source: Locale, target: Locale.Language, apiKey: String = "") {
        self.source = source
        self.target = target
        self.apiKey = apiKey
    }

    /// The source language's code ("ja"), which cloud services take.
    var sourceCode: String { source.language.languageCode?.identifier ?? "ja" }
}

public enum TranscriptEvent: Sendable, Equatable {
    /// In-progress speech since the last final. Each volatile replaces the previous one.
    case volatile([Token])
    /// Speech the provider has committed to. Subsequent volatiles start after it. Providers that
    /// translate send it with its translation, as one line.
    case final([Token], translation: String? = nil)
}

/// One speech service, used the same way whichever it is: `start` it on the audio and read events
/// until the stream ends; `stop` waits for the last words, `cancel` drops them.
@MainActor
public protocol SpeechProvider: AnyObject {
    /// Recent input level, for a UI meter.
    var level: LevelMeter { get }
    /// Final events carry translations. Otherwise the session splits and translates lines itself.
    var translates: Bool { get }
    func start(audio: AsyncStream<AudioChunk>) async throws -> AsyncThrowingStream<TranscriptEvent, Error>
    /// Waits for already-captured audio to be recognized. Call after the audio stream has ended.
    func stop() async
    func cancel() async
}
