import InstantCore
import SwiftUI
@preconcurrency import Translation

/// The main window. Mac: listenings beside the one on screen (MacWindow).
/// iPhone: the session or a listening, with the listenings in a drawer under it (☰ or a swipe
/// from the left edge).
struct ContentView: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @Environment(Library.self) private var library
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        shell
            .listeningEditing()
            #if os(macOS)
            .onAppear { ui.openMainWindow = { [openWindow] in openWindow(id: WindowID.main) } }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                if let window = note.object as? NSWindow { ui.mainWindowBecameKey(window) }
            }
            #else
            // The session's last listening plays back from its screen (the Mac shows it as saved).
            .onChange(of: session.recording, initial: true) {
                ui.player?.stop()
                ui.player = session.recording.map { Player(url: $0.url, captions: session.captions.map { ($0.start, $0.end) }) }
            }
            #endif
            // The system's download consent sheet must be presented from a view.
            .translationTask(session.translationDownload) { translation in
                try? await translation.prepareTranslation()
                session.translationDownloadFinished()
            }
            #if DEBUG
            .task {
                #if os(macOS)
                await DevAutomation.run(session: session, ui: ui, library: library, openSettings: { openSettings() })
                #else
                await DevAutomation.run(session: session, ui: ui, library: library, openSettings: {})
                #endif
            }
            #endif
    }

    @ViewBuilder private var shell: some View {
        #if os(macOS)
        MacWindow()
        #else
        @Bindable var ui = ui
        Drawer(isOpen: $ui.drawerOpen) {
            Sidebar()
        } content: {
            NavigationStack {
                screen
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("聆聽紀錄", systemImage: "line.3.horizontal") {
                                withAnimation(.drawer) { ui.drawerOpen = true }
                            }
                        }
                    }
            }
        }
        .sheet(isPresented: $ui.settingsShown) { SettingsSheet() }
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var screen: some View {
        if showsSession {
            SessionView(showsLast: ui.selection != .now && ui.selection != nil)
        } else if case .listening(let id) = ui.selection, let listening = library.listening(id) {
            ListeningDetail(listening: listening)
                .id(id)
        } else {
            ContentUnavailableView("找不到這則紀錄", systemImage: "questionmark.text.page")
        }
    }

    /// The session shows its last listening until the next one starts: as that
    /// listening in the list, too.
    private var showsSession: Bool {
        switch ui.selection {
        case .now, nil: true
        case .listening(let id): id == library.currentID && !session.captions.isEmpty
        }
    }
    #endif
}

/// Microphone or Mac audio, as a menu (fixed while listening).
struct InputMenu: View {
    @Environment(LiveSession.self) private var session

    var body: some View {
        @Bindable var session = session
        Menu {
            Picker("音源", selection: $session.input) {
                Label("麥克風", systemImage: "mic").tag(LiveSession.Input.microphone)
                Label("Mac 聲音", systemImage: "speaker.wave.2").tag(LiveSession.Input.systemAudio)
            }
            .pickerStyle(.inline)
        } label: {
            Label("音源：\(session.inputDisplay)", systemImage: session.inputSymbol)
        }
        .help(session.status.isActive ? "停止後才能切換音源" : "音源")
        .disabled(session.status.isActive)
    }
}

#if os(iOS)
/// Listening: the captions as they come; or ready to start.
struct SessionView: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @Environment(Library.self) private var library
    /// Showing the last listening after it stopped, rather than ready for the next.
    let showsLast: Bool
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    /// Ticks every second while listening, so the elapsed time in the subtitle advances (the
    /// window subtitle is plain text, so a timer-style Text wouldn't update by itself).
    @State private var now = Date.now
    @ScaledMetric(relativeTo: .title2) private var typeScale = 1.0

    /// Caption size on screen: the chosen size, scaled with Dynamic Type.
    private var points: Double { captionPoints * typeScale }

    var body: some View {
        content
            .navigationTitle(title)
            .toolbarTitleMenu { SessionPickers(session: session) }
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .safeAreaBar(edge: .bottom) { bottomBar }
            .animation(.smooth(duration: 0.3), value: session.status.isActive)
        .task(id: session.status == .running) {
            while session.status == .running, !Task.isCancelled {
                now = .now
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        // Ready for the next listening hides the last one (it's in the sidebar), unless that
        // one is only just being saved.
        let current = showsLast || session.status.isActive || library.liveID != nil
        if current && (!session.captions.isEmpty || !session.pendingText.isEmpty) {
            CaptionsView(captions: session.captions.map(CaptionsView.Item.init), live: session.status.isActive,
                         player: ui.player, languageCode: session.sourceLanguageCode, justHeard: showsLast)
        } else {
            switch session.status {
            case .idle, .failed:
                IdleView()
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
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
            }
        }
    }

    /// The listening's name once it has stopped; the languages before.
    private var title: String {
        showsLast ? library.listening(library.currentID)?.title ?? session.languagesShown : session.languagesShown
    }

    /// "聆聽中 · Mac 聲音 · 04:12", the step while preparing, or the input when idle.
    private var subtitle: String {
        switch session.status {
        case .preparing(let message):
            return message
        case .running:
            let elapsed = session.startedAt.map { Duration.seconds(max(0, now.timeIntervalSince($0)).rounded(.down)).formatted(.time(pattern: .minuteSecond)) } ?? ""
            return String(localized: "聆聽中 · \(SavedListening.displayInput(session.sourceDescription)) · \(elapsed)")
        case .idle, .failed:
            // Stopped with captions still on screen (with or without a recording to play back).
            if showsLast, !session.captions.isEmpty {
                let duration = session.recording?.duration ?? session.captions.last?.end ?? 0
                return String(localized: "已停止 · \(SavedListening.displayInput(session.sourceDescription)) · \(PlaybackBar.format(duration))")
            }
            return "\(session.inputDisplay) · \(session.processingName)"
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 0) {
            if case .failed(let message) = session.status {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.regular.tint(.orange.opacity(0.25)), in: .capsule)
                    .padding()
            }
            if session.status == .running, !session.captions.isEmpty || !session.pendingText.isEmpty {
                LiveCard(points: points)
                    .transition(.opacity)
            } else if showsLast, !session.status.isActive, let player = ui.player, !session.captions.isEmpty {
                // In the live card's place, fading in as it fades out.
                RecordingCard(player: player)
                    .transition(.opacity)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let transport = TransportButton.Kind(session: session, idleShowsButton: showsLast) {
            ToolbarItem(placement: .bottomBar) { CaptionSizeMenu() }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { TransportButton(kind: transport) }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                ShareLink(item: session.transcriptText) { Label("分享逐字稿", systemImage: "square.and.arrow.up") }
                    .disabled(session.captions.isEmpty)
            }
        }
    }
}

/// Before anything has been heard: one big start button.
private struct IdleView: View {
    @Environment(LiveSession.self) private var session

    var body: some View {
        ContentUnavailableView {
            Label("開始即時翻譯", systemImage: "waveform")
        } description: {
            Text(description)
        } actions: {
            VStack(spacing: 10) {
                Button {
                    Task { await session.start() }
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 38, weight: .medium))
                        .frame(width: 80, height: 80)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
                .tint(.red)
                .accessibilityLabel("開始聆聽")
                    }
            .padding(.top, 20)
        }
    }

    private var description: String {
        let spoken = Locale.current.localizedString(forLanguageCode: session.sourceLocale.language.languageCode?.identifier ?? "") ?? String(localized: "外語")
        let target = Locale.current.localizedString(forLanguageCode: session.targetLanguage.languageCode?.identifier ?? "") ?? String(localized: "中文")
        return String(localized: "把手機放在說話的人附近，\(spoken)會即時翻成\(target)字幕。")
    }
}

