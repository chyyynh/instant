import Foundation
import Observation
@preconcurrency import Translation

/// Wires audio → recognition → translation and publishes the transcript for the UI.
@MainActor
@Observable
public final class LiveSession {
    public enum Input: String, CaseIterable, Identifiable, Sendable {
        case microphone
        case systemAudio

        public var id: String { rawValue }

        public static var available: [Input] {
            #if os(macOS)
            allCases
            #else
            [.microphone]
            #endif
        }
    }

    public enum Status: Equatable, Sendable {
        case idle
        case preparing(String)
        case running
        case failed(String)

        public var isActive: Bool {
            switch self {
            case .preparing, .running: true
            case .idle, .failed: false
            }
        }
    }

    /// Full pipeline state. Not observed directly: it changes several times a second, and views
    /// observing it would all re-render. Views use `captions` and `pendingText`.
    @ObservationIgnored public private(set) var transcript = Transcript() {
        didSet { publish() }
    }
    /// Shown captions, append-only: a caption never changes once added.
    public private(set) var captions: [Line] = []
    /// Recognized text not yet a caption (Japanese only).
    public private(set) var pendingText = ""
    /// A draft translation of `pendingText`, kept up as it grows so the meaning shows while the
    /// sentence is still being spoken. The lines' own translations replace it as captions.
    /// Empty when the provider translates, or until the first draft arrives.
    public private(set) var pendingTranslation = ""
    /// Lines are translated on device, so `pendingTranslation` follows the speech.
    public var draftsTranslation: Bool { translator != nil || demoDrafts }
    /// A demo state with a draft translation (`showDemoState`).
    private var demoDrafts = false
    public private(set) var status: Status = .idle {
        didSet { if status != oldValue { Trace.shared.event("session.status", ["status": "\(status)"]) } }
    }
    public var sourceLocale: Locale
    public var targetLanguage: Locale.Language
    public var input: Input = .microphone
    /// What the running session is listening to, for display ("麥克風", "Mac 聲音", a file name).
    public private(set) var sourceDescription = ""

    /// Non-nil while the translation pair needs downloading. The UI attaches
    /// `.translationTask(_:)` with it (the system consent sheet needs a view), calls
    /// `prepareTranslation()`, then `translationDownloadFinished()`.
    public private(set) var translationDownload: TranslationSession.Configuration?

    /// When the running session started listening; nil when not running.
    public private(set) var startedAt: Date?
    /// Where this session's audio begins in the listening it continues: the earlier recording's
    /// length, which its captions' times are counted on from. 0 for a new listening.
    public private(set) var timeOffset: TimeInterval = 0
    /// The captions of the listening this session continues, shown before its own.
    private var earlier: [Line] = []
    /// How many of `transcript.retimed` are in `captions`.
    private var retimedApplied = 0

    /// Keep the audio, so it can be played back with the captions after stopping.
    public var recordingEnabled = true
    /// The last session's audio, once it has stopped. Captions' times are positions in it.
    public struct Recording: Equatable, Sendable {
        public let url: URL
        public let duration: TimeInterval
        /// When listening started.
        public let started: Date
    }
    public private(set) var recording: Recording?

    /// How many earlier lines are passed to context-aware translators.
    public var contextLimit = 6
    /// With no new recognition for this long, the in-progress segment is treated as complete.
    /// Longer than the recognizer's ~1s update cadence so ongoing speech isn't cut.
    public var settleDelay: Duration = .milliseconds(1500)
    /// Sooner than that, it's complete once the audio has been quiet this long and the recognizer
    /// has caught up with the end of the speech. Nil: wait for `settleDelay` only.
    public var silenceToSettle: Duration? = .milliseconds(500)
    /// A provisional line is translated only after its text has stayed the same this long; the
    /// recognizer often revises the last second or two. Final lines are translated immediately.
    public var stableDelay: Duration = .milliseconds(400)

