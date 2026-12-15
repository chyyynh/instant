import AVFoundation
import InstantCore
import SwiftUI

/// Listenings, one folder each (listening.json, audio.m4a, words.json) in Application Support.
///
/// Every listening is kept: it's written when it starts, its captions as they come (so a crash
/// loses a few seconds at most), and its recording when it stops.
/// Deleting is the user's.
@MainActor
@Observable
final class Library {
    enum Event { case started, finished(SavedListening.ID?) }

    /// Newest first.
    private(set) var listenings: [SavedListening] = []
    /// The session's listening while it's going; it's shown as the session, not in the list.
    private(set) var liveID: SavedListening.ID?
    /// The session's latest listening, live or stopped, until the next one starts.
    private(set) var currentID: SavedListening.ID?
    private let archive: ListeningArchive
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    #if os(macOS)
    @ObservationIgnored private var liveChannel: LiveChannel.Server?
    #endif
    /// Set to the title given at the start, until it's replaced by one from what was said.
    @ObservationIgnored private var placeholderTitle: String?
    /// When each word of the live listening's captions was said, as far as they've been worked
    /// out: one list a caption (see `ListeningArchive.loadWords`).
    @ObservationIgnored private var liveWords: [[Word]] = []
    /// The listening the session is starting to continue, until it's running.
    @ObservationIgnored private var continuing: SavedListening.ID?
    /// A listening whose recording is being joined to what was just heard, before it can be
    /// continued again or played to its end.
    private(set) var joiningID: SavedListening.ID?

    init() {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["INSTANT_LIBRARY_DIR"] {
            archive = ListeningArchive(folder: URL(fileURLWithPath: override, isDirectory: true))
            load()
            return
        }
        #endif
        archive = .standard
        load()
    }

    func audioURL(_ listening: SavedListening) -> URL {
        archive.audioURL(listening.id)
    }

    /// When each word of each caption was said (empty for a caption where that isn't known), for
    /// playback to light them up.
    func words(for listening: SavedListening) -> [[Word]] {
        archive.loadWords(listening)
    }

    /// Where the app answers about what it's hearing now.
    var liveSocket: URL { archive.liveSocket }

    func listening(_ id: SavedListening.ID?) -> SavedListening? {
        listenings.first { $0.id == id }
    }

    /// Saves the session's listenings as they happen, whatever starts them (the window, the menu
    /// bar, a shortcut). `onEvent` hears when one starts and when one is done.
    func follow(_ session: LiveSession, onEvent: @escaping @MainActor (Event) -> Void) {
        following?.cancel()
        following = Task { [weak self] in
            let changes = Observations {
                Change(active: session.status.isActive, running: session.status == .running, captions: session.captions.count)
            }
            for await change in changes {
                guard let self else { return }
                if change.running, liveID == nil {
                    begin(session)
                    onEvent(.started)
                }
                if liveID != nil {
                    if change.active {
                        if change.captions != listening(liveID)?.captions.count { updateCaptions(session) }
                    } else {
                        onEvent(.finished(await finish(session)))
                    }
                } else if !change.active {
                    // A continuation that didn't get going.
                    continuing = nil
                }
            }
        }
    }

    #if os(macOS)
    /// Answers instant-mcp (an AI app asking) about what's being heard now, which is only in
    /// memory until it's written. Saved listenings it reads from their files.
    func answerLive(_ session: LiveSession) {
        do {
            liveChannel = try LiveChannel.Server(socket: archive.liveSocket) { [weak self] in
                self?.liveSnapshot(session) ?? LiveSnapshot(status: .idle, listeningID: nil, title: nil, languages: "", input: "",
                                                            startedAt: nil, captions: [], pending: "")
            }
        } catch {
            Trace.shared.event("library.error", ["stage": "live-channel", "error": "\(error)"])
        }
    }

    private func liveSnapshot(_ session: LiveSession) -> LiveSnapshot {
        let status: LiveSnapshot.Status = switch session.status {
        case .preparing: .preparing
        case .running: .listening
        case .idle, .failed: .idle
        }
        let active = session.status.isActive
        return LiveSnapshot(status: status, listeningID: liveID, title: listening(liveID)?.title, languages: session.languageTitle,
                            input: active ? session.sourceDescription : session.inputName, startedAt: active ? session.startedAt : nil,
                            captions: active ? session.captions.map(Self.caption) : [], pending: active ? session.pendingText : "")
    }
    #endif

    private struct Change: Equatable, Sendable {
        var active: Bool
        var running: Bool
        var captions: Int
    }

