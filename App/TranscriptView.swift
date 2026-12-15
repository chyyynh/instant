import InstantCore
import SwiftUI

/// A listening's captions, live or saved: one view for both.
///
/// Live, they fill from the top like subtitles: new lines are added below and the view follows
/// them once it's full, unless the reader has scrolled back; older lines dim. Saved, with a
/// recording, tapping a line plays from there and the line being played is marked, its words
/// lighting up as they're said where their times are known.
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
    /// Translations only, whatever the setting (floating captions' own choice).
    var hidesOriginal = false
    /// A listening only just heard, shown on as it was while being heard: at its end, the older
    /// lines dimmed until something plays.
    var justHeard = false
    /// The speech still being heard, as the last row, while the session runs (the window's).
    var showsPending = false
    /// Room kept at the bottom for controls floating over the captions, which fade out under them.
    var floatingInset: CGFloat = 0
    /// Which listening these are. The view stays as another is shown (rebuilding it each time made
    /// the sidebar slow); a new one opens at its start, or its end if just heard.
    var listeningID: SavedListening.ID?
    @Environment(LiveSession.self) private var session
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
    @State private var hovered: Int?

    /// How far a caption's ground reaches around it: less up and down than the space between
    /// captions, so two grounds (one played, one under the pointer) never overlap.
    static let groundInset = CGSize(width: 12, height: 8)

    /// Captions further back than this are dimmed, so the eye lands on the newest ones.
    private var recentCount: Int { compact ? 1 : 3 }
    private var compact: Bool { style == .compact }
    private var original: Bool { showOriginal && !hidesOriginal }
    /// The window's captions show when each was said, in its margin: while listening too, so
    /// nothing moves when it stops.
    private var showsTimes: Bool { !compact }
    /// Opens at the newest line.
    private var atEnd: Bool { live || justHeard }
    private var pendingShown: Bool { showsPending && session.status == .running && !session.pendingText.isEmpty }

    /// What's being said now, as the caption it will become, only fainter, with a waveform where
    /// its time will be.
    private func pendingRow(furigana: Bool) -> some View {
        HStack(alignment: .firstLineCenter, spacing: SentenceTime.gap) {
            if showsTimes {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative)
                    .font(.system(size: SentenceTime.size, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(width: SentenceTime.width, alignment: .trailing)
                    .accessibilityLabel("聆聽中")
            }
            pendingCaption(furigana: furigana)
                .opacity(0.5)
        }
    }

    /// The sentence being heard, set as a caption: with its draft translation when there are drafts
    /// (a blank line holds the translation's place until the first arrives), else the original.
    private func pendingCaption(furigana: Bool) -> some View {
        let draft = session.draftsTranslation
        let translation = draft ? (session.pendingTranslation.isEmpty ? " " : session.pendingTranslation) : session.pendingText
        let shownOriginal = draft && original ? session.pendingText : nil
        return CaptionRow(translation: translation, original: shownOriginal, points: points,
                          furigana: furigana, originalFirst: originalFirst)
    }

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
            LazyVStack(alignment: .leading, spacing: compact ? 10 : 20) {
                // Captions never change once shown, so equal rows skip re-rendering. Their ids are
                // their indices (append-only).
                // The sentence being heard is the row after them, under the id its caption will
                // have: when it's translated, or listening stops, it becomes that caption in the
                // same row, rather than one row leaving and another arriving.
                ForEach(0..<(captions.count + (pendingShown ? 1 : 0)), id: \.self) { index in
                    if index == captions.count {
                        pendingRow(furigana: furigana)
                    } else {
                    let line = captions[index]
                    HStack(alignment: .firstLineCenter, spacing: SentenceTime.gap) {
                        if showsTimes {
                            SentenceTime(time: line.start, playable: player != nil, playing: playing == index,
                                         hovered: hovered == index)
                        }
                        CaptionRow(translation: line.translation, original: original ? line.source : nil, points: points,
                                   furigana: furigana, originalFirst: originalFirst,
                                   dimmed: atEnd && playing == nil && index < captions.count - recentCount,
                                   lengthSaid: playing == index ? player?.lengthSaid(in: index) : nil)
                            .equatable()
                            .animation(.easeOut(duration: 0.3), value: playing == nil)
                    }
                    // While playing, the sentence being played stands out on a tinted ground, the
                    // rest faded; with a recording, the one under the pointer is on a faint ground,
                    // to show it can be clicked to play.
                    .opacity(playing.map { $0 == index ? 1 : 0.45 } ?? 1)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(rowGround(index, playing: playing))
                            .padding(.horizontal, -Self.groundInset.width)
                            .padding(.vertical, -Self.groundInset.height)
                    }
                    .animation(.easeOut(duration: 0.15), value: hovered == index)
                    .animation(.easeOut(duration: 0.2), value: playing == index)
                    // The whole ground answers the pointer, its margin too.
                    .contentShape(.rect.inset(by: -Self.groundInset.height))
                    .onHover { inside in
                        if inside { hovered = index } else if hovered == index { hovered = nil }
                    }
                    #if os(macOS)
                    .pointerStyle(player != nil ? .link : nil)
                    #endif
                    .onTapGesture { player?.play(sentence: index) }
                    .contextMenu {
                        if let player {
                            Button("播放這句", systemImage: "play") { player.play(sentence: index) }
                        }
                        Button("拷貝", systemImage: "doc.on.doc") { copy("\(line.translation)\n\(line.source)") }
                    }
                    }
                }
            }
            // In the window, one column in the middle, however wide the window is.
            .frame(maxWidth: compact ? .infinity : CaptionMetrics.measure(points) + (showsTimes ? SentenceTime.hang : 0),
                   alignment: .leading)
            .frame(maxWidth: .infinity)
            // A recording's captions are clicked to play, which selecting their text would take;
            // they're copied from the context menu instead.
            .selectable(!compact && player == nil)
            .scrollTargetLayout()
        }
        // Margins rather than padding: scrolling to a caption (or to the first, as the position
        // settles) aligns it inside them instead of to the edge.
        .contentMargins(.horizontal, compact ? 18 : 28, for: .scrollContent)
        .contentMargins(.top, compact ? 22 : 20, for: .scrollContent)
        .contentMargins(.bottom, compact ? 14 : 20 + floatingInset, for: .scrollContent)
        // The window starts at the top while there's room, like a page; floating captions at the
        // bottom, like subtitles. Once full, both keep the newest line in view.
        .defaultScrollAnchor(compact ? .bottom : .top, for: .alignment)
        // Opened while listening, at the newest line, not the first.
        .defaultScrollAnchor(atEnd ? .bottom : .top, for: .initialOffset)
        .scrollPosition($position)
        .onAppear {
            if atEnd { position.scrollTo(edge: .bottom) }
        }
        .scrollIndicators(compact ? .hidden : .automatic)
        #if os(macOS)
        // One surface: the window's captions don't run under bars (where the Mac would set a
        // lighter band with a rule); they fade out instead as they near the bottom.
        .scrollEdgeEffectHidden(true, for: .vertical)
        .mask {
            VStack(spacing: 0) {
                Color.black
                if !compact {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 32)
                    Color.clear.frame(height: max(floatingInset - 12, 0))
                }
            }
        }
        #else
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .scrollEdgeEffectHidden(compact, for: .vertical)
        #endif
        .onChange(of: listeningID) {
            hovered = nil
            following = true
            position.scrollTo(edge: atEnd ? .bottom : .top)
        }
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
        // Glide when a caption is added, or the speech being heard shows.
        .onChange(of: captions.count) {
            guard live, following else { return }
            withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        .onChange(of: pendingShown) {
            guard live, following else { return }
            withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        // Keep the caption being played in view.
        .onChange(of: playing) {
            guard let playing, player?.isPlaying == true else { return }
            withAnimation(.easeOut(duration: 0.3)) { position.scrollTo(id: playing, anchor: .center) }
        }
        // And when the view is resized.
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
                    .padding(.bottom, floatingInset)
                    .transition(.opacity)
            }
        }
    }

    private func rowGround(_ index: Int, playing: Int?) -> AnyShapeStyle {
        if playing == index { return AnyShapeStyle(Color.accentColor.opacity(0.16)) }
        if player != nil, hovered == index { return AnyShapeStyle(Color.primary.opacity(0.05)) }
        return AnyShapeStyle(Color.primary.opacity(0))
    }

    /// The caption at the playback position, once playback has begun.
    private var playingIndex: Int? {
        guard let player, player.isPlaying || player.currentTime > 0 else { return nil }
        return player.sentenceIndex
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

/// When a sentence was said, in the margin beside it: right-aligned against the text and
/// centered on its first line, as type of two sizes on one line is set (their baselines would put
/// the small type low). Under the pointer, or while it plays, it's in the tint; the row's lit
/// ground says which is playing, so there's no symbol.
private struct SentenceTime: View {
    let time: TimeInterval
    let playable: Bool
    let playing: Bool
    let hovered: Bool

    private var active: Bool { playing || (playable && hovered) }

    var body: some View {
        Text(PlaybackBar.format(time))
            .alignmentGuide(.firstLineCenter) { $0[.firstTextBaseline] - Self.size * 0.36 }
            .font(.system(size: Self.size, weight: .medium).monospacedDigit())
            .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .frame(width: Self.width, alignment: .trailing)
    }

    static let size: CGFloat = 12
    #if os(macOS)
    /// "1:02:03" at 12 points.
    static let width: CGFloat = 52
    static let gap: CGFloat = 14
    #else
    /// "12:34" at 12 points, and no more.
    static let width: CGFloat = 36
    static let gap: CGFloat = 10
    #endif
    /// How far the times take the text from the column's edge.
    static var hang: CGFloat { width + gap }
}

extension VerticalAlignment {
    /// The middle of a line of type: where a line's type of different sizes lines up.
    private enum FirstLineCenter: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.firstTextBaseline] }
    }

    static let firstLineCenter = VerticalAlignment(FirstLineCenter.self)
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
    /// Being played, with its words' times known: how much of the original has been said (UTF-16
    /// units from its start). That much is lit, the rest fainter.
    var lengthSaid: Int?

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.translation == b.translation && a.original == b.original && a.points == b.points
            && a.furigana == b.furigana && a.originalFirst == b.originalFirst && a.dimmed == b.dimmed
            && a.lengthSaid == b.lengthSaid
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
        // The middle of its first line (translation or original, either at the caption size):
        // Han characters sit about 0.38em above the baseline.
        .alignmentGuide(.firstLineCenter) { $0[.firstTextBaseline] - points * 0.38 }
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
        return Group {
            if let lengthSaid {
                // Drawn glyph by glyph rather than as words of different colors: a change of
                // color inside 今日 would break the ligature that carries its reading.
                Text(original)
                    .font(font)
                    .foregroundStyle(.primary)
                    .textRenderer(SpokenText(said: Double(lengthSaid), unsaid: primary ? 0.4 : 0.5))
                    .animation(.linear(duration: 0.12), value: lengthSaid)
            } else {
                Text(original)
                    .font(font)
                    .foregroundStyle(primary ? HierarchicalShapeStyle.primary : .secondary)
                    .opacity(primary && dimmed ? 0.55 : 1)
            }
        }
    }
}

