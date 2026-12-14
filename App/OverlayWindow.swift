#if os(macOS)
import AppKit
import InstantCore
import SwiftUI

/// Floating captions over every app, the main window's other way of showing the session (only
/// one of them is on screen). A non-activating panel (SwiftUI's Window scene can't be one), so
/// clicking it never takes focus from the app you're watching; it floats on every Space and over
/// full-screen apps.
@MainActor
final class OverlayPanel {
    private var panel: NSPanel?
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?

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
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// Moves the panel with the mouse. The SwiftUI content covers the whole panel, so AppKit's
    /// move-by-background never sees the drag.
    func drag(ended: Bool) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if ended {
            dragStart = nil
            return
        }
        if dragStart == nil { dragStart = (mouse, panel.frame.origin) }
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
    /// The first size, before the user sets one: about 22 characters of Chinese a line at the
    /// standard caption size and two captions high.
    static let defaultSize = NSSize(width: 500, height: 250)

    private func makePanel(session: LiveSession, ui: AppUI) -> NSPanel {
        let hosting = NSHostingView(rootView: OverlayView(panel: self).environment(session).environment(ui))
        hosting.sizingOptions = []
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier(WindowID.overlay)
        panel.title = "浮動字幕"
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
        panel.setFrameAutosaveName("overlay")
        return panel
    }
}

private struct OverlayView: View {
    let panel: OverlayPanel
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.showOriginal) private var showOriginal = true
    @AppStorage(Pref.overlayTranslationOnly) private var translationOnly = false
    @State private var hovering = false
    @State private var position = ScrollPosition(idType: String.self)
    @State private var following = true
    @State private var readerScrolling = false

    private var original: Bool { showOriginal && !translationOnly }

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
        .onHover { hovering = $0 }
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
    }

    /// Strips along the card's edges and squares at its corners that resize the panel, with the
    /// system's resize pointers.
    private var resizeHandles: some View {
        let edge: CGFloat = 6, corner: CGFloat = 14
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
            .onChanged { _ in panel.drag(ended: false) }
            .onEnded { _ in panel.drag(ended: true) }
    }

    // MARK: Size

    private static let inset: CGFloat = 18
    private static let gap: CGFloat = 6
    private static let controlsHeight: CGFloat = 30

    // MARK: Controls

    /// Over the card's top right, on its own pill, as a video's picture-in-picture controls are.
    private var controls: some View {
        HStack(spacing: 10) {
            Text(session.languageTitle)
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

    /// The captions so far, newest at the bottom, scrolling up as they come like a roll-up
    /// subtitle; scroll back to read earlier ones, and it follows again once back at the bottom.
    private var captions: some View {
        let lines = Array(session.captions.suffix(Self.history))
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 8) {
                if lines.isEmpty && session.pendingText.isEmpty {
                    Text(placeholder)
                        .font(CaptionMetrics.originalFont(captionPoints))
                        .foregroundStyle(.secondary)
                }
                // Each caption is its translation with its original right under it; older ones dimmed.
                ForEach(lines) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.translation ?? "")
                            .font(CaptionMetrics.translationFont(captionPoints))
                        if original {
                            Text(line.source)
                                .font(CaptionMetrics.originalFont(captionPoints))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .opacity(line.id == lines.last?.id ? 1 : 0.55)
                    .transition(.opacity)
                }
                // Speech not translated yet, fainter than what's settled: it may still change.
                if original, !session.pendingText.isEmpty {
                    // Marked as still being heard, apart from the originals above: a moving
                    // waveform before it, and a green tint.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "waveform")
                            .symbolEffect(.variableColor.iterative)
                        TickerLine(text: session.pendingText, font: CaptionMetrics.originalFont(captionPoints))
                    }
                    .font(CaptionMetrics.originalFont(captionPoints))
                    .foregroundStyle(Color.green.mix(with: .white, by: 0.45).opacity(0.85))
                    .transition(.opacity)
                }
                Color.clear.frame(height: 0).id(Self.bottom)
            }
            .padding(.horizontal, Self.inset)
            .padding(.top, 22)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // While there are few, they sit at the bottom, where the next one comes in.
        .defaultScrollAnchor(.bottom, for: .alignment)
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(.bottom)
        .scrollPosition($position)
        .onScrollPhaseChange { _, phase in
            readerScrolling = phase == .interacting || phase == .decelerating
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - 24
        } action: { _, atBottom in
            // Content growing also moves the bottom away; only the reader's own scrolling unfollows.
            guard readerScrolling || atBottom, following != atBottom else { return }
            following = atBottom
        }
        // Glide up to each new caption, and as the speech in progress grows.
        .onChange(of: lines.last?.id) { followNewest() }
        .onChange(of: session.pendingText) { followNewest() }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in followNewest(animated: false) }
    }

    private static let history = 50
    private static let bottom = "bottom"

    private func followNewest(animated: Bool = true) {
        guard following else { return }
        if animated {
            withAnimation(.smooth(duration: 0.35)) { position.scrollTo(id: Self.bottom, anchor: .bottom) }
        } else {
            position.scrollTo(id: Self.bottom, anchor: .bottom)
        }
    }

    private var placeholder: String {
        switch session.status {
        case .preparing(let message): message
        case .running: "聆聽中…"
        case .failed(let message): message
        case .idle: "按 ▶︎ 開始即時翻譯"
        }
    }
}

#endif
