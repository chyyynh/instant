#if DEBUG
import InstantCore
import SwiftUI
#if os(macOS)
import AppKit
import ScreenCaptureKit
#endif

/// Debug-only hooks for driving the app from the command line, e.g. to capture screenshots:
///
///   open -g -n <Xcode DerivedData>/Build/Products/Debug/Instant.app --env INSTANT_DEMO_AUDIO=$PWD/Samples/ja-meeting.aiff \
///     --env INSTANT_SNAPSHOT=/tmp/instant --env INSTANT_SNAPSHOT_AT=1,10,26
///
/// (`open -g` launches it in the background; on iOS pass the variables as SIMCTL_CHILD_… to
/// `xcrun simctl launch` and take screenshots with `simctl io screenshot`.)
///
/// - INSTANT_DEMO_AUDIO=<file> plays a file instead of listening; INSTANT_DEMO_START=<s> skips into
///   it, INSTANT_DEMO_SPEED=<rate> plays it faster, INSTANT_DEMO_DELAY=<s> waits before starting.
/// - INSTANT_INPUT=system starts listening to Mac audio instead; INSTANT_INPUT=mic to the microphone.
/// - INSTANT_DEMO_UI=1 shows a canned listening state (a short meeting) without running the
///   pipeline, e.g. in the Simulator, which has no speech recognition. INSTANT_DEMO_UI=<file.json>
///   shows another one: {"captions": [[source, translation], …], "pending": "…"}.
/// - Mac: INSTANT_SNAPSHOT=<prefix> with INSTANT_SNAPSHOT_AT=<s,s,…> captures the main window, plus
///   the floating captions (-overlay), Settings (-settings) and the menu bar window (-menubar) when
///   open, and writes the transcript as .txt. INSTANT_OVERLAY=1 and
///   INSTANT_ISLAND=1 shows the floating captions as the island (0 as the card) without saving
///   that, INSTANT_NOTCH=<w>x<h> draws it as on a display with a notch that size, and
///   INSTANT_ISLAND_HOVER=1 as with the pointer over it (INSTANT_OVERLAY_HOVER=1 for the card);
///   INSTANT_ISLAND_HOVER_AT=<s,s,…> as with the pointer coming onto it then, leaving it at the
///   next time, and so on. INSTANT_CARD_HIT=<x>,<y> says what a click there would meet after 4 s,
///   measured from the card's top right corner. INSTANT_ISLAND_SWITCH_AT=<s,s,…> docks
///   or undocks then, as their buttons do (set INSTANT_ISLAND too, so that isn't saved).
///   INSTANT_DOCK_AT=<s> drags the card to the top middle of the screen then, holds it there a
///   second (the hint shows) and lets go; INSTANT_PULL_AT=<s> pulls the island off as the card,
///   down to the middle of the screen, and lets go there, or back at the top with
///   INSTANT_PULL_BACK=1. INSTANT_ISLAND_SIZE=<w>x<h> is the island's size open, under its top row.
///   INSTANT_SETTINGS=1 open those first (INSTANT_SETTINGS_TAB=general|captions|cloud|ai picks the tab, INSTANT_SETTINGS_SCROLL=1 scrolls it to its end); INSTANT_MENUBAR=1 shows the menu bar window's content in a
///   stand-in window. INSTANT_APPEARANCE=dark|light. INSTANT_CLICK=<x>,<y> clicks the main window
///   there (from its top-left; a negative x from its right) through the window, as the pointer
///   would, without moving it; INSTANT_CLICK_AT=<s,s,…> says when (3 s after launch otherwise), and
///   INSTANT_OVERLAY_OFF_AT=<s> goes back from the floating captions to the window.
///   INSTANT_WINDOW_KEY_AT=<s,s,…> has the main window come forward and become key then.
///   INSTANT_HIT_ROW=<y> prints which views the pointer would meet along that row. INSTANT_WINDOW_SIZE=<w>x<h> and INSTANT_OVERLAY_SIZE=<w>x<h> size the
///   main window and the floating captions, without saving those frames.
/// - INSTANT_CYCLE_SELECTION=<s> opens the listenings one after another, every <s> seconds.
/// - INSTANT_CONTINUE_AT=<s> then listens on into that listening (接著錄), playing INSTANT_DEMO_AUDIO
///   from INSTANT_CONTINUE_START=<s>, and INSTANT_CONTINUE_STOP_AT=<s> stops again.
/// - INSTANT_DEMO_STOP_AT=<s> stops listening that long after launch; then INSTANT_PLAY_AT=<s> plays
///   the recording from there. INSTANT_LIBRARY=1 shows the newest saved listening
///   (INSTANT_LIBRARY=<title> the first whose title starts so), INSTANT_PLAY_SENTENCE=<n> then
///   plays its sentence n (from 0);
///   INSTANT_LIBRARY_DIR=<dir> keeps listenings somewhere else than Application Support.
///   iPhone: INSTANT_SIDEBAR=1 opens with the drawer of listenings out.
///   Mac: INSTANT_SIDEBAR=0 opens with the sidebar hidden.
/// - Hearing a recording again: INSTANT_MODELS_DIR=<dir> keeps the model somewhere else than
///   Application Support, and INSTANT_RELISTEN=1 turns "聽完再辨識一次" on for this run without
///   saving that. INSTANT_RELISTEN_INSTALL=1 downloads the model as the button in Settings does.
///   With INSTANT_LIBRARY: INSTANT_RELISTEN_AT=<s> hears that listening again, as its menu does,
///   and INSTANT_RESTORE_AT=<s> puts its live captions back. INSTANT_RELISTEN_UNTRANSLATED=1
///   leaves the translating out, for the Simulator, which has none.
/// - The cloud: INSTANT_CLOUD_URL=<url> is another one (`npm run dev` in cloud/), and
///   INSTANT_CLOUD_TOKEN_FILE=<file> keeps the account's token there, not in the keychain, and
///   what the account has out of the settings (which a second copy shares with the installed
///   app). INSTANT_REDEEM=<code> redeems a code first; with INSTANT_CLOUD=1 it then recognizes
///   in the cloud, without saving that choice.
private struct DemoMeeting: Decodable {
    let captions: [[String]]
    let pending: String
    /// The pending line's draft translation, if the demo shows one.
    let pendingTranslation: String?
}

