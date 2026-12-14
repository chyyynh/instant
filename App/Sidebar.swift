import InstantCore
import SwiftUI

/// What the main window shows.
enum SidebarItem: Hashable {
    /// The session: listening, or ready to.
    case now
    case listening(SavedListening.ID)
}

/// The listenings, by the language being learned: its name at the top switches language, below
/// are that language's listenings by day, the one being heard first. It only navigates; what's
/// done with a listening is in its own screen (and its context menu here).
struct Sidebar: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @Environment(Library.self) private var library
    @State private var search = ""

    var body: some View {
        list
        #if os(macOS)
        .scrollEdgeEffectHidden(true, for: .all)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                LanguageMenu()
                SearchField(text: $search)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 4)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar() }
        #else
        .safeAreaInset(edge: .top, spacing: 0) {
            LanguageMenu()
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { DrawerBar(search: $search) }
        #endif
        .overlay {
            if !search.isEmpty && days.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if search.isEmpty && days.isEmpty && library.liveID == nil {
                ContentUnavailableView("還沒有聆聽", systemImage: "waveform",
                                       description: Text("開始聆聽，就會一筆一筆留在這裡。"))
            }
        }
    }

    /// Rows drawn here rather than in a List: an AppKit-backed sidebar list outside a split view
    /// crashed in SwiftUI's pointer tracking when rows changed under the pointer (a listening
    /// starting, the library loading), reading torn-down state as the main actor's executor.
    /// iPhone draws the drawer's the same way.
    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if let live = library.listening(library.liveID) {
                    SelectableRow(item: .now) { SidebarRow(listening: live, live: true) }
                }
                ForEach(days, id: \.day) { group in
                    Text(group.title)
                        #if os(macOS)
                        .font(.caption.weight(.semibold))
                        #else
                        .font(.subheadline)
                        #endif
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    ForEach(group.listenings) { listening in
                        SelectableRow(item: .listening(listening.id)) { SidebarRow(listening: listening, live: false) }
                            .contextMenu {
                                Button("重新命名…", systemImage: "pencil") { ui.renaming = listening }
                                Button("刪除…", systemImage: "trash", role: .destructive) { ui.deleting = listening }
                            }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    /// This language's listenings matching the search, by day, newest first. The one being
    /// listened to is above them.
    private var days: [(day: Date, title: String, listenings: [SavedListening])] {
        let language = session.sourceLanguageCode
        let query = search.trimmingCharacters(in: .whitespaces)
        let matching = library.listenings.filter { listening in
            listening.id != library.liveID && listening.languageCode == language
                && (query.isEmpty || listening.title.localizedCaseInsensitiveContains(query)
                    || listening.captions.contains { $0.source.localizedCaseInsensitiveContains(query) || $0.translation.localizedCaseInsensitiveContains(query) })
        }
        let calendar = Calendar.current
        return Dictionary(grouping: matching) { calendar.startOfDay(for: $0.date) }
            .sorted { $0.key > $1.key }
            .map { day, listenings in
                let title = calendar.isDateInToday(day) ? String(localized: "今天")
                    : calendar.isDateInYesterday(day) ? String(localized: "昨天")
                    : day.formatted(.dateTime.month().day().weekday())
                return (day, title, listenings)
            }
    }
}

/// A sidebar line that shows its item when clicked, highlighted while it's shown. iPhone: and
/// slides the drawer home.
private struct SelectableRow<Label: View>: View {
    let item: SidebarItem
    @ViewBuilder let label: Label
    @Environment(AppUI.self) private var ui

    var body: some View {
        let selected = ui.selection == item
        #if os(macOS)
        Button { ui.selection = item } label: {
            label
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
                .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        #else
        // A tap rather than a Button: a Button also fires when a swipe that closes the drawer
        // starts and ends on the same row.
        label
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? AnyShapeStyle(.primary.opacity(0.1)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
            .onTapGesture(perform: show)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { show() }
        #endif
    }

    #if os(iOS)
    private func show() {
        ui.selection = item
        withAnimation(.drawer) { ui.drawerOpen = false }
    }
    #endif
}

/// One line per listening: where it was heard, its title, how long (or, live, for how long so far).
private struct SidebarRow: View {
    let listening: SavedListening
    let live: Bool
    @Environment(LiveSession.self) private var session

    var body: some View {
        HStack(spacing: 10) {
            SourceIcon(input: listening.input, recording: live)
            Text(live ? String(localized: "聆聽中") : listening.title)
                .lineLimit(1)
            Spacer(minLength: 4)
            Group {
                if live, let started = session.startedAt {
                    Text(started, style: .timer)
                } else if !live {
                    Text(PlaybackBar.format(listening.duration))
                }
            }
            .monospacedDigit()
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .help(listening.hasAudio || live
              ? String(localized: "\(listening.date.formatted(date: .abbreviated, time: .shortened)) · \(listening.displayInput)")
              : String(localized: "\(listening.date.formatted(date: .abbreviated, time: .shortened)) · \(listening.displayInput) · 只有字幕"))
    }
}

/// Where a listening was heard, as a small tinted tile: Mac audio, the microphone, a file. A red
/// dot while it's being heard.
private struct SourceIcon: View {
    let input: String
    let recording: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(tint.gradient, in: .rect(cornerRadius: 6))
            .overlay(alignment: .topTrailing) {
                if recording {
                    Circle()
                        .fill(.red)
                        .stroke(.background, lineWidth: 2)
                        .frame(width: 10, height: 10)
                        .offset(x: 3, y: -3)
                }
            }
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch input {
        case "Mac 聲音": "speaker.wave.2.fill"
        case "麥克風": "mic.fill"
        default: "doc.fill"
        }
    }

    private var tint: Color {
        switch input {
        case "Mac 聲音": .blue
        case "麥克風": .orange
        default: .gray
        }
    }
}

/// The language being learned, as the sidebar's heading: a menu of the languages heard so far,
/// how much of each, and any other.
private struct LanguageMenu: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @Environment(Library.self) private var library
    @State private var choosing = false

    var body: some View {
        Menu {
            Picker("語言", selection: language) {
                ForEach(languages, id: \.self) { code in
                    Text(verbatim: "\(Locale.ownName(code))\(heard(code).map { "　\($0)" } ?? "")").tag(code)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("其他語言…") { choosing = true }
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Locale.ownName(session.sourceLanguageCode))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("翻成\(target)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(session.status.isActive)
        .help(session.status.isActive ? "停止後才能換語言" : "換語言")
        .popover(isPresented: $choosing) {
            Form { LanguagePickers(session: session) }
                .formStyle(.grouped)
                .frame(minWidth: 280)
                .presentationCompactAdaptation(.popover)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Languages with listenings, in the order they were first heard, and the one chosen now.
    private var languages: [String] {
        var codes: [String] = []
        for listening in library.listenings.reversed() {
            if let code = listening.languageCode, !codes.contains(code) { codes.append(code) }
        }
        if !codes.contains(session.sourceLanguageCode) { codes.append(session.sourceLanguageCode) }
        return codes
    }

    private var language: Binding<String> {
        Binding(get: { session.sourceLanguageCode }, set: { code in
            guard !session.status.isActive, code != session.sourceLanguageCode else { return }
            // The variety last heard in that language ("en-GB"), or the language itself.
            let source = library.listenings.first { $0.languageCode == code }?.source
            session.setSourceLocale(Locale(identifier: source ?? code))
            // Off a listening of the other language; on iPhone, stays on the list.
            if ui.selection != nil { ui.selection = .now }
        })
    }

    private var target: String {
        Locale.current.localizedString(forLanguageCode: session.targetLanguage.languageCode?.identifier ?? "") ?? ""
    }

    /// "3 小時 20 分鐘" heard in a language, or nil under a minute.
    private func heard(_ code: String) -> String? {
        let seconds = library.listenings.filter { $0.languageCode == code }.reduce(0) { $0 + $1.duration }
        guard seconds >= 60 else { return nil }
        return Duration.seconds((seconds / 60).rounded(.down) * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

extension Locale {
    /// A language's name in itself: 日本語, English, 한국어.
    static func ownName(_ code: String) -> String {
        Locale(identifier: code).localizedString(forLanguageCode: code)?.capitalized(with: Locale(identifier: code)) ?? code
    }
}

/// Searching the listenings: at the top of the sidebar, at the foot of the drawer.
private struct SearchField: View {
    @Binding var text: String
    @Environment(AppUI.self) private var ui
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜尋字幕或翻譯", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                // Space is typed here, rather than starting or stopping.
                .onChange(of: focused) { ui.textEditing = focused }
                #if os(iOS)
                .submitLabel(.search)
                .onChange(of: ui.drawerOpen) { if !ui.drawerOpen { focused = false } }
                #endif
            if !text.isEmpty {
                Button("清除", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        #if os(macOS)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.primary.opacity(0.07), in: .capsule)
        #else
        .padding(.horizontal, 16)
        .frame(height: 48)
        .glassEffect(.regular.interactive(), in: .capsule)
        #endif
    }
}

#if os(macOS)

/// Under the list: settings, and a new version when there is one.
private struct BottomBar: View {
    @Environment(LiveSession.self) private var session

    var body: some View {
        HStack {
            SettingsLink {
                Label("設定", systemImage: "gearshape")
            }
            .buttonStyle(.titleBar)
            .help("設定")
            Spacer()
            if let offer = Updater.shared.offer {
                UpdatePill(offer: offer, listening: session.status.isActive) { Updater.shared.install() }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.snappy, value: Updater.shared.offer)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}
#else
/// The drawer's foot, as in Claude: settings, search, and a new listening.
private struct DrawerBar: View {
    @Binding var search: String
    @Environment(AppUI.self) private var ui

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 10) {
                Button("設定", systemImage: "gearshape") { ui.settingsShown = true }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .buttonStyle(.plain)
                SearchField(text: $search)
                ListenButton()
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
}

/// iPhone: a new listening from the drawer (back on the session's screen), or stop the one going.
struct ListenButton: View {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui

    var body: some View {
        Group {
            if session.status.isActive {
                Button(session.status == .running ? "停止" : "取消", systemImage: "stop.fill") {
                    if session.status == .running { Task { await session.stop() } } else { session.cancelStart() }
                }
            } else {
                Button("新的聆聽", systemImage: "mic.fill") {
                    ui.selection = .now
                    withAnimation(.drawer) { ui.drawerOpen = false }
                    ui.start(session)
                }
            }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .foregroundStyle(.white)
        .frame(width: 48, height: 48)
        .glassEffect(.regular.tint(.red).interactive(), in: .circle)
        .buttonStyle(.plain)
    }
}
#endif
