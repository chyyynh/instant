import InstantCore
import SwiftUI

/// Window-level UI state shared by the main window, the floating captions, the menu bar and the
/// menu commands (the session itself is shared separately).
@MainActor
@Observable
final class AppUI {
    /// A text field has focus (the sidebar's search): Space is typed there, not start / stop.
    var textEditing = false
    /// Mac: the session is shown as floating captions instead of in the main window. The two are
    /// different views of the same session, never on screen together.
    var overlayShown = false {
        didSet {
            #if os(macOS)
            guard overlayShown != oldValue, let session else { return }
            if overlayShown {
                overlayShownAt = .now
                let window = mainWindow.flatMap { $0.isVisible ? $0 : nil }
                showOverlay(session, replacing: window?.frame)
                window?.orderOut(nil)
            } else {
                overlayPanel.hide()
                islandPanel.hide()
                showMainWindow()
            }
            #endif
        }
    }
    #if os(macOS)
    /// Mac: the floating captions hang from the top of the screen, out of the notch where there
    /// is one (`IslandPanel`), rather than being a card to put anywhere (`OverlayPanel`).
    var overlayIsland = AppUI.forcedIsland ?? UserDefaults.standard.bool(forKey: Pref.overlayIsland) {
        didSet {
            guard overlayIsland != oldValue else { return }
            if Self.forcedIsland == nil { UserDefaults.standard.set(overlayIsland, forKey: Pref.overlayIsland) }
            // Where the other one was: on that screen.
            if overlayShown, let session { showOverlay(session, replacing: overlayPanel.frame ?? islandPanel.frame) }
        }
    }

    /// INSTANT_ISLAND=1 or 0 (DevAutomation): that look for this run, without saving it.
    private static let forcedIsland: Bool? = {
        #if DEBUG
        ProcessInfo.processInfo.environment["INSTANT_ISLAND"].map { $0 == "1" }
        #else
        nil
        #endif
    }()

    private func showOverlay(_ session: LiveSession, replacing frame: NSRect?) {
        if overlayIsland {
            overlayPanel.hide()
            islandPanel.show(session: session, ui: self, replacing: frame)
        } else {
            islandPanel.hide()
            overlayPanel.show(session: session, ui: self, replacing: frame.flatMap { $0.height > 200 ? $0 : nil })
        }
    }
    #endif
    #if os(macOS)
    @ObservationIgnored weak var session: LiveSession?
    @ObservationIgnored private let overlayPanel = OverlayPanel()
    @ObservationIgnored private let islandPanel = IslandPanel()
    /// When the floating captions last took the main window's place.
    @ObservationIgnored private var overlayShownAt: ContinuousClock.Instant?
    /// Opens the main window if it has been closed; set by the main window.
    @ObservationIgnored var openMainWindow: (() -> Void)?

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }
    }

    /// Brings back the main window, hidden (or closed) while the floating captions showed.
    func showMainWindow() {
        if let mainWindow { mainWindow.makeKeyAndOrderFront(nil) } else { openMainWindow?() }
        NSApp.activate()
    }

    /// The main window came forward some other way (the Dock icon, the menu bar): it replaces the
    /// floating captions.
    ///
    /// Not just after the floating captions took its place, though. A click on their button from
    /// another app is acted on first and brings Instant forward after: the window the click was
    /// in, put away by then, comes back with it, and would have the captions gone again as if
    /// the button did nothing. That one is put away again.
    func mainWindowBecameKey(_ window: NSWindow) {
        guard overlayShown, window.identifier?.rawValue.hasPrefix(WindowID.main) == true else { return }
        if let overlayShownAt, ContinuousClock.now - overlayShownAt < .seconds(1) {
            window.orderOut(nil)
            return
        }
        guard window.isVisible else { return }
        overlayShown = false
    }
    #endif
    /// Playback of the last listening's recording, once it has stopped.
    var player: Player?
    /// What the main window shows: the session, or a listening from the sidebar.
    var selection: SidebarItem? = .now
    #if os(iOS)
    /// iPhone: the listenings, slid out from under the screen.
    var drawerOpen = false
    var settingsShown = false
    #endif
    /// A listening being renamed or about to be deleted, from the sidebar or its own screen.
    var renaming: SavedListening?
    var deleting: SavedListening?

    /// Starts listening. The last listening is already saved.
    func start(_ session: LiveSession) {
        player?.stop()
        Task { await session.start() }
    }

    /// Clears the captions; the listening stays in the sidebar.
    func clear(_ session: LiveSession) {
        player?.stop()
        session.clear()
    }
}

