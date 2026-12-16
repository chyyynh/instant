#if os(macOS)
import AppKit
import InstantCore
import SwiftUI

/// Floating captions over every app, the main window's other way of showing the session (only
/// one of them is on screen). A non-activating panel (SwiftUI's Window scene can't be one), so
/// clicking it never takes focus from the app you're watching; it floats on every Space and over
/// full-screen apps.
///
/// A card to put anywhere and make any size. Dragged to the top middle of a screen it docks
/// there as the island (`IslandPanel`), which is the same captions; pulled down, the island
/// comes off as this card again (`AppUI.dragOverlay`).
@MainActor
final class OverlayPanel {
    private var panel: NSPanel?
    private let pointer = PanelPointer()
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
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
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    /// `restoring`: back where it was before the drag that ends by docking it.
    func hide(restoring: Bool = false) {
        panel?.orderOut(nil)
        pointer.stop()
        if restoring, let restFrame { panel?.setFrame(restFrame, display: false) }
        restFrame = nil
        dragStart = nil
    }

    /// Where the captions are, while they show.
    var frame: NSRect? { panel.flatMap { $0.isVisible ? $0.frame : nil } }
    #if DEBUG
    /// The resize handle the pointer is over; and as with the pointer at a point of the card,
    /// from its bottom left corner (DevAutomation).
    var handle: ResizeHandle? { pointer.handle }
    func hover(at offset: CGPoint) {
        guard let frame else { return }
        pointer.force(at: NSPoint(x: frame.minX + offset.x, y: frame.minY + offset.y))
    }
    #endif

