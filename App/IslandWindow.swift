#if os(macOS)
import AppKit
import InstantCore
import SwiftUI

/// The floating captions' other look: hanging from the top of the screen, out of the notch where
/// the display has one (and as if out of one where it hasn't). Small while nothing is said, a
/// waveform and how long it has listened; it opens downward for what's being said, and closes
/// again a few seconds into a silence. The pointer over it opens it too, with its controls.
///
/// Above the menu bar, which it covers at the middle on a display without a notch. The panel is
/// only as large as the island is, so nothing around it is kept from the pointer.
@MainActor
final class IslandPanel {
    private var panel: NSPanel?
    private var metrics = IslandMetrics(screen: nil)
    private var shrinking: Task<Void, Never>?
    private var screens: NSObjectProtocol?

    /// Shows the island at the top of the screen `window` is on (the main window it replaces),
    /// or the main screen.
    func show(session: LiveSession, ui: AppUI, replacing window: NSRect?) {
        let screen = window.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } } ?? NSScreen.main
        metrics = IslandMetrics(screen: screen)
        // Made again each time: its sizes are the screen's.
        panel?.orderOut(nil)
        let panel = makePanel(session: session, ui: ui)
        self.panel = panel
        place(metrics.collapsed)
        panel.orderFrontRegardless()
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place(self?.panel?.frame.size ?? .zero) }
        }
    }

    /// Where the island is, while it shows.
    var frame: NSRect? { panel?.frame }

    func hide() {
        shrinking?.cancel()
        panel?.orderOut(nil)
        panel = nil
        if let screens { NotificationCenter.default.removeObserver(screens) }
        screens = nil
    }

    /// The panel follows the island: larger at once as it opens, smaller only when it has closed.
    fileprivate func resize(expanded: Bool) {
        shrinking?.cancel()
        if expanded {
            place(metrics.expanded)
        } else {
            shrinking = Task { [weak self] in
                try? await Task.sleep(for: .seconds(IslandView.closing + 0.1))
                guard !Task.isCancelled else { return }
                self?.place(self?.metrics.collapsed ?? .zero)
            }
        }
    }

    /// At the top middle of its screen, over the menu bar.
    private func place(_ size: CGSize) {
        guard let panel, size.width > 0, let screen = metrics.screen ?? NSScreen.main else { return }
        panel.setFrame(NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    private func makePanel(session: LiveSession, ui: AppUI) -> NSPanel {
        let hosting = NSHostingView(rootView: IslandView(panel: self, metrics: metrics).environment(session).environment(ui))
        hosting.sizingOptions = []
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: metrics.collapsed),
                            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier(WindowID.overlay)
        panel.title = String(localized: "浮動字幕")
        panel.contentView = hosting
        panel.isFloatingPanel = true
        // Over the menu bar, as the notch is.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        return panel
    }
}

/// The island's sizes on one screen.
struct IslandMetrics {
    let screen: NSScreen?
    /// The notch, or nothing wide on a display without one: what the island's top row keeps
    /// clear at its middle.
    let notchWidth: CGFloat
    /// The notch's height, which is the menu bar's.
    let barHeight: CGFloat
    /// Room each side of the notch for the waveform and the time while it's closed.
    static let wing: CGFloat = 46
    /// How far the top corners curve out into the screen's edge.
    static let ear: CGFloat = 7

    init(screen: NSScreen?) {
        self.screen = screen
        var notch: CGSize = .zero
        if let screen, screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
        }
        #if DEBUG
        // INSTANT_NOTCH=<w>x<h>: as on a display with a notch that size (DevAutomation).
        if let parts = ProcessInfo.processInfo.environment["INSTANT_NOTCH"]?.split(separator: "x").compactMap({ Double($0) }), parts.count == 2 {
            notch = CGSize(width: parts[0], height: parts[1])
        }
        #endif
        notchWidth = notch.width
        if notch.height > 0 {
            barHeight = notch.height
        } else {
            // The menu bar's height where it shows; its usual one where it hides itself.
            let bar = screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0
            barHeight = bar > 20 ? bar : NSStatusBar.system.thickness + 2
        }
    }

    var hasNotch: Bool { notchWidth > 0 }

    /// Closed: the notch with a wing each side, or a pill for the waveform and the time.
    var collapsed: CGSize {
        CGSize(width: (hasNotch ? notchWidth + 2 * Self.wing : 132) + 2 * Self.ear, height: barHeight)
    }

    /// Open: the top row, then room for two captions or so at the standard size.
    var expanded: CGSize {
        let available = (screen?.frame.width ?? 1440) - 80
        return CGSize(width: min(max(580, notchWidth + 360), available) + 2 * Self.ear, height: barHeight + 172)
    }
}

