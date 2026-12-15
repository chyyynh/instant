#if os(macOS)
import InstantCore
import SwiftUI

/// The session in the main card: ready for a new listening, then that listening as it's heard.
/// Its one control is the record button at the bottom; once stopped, the window moves on to the
/// listening as saved.
struct SessionScreen: View {
    @Environment(LiveSession.self) private var session
    @Environment(Library.self) private var library
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { ListeningCapsule(subject: .session) }
            .cardHeader(title, subtitle: subtitle) { WindowButtons() }
            .animation(.smooth(duration: 0.3), value: live)
    }

    /// Listening, or about to (until it's saved and shown as such).
    private var live: Bool { session.status.isActive || library.liveID != nil }

    private var title: String {
        guard live else { return String(localized: "新的聆聽") }
        return library.listening(library.liveID)?.title ?? String(localized: "聆聽中")
    }

    private var subtitle: Text {
        switch session.status {
        case .preparing(let message):
            Text(message)
        case .running:
            // How long is on the capsule below, counting a continued listening's earlier part.
            Text("聆聽中 · \(SavedListening.displayInput(session.sourceDescription))")
        case .idle, .failed:
            session.engine.isCloud ? Text("\(session.engine.name) 雲端辨識") : Text("在這台 Mac 上辨識")
        }
    }

    @ViewBuilder private var content: some View {
        if live, !session.captions.isEmpty || !session.pendingText.isEmpty {
            CaptionsView(captions: session.captions.map(CaptionsView.Item.init), live: true, player: nil,
                         languageCode: session.sourceLanguageCode, showsPending: true,
                         floatingInset: ListeningCapsule.inset)
        } else {
            switch session.status {
            case .preparing:
                ContentUnavailableView {
                    Label("準備中…", systemImage: "hourglass")
                } description: {
                    Text("第一次使用時，可能要下載語言包。")
                }
            case .running:
                ContentUnavailableView {
                    Label("聆聽中…", systemImage: "waveform")
                        .symbolEffect(.variableColor.iterative)
                } description: {
                    Text("有人說話時，字幕會從這裡開始出現。")
                }
            case .idle, .failed:
                ReadyView()
                    .transition(.opacity)
            }
        }
    }
}

/// Before a listening: what will be heard and how, and where from.
private struct ReadyView: View {
    @Environment(LiveSession.self) private var session

    var body: some View {
        @Bindable var session = session
        VStack(spacing: 14) {
            Text("開始聆聽\(Locale.languageName(session.sourceLanguageCode))")
                .font(.title2.weight(.semibold))
            Text(description)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if LiveSession.Input.available.count > 1 {
                Picker("音源", selection: $session.input) {
                    Label("麥克風", systemImage: "mic").tag(LiveSession.Input.microphone)
                    Label("Mac 聲音", systemImage: "speaker.wave.2").tag(LiveSession.Input.systemAudio)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.top, 4)
            }
            if case .failed(let message) = session.status {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .padding(32)
    }

    private var description: String {
        let spoken = Locale.current.localizedString(forLanguageCode: session.sourceLanguageCode) ?? String(localized: "外語")
        let target = Locale.current.localizedString(forLanguageCode: session.targetLanguage.languageCode?.identifier ?? "") ?? String(localized: "中文")
        let heard = session.input == .microphone ? String(localized: "聽身邊的人說的\(spoken)") : String(localized: "聽 Mac 播出的\(spoken)")
        let processed = session.engine.isCloud ? String(localized: "聲音會上傳到 \(session.engine.name) 處理。") : String(localized: "全部在這台 Mac 上處理。")
        return String(localized: "\(heard)，翻成\(target)字幕，自動存成一筆紀錄。\(processed)")
    }
}

/// A saved listening in the main card, the last one just stopped included: its captions (tap one
/// to play from there) and the recording.
struct SavedScreen: View {
    @Environment(Library.self) private var library
    @Environment(AppUI.self) private var ui
    @Environment(Relisten.self) private var relisten
    @Environment(LiveSession.self) private var session
    let listening: SavedListening
    /// Only just stopped: shown on as it was while listening.
    var justHeard = false
    @State private var player: Player?
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard

    var body: some View {
        CaptionsView(captions: listening.captions.map(CaptionsView.Item.init), live: false, player: player,
                     languageCode: listening.languageCode, justHeard: justHeard,
                     floatingInset: ListeningCapsule.inset, listeningID: listening.id)
            .overlay(alignment: .bottom) { ListeningCapsule(subject: .saved(listening, player)) }
            .cardHeader(listening.title, subtitle: Text(subtitle)) {
                Menu {
                    ShareLink(item: listening.transcriptText, subject: Text(listening.title)) {
                        Label("分享字幕與翻譯", systemImage: "doc.plaintext")
                    }
                    if listening.hasAudio {
                        ShareLink(item: library.audioURL(listening), subject: Text(listening.title)) {
                            Label("分享錄音", systemImage: "waveform")
                        }
                    }
                    if listening.relistened != nil {
                        Divider()
                        Button("還原即時字幕", systemImage: "arrow.uturn.backward") { library.restoreLive(listening.id) }
                            .disabled(relisten.workingID == listening.id)
                    } else if relisten.canHear(listening) {
                        Divider()
                        Button("重新辨識", systemImage: "waveform.badge.magnifyingglass") {
                            relisten.hear(listening.id, in: library, target: session.targetLanguage)
                        }
                    }
                    Divider()
                    Button("重新命名…", systemImage: "pencil") { ui.renaming = listening }
                    Button("刪除…", systemImage: "trash", role: .destructive) { ui.deleting = listening }
                } label: {
                    Label("更多", systemImage: "ellipsis")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                WindowButtons()
            }
            // The screen stays as another listening is chosen, so only what differs is redrawn:
            // its recording is loaded in place of the last one's.
            .onChange(of: Recording(listening), initial: true) {
                player?.stop()
                player = listening.hasAudio ? Player(url: library.audioURL(listening), captions: listening.captions.map { ($0.start, $0.end) }, words: library.words(for: listening)) : nil
                ui.player = player
            }
            .onDisappear {
                player?.stop()
                if ui.player === player { ui.player = nil }
            }
    }

    /// What its player plays: a listening continued has a longer recording.
    private struct Recording: Equatable {
        let id: SavedListening.ID
        let hasAudio: Bool
        let duration: TimeInterval
        /// Its captions were replaced, or put back: the sentences to play are others.
        let relistened: String?

        init(_ listening: SavedListening) {
            id = listening.id
            hasAudio = listening.hasAudio
            duration = listening.duration
            relistened = listening.relistened
        }
    }

    /// "12月14日 15:41 · 麥克風 · 0:22", and how hearing it again is going.
    private var subtitle: String {
        let facts = "\(listening.date.formatted(date: .abbreviated, time: .shortened)) · \(listening.displayInput) · \(PlaybackBar.format(listening.duration))"
        return relisten.status(for: listening.id).map { "\(facts) · \($0)" } ?? facts
    }
}

#endif