    /// Moves the panel with the mouse. The SwiftUI content covers the whole panel, so AppKit's
    /// move-by-background never sees the drag.
    func drag(ended: Bool, mouse: NSPoint) {
        guard let panel else { return }
        if ended {
            dragStart = nil
            return
        }
        if dragStart == nil {
            dragStart = (mouse, panel.frame.origin)
            restFrame = panel.frame
        }
        guard let start = dragStart else { return }
        panel.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                     y: start.origin.y + mouse.y - start.mouse.y))
    }

    /// Resizes the panel by its card's `edge` (or corner) with the mouse, the opposite edges
    /// staying put, as a window's frame does. The panel has no frame of its own to resize by.
    func resize(_ edge: Edge.Set, ended: Bool) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if ended {
            resizeStart = nil
            return
        }
        if resizeStart == nil { resizeStart = (mouse, panel.frame) }
        guard let (start, frame) = resizeStart else { return }
        let dx = mouse.x - start.x, dy = mouse.y - start.y
        var new = frame
        if edge.contains(.trailing) { new.size.width = frame.width + dx }
        if edge.contains(.leading) { new.size.width = frame.width - dx }
        if edge.contains(.top) { new.size.height = frame.height + dy }
        if edge.contains(.bottom) { new.size.height = frame.height - dy }
        new.size.width = max(new.width, Self.minSize.width)
        new.size.height = max(new.height, Self.minSize.height)
        // The edges not dragged stay where they were.
        if edge.contains(.leading) { new.origin.x = frame.maxX - new.width }
        if edge.contains(.bottom) { new.origin.y = frame.maxY - new.height }
        panel.setFrame(new, display: true, animate: false)
    }

    private var resizeStart: (mouse: NSPoint, frame: NSRect)?

    static let minSize = NSSize(width: 320, height: 130)
    /// How far in from its edges the card resizes, and how large its corners' squares are.
    static let resizeEdge: CGFloat = 8, resizeCorner: CGFloat = 22
    /// The first size, before the user sets one: about 22 characters of Chinese a line at the
    /// standard caption size and two captions high.
    static let defaultSize = NSSize(width: 500, height: 250)

    private func makePanel(session: LiveSession, ui: AppUI) -> NSPanel {
        let hosting = PointerHostingView(rootView: OverlayView(panel: self, pointer: pointer).environment(session).environment(ui))
        hosting.pointer = pointer
        pointer.region = { [weak self] in self?.frame ?? .zero }
        // Its handles are the card's, under the row of controls at the panel's top.
        pointer.handleAt = { [weak self] point in
            (self?.frame).flatMap { frame in
                let card = NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - OverlayView.cardTop)
                return ResizeHandle.at(point, in: card, edge: Self.resizeEdge, corner: Self.resizeCorner)
            }
        }
        hosting.sizingOptions = []
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier(WindowID.overlay)
        panel.title = String(localized: "浮動字幕")
        panel.contentView = hosting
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
        VStack(alignment: .trailing, spacing: Self.gap) {
            controls
                .opacity(controlsShown ? 1 : 0)
                .allowsHitTesting(controlsShown)
            card
        }
        // Only the card and the controls over it: the rest of the panel is clear.
        .contentShape(.rect)
        .animation(.easeOut(duration: 0.2), value: controlsShown)
        // Light text on the dark backing whatever the system's appearance.
        .environment(\.colorScheme, .dark)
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
            .gesture(drag)
            .overlay { resizeHandles }
            // The corners that resize it show while the pointer is over it.
            .overlay {
                ResizeMarks(radius: 18, over: pointer.handle)
                    .opacity(hovering && !ui.overlayDocking ? 1 : 0)
                    .allowsHitTesting(false)
            }
            // About to dock: it draws up toward the top of the screen.
            .scaleEffect(ui.overlayDocking ? 0.86 : 1, anchor: .top)
            .opacity(ui.overlayDocking ? 0.5 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: ui.overlayDocking)
    }

    /// Strips along the card's edges and squares at its corners that resize the panel, with the
    /// system's resize pointers.
    private var resizeHandles: some View {
        let edge = OverlayPanel.resizeEdge, corner = OverlayPanel.resizeCorner
        return ZStack {
            handle(.top, .top).frame(height: edge).frame(maxHeight: .infinity, alignment: .top).padding(.horizontal, corner)
            handle(.bottom, .bottom).frame(height: edge).frame(maxHeight: .infinity, alignment: .bottom).padding(.horizontal, corner)
            handle(.leading, .leading).frame(width: edge).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, corner)
            handle(.trailing, .trailing).frame(width: edge).frame(maxWidth: .infinity, alignment: .trailing).padding(.vertical, corner)
            handle([.top, .leading], .topLeading).frame(width: corner, height: corner).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            handle([.top, .trailing], .topTrailing).frame(width: corner, height: corner).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            handle([.bottom, .leading], .bottomLeading).frame(width: corner, height: corner).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            handle([.bottom, .trailing], .bottomTrailing).frame(width: corner, height: corner).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    private func handle(_ edges: Edge.Set, _ position: FrameResizePosition) -> some View {
        Color.clear
            .contentShape(.rect)
            .pointerStyle(.frameResize(position: position))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { _ in panel.resize(edges, ended: false) }
                .onEnded { _ in panel.resize(edges, ended: true) })
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { _ in ui.dragOverlay(ended: false) }
            .onEnded { _ in ui.dragOverlay(ended: true) }
    }

    // MARK: Size

    private static let inset: CGFloat = 18
    private static let gap: CGFloat = 6
    private static let controlsHeight: CGFloat = 30
    /// How far under the panel's top the card begins: under the controls.
    static let cardTop = controlsHeight + gap

    // MARK: Controls

    /// Over the card's top right, on its own pill, as a video's picture-in-picture controls are.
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
        .gesture(drag)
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
/// A place that resizes a floating panel: an edge, or a corner.
enum ResizeHandle: Hashable, CaseIterable {
    case top, bottom, leading, trailing, topLeading, topTrailing, bottomLeading, bottomTrailing

    var edges: Edge.Set {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        case .topLeading: [.top, .leading]
        case .topTrailing: [.top, .trailing]
        case .bottomLeading: [.bottom, .leading]
        case .bottomTrailing: [.bottom, .trailing]
        }
    }

    var alignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }

    var position: FrameResizePosition {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }

    /// The pointer over it.
    var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition = switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .left
        case .trailing: .right
        case .topLeading: .topLeft
        case .topTrailing: .topRight
        case .bottomLeading: .bottomLeft
        case .bottomTrailing: .bottomRight
        }
        return .frameResize(position: position, directions: .all)
    }

    var isCorner: Bool { edges != .top && edges != .bottom && edges != .leading && edges != .trailing }
    /// Its place in `ResizeCorners`.
    var corner: Int {
        switch self {
        case .bottomTrailing: 0
        case .bottomLeading: 1
        case .topLeading: 2
        default: 3
        }
    }

    /// The one of `handles` at a point of the screen, for a panel whose outline there is `rect`:
    /// squares `corner` wide at its corners, and strips `edge` wide along its edges between
    /// them (the sides' only lower than `top` under the outline's top).
    static func at(_ point: NSPoint, in rect: NSRect, edge: CGFloat, corner: CGFloat,
                   among handles: [ResizeHandle] = allCases, sidesBelow top: CGFloat = 0) -> ResizeHandle? {
        guard rect.contains(point) else { return nil }
        let left = point.x - rect.minX, right = rect.maxX - point.x
        let down = point.y - rect.minY, up = rect.maxY - point.y
        let found: ResizeHandle? = if down < corner, left < corner { .bottomLeading }
            else if down < corner, right < corner { .bottomTrailing }
            else if up < corner, left < corner { .topLeading }
            else if up < corner, right < corner { .topTrailing }
            else if down < edge { .bottom }
            else if up < edge { .top }
            else if left < edge, up >= top { .leading }
            else if right < edge, up >= top { .trailing }
            else { nil }
        return found.flatMap { handles.contains($0) ? $0 : nil }
    }
}