    /// Listens on, after what `id` heard: its captions stay, the new ones follow, and the new
    /// recording is joined to its recording when it stops.
    func continueListening(_ id: SavedListening.ID, with session: LiveSession, audioSource: AudioSource? = nil) async {
        guard let listening = listening(id), !session.status.isActive, joiningID == nil else { return }
        let earlier = listening.captions.enumerated().map { index, caption in
            Line(id: index, source: caption.source, translation: caption.translation, start: caption.start, end: caption.end)
        }
        if let source = listening.source { session.setSourceLocale(Locale(identifier: source)) }
        continuing = id
        // Timed on from the end of its recording, which the new one is joined to.
        await session.start(audioSource: audioSource, continuing: earlier, after: listening.duration)
    }

    private func begin(_ session: LiveSession) {
        if let id = continuing, let earlier = listening(id) {
            continuing = nil
            liveID = id
            currentID = id
            liveWords = archive.loadWords(earlier)
            return
        }
        continuing = nil
        liveWords = []
        let started = session.startedAt ?? .now
        let title = String(localized: "\(started.formatted(date: .omitted, time: .shortened)) 的聆聽")
        let listening = SavedListening(title: title, date: started, input: session.sourceDescription,
                                       languages: session.languageTitle, source: session.sourceLocale.identifier(.bcp47))
        placeholderTitle = title
        do {
            try write(listening)
        } catch {
            Trace.shared.event("library.error", ["stage": "begin", "error": "\(error)"])
        }
        listenings.insert(listening, at: 0)
        liveID = listening.id
        currentID = listening.id
    }

    private func updateCaptions(_ session: LiveSession) {
        guard let liveID, let index = listenings.firstIndex(where: { $0.id == liveID }) else { return }
        listenings[index].captions = session.captions.map(Self.caption)
        listenings[index].duration = session.captions.last?.end ?? 0
        // Only the new captions' words: working them all out again each time would grow with
        // the listening. Those timed later (see `Transcript.retimed`) are caught up at the end.
        if liveWords.count < session.captions.count {
            liveWords += session.captions[liveWords.count...].map { $0.words ?? [] }
        }
        scheduleWrite(liveID)
    }

    /// Done listening: the recording goes in with the captions. Nothing heard, nothing kept.
    /// A continued listening's new recording is joined to the end of its own.
    private func finish(_ session: LiveSession) async -> SavedListening.ID? {
        guard let liveID, let index = listenings.firstIndex(where: { $0.id == liveID }) else {
            self.liveID = nil
            return nil
        }
        pendingWrite?.cancel()
        var listening = listenings[index]
        let lines = session.captions
        listening.captions = lines.map(Self.caption)
        guard !listening.captions.isEmpty else {
            self.liveID = nil
            delete(liveID)
            return nil
        }
        // Every caption's words, now that the last times are in. A continued listening's earlier
        // captions keep the words they had.
        let known = liveWords
        liveWords = []
        let words = await Task.detached {
            lines.enumerated().map { index, line in line.words ?? (index < known.count ? known[index] : []) }
        }.value
        try? archive.write(words: words, for: liveID)
        let offset = session.timeOffset
        let recording = session.recording
        listening.duration = recording.map { offset + $0.duration } ?? max(listening.duration, listening.captions.last?.end ?? 0)
        if listening.title == placeholderTitle, let title = SavedListening.title(from: listening.captions) {
            listening.title = title
        }
        placeholderTitle = nil
        if let recording {
            let audio = audioURL(listening)
            if offset > 0, listening.hasAudio {
                joiningID = liveID
                listenings[index] = listening
                do {
                    try await Self.join(recording.url, to: audio)
                } catch {
                    // The earlier recording stays as it was; the new one is kept beside it.
                    Trace.shared.event("library.error", ["stage": "join", "error": "\(error)"])
                    try? FileManager.default.copyItem(at: recording.url, to: audio.deletingLastPathComponent().appending(path: "audio-\(Int(offset)).m4a"))
                    listening.duration = offset
                }
                joiningID = nil
            } else if offset == 0 {
                do {
                    // A clone on APFS: instant, and the session keeps playing its own copy.
                    try FileManager.default.copyItem(at: recording.url, to: audio)
                    listening.hasAudio = true
                } catch {
                    Trace.shared.event("library.error", ["stage": "audio", "error": "\(error)"])
                }
            }
        }
        if let index = listenings.firstIndex(where: { $0.id == liveID }) { listenings[index] = listening }
        try? write(listening)
        self.liveID = nil
        return liveID
    }