private struct IslandView: View {
    let panel: IslandPanel
    let metrics: IslandMetrics
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.overlayTranslationOnly) private var translationOnly = false
    @State private var hovering = IslandView.startsHovered
    /// Nothing new has been heard for a while.
    @State private var quiet = true

    /// INSTANT_ISLAND_HOVER=1 (DevAutomation): as with the pointer over it, to see its controls.
    private static let startsHovered: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["INSTANT_ISLAND_HOVER"] == "1"
        #else
        false
        #endif
    }()

    /// How long closing takes; the panel shrinks after it.
    static let closing = 0.4
    /// It closes this long after the last word.
    private static let lingers: Duration = .seconds(6)

    /// Open for what's being said, and for the pointer.
    private var expanded: Bool {
        if hovering { return true }
        if case .failed = session.status { return true }
        if case .preparing = session.status { return true }
        return session.status == .running && !quiet
    }

    /// Changes with every word heard.
    private var heard: String { "\(session.captions.count) \(session.pendingText.count)" }

    var body: some View {
        let size = expanded ? metrics.expanded : metrics.collapsed
        VStack(spacing: 0) {
            top
            if expanded {
                captions
                    .frame(height: metrics.expanded.height - metrics.barHeight)
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
            }
        }
        .padding(.horizontal, IslandMetrics.ear)
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(.black, in: shape)
        .clipShape(shape)
        .contentShape(shape)
        .onHover { hovering = $0 }
        // From the top middle, where the notch is, whatever size the panel is just then.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: Self.closing, dampingFraction: 0.82), value: expanded)
        .onChange(of: expanded, initial: true) { _, expanded in panel.resize(expanded: expanded) }
        .task(id: heard) {
            guard session.status == .running, !session.captions.isEmpty || !session.pendingText.isEmpty else { return }
            quiet = false
            try? await Task.sleep(for: Self.lingers)
            if !Task.isCancelled { quiet = true }
        }
        // Light text on black whatever the system's appearance.
        .environment(\.colorScheme, .dark)
    }

    private var shape: IslandShape {
        IslandShape(ear: IslandMetrics.ear, corner: expanded ? 24 : min(11, metrics.barHeight / 2.4))
    }

    // MARK: Top row

    /// Level with the menu bar, clear of the notch at its middle: the waveform on one side, how
    /// long it has listened on the other, and the controls while the pointer is over it.
    private var top: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                meter
                if expanded {
                    Text(session.languagesShown)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: metrics.notchWidth)
            Group {
                if hovering {
                    controls
                } else {
                    status
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, expanded ? 14 : 10)
        .frame(height: metrics.barHeight)
    }

    private var meter: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: session.status != .running)) { _ in
            Image(systemName: "waveform", variableValue: LiveCard.meterValue(session.audioLevel))
                .foregroundStyle(session.status == .running ? .green : .white.opacity(0.5))
                .font(.system(size: 12, weight: .semibold))
        }
    }

    @ViewBuilder private var status: some View {
        switch session.status {
        case .running:
            if let started = session.startedAt {
                Text(started.addingTimeInterval(-session.timeOffset), style: .timer)
                    .monospacedDigit()
            }
        case .preparing:
            ProgressView().controlSize(.mini)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .idle:
            Image(systemName: "play.fill").font(.system(size: 9))
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                if session.status.isActive { Task { await session.stop() } } else { ui.start(session) }
            } label: {
                Label(session.status.isActive ? "停止" : "開始", systemImage: session.status.isActive ? "stop.fill" : "play.fill")
            }
            .help(session.status.isActive ? "停止聆聽" : "開始聆聽")
            InputMenu()
                .menuIndicator(.hidden)
                .fixedSize()
            Button { ui.overlayIsland = false } label: {
                Label("改成卡片", systemImage: "rectangle.bottomthird.inset.filled")
            }
            .help("改成可以移動的字幕卡片")
            Button { ui.overlayShown = false } label: {
                Label("回到視窗", systemImage: "macwindow")
            }
            .help("回到主視窗")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    // MARK: Captions

    /// The floating captions' own, rolling up: the newest at the bottom, fading out at the top.
    private var captions: some View {
        VStack(spacing: 0) {
            CaptionsView(captions: session.captions.map(CaptionsView.Item.init), live: true, player: nil,
                         languageCode: session.sourceLanguageCode, style: .compact,
                         hidesOriginal: translationOnly)
            if session.status == .running, !translationOnly || session.draftsTranslation,
               !session.captions.isEmpty || !session.pendingText.isEmpty {
                LiveCard(points: captionPoints, translationOnly: translationOnly)
            }
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 26)
                Color.black
            }
        }
        .overlay(alignment: .bottomLeading) {
            if session.captions.isEmpty && session.pendingText.isEmpty {
                Text(placeholder)
                    .font(CaptionMetrics.originalFont(captionPoints))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
            }
        }
        .padding(.bottom, 6)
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

/// The notch's outline: square against the screen's top edge, its top corners curving out into
/// that edge, its bottom ones rounded.
private struct IslandShape: Shape {
    var ear: CGFloat
    var corner: CGFloat

    var animatableData: CGFloat {
        get { corner }
        set { corner = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let corner = min(corner, rect.height / 2, (rect.width - 2 * ear) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + ear, y: rect.minY + ear), control: CGPoint(x: rect.minX + ear, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: rect.minX + ear + corner, y: rect.maxY), control: CGPoint(x: rect.minX + ear, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - ear - corner, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - ear, y: rect.maxY - corner), control: CGPoint(x: rect.maxX - ear, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - ear, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
#endif
