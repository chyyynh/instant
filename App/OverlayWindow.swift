#if os(macOS)
import AppKit
import InstantCore
import SwiftUI

/// Floating captions over every app, the main window's other way of showing the session (only
/// one of them is on screen). A non-activating panel (SwiftUI's Window scene can't be one), so
/// clicking it never takes focus from the app you're watching; it floats on every Space and over
/// full-screen apps.
///
/// A card to put anywhere and make any size. The system moves and resizes it, as any window:
/// its pointers over the edges, whatever app is in front (a panel without a title bar gets
/// neither, and an app that isn't in front can't set the pointer itself). Dragged to the top
/// middle of a screen it docks there as the island (`IslandPanel`), which is the same captions;
/// pulled down, the island comes off as this card again (`AppUI.dragOverlay`).
@MainActor
final class OverlayPanel {
    private var panel: NSPanel?
    private weak var ui: AppUI?
    private let pointer = PanelPointer()
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    /// Pulled off the island: the drag on the island moves it, not the system.
    private var carried = false
    /// A drag of the card under way, watched to its release.
    private var following: Timer?
    /// Where the card was before the drag under way.
    private var restFrame: NSRect?
    /// How far under the panel's top the pointer holds a card pulled off the island: past the
    /// controls over the card, a little way into it.
    private static let grip: CGFloat = 60

    /// Shows the captions, at the bottom middle of `window` (the main window they replace, where
    /// its captions were) if there is one, so they don't appear somewhere else on the screen;
    /// otherwise where they were last.
    func show(session: LiveSession, ui: AppUI, replacing window: NSRect?) {
        if panel == nil { panel = makePanel(session: session, ui: ui) }
        guard let panel else { return }
        if let window {
            var frame = panel.frame
            frame.origin = NSPoint(x: window.midX - frame.width / 2, y: window.minY + 16)
            if let screen = (NSScreen.screens.first { $0.frame.intersects(window) } ?? NSScreen.main)?.visibleFrame {
                frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
                frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
            }
            panel.setFrame(frame, display: false)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    /// Shows the card under the pointer, held there for the drag that goes on (`drag`): the
    /// island being pulled off the top of the screen.
    func show(session: LiveSession, ui: AppUI, under mouse: NSPoint) {
        if panel == nil { panel = makePanel(session: session, ui: ui) }
        guard let panel else { return }
        restFrame = panel.frame
        let origin = NSPoint(x: mouse.x - panel.frame.width / 2, y: mouse.y + Self.grip - panel.frame.height)
        panel.setFrameOrigin(origin)
        dragStart = (mouse, origin)
        carried = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    /// `restoring`: back where it was before the drag that ends by docking it.
    func hide(restoring: Bool = false) {
        stopFollowing()
        panel?.orderOut(nil)
        pointer.stop()
        if restoring, let restFrame { panel?.setFrame(restFrame, display: false) }
        restFrame = nil
        dragStart = nil
        carried = false
    }

    /// Where the captions are, while they show.
    var frame: NSRect? { panel.flatMap { $0.isVisible ? $0.frame : nil } }
    #if DEBUG
    /// What a click at a point of the card would meet, from its top right corner (DevAutomation):
    /// SwiftUI's content, or the window's frame.
    func hitAt(fromTopRight offset: CGPoint) -> String {
        guard let panel, let frameView = panel.contentView?.superview else { return "no card" }
        let point = NSPoint(x: panel.frame.width - offset.x, y: panel.frame.height - offset.y)
        let hit = frameView.hitTest(frameView.convert(point, from: nil))
        var names: [String] = [], view = hit
        while let shown = view, names.count < 3 { names.append(String(describing: type(of: shown))); view = shown.superview }
        return names.joined(separator: " < ")
    }
    #endif

    /// The drag under way, as `AppUI.dragOverlay` follows it. A card pulled off the island goes
    /// with the pointer from here; one the user drags, the system moves.
    func drag(ended: Bool, mouse: NSPoint) {
        guard let panel else { return }
        if ended {
            dragStart = nil
            carried = false
            return
        }
        if dragStart == nil {
            dragStart = (mouse, panel.frame.origin)
            restFrame = panel.frame
        }
        guard carried, let start = dragStart else { return }
        panel.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                     y: start.origin.y + mouse.y - start.mouse.y))
    }

    /// The user drags the card and the system moves it: the drag is followed to its release, for
    /// docking (`AppUI.dragOverlay`). AppKit keeps a window drag's events to itself, and the card
    /// stops under the menu bar while the pointer goes on up, so it's the pointer that's watched.
    private func follow() {
        guard following == nil, !carried, NSEvent.pressedMouseButtons & 1 != 0, let ui else { return }
        ui.dragOverlay(ended: false)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followed() }
        }
        RunLoop.main.add(timer, forMode: .common)
        following = timer
    }

    private func followed() {
        guard let ui else { return stopFollowing() }
        if NSEvent.pressedMouseButtons & 1 == 0 {
            stopFollowing()
            ui.dragOverlay(ended: true)
        } else {
            ui.dragOverlay(ended: false)
        }
    }

    private func stopFollowing() {
        following?.invalidate()
        following = nil
    }

    static let minSize = NSSize(width: 320, height: 130)
    /// The first size, before the user sets one: about 22 characters of Chinese a line at the
    /// standard caption size and two captions high.
    static let defaultSize = NSSize(width: 500, height: 250)

    private func makePanel(session: LiveSession, ui: AppUI) -> NSPanel {
        let hosting = PointerHostingView(rootView: OverlayView(panel: self, pointer: pointer).environment(session).environment(ui))
        self.ui = ui
        hosting.pointer = pointer
        pointer.region = { [weak self] in self?.frame ?? .zero }
        hosting.sizingOptions = []
        // Titled, with the title bar hidden, so the system resizes it by its edges and shows its
        // pointers there; and resizable.
        let panel = CardPanel(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                              styleMask: [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        // Nor anything of the title bar: the card's controls are where it would be.
        panel.standardWindowButton(.closeButton)?.superview?.superview?.isHidden = true
        panel.identifier = NSUserInterfaceItemIdentifier(WindowID.overlay)
        panel.title = String(localized: "浮動字幕")
        panel.contentView = hosting
        for name in [NSWindow.willMoveNotification, NSWindow.didMoveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.follow() }
            }
        }
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.minSize = Self.minSize
        // Bottom center, clear of the Dock, like subtitles; then wherever and as large as the user
        // leaves it.
        if !panel.setFrameUsingName("overlay"), let screen = NSScreen.main?.visibleFrame {
            let size = Self.defaultSize
            panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.minY + 60, width: size.width, height: size.height), display: false)
        }
        #if DEBUG
        // A test copy kept apart from the installed app (DevAutomation) still shares its
        // settings: it leaves the saved frame as it is.
        if ProcessInfo.processInfo.environment["INSTANT_LIBRARY_DIR"] != nil { return panel }
        #endif
        panel.setFrameAutosaveName("overlay")
        return panel
    }
}