/// The marks of a panel's resize handles: an arc inside each corner, and a bar at the middle of
/// the edge the pointer is over (of `bars`, always). The one under the pointer is brighter.
struct ResizeMarks: View {
    var radius: CGFloat
    var handles: [ResizeHandle] = ResizeHandle.allCases
    var bars: [ResizeHandle] = []
    var over: ResizeHandle?

    var body: some View {
        ZStack {
            ForEach(handles.filter(\.isCorner), id: \.self) { handle in
                ResizeCorners(radius: radius, corners: [handle.corner])
                    .stroke(.white.opacity(handle == over ? 1 : 0.5),
                            style: StrokeStyle(lineWidth: handle == over ? 3.5 : 2.5, lineCap: .round))
            }
            ForEach(handles.filter { !$0.isCorner }, id: \.self) { handle in
                let flat = handle == .top || handle == .bottom
                Capsule()
                    .fill(.white.opacity(handle == over ? 1 : 0.4))
                    .frame(width: flat ? 36 : 4, height: flat ? 4 : 36)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: handle.alignment)
                    .padding(4)
                    .opacity(handle == over || bars.contains(handle) ? 1 : 0)
            }
        }
        .animation(.easeOut(duration: 0.12), value: over)
        .allowsHitTesting(false)
    }
}

struct ResizeCorners: Shape {
    var radius: CGFloat
    var inset: CGFloat = 5
    var corners: [Int]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = max(radius - inset, 4)
        for corner in corners {
            let center = CGPoint(x: corner == 0 || corner == 3 ? rect.maxX - inset - r : rect.minX + inset + r,
                                 y: corner < 2 ? rect.maxY - inset - r : rect.minY + inset + r)
            let start = Double(corner) * 90 + 12
            path.move(to: CGPoint(x: center.x + r * cos(start * .pi / 180), y: center.y + r * sin(start * .pi / 180)))
            path.addArc(center: center, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + 66), clockwise: false)
        }
        return path
    }
}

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
    /// The place that resizes the panel which the pointer is over: its mark shows brighter, and
    /// the pointer takes the look of resizing that way.
    private(set) var handle: ResizeHandle?
    /// Which one is at a point of the screen.
    @ObservationIgnored var handleAt: (NSPoint) -> ResizeHandle? = { _ in nil }
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// The pointer has the look this gave it.
    @ObservationIgnored private var styled = false

    private func set(_ now: Bool) {
        guard now != inside else { return }
        inside = now
        changed(now)
    }

    /// SwiftUI's pointerStyle goes by the key window, as its hover does, so it never shows over
    /// a panel that doesn't take the keyboard: the pointer's look is set here.
    private func over(_ now: ResizeHandle?) {
        if now != handle { handle = now }
        #if DEBUG
        if forced { return }
        #endif
        if let now {
            now.cursor.set()
            styled = true
        } else if styled {
            NSCursor.arrow.set()
            styled = false
        }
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
        over(now ? handleAt(NSEvent.mouseLocation) : nil)
        guard now, watch == nil else { return }
        // Leaving can go unreported (the panel changes size under the pointer): look again while
        // it's taken to be inside.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled else { return }
                if NSEvent.pressedMouseButtons == 0, !self.region().contains(NSEvent.mouseLocation) {
                    self.set(false)
                    self.over(nil)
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
        over(nil)
    }

    #if DEBUG
    /// As with the pointer over it, or away (DevAutomation).
    func force(_ inside: Bool) {
        watch?.cancel()
        watch = nil
        forced = true
        set(inside)
        if !inside { over(nil) }
    }
    /// As with the pointer at a point of the screen (DevAutomation).
    func force(at point: NSPoint) {
        force(region().contains(point))
        over(inside ? handleAt(point) : nil)
    }
    /// Said by DevAutomation, whatever the real pointer does.
    @ObservationIgnored private var forced = false
    #endif
}

/// A hosting view that reports the pointer over it to a `PanelPointer`, through a tracking area
/// that's active whatever app is in front.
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