    private var audioSource: AudioSource?
    private var provider: SpeechProvider?
    /// Translates lines on device, for providers that only recognize.
    private var translator: Translator?
    private var eventsTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    /// Where speech last ended in the audio, from its loudness.
    private var silence = SilenceDetector()
    /// Audio time the recognizer's latest result reaches.
    private var recognizedThrough: TimeInterval = 0
    private var draftTask: Task<Void, Never>?
    /// The `pendingText` that `pendingTranslation` translates.
    private var draftedSource = ""
    private var stableTimers: [String: Task<Void, Never>] = [:]
    private var stallProbe: Task<Void, Never>?
    private var audioTasks: [Task<Void, Never>] = []
    private var handleTimes: [Double] = []
    /// Keeps macOS from App-Napping us while the user watches another app: in the background,
    /// translation round-trips went from ~70ms to ~1.3s without it.
    private var activity: NSObjectProtocol?
    private var downloadContinuation: CheckedContinuation<Void, Never>?
    /// Translation found the language pair missing mid-session (the check before starting can say
    /// it's installed when it isn't); translations wait for the download.
    private var awaitingLanguagePack = false
    /// Failed translation attempts by source text; a line that keeps failing would hold back every
    /// caption after it, so it's shown untranslated after `maxTranslationAttempts`.
    private var translationFailures: [String: Int] = [:]
    private static let maxTranslationAttempts = 3
    private var startCancelled = false
    private var recorderTask: Task<Double, Never>?
    private var recordingURL: URL?

    /// Who recognizes (and maybe translates) speech. Cloud engines need `apiKey(engine)` to return a key.
    public var engine: SpeechEngine = .apple
    /// A key for a cloud engine, asked for each time a session connects to it. Unless set: the
    /// one in the engine's environment variable, for development.
    public var apiKey: @Sendable (SpeechEngine) async throws -> String? = { $0.environmentKey }
    /// Recognizes with this provider instead of the engine's, for trying out a recognizer that
    /// isn't an engine yet (Experiments/). The engine should be `.apple`, which needs no key.
    public var makeProvider: ((ProviderOptions) -> SpeechProvider)?

    public init(sourceLocale: Locale = Locale(identifier: "ja-JP"),
                targetLanguage: Locale.Language = Locale.Language(identifier: "zh-Hant-TW")) {
        self.sourceLocale = sourceLocale
        self.targetLanguage = targetLanguage
    }

