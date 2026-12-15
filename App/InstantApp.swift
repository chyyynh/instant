import InstantCore
import SwiftUI

@main
struct InstantApp: App {
    /// One session for every window: the main window, the floating captions, the menu bar.
    @State private var session: LiveSession
    @State private var ui: AppUI
    @State private var library: Library
    @State private var cloud: CloudAccount
    #if os(macOS)
    @State private var relisten: Relisten
    @AppStorage(Pref.showMenuBarExtra) private var showMenuBarExtra = true
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif

    init() {
        #if os(macOS)
        Self.adoptOldSettings()
        #endif
        let defaults = UserDefaults.standard
        // Until chosen: captions in the reader's own language, of Japanese, or of English for
        // someone who reads Japanese.
        let reader = Locale.Language(identifier: Locale.preferredLanguages.first ?? "zh-Hant-TW")
        let session = LiveSession(
            sourceLocale: defaults.string(forKey: Pref.sourceLocale).map(Locale.init(identifier:))
                ?? Locale(identifier: reader.languageCode == .japanese ? "en-US" : "ja-JP"),
            targetLanguage: defaults.string(forKey: Pref.targetLanguage).map(Locale.Language.init(identifier:)) ?? reader)
        let cloud = CloudAccount()
        // On device, unless cloud recognition was chosen and there's still a plan for it.
        if cloud.offersCloud {
            session.engine = UserDefaults.standard.string(forKey: Pref.speechEngine).flatMap(SpeechEngine.init) ?? .apple
        }
        session.apiKey = { engine in
            #if DEBUG
            if let key = engine.environmentKey { return key }
            #endif
            return try await CloudAPI().speechKey()
        }
        _cloud = State(initialValue: cloud)
        Task { await cloud.refresh(for: session) }
        session.recordingEnabled = UserDefaults.standard.object(forKey: Pref.recordingEnabled) as? Bool ?? true
        _session = State(initialValue: session)
        let ui = AppUI()
        #if os(macOS)
        ui.session = session
        #endif
        _ui = State(initialValue: ui)
        let library = Library()
        #if os(macOS)
        let relisten = Relisten()
        _relisten = State(initialValue: relisten)
        #endif
        library.follow(session) { event in
            switch event {
            case .started:
                ui.selection = .now
            case .finished(let id):
                // Still watching the session: it now shows what was just heard, as that listening.
                #if os(iOS)
                // A continued listening plays its whole recording, joined, not just the new part.
                if session.timeOffset > 0, let id, let listening = library.listening(id), listening.hasAudio {
                    ui.player?.stop()
                    ui.player = Player(url: library.audioURL(listening), captions: listening.captions.map { ($0.start, $0.end) }, words: library.words(for: listening))
                }
                #endif
                // At once, not faded over: the listening opens with its captions exactly where they
                // were, so only the controls change. A crossfade would show both copies of them.
                if ui.selection == .now, let id { ui.selection = .listening(id) }
                #if os(macOS)
                // Heard again with the better model, unless the cloud heard it: that's as good.
                if let id, relisten.enabled, !session.engine.isCloud {
                    relisten.hear(id, in: library, target: session.targetLanguage)
                }
                #endif
                // What was just used counts once Soniox has logged the stream.
                if session.engine.isCloud {
                    Task {
                        try? await Task.sleep(for: .seconds(15))
                        await cloud.refresh(for: session)
                    }
                }
            }
        }
        #if os(macOS)
        library.answerLive(session)
        #endif
        _library = State(initialValue: library)
    }

    #if os(macOS)
    /// Instant up to 0.1 was io.github.chyyynh.instant, and macOS keeps settings by bundle ID: the
    /// first launch as app.instantcaptions.instant takes them over, so nothing is set twice.
    private static func adoptOldSettings() {
        let defaults = UserDefaults.standard
        let adopted = "adoptedOldSettings"
        guard !defaults.bool(forKey: adopted) else { return }
        for (key, value) in defaults.persistentDomain(forName: "io.github.chyyynh.instant") ?? [:]
        where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: adopted)
    }
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Instant", id: WindowID.main) {
            ContentView()
                .environment(session)
                .environment(ui)
                .environment(library)
                .environment(cloud)
                .environment(relisten)
        }
        .defaultSize(width: 860, height: 720)
        .defaultLaunchBehavior(.presented)
        .commands {
            InstantCommands(session: session, ui: ui, library: library)
            UpdateCommands(updater: .shared, session: session)
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarContent()
                .environment(session)
                .environment(ui)
        } label: {
            MenuBarLabel()
                .environment(session)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(session)
                .environment(ui)
                .environment(cloud)
                .environment(relisten)
        }
        #else
        WindowGroup {
            ContentView()
                .environment(session)
                .environment(ui)
                .environment(library)
                .environment(cloud)
        }
        #endif
    }
}

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Sparkle starts with the app, to check on its schedule.
        _ = Updater.shared
    }

    /// Quit when the main window closes only if nothing else of the app is left: not while the
    /// floating captions show (a panel, which AppKit doesn't count as a window, so switching to
    /// them would otherwise quit), nor while the menu bar item is there to come back from.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        let overlay = sender.windows.contains { $0.identifier?.rawValue == WindowID.overlay && $0.isVisible }
        let menuBar = UserDefaults.standard.object(forKey: Pref.showMenuBarExtra) as? Bool ?? true
        return !overlay && !menuBar
    }
}
#endif
