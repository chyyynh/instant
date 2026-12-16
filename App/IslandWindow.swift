#if os(macOS)
import AppKit
import InstantCore
import SwiftUI

/// The floating captions docked: hanging from the top of the screen, out of the notch where the
/// display has one (and as if out of one where it hasn't). Small while nothing is said, a
/// waveform and how long it has listened; it opens downward for what's being said, and closes
/// again a few seconds into a silence. The pointer over it opens it too, with its controls.
///
/// The card (`OverlayPanel`) docks here when it's dragged to the top middle of a screen, and
/// this comes off as the card when it's pulled down. Open, it's as wide and as high as the user
/// makes it, by its sides and its bottom; its top stays at the top of the screen, at the middle.
///
/// Above the menu bar, which it covers at the middle on a display without a notch. The panel is
/// always as large as the island is open, and never changes size as it opens and closes: the
/// island grows out of the top of a panel that stays put. (Sized with the island, the panel and
/// what it holds went out of step: the closed island showed for a moment in the middle of the
/// larger panel before it grew.) Clicks pass through the panel wherever the island isn't: it
/// takes the mouse only while the pointer is over the island's own outline.
@MainActor
final class IslandPanel {
    private var panel: NSPanel?
    private let pointer = PanelPointer()
    /// As its view last said: open, or closed (or closing).
    private var open = false
    private weak var ui: AppUI?
    private var metrics = IslandMetrics(screen: nil)
    private var screens: NSObjectProtocol?
    /// The pointer's moves that go to other apps (and to this one's other windows), which a
    /// panel passing the mouse through doesn't get.
    private var monitors: [Any] = []
    /// And a look at where the pointer is, a few times a second: no event says it has come over
    /// the island when it comes from the menu bar with this app in front.
    private var watch: Task<Void, Never>?
    /// The window under a point of the screen is this one (DevAutomation).
    #if DEBUG
    func takesMouse(at point: NSPoint) -> Bool {
        guard let panel else { return false }
        return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == panel.windowNumber
    }
    #endif