private struct OverlayView: View {
    let panel: OverlayPanel
    let pointer: PanelPointer
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.overlayTranslationOnly) private var translationOnly = false

    /// The pointer is over the panel, whatever app is in front.
    private var hovering: Bool { pointer.inside || Self.startsHovered }

    /// INSTANT_OVERLAY_HOVER=1 (DevAutomation): as with the pointer over it, to see its controls
    /// and the marks of its corners.
    private static let startsHovered: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["INSTANT_OVERLAY_HOVER"] == "1"
        #else
        false
        #endif
    }()

    /// The controls show while the pointer is over the captions, and until listening is under
    /// way; otherwise there are only the captions.
    private var controlsShown: Bool { hovering || session.status != .running }

    var body: some View {
        card
            .overlay(alignment: .topTrailing) {
                controls
                    .padding(8)
                    .opacity(controlsShown ? 1 : 0)
                    .allowsHitTesting(controlsShown)
            }
            .animation(.easeOut(duration: 0.2), value: controlsShown)
            // Moved by the system, from anywhere on it but its buttons; as it is, without being
            // brought forward first.
            .gesture(WindowDragGesture())
            .allowsWindowActivationEvents(true)
            // About to dock: it draws up toward the top of the screen.
            .scaleEffect(ui.overlayDocking ? 0.86 : 1, anchor: .top)
            .opacity(ui.overlayDocking ? 0.5 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: ui.overlayDocking)
            // Light text on the dark backing whatever the system's appearance.
            .environment(\.colorScheme, .dark)
            // Up to the window's top, where its hidden title bar is.
            .ignoresSafeArea()
    }

    private static let backing = Color(white: 0.08).opacity(0.82)

    private var card: some View {
        captions
            // As large as the user makes the panel: the card doesn't move as captions come; they
            // scroll up inside it, fading out at its top.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 22)
                    Color.black
                }
            }
            // Rounded like the system's Live Captions panel, and dark and mostly opaque like
            // subtitles' backing, so the text reads over anything (a light material washed out
            // over bright video); the panel itself is clear.
            .background(Self.backing, in: .rect(cornerRadius: 18))
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
            .clipShape(.rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
    }

    // MARK: Size

    private static let inset: CGFloat = 18
    private static let controlsHeight: CGFloat = 30

    // MARK: Controls

    /// At the card's top right, on their own pill, as a video's picture-in-picture controls are.
    private var controls: some View {
        HStack(spacing: 10) {
            Text(session.languagesShown)
                .lineLimit(1)
            if session.status == .running {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative)
                    .foregroundStyle(.green)
            }
            Button {
                if session.status.isActive { Task { await session.stop() } } else { ui.start(session) }
            } label: {
                Label(session.status.isActive ? "停止" : "開始", systemImage: session.status.isActive ? "stop.fill" : "play.fill")
            }
            .help(session.status.isActive ? "停止聆聽" : "開始聆聽")
            InputMenu()
                .menuIndicator(.hidden)
                .fixedSize()
            Button { ui.overlayIsland = true } label: {
                Label("停靠到螢幕頂端", systemImage: "capsule.tophalf.filled")
            }
            .help("停靠到螢幕頂端，變成動態島。也可以直接把卡片拖上去。")
            Button { ui.overlayShown = false } label: {
                Label("回到視窗", systemImage: "macwindow")
            }
            .help("回到主視窗")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: Self.controlsHeight)
        .background(Self.backing, in: .capsule)
        .contentShape(.capsule)
    }

    // MARK: Captions

    /// The window's captions view in its compact style: newest at the bottom, scrolling up as
    /// they come like roll-up subtitles; scroll back to read earlier ones, and it follows again
    /// once back at the bottom. The speech being heard is their last line, as in the window.
    private var captions: some View {
        CaptionsView(captions: session.captions.map(CaptionsView.Item.init), live: true, player: nil,
                     languageCode: session.sourceLanguageCode, style: .compact,
                     hidesOriginal: translationOnly, showsPending: true)
        .overlay(alignment: .bottomLeading) {
            if session.captions.isEmpty && session.pendingText.isEmpty {
                Text(placeholder)
                    .font(CaptionMetrics.originalFont(captionPoints))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Self.inset)
                    .padding(.bottom, 14)
            }
        }
    }

    private var placeholder: String {
        switch session.status {
        case .preparing(let message): message
        case .running: String(localized: "聆聽中…")
        case .failed(let message): message
        case .idle: String(localized: "按 ▶︎ 開始即時翻譯")
        }
    }
}

