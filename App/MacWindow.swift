#if os(macOS)
import InstantCore
import SwiftUI

/// The Mac window: listenings on the left, the one on screen in a card, on one color, as in Rex.
///
/// The cards reach up into the title bar, their headers level with the window controls. The title
/// bar itself holds only the sidebar and new-listening buttons beside those; everything else is
/// in a card's header.
struct MacWindow: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @Environment(Library.self) private var library
    @State private var sidebarShown: Bool = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["INSTANT_SIDEBAR"] == "0" { return false }
        #endif
        return true
    }()
    /// The title bar's height: the sidebar starts below it, the cards go up into it.
    @State private var titleBarHeight: CGFloat = 52

    static let sidebarWidth: CGFloat = 240
    static let screenMinWidth: CGFloat = 400
    static let gap: CGFloat = 8

    var body: some View {
        HStack(spacing: Self.gap) {
            if sidebarShown {
                Sidebar()
                    .frame(width: Self.sidebarWidth)
                    .padding(.top, titleBarHeight - Self.gap)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            Card {
                screen
            }
            .frame(minWidth: Self.screenMinWidth)
            // Clear of the window controls and the buttons beside them.
            .environment(\.cardHeaderInset, sidebarShown ? 0 : 156)
        }
        .padding(.leading, sidebarShown ? 0 : Self.gap)
        .padding([.top, .trailing, .bottom], Self.gap)
        // Up into the title bar, so nothing inside sees it as a margin to keep clear of (a
        // scroll view would reach up over a card's header).
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { if $0 > 0 { titleBarHeight = $0 } }
        .ignoresSafeArea(.container, edges: .top)
        .animation(.smooth(duration: 0.3), value: sidebarShown)
        .containerBackground(Color.windowBase, for: .window)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar(removing: .title)
        .toolbar { titleBar }
    }

    @ViewBuilder private var screen: some View {
        switch ui.selection {
        case .listening(let id):
            if let listening = library.listening(id) {
                // The one just heard opens as it was while listening, so stopping changes only
                // the controls.
                // One screen for every listening, not one each: choosing another redraws only
                // what differs, which keeps the sidebar quick.
                SavedScreen(listening: listening, justHeard: id == library.currentID && !session.captions.isEmpty)
                    .transition(.opacity)
            } else {
                ContentUnavailableView("找不到這則紀錄", systemImage: "questionmark.text.page")
            }
        case .now, nil:
            SessionScreen()
                .transition(.opacity)
        }
    }

    @ToolbarContentBuilder private var titleBar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 2) {
                Button(sidebarShown ? "隱藏側欄" : "顯示側欄", systemImage: "sidebar.left") {
                    withAnimation(.smooth(duration: 0.3)) { sidebarShown.toggle() }
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .help(sidebarShown ? "隱藏側欄" : "顯示側欄")
                Button("新的聆聽", systemImage: "plus") { ui.selection = .now }
                    .keyboardShortcut("n", modifiers: .command)
                    .help("新的聆聽")
            }
            .buttonStyle(.titleBar)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

extension Color {
    /// The window around the cards: sidebar, title bar, margins.
    static let windowBase = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.105, alpha: 1) : NSColor(white: 0.925, alpha: 1)
    })
    /// A card, a step lighter than the window around it.
    static let card = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.145, alpha: 1) : .white
    })
}

/// A rounded panel on the window, with a hairline edge.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.card)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.09), lineWidth: 1))
    }
}

/// The top of a card, level with the window controls: what's in it, and its actions. Dragging it
/// moves the window, as the title bar would.
struct CardHeader<Actions: View>: View {
    let title: String
    let subtitle: Text
    @ViewBuilder var actions: Actions
    @Environment(\.cardHeaderInset) private var inset

    /// With the card 8pt below the window's top, centers the header on the window controls.
    static var height: CGFloat { 38 }
    /// How far the title bar reaches below the header (52pt from the window's top).
    static var titleBarOverhang: CGFloat { 6 }

    var body: some View {
        HStack(spacing: 8) {
            // The title over what it is (when, from where, how long), so a long title doesn't
            // push those out.
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.headline)
                Text("\(subtitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) { actions }
                .buttonStyle(.titleBar)
        }
        .lineLimit(1)
        .padding(.leading, 16 + inset)
        .padding(.trailing, 6)
        .frame(height: Self.height)
        .background { Color.card.gesture(WindowDragGesture()) }
    }
}

extension View {
    /// A card's header, above its content: down to the title bar's bottom, so nothing scrolls
    /// under the title bar (where the Mac would set a lighter band with a rule).
    func cardHeader<Actions: View>(_ title: String, subtitle: Text, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 0) {
            CardHeader(title: title, subtitle: subtitle, actions: actions)
                .padding(.bottom, CardHeader<Actions>.titleBarOverhang)
                .background { Color.card.gesture(WindowDragGesture()) }
            self
        }
    }

    /// A card's bar at the bottom, under its content rather than over it: a scroll view running
    /// under a bar gets a lighter band there.
    func cardFooter<Footer: View>(@ViewBuilder _ footer: () -> Footer) -> some View {
        VStack(spacing: 0) {
            self
            footer()
        }
    }
}

extension EnvironmentValues {
    /// Room at the start of a card's header, for the window controls when it's under them.
    @Entry var cardHeaderInset: CGFloat = 0
}

/// The window's own button, in the main card's header: floating captions.
struct WindowButtons: View {
    @Environment(AppUI.self) private var ui

    var body: some View {
        Button("浮動字幕", systemImage: "pip.enter") { ui.overlayShown = true }
            .help("收起視窗，改成浮在所有視窗上方的字幕")
    }
}

/// An icon button in the title bar or a card's header: small, on a circle that shows on hover,
/// and stays while it's on.
///
/// Keep a button with this style the same view while it's on screen (change its label and action
/// rather than swapping it for another): its hover tracking outlives a view replaced under the
/// pointer, and crashes.
struct TitleBarButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        TitleBarButton(configuration: configuration, isOn: isOn)
    }

    private struct TitleBarButton: View {
        let configuration: Configuration
        let isOn: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 14))
                .imageScale(.medium)
                .frame(width: 28, height: 28)
                .background(Circle().fill(.primary.opacity(fill)))
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }

        private var fill: Double {
            guard isEnabled else { return 0 }
            if configuration.isPressed { return 0.16 }
            if isOn { return 0.1 }
            return hovering ? 0.07 : 0
        }
    }
}

extension ButtonStyle where Self == TitleBarButtonStyle {
    static var titleBar: TitleBarButtonStyle { TitleBarButtonStyle() }
    static func titleBar(isOn: Bool) -> TitleBarButtonStyle { TitleBarButtonStyle(isOn: isOn) }
}
#endif