    /// Shows the island at the top of the screen `window` is on (the main window it replaces),
    /// or the main screen.
    func show(session: LiveSession, ui: AppUI, replacing window: NSRect?) {
        let screen = window.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } } ?? NSScreen.main
        metrics = IslandMetrics(screen: screen)
        self.ui = ui
        // Made again each time: its sizes are the screen's.
        panel?.orderOut(nil)
        let panel = makePanel(session: session, ui: ui)
        self.panel = panel
        open = false
        sized()
        panel.orderFrontRegardless()
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sized() }
        }
        // The mouse goes through the panel except over the island.
        pointer.changed = { [weak self] inside in self?.panel?.ignoresMouseEvents = !inside }
        panel.ignoresMouseEvents = true
        stopMonitors()
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointer.moved() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointer.moved() }
            return event
        }) { monitors.append(local) }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                self?.pointer.moved()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        watch?.cancel()
        watch = nil
    }

    /// Where the island is, while it shows.
    var frame: NSRect? { panel?.frame }
    #if DEBUG
    /// As with the pointer over it, or away (DevAutomation).
    func hover(_ on: Bool) { pointer.force(on) }
    var handle: ResizeHandle? { pointer.handle }
    /// As with the pointer at a point of the island open, from its bottom left corner.
    func hover(at offset: CGPoint) {
        guard let frame = panel?.frame else { return }
        pointer.force(true)
        open = true
        pointer.force(at: NSPoint(x: frame.minX + IslandMetrics.ear + offset.x, y: frame.minY + offset.y))
    }
    #endif
    /// The screen it's at the top of, while it shows.
    var screen: NSScreen? { panel == nil ? nil : metrics.screen ?? NSScreen.main }

    func hide() {
        stopMonitors()
        pointer.stop()
        panel?.orderOut(nil)
        panel = nil
        if let screens { NotificationCenter.default.removeObserver(screens) }
        screens = nil
    }

    /// The island has opened, or closed: what counts as the pointer over it changes with it.
    fileprivate func opened(_ open: Bool) {
        self.open = open
        pointer.moved()
    }

    /// The panel is as large as the island is open: at first, and when the user gives it a size.
    fileprivate func sized() {
        place(metrics.expanded(ui?.islandSize ?? .zero))
    }

    /// At the top middle of its screen, over the menu bar.
    private func place(_ size: CGSize) {
        guard let panel, size.width > 0, let screen = metrics.screen ?? NSScreen.main else { return }
        panel.setFrame(NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    private func makePanel(session: LiveSession, ui: AppUI) -> NSPanel {
        let hosting = PointerHostingView(rootView: IslandView(panel: self, metrics: metrics, pointer: pointer).environment(session).environment(ui))
        hosting.pointer = pointer
        // Over the island itself, which is smaller than its panel while it closes.
        pointer.region = { [weak self] in
            guard let self, self.panel != nil, let screen = (self.metrics.screen ?? NSScreen.main)?.frame else { return .zero }
            let size = self.open ? self.metrics.expanded(self.ui?.islandSize ?? .zero) : self.metrics.collapsed
            return NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height, width: size.width, height: size.height + 2)
        }
        // Its handles are at the island's own edges, inside the panel's by its ears, while it's open.
        pointer.handleAt = { [weak self] point in
            guard let self, self.open, let screen = (self.metrics.screen ?? NSScreen.main)?.frame else { return nil }
            let size = self.metrics.expanded(self.ui?.islandSize ?? .zero)
            let rect = NSRect(x: screen.midX - size.width / 2 + IslandMetrics.ear, y: screen.maxY - size.height,
                              width: size.width - 2 * IslandMetrics.ear, height: size.height)
            return ResizeHandle.at(point, in: rect, edge: IslandMetrics.resizeEdge, corner: IslandMetrics.resizeCorner,
                                   among: IslandMetrics.handles, sidesBelow: self.metrics.barHeight)
        }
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
    /// Where it resizes: not at its top, which is the screen's. How far in from its edges, and
    /// how large its corners' squares are.
    static let handles: [ResizeHandle] = [.bottom, .leading, .trailing, .bottomLeading, .bottomTrailing]
    static let resizeEdge: CGFloat = 9, resizeCorner: CGFloat = 26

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

    /// Open: the top row, then room for two captions or so at the standard size, or the size the
    /// user has given it (`custom`, under the top row; a zero side is its own).
    func expanded(_ custom: CGSize) -> CGSize {
        let size = clamped(CGSize(width: custom.width > 0 ? custom.width : max(580, notchWidth + 360),
                                  height: custom.height > 0 ? custom.height : 172))
        return CGSize(width: size.width + 2 * Self.ear, height: barHeight + size.height)
    }

    /// A size it can be, open, under its top row: wide enough for that row's controls each side
    /// of the notch and high enough for a caption, within the screen.
    func clamped(_ size: CGSize) -> CGSize {
        let screen = screen?.frame.size ?? CGSize(width: 1440, height: 900)
        let narrowest = max(380, notchWidth + 230)
        return CGSize(width: min(max(size.width, narrowest), max(screen.width - 80, narrowest)).rounded(),
                      height: min(max(size.height, 96), max(screen.height * 0.6, 96)).rounded())
    }
}

/// Where letting go of the card docks it: the top middle of a screen.
@MainActor
enum DockZone {
    /// The screen `point` is at the top middle of, if it is.
    static func screen(at point: NSPoint) -> NSScreen? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: 0, dy: -2).contains(point) }) else { return nil }
        let metrics = IslandMetrics(screen: screen)
        let reach = max(metrics.collapsed.width / 2 + 50, 160)
        return point.y >= screen.frame.maxY - metrics.barHeight - 30 && abs(point.x - screen.frame.midX) <= reach ? screen : nil
    }
}