/// Quarter-circles just inside a rounded rectangle's corners: the mark of a corner that resizes
/// what it's on, as a window's on iPad. `corners` count round from the bottom trailing one:
/// bottom leading, top leading, top trailing.
/// Whether the pointer is over a floating panel, whatever app is in front. SwiftUI's own hover
/// goes by the key window, and a panel that never brings its app forward gets it late or loses
/// it: the island opened under the pointer and closed again while the pointer stayed.
@MainActor
@Observable
final class PanelPointer {
    private(set) var inside = false
    /// What counts as over it, in the screen's coordinates: the island's own outline, which is
    /// smaller than its panel while it closes.
    @ObservationIgnored var region: () -> NSRect = { .zero }
    /// Told when it comes over or leaves.
    @ObservationIgnored var changed: (Bool) -> Void = { _ in }
    @ObservationIgnored private var watch: Task<Void, Never>?

    private func set(_ now: Bool) {
        guard now != inside else { return }
        inside = now
        changed(now)
    }


    /// The pointer has moved over the panel, come onto it or left it; or what counts as over it
    /// has changed.
    func moved() {
        // Not in the middle of a drag, which goes where it likes: it's still what it began on.
        guard NSEvent.pressedMouseButtons == 0 else { return }
        #if DEBUG
        if forced { return }
        #endif
        let now = region().contains(NSEvent.mouseLocation)
        set(now)
        guard now, watch == nil else { return }
        // Leaving can go unreported (the panel changes size under the pointer): look again while
        // it's taken to be inside.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled else { return }
                if NSEvent.pressedMouseButtons == 0, !self.region().contains(NSEvent.mouseLocation) {
                    self.set(false)
                    self.watch = nil
                    return
                }
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        set(false)
    }

    #if DEBUG
    /// As with the pointer over it, or away (DevAutomation).
    func force(_ inside: Bool) {
        watch?.cancel()
        watch = nil
        forced = true
        set(inside)
    }
    /// Said by DevAutomation, whatever the real pointer does.
    @ObservationIgnored private var forced = false
    #endif
}

/// A hosting view that reports the pointer over it to a `PanelPointer`, through a tracking area
/// that's active whatever app is in front.
/// The card's window: never zoomed (there's no title bar to double-click, but the system may
/// still be asked to).
final class CardPanel: NSPanel {
    override func zoom(_ sender: Any?) {}
}

final class PointerHostingView<Content: View>: NSHostingView<Content> {
    var pointer: PanelPointer?
    private var area: NSTrackingArea?

    required init(rootView: Content) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not from a nib")
    }

    /// A click on a panel of an app that isn't in front acts at once, as on any floating panel.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        self.area = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        pointer?.moved()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        pointer?.moved()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        pointer?.moved()
    }
}

#endif
