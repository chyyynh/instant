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
            .cardFooter { footer }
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
            if let started = session.startedAt {
                Text("聆聽中 · \(SavedListening.displayInput(session.sourceDescription)) · ") + Text(started, style: .timer)
            } else {
                Text("聆聽中 · \(SavedListening.displayInput(session.sourceDescription))")
            }
        case .idle, .failed:
            session.engine.isCloud ? Text("\(session.engine.name) 雲端辨識") : Text("在這台 Mac 上辨識")
        }
    }

    @ViewBuilder private var content: some View {
        if live, !session.captions.isEmpty || !session.pendingText.isEmpty {
            CaptionsView(captions: session.captions.map(CaptionsView.Item.init), live: true, player: nil,
                         languageCode: session.sourceLanguageCode)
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

    private var footer: some View {
        VStack(spacing: 14) {
            if session.status == .running, !session.captions.isEmpty || !session.pendingText.isEmpty {
                LiveCard(points: captionPoints)
                    .frame(maxWidth: CaptionMetrics.measure(captionPoints) + 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            RecordButton()
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
        .padding(.bottom, 18)
    }

    private var hint: String {
        switch session.status {
        case .preparing: String(localized: "Esc 取消")
        case .running: String(localized: "Space 停止")
        case .idle, .failed: String(localized: "Space 開始")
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

/// Start, stop, or cancel a start: one button whose dot turns into a square while listening.
private struct RecordButton: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui

    var body: some View {
        let active = session.status.isActive
        Button(action: act) {
            ZStack {
                Circle()
                    .strokeBorder(.primary.opacity(0.18), lineWidth: 3)
                RoundedRectangle(cornerRadius: active ? 5 : 21, style: .continuous)
                    .fill(.red)
                    .frame(width: active ? 20 : 42, height: active ? 20 : 42)
                    .opacity(preparing ? 0.45 : 1)
            }
            .frame(width: 54, height: 54)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: active)
        .accessibilityLabel(label)
        .help(label)
    }

    private var preparing: Bool {
        if case .preparing = session.status { true } else { false }
    }

    private var label: String {
        switch session.status {
        case .preparing: String(localized: "取消")
        case .running: String(localized: "停止聆聽")
        case .idle, .failed: String(localized: "開始聆聽")
        }
    }

    private func act() {
        switch session.status {
        case .running: Task { await session.stop() }
        case .preparing: session.cancelStart()
        case .idle, .failed: ui.start(session)
        }
    }
}

/// A saved listening in the main card, the last one just stopped included: its captions (tap one
/// to play from there) and the recording.
struct SavedScreen: View {
    @Environment(Library.self) private var library
    @Environment(AppUI.self) private var ui
    let listening: SavedListening
    /// Only just stopped: shown on as it was while listening.
    var justHeard = false
    @State private var player: Player?
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard

    var body: some View {
        CaptionsView(captions: listening.captions.map(CaptionsView.Item.init), live: false, player: player,
                     languageCode: listening.languageCode, justHeard: justHeard)
            .cardFooter { footer }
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
            .onAppear {
                if listening.hasAudio { player = Player(url: library.audioURL(listening), captions: listening.captions.map { ($0.start, $0.end) }) }
                ui.player = player
            }
            .onDisappear {
                player?.stop()
                if ui.player === player { ui.player = nil }
            }
    }

    /// "12月14日 15:41 · 麥克風 · 0:22"
    private var subtitle: String {
        "\(listening.date.formatted(date: .abbreviated, time: .shortened)) · \(listening.displayInput) · \(PlaybackBar.format(listening.duration))"
    }

    @ViewBuilder private var footer: some View {
        if let player {
            // As wide as the column of captions above it, and under it.
            PlaybackBar(player: player)
                .frame(maxWidth: CaptionMetrics.measure(captionPoints) + 90)
                .padding(12)
        } else {
            Label("這筆沒有錄音，只有字幕。", systemImage: "waveform.slash")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(14)
        }
    }
}

#endif