/// Where the card will dock, shown while it's dragged there: the island's outline at the top
/// middle of the screen, a little larger than the island closed.
@MainActor
final class DockHint {
    private var panel: NSPanel?
    private var screen: NSScreen?

    func show(on screen: NSScreen) {
        if panel != nil, self.screen == screen { return }
        hide()
        let metrics = IslandMetrics(screen: screen)
        let size = CGSize(width: metrics.collapsed.width + 44, height: metrics.barHeight + 14)
        let hosting = NSHostingView(rootView: DockHintView(size: size))
        hosting.sizingOptions = []
        // Room for it to spring a little past its size.
        let frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded() - 20, y: screen.frame.maxY - size.height - 12,
                           width: size.width + 40, height: size.height + 12)
        let panel = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("dock-hint")
        panel.contentView = hosting
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        self.panel = panel
        self.screen = screen
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        screen = nil
    }
}

private struct DockHintView: View {
    let size: CGSize
    @State private var shown = false

    var body: some View {
        let shape = IslandShape(ear: IslandMetrics.ear, corner: 14)
        shape.fill(.black)
            .overlay { shape.stroke(.white.opacity(0.55), lineWidth: 1.5) }
            .frame(width: size.width, height: size.height)
            .scaleEffect(shown ? 1 : 0.7, anchor: .top)
            .opacity(shown ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { shown = true }
            }
    }
}