    /// Appends `added` to the recording at `audio`, in place. Both are the recorder's AAC, so the
    /// audio is copied across as it is, not encoded again.
    private static func join(_ added: URL, to audio: URL) async throws {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var end = CMTime.zero
        for url in [audio, added] {
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            let duration = try await asset.load(.duration)
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: end)
            end = end + duration
        }
        let joined = audio.deletingLastPathComponent().appending(path: "audio-joined.m4a")
        try? FileManager.default.removeItem(at: joined)
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            guard let export = AVAssetExportSession(asset: composition, presetName: preset) else { continue }
            do {
                try await export.export(to: joined, as: .m4a)
                _ = try FileManager.default.replaceItemAt(audio, withItemAt: joined)
                return
            } catch {
                try? FileManager.default.removeItem(at: joined)
                Trace.shared.event("library.error", ["stage": "join-export", "preset": preset, "error": "\(error)"])
            }
        }
        throw CocoaError(.fileWriteUnknown)
    }

    private static func caption(_ line: Line) -> SavedListening.Caption {
        SavedListening.Caption(start: line.start, end: line.end, source: line.source, translation: line.translation ?? "")
    }

    /// Writes a listening a moment after it last changed, rather than on every caption.
    private func scheduleWrite(_ id: SavedListening.ID) {
        pendingWrite?.cancel()
        pendingWrite = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, let listening = listening(id) else { return }
            try? write(listening)
            try? archive.write(words: liveWords, for: id)
        }
    }

    /// Puts captions made from the recording in place of the ones heard live, which are kept
    /// aside (`restoreLive`). Not if the listening has changed since `before` (it was listened
    /// on into, or deleted): false then.
    @discardableResult
    func replaceCaptions(of id: SavedListening.ID, with captions: [SavedListening.Caption], words: [[Word]],
                         by model: String, ifStill before: [SavedListening.Caption]) -> Bool {
        guard id != liveID, id != joiningID, id != continuing, !captions.isEmpty,
              let index = listenings.firstIndex(where: { $0.id == id }), listenings[index].captions == before else { return false }
        archive.keepLive(id)
        var listening = listenings[index]
        // A title taken from what was said follows what was said.
        if listening.title == SavedListening.title(from: before), let title = SavedListening.title(from: captions) {
            listening.title = title
        }
        listening.captions = captions
        listening.relistened = model
        listenings[index] = listening
        try? write(listening)
        try? archive.write(words: words, for: id)
        return true
    }

    /// Back to the captions heard live, after `replaceCaptions`.
    func restoreLive(_ id: SavedListening.ID) {
        guard id != liveID, let index = listenings.firstIndex(where: { $0.id == id }), listenings[index].relistened != nil,
              let live = archive.live(id) else { return }
        var listening = listenings[index]
        if listening.title == SavedListening.title(from: listening.captions) { listening.title = live.listening.title }
        listening.captions = live.listening.captions
        listening.relistened = nil
        listenings[index] = listening
        try? write(listening)
        try? archive.write(words: live.words, for: id)
        archive.removeLive(id)
    }

    func rename(_ id: SavedListening.ID, to title: String) {
        guard let index = listenings.firstIndex(where: { $0.id == id }), !title.isEmpty else { return }
        listenings[index].title = title
        if id == liveID { placeholderTitle = nil }
        try? write(listenings[index])
    }

    func delete(_ id: SavedListening.ID) {
        archive.delete(id)
        listenings.removeAll { $0.id == id }
        if currentID == id { currentID = nil }
    }

    private func write(_ listening: SavedListening) throws {
        try archive.write(listening)
    }

    private func load() {
        listenings = archive.loadAll().compactMap { listening in
            // Started, then the app quit before anything was said.
            if listening.captions.isEmpty {
                archive.delete(listening.id)
                return nil
            }
            // Cut short by quitting while listening: as long as its captions go.
            var listening = listening
            if listening.duration == 0 { listening.duration = listening.captions.last?.end ?? 0 }
            return listening
        }
    }
}

/// Plays a recording, publishing its position for the captions and the scrubber, and goes
/// through it sentence by sentence: the captions' times are its sentences.
@MainActor
@Observable
final class Player {
    struct Sentence: Equatable {
        let start: TimeInterval
        let end: TimeInterval
    }

    /// What happens at the end of a sentence.
    enum Mode: String, CaseIterable {
        /// Plays on.
        case continuous
        /// Stops, to take it in before the next.
        case pauseEach
        /// Plays it again, to listen closely or say it along.
        case repeatOne

        var title: String {
            switch self {
            case .continuous: String(localized: "連續")
            case .pauseEach: String(localized: "逐句")
            case .repeatOne: String(localized: "重複")
            }
        }

        var description: String {
            switch self {
            case .continuous: String(localized: "連續播放")
            case .pauseEach: String(localized: "每句播完暫停")
            case .repeatOne: String(localized: "重複播放這句")
            }
        }
    }

