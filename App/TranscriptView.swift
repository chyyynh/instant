import InstantCore
import SwiftUI

/// A listening's captions, live or saved: one view for both.
///
/// Live, they fill from the top like subtitles: new lines are added below and the view follows
/// them once it's full, unless the reader has scrolled back; older lines dim. Saved, with a
/// recording, tapping a line plays from there and the line being played is marked.
struct CaptionsView: View {
    struct Item: Equatable {
        let source: String
        let translation: String
        let start: TimeInterval
    }

    /// The window's captions, or floating captions' (`compact`): closer together, coming in at
    /// the bottom while there are few, without a scroll bar, selection or a "最新" button (the
    /// panel is small, and dragging it moves it).
    enum Style { case window, compact }

    let captions: [Item]
    /// Being heard: follow the newest line, dim the older ones.
    let live: Bool
    let player: Player?
    /// The spoken language's code, for furigana.
    let languageCode: String?
    var style: Style = .window
    /// The speech being heard, on a line after the captions (the window shows it in a card of its
    /// own instead).
    var speech: String? = nil
    /// Translations only, whatever the setting (floating captions' own choice).
    var hidesOriginal = false
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.showOriginal) private var showOriginal = true
    @AppStorage(Pref.furigana) private var furiganaEnabled = true
    @AppStorage(Pref.originalFirst) private var originalFirst = false
    #if os(iOS)
    @ScaledMetric(relativeTo: .title2) private var typeScale = 1.0
    #endif

    @State private var position = ScrollPosition(edge: .top)
    /// Whether to keep the newest line in view. Turned off only by the reader scrolling away from
    /// the bottom, back on when they return to it (or tap "最新").
    @State private var following = true
    @State private var readerScrolling = false

    /// Captions further back than this are dimmed, so the eye lands on the newest ones.
    private var recentCount: Int { compact ? 1 : 3 }
    private var compact: Bool { style == .compact }
    private var original: Bool { showOriginal && !hidesOriginal }

    /// Caption size on screen: the chosen size, scaled with Dynamic Type on iOS.
    private var points: Double {
        #if os(iOS)
        captionPoints * typeScale
        #else
        captionPoints
        #endif
    }

    var body: some View {
        let playing = playingIndex
        let furigana = furiganaEnabled && Furigana.isAvailable && Furigana.applies(toLanguageCode: languageCode)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: compact ? 10 : 18) {
                // Captions never change once shown, so equal rows skip re-rendering. Their ids are
                // their indices (append-only).
                ForEach(captions.indices, id: \.self) { index in
                    let line = captions[index]
                    CaptionRow(translation: line.translation, original: original ? line.source : nil, points: points,
                               furigana: furigana, originalFirst: originalFirst,
                               dimmed: live && index < captions.count - recentCount)
                        .equatable()
                        .background {
                            if playing == index {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(.tint.opacity(0.15))
                                    .padding(-8)
                            }
                        }
                        .contentShape(.rect)
                        .onTapGesture { player?.play(from: max(line.start - 0.3, 0)) }
                        .contextMenu {
                            if let player {
                                Button("從這裡播放", systemImage: "play") { player.play(from: max(line.start - 0.3, 0)) }
                            }
                            Button("拷貝", systemImage: "doc.on.doc") { copy("\(line.translation)\n\(line.source)") }
                        }
                }
                if original, let speech, !speech.isEmpty {
                    SpeechLine(text: speech, points: points)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .selectable(!compact)
            .scrollTargetLayout()
        }
        // Margins rather than padding: scrolling to a caption (or to the first, as the position
        // settles) aligns it inside them instead of to the edge.
        .contentMargins(.horizontal, compact ? 18 : 28, for: .scrollContent)
        .contentMargins(.top, compact ? 22 : 20, for: .scrollContent)
        .contentMargins(.bottom, compact ? 14 : 20, for: .scrollContent)
        // The window starts at the top while there's room, like a page; floating captions at the
        // bottom, like subtitles. Once full, both keep the newest line in view.
        .defaultScrollAnchor(compact ? .bottom : .top, for: .alignment)
        // Opened while listening, at the newest line, not the first.
        .defaultScrollAnchor(live ? .bottom : .top, for: .initialOffset)
        .scrollPosition($position)
        .onAppear {
            if live { position.scrollTo(edge: .bottom) }
        }
        .scrollIndicators(compact ? .hidden : .automatic)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .scrollEdgeEffectHidden(compact, for: .vertical)
        .onScrollPhaseChange { _, phase in
            readerScrolling = phase == .interacting || phase == .decelerating
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - 32
        } action: { _, atBottom in
            // Content growing also moves the bottom away; only the reader's own scrolling unfollows.
            guard live, readerScrolling || atBottom, following != atBottom else { return }
            following = atBottom
            Trace.shared.event("ui.follow", ["following": atBottom])
        }
        // Glide when a caption is added.
        .onChange(of: captions.count) {
            guard live, following else { return }
            withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        // Keep the caption being played in view.
        .onChange(of: playing) {
            guard let playing, player?.isPlaying == true else { return }
            withAnimation(.easeOut(duration: 0.3)) { position.scrollTo(id: playing, anchor: .center) }
        }
        // And as the speech being heard comes and grows, and when the view is resized.
        .onChange(of: speech) {
            guard live, following else { return }
            withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        .onChange(of: points) {
            if live, following { position.scrollTo(edge: .bottom) }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
            if live, following { position.scrollTo(edge: .bottom) }
        }
        .overlay(alignment: .bottomTrailing) {
            if live, !following, !compact {
                Button("最新", systemImage: "arrow.down") { scrollToNewest() }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.downArrow, modifiers: .command)
                    .padding(16)
                    .transition(.opacity)
            }
        }
    }

    /// The caption at the playback position, once playback has begun.
    private var playingIndex: Int? {
        guard let player, player.isPlaying || player.currentTime > 0 else { return nil }
        return captions.lastIndex { $0.start <= player.currentTime + 0.05 }
    }

    private func scrollToNewest() {
        following = true
        withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

extension CaptionsView.Item {
    init(_ line: Line) {
        self.init(source: line.source, translation: line.translation ?? "", start: line.start)
    }

    init(_ caption: SavedListening.Caption) {
        self.init(source: caption.source, translation: caption.translation, start: caption.start)
    }
}

/// A shown caption: translation and original, in the order the reader chose.
struct CaptionRow: View, Equatable {
    let translation: String
    let original: String?
    let points: Double
    /// Set the original in Furifont, with readings over its kanji.
    var furigana = false
    /// The original large on top and the translation small below, for studying the language:
    /// the top line is where the eye goes first.
    var originalFirst = false
    /// An older caption: its top line fades so the eye lands on the newest. The line below is
    /// already secondary and stays as it is, so readings over kanji remain legible.
    var dimmed = false

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.translation == b.translation && a.original == b.original && a.points == b.points
            && a.furigana == b.furigana && a.originalFirst == b.originalFirst && a.dimmed == b.dimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let original, originalFirst {
                originalLine(original, primary: true)
                translationLine(primary: false)
            } else {
                translationLine(primary: true)
                if let original { originalLine(original, primary: false) }
            }
        }
        // Long lines are hard to follow back to the next one; keep them to a readable measure.
        .frame(maxWidth: CaptionMetrics.measure(points), alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func translationLine(primary: Bool) -> some View {
        Text(translation)
            .font(primary ? CaptionMetrics.translationFont(points) : CaptionMetrics.originalFont(points))
            .foregroundStyle(primary ? HierarchicalShapeStyle.primary : .secondary)
            .opacity(primary && dimmed ? 0.55 : 1)
    }

    private func originalLine(_ original: String, primary: Bool) -> some View {
        let font = switch (furigana, primary) {
        case (true, true): CaptionMetrics.furiganaFont(points, weight: .medium)
        case (true, false): CaptionMetrics.furiganaFont((points * 0.75).rounded())
        case (false, true): CaptionMetrics.originalPrimaryFont(points)
        case (false, false): CaptionMetrics.originalFont(points)
        }
        return Text(original)
            .font(font)
            .foregroundStyle(primary ? HierarchicalShapeStyle.primary : .secondary)
            .opacity(primary && dimmed ? 0.55 : 1)
    }
}

/// Speech not yet captioned, in a glass card pinned under the window's captions.
struct LiveCard: View {
    @Environment(LiveSession.self) private var session
    let points: Double

    var body: some View {
        SpeechLine(text: session.pendingText, points: points, spacing: 12)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}

/// The speech being heard, as it's recognized: a waveform moving with the sound level, then the
/// text on one sliding line (or "聆聽中…" before there's any). The window's live card and floating
/// captions both show it this way; the text takes the color around it.
struct SpeechLine: View {
    @Environment(LiveSession.self) private var session
    let text: String
    let points: Double
    var spacing: CGFloat = 6

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing) {
            TimelineView(.animation(minimumInterval: 0.1, paused: session.status != .running)) { _ in
                Image(systemName: "waveform", variableValue: Self.meterValue(session.audioLevel))
                    .symbolEffect(.variableColor.iterative, isActive: session.status == .running && text.isEmpty)
                    .foregroundStyle(.green)
                    .accessibilityLabel("音量")
            }
            if text.isEmpty {
                Text("聆聽中…")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TickerLine(text: text, font: CaptionMetrics.originalFont(points))
            }
        }
        .font(CaptionMetrics.originalFont(points))
    }

    /// Maps peak level (dBFS -60…0) to 0…1 so quiet speech still registers.
    static func meterValue(_ level: Float) -> Double {
        let dB = 20 * log10(max(Double(level), 1e-4))
        return min(max((dB + 60) / 60, 0), 1)
    }
}

extension View {
    /// Text selection on or off: the modifier takes a type, not a flag.
    @ViewBuilder func selectable(_ on: Bool) -> some View {
        if on { textSelection(.enabled) } else { textSelection(.disabled) }
    }
}

/// The speech being heard, on one line: once it's longer than the line, it slides left so the
/// newest words stay in view at the end, the start fading out at the left edge. It never wraps
/// or widens what it's in, so nothing around it moves as it grows.
struct TickerLine: View {
    let text: String
    let font: Font
    @State private var textWidth: CGFloat = 0
    @State private var lineWidth: CGFloat = 0

    private var overflow: CGFloat { max(0, textWidth - lineWidth) }

    var body: some View {
        // The line's size comes from a placeholder as tall as one line and as wide as offered;
        // the text is laid over it, so however long it gets, the layout doesn't change.
        Text(verbatim: " ")
            .font(font)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lineWidth = $0 }
            .overlay(alignment: .leading) {
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
                    .offset(x: -overflow)
                    .animation(.linear(duration: 0.25), value: overflow)
            }
            .clipped()
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [overflow > 0 ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 28)
                    Color.black
                }
            }
            .accessibilityElement()
            .accessibilityLabel(text)
    }
}
