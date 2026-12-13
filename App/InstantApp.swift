import InstantCore
import SwiftUI

@main
struct InstantApp: App {
    /// One session for every window: the main window, the floating captions, the menu bar.
    @State private var session: LiveSession
    @State private var ui: AppUI
    @State private var library: Library
    #if os(macOS)
    @AppStorage(Pref.showMenuBarExtra) private var showMenuBarExtra = true
    #endif

    init() {
        let defaults = UserDefaults.standard
        let session = LiveSession(
            sourceLocale: defaults.string(forKey: Pref.sourceLocale).map(Locale.init(identifier:)) ?? Locale(identifier: "ja-JP"),
            targetLanguage: defaults.string(forKey: Pref.targetLanguage).map(Locale.Language.init(identifier:)) ?? Locale.Language(identifier: "zh-Hant-TW"))
        session.engine = UserDefaults.standard.string(forKey: Pref.speechEngine).flatMap(SpeechEngine.init) ?? .apple
        session.apiKey = { APIKey.speech($0).load() }
        session.recordingEnabled = UserDefaults.standard.object(forKey: Pref.recordingEnabled) as? Bool ?? true
        _session = State(initialValue: session)
        let ui = AppUI()
        #if os(macOS)
        ui.session = session
        #endif
        _ui = State(initialValue: ui)
        let library = Library()
        library.follow(session) { event in
            switch event {
            case .started:
                ui.selection = .now
            case .finished(let id):
                // Still watching the session: it now shows what was just heard, as that listening.
                if ui.selection == .now, let id { ui.selection = .listening(id) }
            }
        }
        #if os(macOS)
        library.answerLive(session)
        #endif
        _library = State(initialValue: library)
    }

    var body: some Scene {
        #if os(macOS)
        Window("Instant", id: WindowID.main) {
            ContentView()
                .environment(session)
                .environment(ui)
                .environment(library)
        }
        .defaultSize(width: 860, height: 720)
        .defaultLaunchBehavior(.presented)
        .commands { InstantCommands(session: session, ui: ui) }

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
        }
        #else
        WindowGroup {
            ContentView()
                .environment(session)
                .environment(ui)
                .environment(library)
        }
        #endif
    }
}