/// Preference keys, shared by @AppStorage users.
enum Pref {
    static let captionPoints = "captionPoints"
    static let showOriginal = "showOriginal"
    static let playbackMode = "playbackMode"
    static let furigana = "furigana"
    static let originalFirst = "originalFirst"
    static let overlayTranslationOnly = "overlayTranslationOnly"
    static let overlayIsland = "overlayIsland"
    static let speechEngine = "speechEngine"
    static let cloudAccount = "cloudAccount"
    static let recordingEnabled = "recordingEnabled"
    static let showMenuBarExtra = "showMenuBarExtra"
    static let sourceLocale = "sourceLocale"
    static let targetLanguage = "targetLanguage"
    static let relisten = "relisten"
}

/// Caption size in points, set by the slider in Settings and ⌘+ / ⌘− / ⌘0. On iOS the views also
/// scale it with Dynamic Type; macOS has no Dynamic Type, so there it's the size on screen.
enum CaptionMetrics {
    static let range: ClosedRange<Double> = 15...36
    static let standard: Double = 21
    static let step: Double = 2

    static func translationFont(_ points: Double) -> Font { .system(size: points, weight: .semibold) }
    static func originalFont(_ points: Double) -> Font { .system(size: (points * 0.67).rounded()) }
    /// The original as the top line (原文在上): as large as a translation, lighter.
    static func originalPrimaryFont(_ points: Double) -> Font { .system(size: points, weight: .medium) }
    /// Widest a caption's text runs: about 32 characters of translation.
    static func measure(_ points: Double) -> Double { points * 32 }

}

extension LiveSession {
    /// The transcript as plain text, for sharing and copying.
    var transcriptText: String {
        captions.map { "\($0.translation ?? "")\n\($0.source)" }.joined(separator: "\n\n")
    }

    /// Short language names for titles: the spoken language in its own name ("日本語"), the
    /// target in the reader's ("中文").
    var languageTitle: String {
        let source = sourceLocale.language.languageCode?.identifier ?? sourceLocale.identifier
        let target = targetLanguage.languageCode?.identifier ?? targetLanguage.minimalIdentifier
        let sourceName = Locale(identifier: source).localizedString(forLanguageCode: source) ?? source
        let targetName = Locale.current.localizedString(forLanguageCode: target) ?? target
        return "\(sourceName) → \(targetName)"
    }

    /// The same, as shown: both languages in the reader's ("日文 → 中文"). `languageTitle` is what's
    /// stored, which older listenings and furigana read.
    var languagesShown: String {
        let source = sourceLocale.language.languageCode?.identifier ?? sourceLocale.identifier
        let target = targetLanguage.languageCode?.identifier ?? targetLanguage.minimalIdentifier
        return "\(Locale.languageName(source)) → \(Locale.languageName(target))"
    }

    /// The input's stored name ("麥克風"), the same in every language; `inputDisplay` to show it.
    var inputName: String { input == .microphone ? "麥克風" : "Mac 聲音" }
    var inputDisplay: String { SavedListening.displayInput(inputName) }

    /// Where speech is recognized, for status lines.
    var processingName: String {
        engine.isCloud ? String(localized: "\(engine.name) 雲端辨識") : String(localized: "裝置上處理")
    }

    /// The spoken language's code ("ja"), which the sidebar is organized by.
    var sourceLanguageCode: String { sourceLocale.language.languageCode?.identifier ?? sourceLocale.identifier }

    /// Changes the spoken language, remembered across launches.
    func setSourceLocale(_ locale: Locale) {
        sourceLocale = locale
        UserDefaults.standard.set(locale.identifier(.bcp47), forKey: Pref.sourceLocale)
    }

    /// Changes the language captions are translated into, remembered across launches.
    func setTargetLanguage(_ language: Locale.Language) {
        targetLanguage = language
        UserDefaults.standard.set(language.maximalIdentifier, forKey: Pref.targetLanguage)
    }
    var inputSymbol: String { input == .microphone ? "mic" : "speaker.wave.2" }
}