private struct IslandView: View {
    let panel: IslandPanel
    let metrics: IslandMetrics
    let pointer: PanelPointer
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.overlayTranslationOnly) private var translationOnly = false
    /// The pointer is over it, whatever app is in front.
    private var hovering: Bool { pointer.inside || Self.startsHovered }
    /// Nothing new has been heard for a while.
    @State private var quiet = true
    /// Where a drag on it began: pulled down far enough from there, it comes off as the card.
    @State private var pullStart: NSPoint?
    @State private var resizeStart: (mouse: NSPoint, size: CGSize)?

    /// INSTANT_ISLAND_HOVER=1 (DevAutomation): as with the pointer over it, to see its controls.
    private static let startsHovered: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["INSTANT_ISLAND_HOVER"] == "1"
        #else
        false
        #endif
    }()

    /// How long closing takes; the panel shrinks after it.
    /// It closes this long after the last word.
    private static let lingers: Duration = .seconds(6)

    /// Open for what's being said, and for the pointer. (Pulled off as the card, it's as it was,
    /// only unseen, till the card is let go: nothing changes under the drag.)
    private var expanded: Bool {
        if ui.overlayPulled { return true }
        if hovering || resizeStart != nil { return true }
        if case .failed = session.status { return true }
        if case .preparing = session.status { return true }
        return session.status == .running && !quiet
    }

    /// Changes with every word heard.
    private var heard: String { "\(session.captions.count) \(session.pendingText.count)" }

    /// Its size open: its own, or the one the user gave it.
    private var open: CGSize { metrics.expanded(ui.islandSize) }

    var body: some View {
        let size = expanded ? open : metrics.collapsed
        VStack(spacing: 0) {
            top
            if expanded {
                captions
                    .frame(height: open.height - metrics.barHeight)
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
            }
        }
        .padding(.horizontal, IslandMetrics.ear)
        .frame(width: size.width, height: size.height, alignment: .top)
        .overlay {
            if expanded { resizeHandles.padding(.horizontal, IslandMetrics.ear) }
        }
        .background(.black, in: shape)
        .clipShape(shape)
        // Unseen while its card is out, but still there for the drag that took it out.
        .opacity(ui.overlayPulled ? 0 : 1)
        .animation(.easeOut(duration: 0.12), value: ui.overlayPulled)
        .contentShape(shape)
        .gesture(pull)
        // From the top middle, where the notch is, whatever size the panel is just then.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: expanded)
        .onChange(of: expanded, initial: true) { _, expanded in panel.opened(expanded) }
        .onChange(of: ui.islandSize) { panel.sized() }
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
        IslandShape(ear: IslandMetrics.ear, corner: expanded ? Self.corner : min(11, metrics.barHeight / 2.4))
    }

    private static let corner: CGFloat = 24

    // MARK: Pulling it off

    /// Dragged down a little, it comes off the top as the card, which the same drag goes on
    /// moving; let go back at the top, the card docks again.
    private var pull: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in
                let mouse = NSEvent.mouseLocation
                if ui.overlayPulled {
                    ui.dragOverlay(ended: false)
                } else if let pullStart {
                    if pullStart.y - mouse.y > Self.pullDistance { ui.pullOverlay() }
                } else {
                    pullStart = mouse
                }
            }
            .onEnded { _ in
                pullStart = nil
                if ui.overlayPulled { ui.dragOverlay(ended: true) }
            }
    }

    private static let pullDistance: CGFloat = 18

    // MARK: Size

    /// Its bottom edge makes it higher, its sides wider (both at once, as it stays at the
    /// middle), its bottom corners both. They show while the pointer is over it: the corners'
    /// marks, and a bar at the bottom edge. Clicked twice, any of them gives it its own size back.
    private var resizeHandles: some View {
        let edge = IslandMetrics.resizeEdge, corner = IslandMetrics.resizeCorner
        return ZStack {
            ResizeMarks(radius: Self.corner, handles: IslandMetrics.handles, bars: [.bottom], over: pointer.handle)
                .opacity(hovering || resizeStart != nil ? 1 : 0)
            handle(.bottom, .bottom).frame(height: edge).frame(maxHeight: .infinity, alignment: .bottom).padding(.horizontal, corner)
            handle(.leading, .leading).frame(width: edge).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, metrics.barHeight).padding(.bottom, corner)
            handle(.trailing, .trailing).frame(width: edge).frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, metrics.barHeight).padding(.bottom, corner)
            handle([.bottom, .leading], .bottomLeading).frame(width: corner, height: corner)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            handle([.bottom, .trailing], .bottomTrailing).frame(width: corner, height: corner)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    private func handle(_ edges: Edge.Set, _ position: FrameResizePosition) -> some View {
        Color.clear
            .contentShape(.rect)
            .pointerStyle(.frameResize(position: position))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { _ in resize(edges, ended: false) }
                .onEnded { _ in resize(edges, ended: true) })
            .onTapGesture(count: 2) {
                ui.islandSize = .zero
                panel.sized()
            }
            .help("拖曳調整大小，按兩下回到原本的大小")
    }

    private func resize(_ edges: Edge.Set, ended: Bool) {
        if ended {
            resizeStart = nil
            return
        }
        let mouse = NSEvent.mouseLocation
        if resizeStart == nil {
            resizeStart = (mouse, CGSize(width: open.width - 2 * IslandMetrics.ear, height: open.height - metrics.barHeight))
        }
        guard let start = resizeStart else { return }
        var size = start.size
        // Both sides move: it stays at the middle of the screen.
        if edges.contains(.trailing) { size.width += 2 * (mouse.x - start.mouse.x) }
        if edges.contains(.leading) { size.width -= 2 * (mouse.x - start.mouse.x) }
        if edges.contains(.bottom) { size.height += start.mouse.y - mouse.y }
        ui.islandSize = metrics.clamped(size)
        panel.sized()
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
            Image(systemName: "waveform", variableValue: SoundLevel.meterValue(session.audioLevel))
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
                Label("從頂端取下", systemImage: "rectangle.bottomthird.inset.filled")
            }
            .help("取下來，變成可以隨處放的卡片。也可以直接往下拖。")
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
        CaptionsView(captions: session.captions.map(CaptionsView.Item.init), live: true, player: nil,
                     languageCode: session.sourceLanguageCode, style: .compact,
                     hidesOriginal: translationOnly, showsPending: true)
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
