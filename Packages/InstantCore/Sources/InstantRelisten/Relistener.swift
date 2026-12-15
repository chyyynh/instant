import CoreML
import FluidAudio
import Foundation
import InstantCore

/// The model a recording is heard again with: Cohere Transcribe 2 Nano (Apache 2.0), converted to
/// Core ML by FluidInference and run on this device by FluidAudio. It isn't in the app: at about
/// 570 MB it would make the app twenty times its size, so it's downloaded when asked for.
///
/// Measured on 100 clips of Japanese television speech (ReazonSpeech), it gets 8% of the
/// characters wrong where Apple's recognizer, which the live captions come from, gets 22%; it
/// can't recognize speech as it's spoken, only a recording.
public enum RelistenModel {
    public static let name = "Cohere Transcribe 2 Nano"
    /// What the download takes on disk, about.
    public static let bytes: Int64 = 570_000_000
    private static let repo = Repo.cohereTranscribe2NanoCoreml

    /// ~/Library/Application Support/Instant/Models.
    public static var standardFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Instant/Models", directoryHint: .isDirectory)
    }

    static func directory(in folder: URL) -> URL {
        folder.appending(path: repo.folderName, directoryHint: .isDirectory)
    }

    /// Written once the model has been downloaded whole and loaded: a download cut short isn't one.
    private static func marker(in folder: URL) -> URL {
        directory(in: folder).appending(path: "installed")
    }

    public static func isInstalled(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: marker(in: folder).path)
    }

    /// Whether it knows this language ("ja"): it was trained on fourteen.
    public static func supports(languageCode: String?) -> Bool {
        language(languageCode) != nil
    }

    static func language(_ code: String?) -> CohereAsrConfig.Language? {
        code.flatMap { CohereAsrConfig.Language(rawValue: $0) }
    }

    public enum Stage: Sendable, Equatable {
        /// From Hugging Face, this far (0…1).
        case downloading(Double)
        /// The first load compiles it for this device's Neural Engine, which takes about a minute
        /// on a Mac; after that it loads at once.
        case preparing
    }

    /// Downloads the model into `folder` and gets it ready. Files already there aren't fetched again.
    public static func install(in folder: URL, progress: @escaping @Sendable (Stage) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        progress(.downloading(0))
        try await ModelHub.download(repo, to: folder) { update in
            // A download is the first half of what FluidAudio counts (the other is loading).
            if case .downloading = update.phase { progress(.downloading(min(update.fractionCompleted * 2, 1))) }
        }
        progress(.preparing)
        _ = try await load(from: folder)
        // Not for backups: it can be downloaded again.
        var directory = directory(in: folder)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        try Data().write(to: marker(in: folder))
    }

    public static func remove(from folder: URL) {
        try? FileManager.default.removeItem(at: directory(in: folder))
    }

    static func load(from folder: URL) async throws -> CoherePipeline.LoadedModels {
        let directory = directory(in: folder)
        #if os(iOS)
        // An iPhone app may not use the GPU once it's in the background, where a long
        // recording is finished; the heads that time the words are small enough for the CPU.
        let heads = MLComputeUnits.cpuOnly
        #else
        let heads = MLComputeUnits.cpuAndGPU
        #endif
        return try await CoherePipeline.loadModels(encoderDir: directory, decoderDir: directory, vocabDir: directory,
                                                   model: .transcribe2Nano, alignmentComputeUnits: heads)
    }
}

public enum RelistenError: Error {
    /// The model doesn't know the recording's language.
    case unsupportedLanguage
    /// Nothing was recognized in the recording.
    case nothingHeard
}

/// Hears a recording again, whole, with `RelistenModel`: more accurate than the live captions,
/// punctuated, and with when each word was said.
public enum Relistener {
    /// The recording's captions, untranslated: its speech cut into sentences as live speech is,
    /// each with its words' times. `source` is the language spoken ("ja-JP").
    public static func lines(of recording: URL, source: Locale, modelFolder: URL) async throws -> [Line] {
        let language = source.language
        let tokens = try await tokens(of: recording, languageCode: language.languageCode?.identifier,
                                      toTraditional: language.languageCode == .chinese && language.maximalIdentifier.contains("Hant"),
                                      modelFolder: modelFolder)
        return Segmenter().split(tokens, isFinal: true).segments.enumerated().map { index, segment in
            Line(id: index, source: segment.text, translation: nil, start: segment.start, end: segment.end, pieces: segment.pieces)
        }
    }

    /// The recording's speech as tokens for `Segmenter`, timed from its start. The model is loaded
    /// for this and let go after: it takes a few hundred megabytes while it runs (five minutes
    /// of speech took 6 s and 300 MB on an M-series Mac).
    public static func tokens(of recording: URL, languageCode: String?, toTraditional: Bool = false,
                              modelFolder: URL) async throws -> [Token] {
        guard let language = RelistenModel.language(languageCode) else { throw RelistenError.unsupportedLanguage }
        let models = try await RelistenModel.load(from: modelFolder)
        // The whole recording at 16 kHz: 230 MB an hour.
        let samples = try AudioConverter().resampleAudioFile(recording)
        // `.clean` leaves out the ums and repeated starts, as captions should.
        let result = try await CoherePipeline().transcribeLong(audio: samples, models: models, language: language,
                                                               transcriptMode: .clean)
        var text = result.text
        var words = (result.wordTimings ?? []).map { Word(text: $0.word, start: $0.startTime, end: $0.endTime) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RelistenError.nothingHeard }
        if toTraditional {
            // Chinese comes out Simplified. The transform keeps the characters one for one, so
            // the words still spell the text.
            let transform = StringTransform("Hans-Hant")
            text = text.applyingTransform(transform, reverse: false) ?? text
            words = words.map { Word(text: $0.text.applyingTransform(transform, reverse: false) ?? $0.text, start: $0.start, end: $0.end) }
        }
        if language == .japanese || language == .chinese {
            // It writes ! and ? as in English; between 漢字 and かな they're set full width.
            let wide: (String) -> String = { $0.replacingOccurrences(of: "!", with: "！").replacingOccurrences(of: "?", with: "？") }
            text = wide(text)
            words = words.map { Word(text: wide($0.text), start: $0.start, end: $0.end) }
        }
        // Without word times (the heads failed to load), the text still stands, as one stretch.
        guard !words.isEmpty else {
            return [Token(text, start: 0, end: Double(samples.count) / 16_000, isTimed: false, isExact: false)]
        }
        return Segmenter.tokens(of: text, words: words)
    }
}