/// Draws a line with what's been said of it lit and the rest at `unsaid`: `said` is how far in
/// that goes, in UTF-16 units, and animates, so a word lights from its first character to its last.
private struct SpokenText: TextRenderer {
    var said: Double
    let unsaid: Double

    var animatableData: Double {
        get { said }
        set { said = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // A character's place is only told relative to another's: count from the first drawn.
        let first = layout.first?.first?.characterIndices.first
        for line in layout {
            for run in line {
                let characters = run.characterIndices
                for index in run.indices {
                    let place = first.map { Double($0.distance(to: characters[index])) } ?? 0
                    var glyph = context
                    glyph.opacity = unsaid + (1 - unsaid) * min(max(said - place, 0), 1)
                    glyph.draw(run[index])
                }
            }
        }
    }
}

/// Speech not yet captioned, in a glass card pinned under the captions (the window's and floating
/// captions' alike): a waveform moving with the sound level, then the recognized text on one
/// sliding line, and its draft translation on another, so the meaning shows while the sentence
/// is still being spoken.
struct LiveCard: View {
    @Environment(LiveSession.self) private var session
    @AppStorage(Pref.originalFirst) private var originalFirst = false
    let points: Double
    /// The draft translation alone (the floating captions without originals).
    var translationOnly = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            TimelineView(.animation(minimumInterval: 0.1, paused: session.status != .running)) { _ in
                Image(systemName: "waveform", variableValue: Self.meterValue(session.audioLevel))
                    .symbolEffect(.variableColor.iterative, isActive: session.status == .running && session.pendingText.isEmpty)
                    .foregroundStyle(.green)
                    .accessibilityLabel("音量")
            }
            if session.pendingText.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("聆聽中…")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // Keeps the card as tall as with a draft, so it doesn't jump between sentences.
                    if drafts && !translationOnly { draftLine.hidden() }
                }
            } else if drafts {
                VStack(alignment: .leading, spacing: 2) {
                    if translationOnly {
                        draftLine
                    } else if originalFirst {
                        originalLine
                        draftLine
                    } else {
                        draftLine
                        originalLine
                    }
                }
            } else {
                originalLine
            }
        }
        .font(CaptionMetrics.originalFont(points))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var drafts: Bool { session.draftsTranslation }

    private var originalLine: some View {
        TickerLine(text: session.pendingText, font: CaptionMetrics.originalFont(points))
            .foregroundStyle(.secondary)
    }

    /// Until the first draft arrives (a moment after the speech), an empty line holds its place.
    private var draftLine: some View {
        TickerLine(text: session.pendingTranslation.isEmpty ? " " : session.pendingTranslation,
                   font: CaptionMetrics.originalFont(points).weight(.semibold))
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