enum DevAutomation {
    @MainActor
    static func run(relisten: Relisten, session: LiveSession, ui: AppUI, library: Library) {
        let env = ProcessInfo.processInfo.environment
        if env["INSTANT_RELISTEN_INSTALL"] == "1" { relisten.install() }
        func shown() -> SavedListening.ID? {
            if case .listening(let id) = ui.selection { id } else { nil }
        }
        if let at = env["INSTANT_RELISTEN_AT"].flatMap(Double.init) {
            Task {
                try? await Task.sleep(for: .seconds(at))
                if let id = shown() { relisten.hear(id, in: library, target: session.targetLanguage) }
            }
        }
        if let at = env["INSTANT_RESTORE_AT"].flatMap(Double.init) {
            Task {
                try? await Task.sleep(for: .seconds(at))
                if let id = shown() { library.restoreLive(id) }
            }
        }
    }

    @MainActor
    static func run(session: LiveSession, ui: AppUI, library: Library, cloud: CloudAccount,
                    openSettings: @escaping @MainActor () -> Void) async {
        let env = ProcessInfo.processInfo.environment
        if let code = env["INSTANT_REDEEM"] {
            await cloud.redeem(code)
            if env["INSTANT_CLOUD"] == "1", cloud.offersCloud { session.engine = .soniox }
        }
        #if os(macOS)
        if let appearance = env["INSTANT_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if env["INSTANT_OVERLAY"] == "1" { ui.overlayShown = true }
        if env["INSTANT_SETTINGS"] == "1" { openSettings() }
        if env["INSTANT_SETTINGS_SCROLL"] == "1" {
            // Scrolled, not made taller: the settings window's size is saved in the settings
            // this copy shares with the installed app.
            Task {
                try? await Task.sleep(for: .seconds(3))
                for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("com_apple_SwiftUI_Settings") == true {
                    func scroll(_ view: NSView) {
                        if let scroller = view as? NSScrollView, let document = scroller.documentView {
                            document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.maxY : 0))
                        }
                        view.subviews.forEach(scroll)
                    }
                    window.contentView.map(scroll)
                }
            }
        }
        if env["INSTANT_MENUBAR"] == "1" { openMenuBarPreview(session: session, ui: ui) }
        // A size for the main window or the floating captions, for screenshots. The window stops
        // saving its frame first, so the installed app's saved one stays as it is.
        for (key, id) in [("INSTANT_WINDOW_SIZE", WindowID.main), ("INSTANT_OVERLAY_SIZE", WindowID.overlay)] {
            let parts = env[key]?.split(separator: "x").compactMap { Double($0) } ?? []
            guard parts.count == 2 else { continue }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id) == true }) else { return }
                window.setFrameAutosaveName("")
                var frame = window.frame
                frame.origin.y += frame.height - parts[1]
                frame.size = NSSize(width: parts[0], height: parts[1])
                window.setFrame(frame, display: true)
            }
        }
        for (index, at) in (env["INSTANT_ISLAND_HOVER_AT"]?.split(separator: ",").compactMap({ Double($0) }) ?? []).enumerated() {
            // The pointer comes onto the island, then leaves it, and so on.
            Task {
                try? await Task.sleep(for: .seconds(at))
                ui.hoverIsland(index % 2 == 0)
            }
        }
        if let parts = env["INSTANT_CARD_HIT"]?.split(separator: ",").compactMap({ Double($0) }), parts.count == 2 {
            Task {
                try? await Task.sleep(for: .seconds(4))
                note("card hit \(parts[0]),\(parts[1]): \(ui.cardHit(fromTopRight: CGPoint(x: parts[0], y: parts[1])))")
            }
        }
        if let parts = env["INSTANT_ISLAND_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), parts.count == 2 {
            ui.islandSize = CGSize(width: parts[0], height: parts[1])
        }
        if let at = env["INSTANT_DOCK_AT"].flatMap(Double.init), let screen = NSScreen.main?.frame {
            // The card dragged from its middle to the top middle of the screen, as by the pointer.
            Task {
                try? await Task.sleep(for: .seconds(at))
                let top = NSPoint(x: screen.midX, y: screen.maxY - 12)
                let from = NSPoint(x: screen.midX, y: screen.midY)
                ui.dragOverlay(ended: false, mouse: from)
                for step in 1...10 {
                    try? await Task.sleep(for: .milliseconds(30))
                    ui.dragOverlay(ended: false, mouse: NSPoint(x: from.x, y: from.y + (top.y - from.y) * Double(step) / 10))
                }
                note("dock: hint \(ui.overlayDocking)")
                try? await Task.sleep(for: .seconds(1))
                ui.dragOverlay(ended: true, mouse: top)
                try? await Task.sleep(for: .milliseconds(300))
                note("dock: island \(ui.overlayIsland)")
            }
        }
        if let at = env["INSTANT_PULL_AT"].flatMap(Double.init), let screen = NSScreen.main?.frame {
            // The island pulled down off the top, as by a drag on it.
            Task {
                try? await Task.sleep(for: .seconds(at))
                let top = NSPoint(x: screen.midX, y: screen.maxY - 40)
                let to = env["INSTANT_PULL_BACK"] == "1" ? NSPoint(x: screen.midX, y: screen.maxY - 10) : NSPoint(x: screen.midX - 200, y: screen.midY)
                ui.pullOverlay(mouse: top)
                note("pull: pulled \(ui.overlayPulled)")
                for step in 1...10 {
                    try? await Task.sleep(for: .milliseconds(30))
                    ui.dragOverlay(ended: false, mouse: NSPoint(x: top.x - 200 * Double(step) / 10, y: top.y - 300 * Double(step) / 10))
                }
                try? await Task.sleep(for: .seconds(1))
                ui.dragOverlay(ended: false, mouse: to)
                try? await Task.sleep(for: .milliseconds(600))
                note("pull: hint \(ui.overlayDocking)")
                ui.dragOverlay(ended: true, mouse: to)
                try? await Task.sleep(for: .milliseconds(300))
                note("pull: island \(ui.overlayIsland) pulled \(ui.overlayPulled)")
            }
        }
        for at in env["INSTANT_ISLAND_SWITCH_AT"]?.split(separator: ",").compactMap({ Double($0) }) ?? [] {
            // The other look of the floating captions, as their own button switches to it.
            Task {
                try? await Task.sleep(for: .seconds(at))
                ui.overlayIsland.toggle()
            }
        }
        for at in env["INSTANT_WINDOW_KEY_AT"]?.split(separator: ",").compactMap({ Double($0) }) ?? [] {
            // The main window comes forward and becomes key, as when the app is brought forward:
            // by the Dock, or by the click that reached it from another app, a moment after
            // that click was acted on. (A test copy in the background can't be brought forward.)
            Task {
                try? await Task.sleep(for: .seconds(at))
                guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }) else { return }
                window.orderFront(nil)
                NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
                try? await Task.sleep(for: .seconds(0.4))
                FileHandle.standardError.write(Data("window key at \(at)s: floating captions \(ui.overlayShown ? "shown" : "not shown"), window \(window.isVisible ? "shown" : "not shown")\n".utf8))
            }
        }
        if let row = env["INSTANT_HIT_ROW"].flatMap(Double.init) {
            // What the pointer would meet along the row that far below the main window's top:
            // where the title bar gives way to what's under it.
            Task {
                try? await Task.sleep(for: .seconds(3))
                guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }),
                      let frame = window.contentView?.superview else { return }
                var last = "", line = "hit row \(row) of \(Int(window.frame.width))x\(Int(window.frame.height)):"
                for x in stride(from: 1.0, to: window.frame.width, by: 2) {
                    let hit = frame.hitTest(NSPoint(x: x, y: window.frame.height - row))
                    let name = hit.map { String(String(describing: Swift.type(of: $0)).prefix(28)) } ?? "nothing"
                    if name != last { line += " \(Int(x)):\(name)"; last = name }
                }
                FileHandle.standardError.write(Data((line + "\n").utf8))
            }
        }
        if let click = env["INSTANT_CLICK"] {
            // A click at "x,y" from the window's top-left, through the window as a real one goes:
            // to check what the pointer can reach, without moving it.
            let parts = click.split(separator: ",").compactMap { Double($0) }
            let times = env["INSTANT_CLICK_AT"]?.split(separator: ",").compactMap { Double($0) } ?? [3]
            let started = ContinuousClock.now
            if let off = env["INSTANT_OVERLAY_OFF_AT"].flatMap(Double.init) {
                Task {
                    try? await Task.sleep(until: started + .seconds(off))
                    ui.overlayShown = false
                }
            }
            for time in times { Task {
                try? await Task.sleep(until: started + .seconds(time))
                guard parts.count == 2,
                      let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }) else { return }
                let x = parts[0] < 0 ? window.frame.width + parts[0] : parts[0]
                let point = NSPoint(x: x, y: window.frame.height - parts[1])
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        // What a real click would meet there, and whether it would act on the
                        // click that brings the app forward (sent this way, a click always does).
                        if type == .leftMouseDown, let hit = window.contentView?.superview?.hitTest(point) {
                            FileHandle.standardError.write(Data("hit \(String(describing: Swift.type(of: hit))), first mouse \(hit.acceptsFirstMouse(for: event)), app active \(NSApp.isActive)\n".utf8))
                        }
                        window.sendEvent(event)
                    }
                }
                FileHandle.standardError.write(Data("clicked \(point) at \(time)s, floating captions \(ui.overlayShown ? "shown" : "not shown") after\n".utf8))
            } }
        }
        if let path = env["INSTANT_SNAPSHOT"] {
            let times = (env["INSTANT_SNAPSHOT_AT"] ?? "2").split(separator: ",").compactMap { Double($0) }
            Task {
                let start = ContinuousClock.now
                for time in times.sorted() {
                    try? await Task.sleep(until: start + .seconds(time))
                    let name = time == time.rounded() ? "\(Int(time))s" : String(format: "%.2fs", time)
                    note("snapshot \(name): windows \(NSApp.windows.filter(\.isVisible).map { $0.identifier?.rawValue ?? "-" })")
                    await snapshot(window: WindowID.main, to: "\(path)-\(name).png")
                    // The card and the island are both "overlay"; the island is the one over the menu bar.
                    for window in NSApp.windows where window.isVisible && window.identifier?.rawValue == WindowID.overlay {
                        let island = window.level.rawValue > NSWindow.Level.floating.rawValue
                        await snapshot(window, to: "\(path)-\(name)-\(island ? "island" : "overlay").png")
                        note("snapshot \(name): \(island ? "island" : "card") \(window.frame)")
                        if island { note("snapshot \(name): takes the mouse: \(ui.islandTakesMouse)") }
                    }
                    await snapshot(window: "dock-hint", to: "\(path)-\(name)-dock.png")
                    await snapshot(window: "com_apple_SwiftUI_Settings", to: "\(path)-\(name)-settings.png")
                    await snapshot(window: "menubar-preview", to: "\(path)-\(name)-menubar.png")
                    dumpTranscript(session, to: "\(path)-\(name).txt")
                }
            }
        }
        #endif
        if let path = env["INSTANT_DEMO_UI"], path != "1",
           let data = FileManager.default.contents(atPath: path),
           let demo = try? JSONDecoder().decode(DemoMeeting.self, from: data) {
            // The same, in other languages: {"captions": [[source, translation], …], "pending": "…",
            // "pendingTranslation": "…"}.
            session.showDemoState(captions: demo.captions.map { ($0[0], $0[1]) }, pending: demo.pending,
                                  pendingTranslation: demo.pendingTranslation ?? "", elapsed: 134)
            return
        }
        if env["INSTANT_DEMO_UI"] == "1" {
            // A canned meeting, for checking the listening UI without speech recognition.
            session.showDemoState(captions: [
                ("佐藤さん、昨日の件なんですけど、結局先方には連絡したんですか。", "佐藤，關於昨天的事，你最後有聯絡對方嗎？"),
                ("いや、まだです。ちょっとバタバタしてて。", "不，還沒。最近有點手忙腳亂的。"),
                ("じゃあ今日中にお願いできますか。", "那今天之內可以拜託你嗎？"),
                ("ちなみにあれって来週のリリースに間に合いそうですか。", "順帶一提，那個趕得上下週的發布嗎？"),
                ("正直厳しいですね。テストはまだ半分くらいです。", "老實說有點難，測試大概只做完一半。"),
            ], pending: "じゃあ来週の月曜にもう一回確認しましょう", pendingTranslation: "那下週一再確認一次吧", elapsed: 134)
            return
        }
        #if os(iOS)
        if env["INSTANT_SIDEBAR"] == "1" { ui.drawerOpen = true }
        #endif
        if let wanted = env["INSTANT_LIBRARY"],
           let listening = wanted == "1" ? library.listenings.first : library.listenings.first(where: { $0.title.hasPrefix(wanted) }) {
            ui.selection = .listening(listening.id)
            if let sentence = env["INSTANT_PLAY_SENTENCE"].flatMap(Int.init) {
                Task {
                    while ui.player == nil { try? await Task.sleep(for: .milliseconds(100)) }
                    ui.player?.play(sentence: sentence)
                }
            }
        }
        if let stopAt = env["INSTANT_DEMO_STOP_AT"].flatMap(Double.init) {
            Task {
                try? await Task.sleep(for: .seconds(stopAt))
                await session.stop()
                while session.status.isActive || ui.player == nil { try? await Task.sleep(for: .milliseconds(100)) }
                if let playAt = env["INSTANT_PLAY_AT"].flatMap(Double.init) { ui.player?.play(from: playAt) }
            }
        }
        if let interval = env["INSTANT_CYCLE_SELECTION"].flatMap(Double.init) {
            // Clicks through the listenings, as in the sidebar, to profile opening them; each
            // switch traces how long the main actor was held up.
            Task {
                try? await Task.sleep(for: .seconds(env["INSTANT_CYCLE_AFTER"].flatMap(Double.init) ?? 2))
                Trace.shared.begin()
                var index = 0
                while !Task.isCancelled {
                    let ids = library.listenings.filter { $0.languageCode == session.sourceLanguageCode }.map(\.id)
                    guard !ids.isEmpty else { return }
                    let id = ids[index % ids.count]
                    let start = ContinuousClock.now
                    ui.selection = .listening(id)
                    await Task.yield()
                    try? await Task.sleep(for: .milliseconds(1))
                    Trace.shared.event("ui.switch", ["ms": Int((ContinuousClock.now - start) / .milliseconds(1)),
                                                     "captions": library.listening(id)?.captions.count ?? 0])
                    index += 1
                    try? await Task.sleep(for: .seconds(interval))
                }
            }
        }
        if let continueAt = env["INSTANT_CONTINUE_AT"].flatMap(Double.init), let audio = env["INSTANT_DEMO_AUDIO"] {
            Task {
                try? await Task.sleep(for: .seconds(continueAt))
                guard let id = library.currentID else { return }
                let start = env["INSTANT_CONTINUE_START"].flatMap(TimeInterval.init) ?? 0
                await library.continueListening(id, with: session,
                                                audioSource: FileAudioSource(url: URL(fileURLWithPath: audio), startTime: start))
                if let stopAt = env["INSTANT_CONTINUE_STOP_AT"].flatMap(Double.init) {
                    try? await Task.sleep(for: .seconds(stopAt - continueAt))
                    await session.stop()
                }
            }
        }
        if let delay = env["INSTANT_DEMO_DELAY"].flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(delay))
        }
        if let audio = env["INSTANT_DEMO_AUDIO"] {
            let start = env["INSTANT_DEMO_START"].flatMap(TimeInterval.init) ?? 0
            let speed = env["INSTANT_DEMO_SPEED"].flatMap(Double.init) ?? 1
            await session.start(audioSource: FileAudioSource(url: URL(fileURLWithPath: audio), startTime: start, speed: speed))
        } else if env["INSTANT_INPUT"] == "mic" {
            await session.start()
        } else if env["INSTANT_INPUT"] == "system" {
            session.input = .systemAudio
            await session.start()
        }
    }

    #if os(macOS)
    @MainActor
    private static func dumpTranscript(_ session: LiveSession, to path: String) {
        let transcript = session.transcript
        // Also into the trace, so `instant-lab report` has the on-screen lines even if the app is killed.
        Trace.shared.event("ui.snapshot", [
            "lines": transcript.lines.map { ["id": $0.id, "source": $0.source, "translation": $0.translation ?? "", "final": $0.isFinal] as [String: any Sendable] },
            "tail": transcript.volatile,
        ])
        // What's on screen: captions, then the pending (not yet translated) text.
        var text = session.captions.map { "\($0.translation ?? "")\n  \($0.source)" }.joined(separator: "\n")
        if !transcript.pendingText.isEmpty {
            text += "\n…  \(transcript.pendingText)"
        }
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// Shows the menu bar window's content in a menu-material window, for screenshots: SwiftUI's
    /// MenuBarExtra can't be opened programmatically (its status button has no action and ignores
    /// synthesized clicks).
    @MainActor
    private static func openMenuBarPreview(session: LiveSession, ui: AppUI) {
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        let hosting = NSHostingView(rootView: MenuBarContent().environment(session).environment(ui))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: effect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("menubar-preview")
        window.contentView = effect
        window.isOpaque = false
        window.backgroundColor = .clear
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        window.center()
        window.orderFrontRegardless()
    }

    @MainActor
    /// A line on standard error, which isn't held back as standard output to a file is.
    private static func note(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    @MainActor private static func snapshot(window id: String, to path: String) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix(id) == true })
        else { return }
        await snapshot(window, to: path)
    }

    @MainActor private static func snapshot(_ window: NSWindow, to path: String) async {
        // The window server's image of the window, glass and materials included (drawing the view
        // hierarchy misses them). Needs the screen-recording permission Mac audio already uses;
        // falls back to drawing the views.
        if let content = try? await SCShareableContent.current,
           let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) {
            let configuration = SCStreamConfiguration()
            configuration.width = Int(scWindow.frame.width * window.backingScaleFactor)
            configuration.height = Int(scWindow.frame.height * window.backingScaleFactor)
            configuration.showsCursor = false
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: scWindow),
                                                                      configuration: configuration) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                return
            }
        }
        guard let frameView = window.contentView?.superview,
              let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds)
        else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    #endif
}

#endif