/// Start, stop, or cancel a start that's still preparing.
struct TransportButton: View {
    enum Kind {
        case start, stop, cancel

        /// nil when there's nothing to show (idle with the big start button on screen).
        @MainActor init?(session: LiveSession, idleShowsButton: Bool) {
            switch session.status {
            case .preparing: self = .cancel
            case .running: self = .stop
            case .idle, .failed:
                guard idleShowsButton else { return nil }
                self = .start
            }
        }
    }

    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    let kind: Kind

    var body: some View {
        switch kind {
        case .start:
            Button { ui.start(session) } label: {
                Label(session.captions.isEmpty ? "開始" : "新的聆聽", systemImage: "mic.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
        case .stop:
            Button { Task { await session.stop() } } label: {
                // Spelled out: a bottom-bar Label would show its icon only.
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .symbolEffect(.variableColor.iterative)
                    Text("停止")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
        case .cancel:
            Button("取消") { session.cancelStart() }
        }
    }
}

/// The window title's menu: what to listen to and in which languages (fixed while listening).
struct SessionPickers: View {
    @Bindable var session: LiveSession

    var body: some View {
        LanguagePickers(session: session)
        if LiveSession.Input.available.count > 1 {
            Divider()
            Picker("音源", selection: $session.input) {
                Label("麥克風", systemImage: "mic").tag(LiveSession.Input.microphone)
                Label("Mac 聲音", systemImage: "speaker.wave.2").tag(LiveSession.Input.systemAudio)
            }
            .disabled(session.status.isActive)
        }
    }
}

/// Aa: caption size steps and the original-text toggle.
private struct CaptionSizeMenu: View {
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.showOriginal) private var showOriginal = true
    @AppStorage(Pref.furigana) private var furigana = true
    @AppStorage(Pref.originalFirst) private var originalFirst = false

    var body: some View {
        Menu {
            Button("放大字幕", systemImage: "plus.magnifyingglass") {
                captionPoints = min(captionPoints + CaptionMetrics.step, CaptionMetrics.range.upperBound)
            }
            Button("縮小字幕", systemImage: "minus.magnifyingglass") {
                captionPoints = max(captionPoints - CaptionMetrics.step, CaptionMetrics.range.lowerBound)
            }
            Button("標準大小", systemImage: "textformat.size") { captionPoints = CaptionMetrics.standard }
            Divider()
            Toggle("顯示原文", systemImage: "character.ja", isOn: $showOriginal)
            Toggle("原文在上", systemImage: "arrow.up.arrow.down", isOn: $originalFirst)
                .disabled(!showOriginal)
            Toggle("振假名", systemImage: "textformat.characters", isOn: $furigana)
                .disabled(!showOriginal)
        } label: {
            Label("字級", systemImage: "textformat.size")
        }
    }
}
#endif

enum WindowID {
    static let main = "main"
    static let overlay = "overlay"
}

extension LiveSession {
    /// Recording, remembered across launches.
    var recordingEnabledBinding: Binding<Bool> {
        Binding(get: { self.recordingEnabled },
                set: {
                    self.recordingEnabled = $0
                    UserDefaults.standard.set($0, forKey: Pref.recordingEnabled)
                })
    }

    /// The recognition engine, remembered across launches.
    var engineBinding: Binding<SpeechEngine> {
        Binding(get: { self.engine },
                set: {
                    self.engine = $0
                    UserDefaults.standard.set($0.rawValue, forKey: Pref.speechEngine)
                })
    }
}
