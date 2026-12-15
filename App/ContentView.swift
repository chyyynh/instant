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
    #if DEBUG
    @Environment(CloudAccount.self) private var cloud
    #endif
    @Environment(Relisten.self) private var relisten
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
                ui.player = session.recording.map { Player(url: $0.url, captions: session.captions.map { ($0.start, $0.end) }, words: session.captions.map { $0.words ?? [] }) }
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
                await DevAutomation.run(session: session, ui: ui, library: library, cloud: cloud, openSettings: { openSettings() })
                DevAutomation.run(relisten: relisten, session: session, ui: ui, library: library)
                #else
                await DevAutomation.run(session: session, ui: ui, library: library, cloud: cloud, openSettings: {})
                DevAutomation.run(relisten: relisten, session: session, ui: ui, library: library)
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
        // The session's recording stops playing when its listening takes over the screen.
        .onChange(of: library.listening(library.currentID)?.relistened) { ui.player?.stop() }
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
        // Until it's heard again: those captions are the listening's, not the session's.
        case .listening(let id): id == library.currentID && !session.captions.isEmpty && library.listening(id)?.relistened == nil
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
    @Environment(Relisten.self) private var relisten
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
            .overlay(alignment: .bottom) { bottomBar }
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
                         player: ui.player, languageCode: session.sourceLanguageCode, justHeard: showsLast,
                         showsPending: true, floatingInset: ListeningCapsule.inset)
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
            // How long is on the capsule below, counting a continued listening's earlier part.
            return String(localized: "聆聽中 · \(SavedListening.displayInput(session.sourceDescription))")
        case .idle, .failed:
            // Stopped with captions still on screen (with or without a recording to play back).
            if showsLast, !session.captions.isEmpty {
                let duration = session.recording?.duration ?? session.captions.last?.end ?? 0
                let stopped = String(localized: "已停止 · \(SavedListening.displayInput(session.sourceDescription)) · \(PlaybackBar.format(duration))")
                return library.currentID.flatMap { relisten.status(for: $0) }.map { "\(stopped) · \($0)" } ?? stopped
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
            if let subject = capsuleSubject {
                ListeningCapsule(subject: subject)
                    .transition(.opacity)
            }
        }
    }

    /// The capsule, once there's something to control: not before the first listening, where
    /// the big start button is.
    private var capsuleSubject: ListeningCapsule.Subject? {
        let active = session.status.isActive || library.liveID != nil
        if showsLast, !active, let listening = library.listening(library.currentID) {
            return .saved(listening, ui.player)
        }
        guard active || showsLast else { return nil }
        return .session
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            CaptionSizeMenu()
            ShareLink(item: session.transcriptText) { Label("分享逐字稿", systemImage: "square.and.arrow.up") }
                .disabled(session.captions.isEmpty)
            if showsLast, !session.status.isActive {
                Button("新的聆聽", systemImage: "plus") { ui.selection = .now }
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
}