    let url: URL
    let duration: TimeInterval
    let sentences: [Sentence]
    /// When each word of each sentence is said, where that's known (`Library.words`).
    let words: [[Word]]
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    var rate: Float = 1 {
        didSet { audio?.rate = rate }
    }
    var mode: Mode = Mode(rawValue: UserDefaults.standard.string(forKey: Pref.playbackMode) ?? "") ?? .continuous {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Pref.playbackMode)
            bound = nil
        }
    }
    @ObservationIgnored private let audio: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// The sentence being played to its end (where it stops or repeats outside continuous mode).
    private var bound: Int?

    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]
    /// Recognition's times are close but not exact: a sentence plays from a moment before its
    /// start to a moment after its end, so neither is clipped.
    private static let lead: TimeInterval = 0.15
    private static let tail: TimeInterval = 0.25
    /// A word lights up this much before its time: the position is read every 40 ms, and a word
    /// lit as it starts reads as on time, one lit after as late.
    private static let wordLead: TimeInterval = 0.06

    init(url: URL, sentences: [Sentence], words: [[Word]] = []) {
        self.url = url
        self.sentences = sentences
        self.words = words
        audio = try? AVAudioPlayer(contentsOf: url)
        audio?.enableRate = true
        // Not prepared here (play() does it): opening a listening stays quick.
        duration = audio?.duration ?? 0
    }

    /// The sentence at the playhead: the one being played to its end, else the last one begun.
    var sentenceIndex: Int? {
        if let bound, sentences.indices.contains(bound), currentTime <= sentences[bound].end + Self.tail {
            return bound
        }
        return sentences.lastIndex { $0.start <= currentTime + Self.lead + 0.05 }
    }

    /// How many of a sentence's words have been said by the playhead, the one being said
    /// included; nil if its words' times aren't known.
    func wordsSaid(in sentence: Int) -> Int? {
        guard words.indices.contains(sentence), !words[sentence].isEmpty else { return nil }
        return words[sentence].prefix { $0.start <= currentTime + Self.wordLead }.count
    }

    /// How much of a sentence's text has been said by the playhead, in UTF-16 units from its
    /// start (what text layout counts in).
    func lengthSaid(in sentence: Int) -> Int? {
        wordsSaid(in: sentence).map { words[sentence].prefix($0).reduce(0) { $0 + $1.text.utf16.count } }
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard let audio else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        if audio.currentTime >= duration - 0.05 { audio.currentTime = 0 }
        audio.rate = rate
        audio.play()
        isPlaying = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled, let self, let audio = self.audio {
                currentTime = audio.currentTime
                if !audio.isPlaying {
                    isPlaying = false
                    return
                }
                atSentenceEnd()
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    /// Outside continuous mode, stops or goes back at the end of the sentence being played.
    private func atSentenceEnd() {
        guard mode != .continuous else { return }
        if bound == nil { bound = sentences.firstIndex { $0.end + Self.tail > currentTime } }
        guard let index = bound else { return }
        let sentence = sentences[index]
        guard currentTime >= min(sentence.end + Self.tail, duration - 0.05) else { return }
        switch mode {
        case .continuous: break
        case .pauseEach:
            pause()
            // Playing on goes into the next one.
            bound = nil
        case .repeatOne:
            seek(to: sentence.start - Self.lead)
            bound = index
        }
    }

    func pause() {
        audio?.pause()
        ticker?.cancel()
        isPlaying = false
    }

    /// Plays one sentence from its start; outside continuous mode, only it.
    func play(sentence index: Int) {
        guard sentences.indices.contains(index) else { return }
        seek(to: sentences[index].start - Self.lead)
        bound = index
        if !isPlaying { play() }
    }

    /// Plays the sentence `offset` before or after the one at the playhead.
    func step(_ offset: Int) {
        guard !sentences.isEmpty else { return }
        let index = (sentenceIndex ?? -1) + offset
        play(sentence: min(max(index, 0), sentences.count - 1))
    }

    /// Plays the sentence at the playhead again from its start.
    func replay() {
        play(sentence: sentenceIndex ?? 0)
    }

    /// Jumps to `time` and plays from there.
    func play(from time: TimeInterval) {
        seek(to: time)
        if !isPlaying { play() }
    }

    func seek(to time: TimeInterval) {
        let time = min(max(time, 0), duration)
        audio?.currentTime = time
        currentTime = time
        bound = nil
    }

    func stop() {
        pause()
    }
}

extension Player {
    convenience init(url: URL, captions: [(start: TimeInterval, end: TimeInterval)], words: [[Word]] = []) {
        self.init(url: url, sentences: captions.map { Sentence(start: $0.start, end: $0.end) }, words: words)
    }
}
