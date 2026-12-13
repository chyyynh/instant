import AVFoundation
import InstantCore
import SwiftUI

/// Listenings, one folder each (listening.json, audio.m4a) in Application Support.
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
                        onEvent(.finished(finish(session)))
                    }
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

    private func begin(_ session: LiveSession) {
        let started = session.startedAt ?? .now
        let title = "\(started.formatted(date: .omitted, time: .shortened)) 的聆聽"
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
        scheduleWrite(liveID)
    }

    /// Done listening: the recording goes in with the captions. Nothing heard, nothing kept.
    private func finish(_ session: LiveSession) -> SavedListening.ID? {
        defer { liveID = nil }
        guard let liveID, let index = listenings.firstIndex(where: { $0.id == liveID }) else { return nil }
        pendingWrite?.cancel()
        var listening = listenings[index]
        listening.captions = session.captions.map(Self.caption)
        guard !listening.captions.isEmpty else {
            delete(liveID)
            return nil
        }
        let recording = session.recording
        listening.duration = recording?.duration ?? listening.captions.last?.end ?? 0
        if listening.title == placeholderTitle, let title = SavedListening.title(from: listening.captions) {
            listening.title = title
        }
        placeholderTitle = nil
        if let recording {
            do {
                // A clone on APFS: instant, and the session keeps playing its own copy.
                try FileManager.default.copyItem(at: recording.url, to: audioURL(listening))
                listening.hasAudio = true
            } catch {
                Trace.shared.event("library.error", ["stage": "audio", "error": "\(error)"])
            }
        }
        listenings[index] = listening
        try? write(listening)
        return liveID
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
        }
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

/// Plays a recording, publishing its position for the captions and the scrubber.
@MainActor
@Observable
final class Player {
    let url: URL
    let duration: TimeInterval
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    var rate: Float = 1 {
        didSet { audio?.rate = rate }
    }
    @ObservationIgnored private let audio: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    init(url: URL) {
        self.url = url
        audio = try? AVAudioPlayer(contentsOf: url)
        audio?.enableRate = true
        audio?.prepareToPlay()
        duration = audio?.duration ?? 0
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
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func pause() {
        audio?.pause()
        ticker?.cancel()
        isPlaying = false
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
    }

    func stop() {
        pause()
    }
}