    /// Starts a session. `audioSource` overrides `input` (used for file playback in the lab).
    /// `earlier` and `offset` continue a listening: its captions show first, and this session's
    /// are timed from `offset` on, the end of its recording, to which this one is joined.
    public func start(audioSource override: AudioSource? = nil, continuing earlier: [Line] = [], after offset: TimeInterval = 0) async {
        guard !status.isActive else { return }
        // A recorded session's captions belong to its recording: start afresh.
        if recording != nil || !earlier.isEmpty { clear() }
        if !earlier.isEmpty {
            self.earlier = earlier
            timeOffset = offset
            captions = earlier
        }
        startCancelled = false
        // Say so at once rather than show "preparing" for a moment and take it back.
        if override == nil, input == .microphone, let problem = MicrophoneSource.unavailable {
            status = .failed(problem.localizedDescription)
            return
        }
        Trace.shared.begin()
        Trace.shared.event("session.start", [
            "source": sourceLocale.identifier(.bcp47),
            "target": targetLanguage.maximalIdentifier,
            "input": override.map { "\(type(of: $0))" } ?? input.rawValue,
            "engine": engine.rawValue,
        ])
        do {
            let engine = engine
            let apiKey = apiKey
            let options = ProviderOptions(source: sourceLocale, target: targetLanguage) {
                guard let key = try await apiKey(engine), !key.isEmpty else { throw SessionError.missingAPIKey(engine) }
                return key
            }
            let provider = makeProvider?(options) ?? engine.makeProvider(options)

            if !provider.translates {
                status = .preparing(String(localized: "準備翻譯…", bundle: .module))
                let translator = try await makeTranslator()
                self.translator = translator
                try checkCancelled()
                // The first translation loads the model (~0.5s); do it before anyone is waiting.
                Task { _ = try? await translator.translate("OK.", context: []) }
            }

            status = .preparing(String(localized: "開啟音訊…", bundle: .module))
            let source = override ?? makeAudioSource()
            audioSource = source
            sourceDescription = (source as? FileAudioSource)?.name ?? (input == .microphone ? "麥克風" : "Mac 聲音")
            var chunks = try await source.start()
            // Recognition and the recorder each get every chunk, in parallel.
            var consumers: [AsyncStream<AudioChunk>.Continuation] = []
            if recordingEnabled {
                let (forRecorder, toRecorder) = AsyncStream<AudioChunk>.makeStream()
                consumers.append(toRecorder)
                let url = FileManager.default.temporaryDirectory
                    .appending(path: "Instant recordings", directoryHint: .isDirectory)
                    .appending(path: "\(UUID().uuidString).m4a")
                let recorder = AudioRecorder(url: url)
                recordingURL = url
                recorderTask = Task.detached(priority: .utility) { await recorder.run(forRecorder) }
            }
            let (forRecognition, toRecognition) = AsyncStream<AudioChunk>.makeStream()
            consumers.append(toRecognition)
            let input = chunks
            silence = SilenceDetector()
            recognizedThrough = 0
            audioTasks.append(Task.detached(priority: .userInitiated) { [consumers, silence] in
                for await chunk in input {
                    silence.feed(chunk.buffer)
                    for consumer in consumers { consumer.yield(chunk) }
                }
                for consumer in consumers { consumer.finish() }
            })
            chunks = forRecognition

            status = .preparing(engine.isCloud ? String(localized: "連線到 \(engine.name)…", bundle: .module) : String(localized: "準備語音辨識…", bundle: .module))
            self.provider = provider
            let events = try await provider.start(audio: chunks)
            try checkCancelled()

            status = .running
            startedAt = .now
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
                reason: "Live captions and translation")
            stallProbe = Task { await Self.probeMainThreadStalls() }
            eventsTask = Task { [weak self] in
                do {
                    for try await event in events { self?.handle(event) }
                    self?.finish(nil)
                } catch {
                    self?.finish(error)
                }
            }
        } catch {
            await teardown()
            status = error is CancellationError ? .idle : .failed(error.localizedDescription)
        }
    }

    /// Abandons a start that's still preparing (e.g. downloading the translation languages).
    public func cancelStart() {
        guard case .preparing = status else { return }
        startCancelled = true
        translationDownloadFinished()
    }

    private func checkCancelled() throws {
        if startCancelled { throw CancellationError() }
    }

    /// Stops capture; already-heard speech is still recognized and translated.
    public func stop() async {
        audioSource?.stop()
        await provider?.stop()
        await eventsTask?.value
    }

    /// Input level 0…1 for a meter; 0 when not listening.
    public var audioLevel: Float { provider?.level.value ?? 0 }

    public func clear() {
        guard !status.isActive else { return }
        discardRecording()
        earlier = []
        timeOffset = 0
        transcript = Transcript()
        captions = []
        pendingTranslation = ""
        draftedSource = ""
        status = .idle
    }

    /// Deletes the last session's audio (after it has been saved elsewhere, or isn't wanted).
    public func discardRecording() {
        if let recording { try? FileManager.default.removeItem(at: recording.url) }
        recording = nil
    }

    #if DEBUG
    /// Debug-only: puts the session in a canned listening state (captions, speech in progress)
    /// without running the pipeline, so the UI can be checked where speech recognition can't run,
    /// such as the Simulator.
    public func showDemoState(captions demo: [(source: String, translation: String)],
                              pending: String, pendingTranslation draft: String = "", elapsed: TimeInterval) {
        captions = demo.enumerated().map { index, line in
            var caption = Line(id: index, source: line.source, translation: line.translation, isFinal: true)
            // Spread over the elapsed time, leaving the last stretch for the pending line.
            caption.start = elapsed * 0.9 * Double(index) / Double(demo.count)
            return caption
        }
        pendingText = pending
        pendingTranslation = draft
        demoDrafts = !draft.isEmpty
        sourceDescription = input == .microphone ? "麥克風" : "Mac 聲音"
        startedAt = .now - elapsed
        status = .running
    }
    #endif

    /// Copies what views show out of `transcript`, assigning only what changed so observers of
    /// one property aren't invalidated by changes to another.
    private func publish() {
        let shown = captions.count - earlier.count
        // A caption cut from speech in progress gets its exact times when the result is final.
        if retimedApplied > transcript.retimed.count { retimedApplied = 0 }
        for index in transcript.retimed[retimedApplied...] where index < shown {
            captions[earlier.count + index] = onListeningClock(transcript.lines[index])
        }
        retimedApplied = transcript.retimed.count
        if shown < transcript.shownCount {
            captions.append(contentsOf: transcript.lines[shown..<transcript.shownCount].map(onListeningClock))
        }
        let pending = transcript.pendingText
        if pending != pendingText {
            pendingText = pending
            if !draftedSource.isEmpty, !Self.sameStart(pending, draftedSource) {
                // Its first line became a caption (or was revised): the draft would repeat it.
                pendingTranslation = ""
                draftedSource = ""
            }
            draftPending()
        }
    }

    /// A line of this session, timed from where the listening it continues began.
    private func onListeningClock(_ line: Line) -> Line {
        guard timeOffset != 0 else { return line }
        var line = line
        line.start += timeOffset
        line.end += timeOffset
        line.pieces = line.pieces?.map { Word(text: $0.text, start: $0.start + timeOffset, end: $0.end + timeOffset) }
        return line
    }

    /// Keeps `pendingTranslation` up with `pendingText`, one request at a time: whatever arrived
    /// meanwhile is translated as soon as the previous draft is back.
    private func draftPending() {
        guard draftTask == nil, let translator, !awaitingLanguagePack else { return }
        guard !pendingText.isEmpty else {
            pendingTranslation = ""
            draftedSource = ""
            return
        }
        draftTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let source = pendingText
                guard !source.isEmpty, source != draftedSource else { break }
                let requested = Trace.shared.elapsed
                guard let draft = try? await translator.translate(source, context: []) else { break }
                guard !Task.isCancelled else { return }
                // Only if the speech it translates is still what's pending (perhaps grown since).
                if Self.sameStart(pendingText, source) {
                    pendingTranslation = draft
                    draftedSource = source
                    Trace.shared.event("mt.draft", ["source": source, "translation": draft,
                                                    "ms": Int((Trace.shared.elapsed - requested) * 1000)])
                }
            }
            self?.draftTask = nil
        }
    }

    /// Whether two versions of the pending text begin alike: the same speech, grown or with its
    /// last words revised, rather than one whose first line has gone on to be a caption.
    private static func sameStart(_ a: String, _ b: String) -> Bool {
        let n = min(4, a.count, b.count)
        return n > 0 && a.prefix(n) == b.prefix(n)
    }

    public func translationDownloadFinished() {
        if let downloadContinuation {
            downloadContinuation.resume()
            self.downloadContinuation = nil
        } else if awaitingLanguagePack {
            awaitingLanguagePack = false
            translationDownload = nil
            Trace.shared.event("mt.download_finished", [:])
            scheduleTranslations()
        }
    }

    /// Asks the UI to show the system's download sheet for the language pair, mid-session.
    private func requestLanguagePack() {
        guard !awaitingLanguagePack else { return }
        awaitingLanguagePack = true
        Trace.shared.event("mt.download_requested", ["target": targetLanguage.maximalIdentifier])
        translationDownload = .init(source: sourceLocale.language, target: targetLanguage)
    }

    // MARK: - Pipeline

    private func handle(_ event: TranscriptEvent) {
        let started = ContinuousClock.now
        defer {
            // Main-actor time spent per recognizer event; grows if anything is O(transcript length).
            handleTimes.append(Trace.seconds(ContinuousClock.now - started) * 1000)
            if handleTimes.count == 50 {
                let sorted = handleTimes.sorted()
                Trace.shared.event("main.handle", [
                    "lines": transcript.lines.count,
                    "p50_ms": sorted[25].rounded(toPlaces: 2),
                    "max_ms": sorted[49].rounded(toPlaces: 2),
                ])
                handleTimes.removeAll(keepingCapacity: true)
            }
        }
        let event = timedBySound(event)
        let start = transcript.mutableStart
        let before = Array(transcript.lines[start...])
        transcript.apply(event)
        switch event {
        case .volatile(let tokens), .final(let tokens, _):
            recognizedThrough = max(recognizedThrough, tokens.last?.end ?? 0)
        }
        traceSegmentation(before: before, from: start, cause: { if case .final = event { "final" } else { "volatile" } }())
        // The provider translates: lines come complete with their translations.
        guard translator != nil else { return }
        scheduleTranslations()
        settleTask?.cancel()
        guard !transcript.volatile.isEmpty else { return }
        settleTask = Task { [weak self, settleDelay, silenceToSettle] in
            let deadline = ContinuousClock.now + settleDelay
            while ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                if let silenceToSettle, speechEnded(after: silenceToSettle) {
                    settle(cause: "silence")
                    return
                }
            }
            guard !Task.isCancelled, let self else { return }
            settle(cause: "settle")
        }
    }

    /// Apple's times run on through silences: by them, the word after a pause begins when the
    /// word before it ended, a second or more before it's said, and a caption shown on those
    /// times lights that word, and starts its sentence, as early. Where the loudness says the
    /// voice came back later inside a word's time, that's when the word begins. The pause is
    /// then the gap before it, which cuts sentences as its length did.
    private func timedBySound(_ event: TranscriptEvent) -> TranscriptEvent {
        guard case .final(let tokens, let translation) = event else { return event }
        return .final(tokens.map { token in
            guard token.isExact, token.end - token.start >= 0.3,
                  let onset = silence.onset(in: token.start + 0.2...token.end - 0.04, quietFrom: token.start + 0.15) else { return token }
            // A little before: the first of a sound is quieter than what counts as voice.
            return Token(token.text, start: onset - 0.03, end: token.end, isTimed: token.isTimed)
        }, translation: translation)
    }

    /// The speaker has been quiet for `quiet`, and the latest result covers the speech up to then,
    /// so no more words of this segment are on their way.
    private func speechEnded(after quiet: Duration) -> Bool {
        let (heard, lastVoice) = silence.state
        guard lastVoice > 0 else { return false }
        return heard - lastVoice >= Trace.seconds(quiet) && recognizedThrough >= lastVoice - 0.1
    }

    /// Treats the in-progress segment as complete. After a silence it's as settled as it gets, so
    /// it's translated at once rather than after `stableDelay`.
    private func settle(cause: String) {
        let start = transcript.mutableStart
        let before = Array(transcript.lines[start...])
        transcript.settleTail()
        traceSegmentation(before: before, from: start, cause: cause)
        if cause == "silence" {
            for line in transcript.untranslated where !line.isFinal {
                stableTimers.removeValue(forKey: line.source)?.cancel()
                translate(lineID: line.id)
            }
        }
        scheduleTranslations()
    }

    /// Final lines are translated now; provisional ones once they've stopped changing.
    private func scheduleTranslations() {
        for line in transcript.untranslated {
            if line.isFinal {
                stableTimers.removeValue(forKey: line.source)?.cancel()
                translate(lineID: line.id)
            } else if stableTimers[line.source] == nil {
                stableTimers[line.source] = Task { [weak self, stableDelay, source = line.source] in
                    try? await Task.sleep(for: stableDelay)
                    guard !Task.isCancelled, let self else { return }
                    stableTimers[source] = nil
                    if let current = transcript.untranslated.first(where: { $0.source == source }) {
                        translate(lineID: current.id)
                    }
                }
            }
        }
        // Drop timers for text the recognizer has since revised away.
        let present = Set(transcript.lines[transcript.shownCount...].map(\.source))
        for (source, timer) in stableTimers where !present.contains(source) {
            timer.cancel()
            stableTimers[source] = nil
        }
    }

    private func translate(lineID: Line.ID) {
        guard let translator, !awaitingLanguagePack, let line = transcript.line(lineID) else { return }
        transcript.beginTranslation(forSource: line.source)
        let context = transcript.context(before: lineID, limit: contextLimit)
        Trace.shared.event("mt.request", ["id": lineID, "source": line.source, "context": context.count])
        let requested = Trace.shared.elapsed
        translations.append(Task {
            do {
                let translation = try await translator.translate(line.source, context: context)
                transcript.setTranslation(translation, forSource: line.source)
                Trace.shared.event("mt.response", [
                    "id": lineID,
                    "source": line.source,
                    "translation": translation,
                    "ms": Int((Trace.shared.elapsed - requested) * 1000),
                    // The recognizer revised this line while it was being translated: wasted work.
                    "stale": !transcript.lines[transcript.mutableStart...].contains { $0.source == line.source }
                        && !transcript.shownLines.suffix(8).contains { $0.source == line.source },
                ])
            } catch {
                Trace.shared.event("mt.error", ["id": lineID, "source": line.source, "error": "\(error)"])
                if Self.isNotInstalled(error) {
                    transcript.translationFailed(forSource: line.source)
                    requestLanguagePack()
                    return
                }
                let failures = translationFailures[line.source, default: 0] + 1
                translationFailures[line.source] = failures
                if failures >= Self.maxTranslationAttempts {
                    transcript.setTranslation(String(localized: "（無法翻譯）", bundle: .module), forSource: line.source)
                } else {
                    transcript.translationFailed(forSource: line.source)
                }
            }
        })
    }

    /// This session's translations, for those still on their way when listening stops: the last
    /// sentence said is usually one, and it becomes a caption only once translated.
    private var translations: [Task<Void, Never>] = []

    /// Waits for the translations in flight, for up to `limit`.
    private func finishTranslations(within limit: Duration = .seconds(3)) async {
        let pending = translations
        translations = []
        guard !pending.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for task in pending { await task.value } }
            group.addTask { try? await Task.sleep(for: limit) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Every 100ms, checks how late the main actor gets to run. Everything the UI shows (and every
    /// translation result) goes through it, so stalls here look like slow translation.
    private static func probeMainThreadStalls() async {
        let interval = 0.1
        var worst = 0.0
        var lastReport = Trace.shared.elapsed
        while !Task.isCancelled {
            let before = Trace.shared.elapsed
            try? await Task.sleep(for: .milliseconds(100))
            let late = Trace.shared.elapsed - before - interval
            worst = max(worst, late)
            if late > 0.25 { Trace.shared.event("main.stall", ["ms": Int(late * 1000)]) }
            if Trace.shared.elapsed - lastReport >= 5 {
                Trace.shared.event("main.load", ["worst_ms": Int(worst * 1000)])
                worst = 0
                lastReport = Trace.shared.elapsed
            }
        }
    }

    /// Records which lines appeared, changed or disappeared, and the remaining in-progress text.
    private func traceSegmentation(before: [Line], from start: Int, cause: String) {
        let after = transcript.lines[min(start, transcript.lines.count)...]
        let added = after.filter { line in !before.contains { $0.id == line.id } }
        let changed = after.filter { line in before.contains { $0.id == line.id && ($0.source != line.source || $0.isFinal != line.isFinal) } }
        let removed = before.filter { line in !after.contains { $0.id == line.id } }
        guard !added.isEmpty || !changed.isEmpty || !removed.isEmpty || cause == "final" else { return }
        // Captions already on screen (translated) must never change; count any that did.
        let shown = Set(before.filter { $0.translation != nil }.map(\.id))
        let rewritten = changed.filter { line in
            shown.contains(line.id) && before.first { $0.id == line.id }?.source != line.source
        }.map(\.id) + removed.filter { shown.contains($0.id) }.map(\.id)
        if !rewritten.isEmpty { Trace.shared.event("seg.rewrite", ["ids": rewritten, "cause": cause]) }
        Trace.shared.event("seg.update", [
            "cause": cause,
            "added": added.map { ["id": $0.id, "source": $0.source, "final": $0.isFinal] as [String: any Sendable] },
            "changed": changed.map { ["id": $0.id, "source": $0.source, "final": $0.isFinal] as [String: any Sendable] },
            "removed": removed.map(\.id),
            "tail": transcript.volatile,
        ])
    }

    private func finish(_ error: Error?) {
        Trace.shared.event("session.end", [
            "error": error.map { "\($0)" } ?? "",
            "lines": transcript.lines.map { ["id": $0.id, "source": $0.source, "translation": $0.translation ?? "", "final": $0.isFinal] as [String: any Sendable] },
        ])
        Task {
            await teardown()
            status = error.map { .failed($0.localizedDescription) } ?? .idle
        }
    }

    private func teardown() async {
        audioSource?.stop()
        audioSource = nil
        // The recorder finishes with the audio (stopped above); wait for it to close the file.
        if let recorderTask, let url = recordingURL {
            let seconds = await recorderTask.value
            if seconds >= 1 {
                recording = Recording(url: url, duration: seconds, started: startedAt ?? .now)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        recorderTask = nil
        recordingURL = nil
        settleTask?.cancel()
        settleTask = nil
        draftTask?.cancel()
        draftTask = nil
        stableTimers.values.forEach { $0.cancel() }
        stableTimers = [:]
        // The last words heard stay: they're a caption before listening is over.
        await finishTranslations()
        stallProbe?.cancel()
        stallProbe = nil
        audioTasks.forEach { $0.cancel() }
        audioTasks = []
        translationFailures = [:]
        if awaitingLanguagePack {
            awaitingLanguagePack = false
            translationDownload = nil
        }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        startedAt = nil
        await provider?.cancel()
        provider = nil
        translator = nil
        eventsTask = nil
    }

    private func makeAudioSource() -> AudioSource {
        switch input {
        case .microphone:
            return MicrophoneSource()
        case .systemAudio:
            #if os(macOS)
            return SystemAudioSource()
            #else
            return MicrophoneSource()
            #endif
        }
    }

    private static func isNotInstalled(_ error: Error) -> Bool {
        TranslationError.notInstalled ~= error
    }

    private func makeTranslator() async throws -> Translator {
        let source = sourceLocale.language
        switch await AppleTranslator.status(from: source, to: targetLanguage) {
        case .installed:
            break
        case .supported:
            status = .preparing(String(localized: "下載翻譯語言包…", bundle: .module))
            await withCheckedContinuation { continuation in
                downloadContinuation = continuation
                translationDownload = .init(source: source, target: targetLanguage)
            }
            translationDownload = nil
            try checkCancelled()
            guard await AppleTranslator.status(from: source, to: targetLanguage) == .installed else {
                throw SessionError.translationNotInstalled
            }
        case .unsupported:
            throw SessionError.translationUnsupported
        @unknown default:
            throw SessionError.translationUnsupported
        }
        return AppleTranslator(source: source, target: targetLanguage)
    }
}

public enum SessionError: LocalizedError {
    case translationNotInstalled
    case translationUnsupported
    case missingAPIKey(SpeechEngine)

    public var errorDescription: String? {
        switch self {
        // Development only: the app's keys come with a reason when there is none (KeyError).
        case .missingAPIKey(let engine): "\(engine.name): no \(engine.info.key?.environment ?? "API key")"
        case .translationNotInstalled: String(localized: "翻譯語言包沒有下載完成。", bundle: .module)
        case .translationUnsupported: String(localized: "Apple 翻譯不支援這組語言。", bundle: .module)
        }
    }
}
