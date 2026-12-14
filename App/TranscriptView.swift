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

    let captions: [Item]
    /// Being heard: follow the newest line, dim the older ones.
    let live: Bool
    let player: Player?
    /// The spoken language's code, for furigana.
    let languageCode: String?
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
    private static let recentCount = 3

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
            LazyVStack(alignment: .leading, spacing: 18) {
                // Captions never change once shown, so equal rows skip re-rendering. Their ids are
                // their indices (append-only).
                ForEach(captions.indices, id: \.self) { index in
                    let line = captions[index]
                    CaptionRow(translation: line.translation, original: showOriginal ? line.source : nil, points: points,
                               furigana: furigana, originalFirst: originalFirst,
                               dimmed: live && index < captions.count - Self.recentCount)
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .scrollTargetLayout()
        }
        // Margins rather than padding: scrolling to a caption (or to the first, as the position
        // settles) aligns it inside them instead of to the edge.
        .contentMargins(.horizontal, 28, for: .scrollContent)
        .contentMargins(.vertical, 20, for: .scrollContent)
        // Start at the top while there's room; once full, keep the newest line in view.
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollPosition($position)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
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
        .onChange(of: points) {
            if live, following { position.scrollTo(edge: .bottom) }
        }
        .overlay(alignment: .bottomTrailing) {
            if live, !following {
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

/// Speech not yet captioned, in a glass card pinned under the captions: a level-driven waveform,
/// and the recognized Japanese as it changes.
struct LiveCard: View {
    @Environment(LiveSession.self) private var session
    let points: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            TimelineView(.animation(minimumInterval: 0.1, paused: session.status != .running)) { _ in
                Image(systemName: "waveform", variableValue: Self.meterValue(session.audioLevel))
                    .symbolEffect(.variableColor.iterative, isActive: session.status == .running && session.pendingText.isEmpty)
                    .foregroundStyle(.green)
                    .accessibilityLabel("音量")
            }
            Group {
                if session.pendingText.isEmpty {
                    Text("聆聽中…")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TickerLine(text: session.pendingText, font: CaptionMetrics.originalFont(points))
                }
            }
            .font(CaptionMetrics.originalFont(points))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    /// Maps peak level (dBFS -60…0) to 0…1 so quiet speech still registers.
    static func meterValue(_ level: Float) -> Double {
        let dB = 20 * log10(max(Double(level), 1e-4))
        return min(max((dB + 60) / 60, 0), 1)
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
