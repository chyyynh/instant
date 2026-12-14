import InstantCore
import SwiftUI

/// A recording's controls, by sentence: the previous and next sentence around play / pause, the
/// position on a track that shows the sentence being played, what happens at the end of a
/// sentence (play on, pause, or repeat it), and the speed. Mac: one line on a glass pill.
/// iPhone: a card for the thumb, as in Podcasts, the track across the top and big buttons below.
struct PlaybackBar: View {
    let player: Player
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        #if os(iOS)
        phone
        #else
        mac
        #endif
    }

    #if os(iOS)
    private var phone: some View {
        VStack(spacing: 6) {
            Scrubber(player: player, large: true)
            HStack {
                Text(Self.format(player.currentTime))
                Spacer()
                Text("-" + Self.format(max(player.duration - player.currentTime, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack {
                modeMenu
                    .font(.body.weight(.semibold))
                Spacer()
                Button("上一句", systemImage: "backward.end.fill") { player.step(-1) }
                    .font(.title2)
                    .frame(width: 52, height: 52)
                    .disabled(player.sentences.isEmpty)
                Spacer()
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        // The opposite of the page: black on a light one, white on a dark one.
                        // Fixed colors: on glass, .primary comes out grey.
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                        .frame(width: 64, height: 64)
                        .background(colorScheme == .dark ? Color.white : Color.black, in: .circle)
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                }
                .accessibilityLabel(player.isPlaying ? "暫停" : "播放")
                Spacer()
                Button("下一句", systemImage: "forward.end.fill") { player.step(1) }
                    .font(.title2)
                    .frame(width: 52, height: 52)
                    .disabled(player.sentences.isEmpty)
                Spacer()
                rateMenu
                    .font(.body.weight(.semibold).monospacedDigit())
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
    }
    #endif

    /// After a sentence: play on, pause, or repeat it.
    private var modeMenu: some View {
        Menu {
            Picker("播完一句", selection: Bindable(player).mode) {
                ForEach(Player.Mode.allCases, id: \.self) { mode in
                    Label(mode.description, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: player.mode.symbol)
                #if os(iOS)
                .frame(width: 44, height: 44)
                #else
                .frame(width: 26, height: 24)
                #endif
                .foregroundStyle(player.mode == .continuous ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
        }
        .help("播完一句之後：\(player.mode.description)")
        .accessibilityLabel("播完一句之後：\(player.mode.description)")
    }

    private var rateMenu: some View {
        Menu {
            Picker("速度", selection: Bindable(player).rate) {
                ForEach(Player.rates, id: \.self) { rate in
                    Text(Self.format(rate: rate)).tag(rate)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Text(Self.format(rate: player.rate))
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                #else
                .frame(minWidth: 30, minHeight: 24)
                #endif
                .foregroundStyle(player.rate == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
        }
        .help("播放速度")
        .accessibilityLabel("播放速度：\(Self.format(rate: player.rate))")
    }

    private var mac: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Button("上一句", systemImage: "backward.end.fill") { player.step(-1) }
                    .help("上一句（←）")
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        // Explicit colors: the buttons beside it are secondary, and this stands out.
                        .foregroundStyle(Color(white: 0.1))
                        .frame(width: 30, height: 30)
                        .background(Color.white, in: .circle)
                        .environment(\.colorScheme, .light)
                }
                .help(player.isPlaying ? "暫停（P）" : "播放（P）")
                .accessibilityLabel(player.isPlaying ? "暫停" : "播放")
                Button("下一句", systemImage: "forward.end.fill") { player.step(1) }
                    .help("下一句（→）")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(player.sentences.isEmpty)

            Text(Self.format(player.currentTime))
                .frame(minWidth: 30, alignment: .trailing)
            Scrubber(player: player)
            Text(Self.format(player.duration))
                .foregroundStyle(.tertiary)
                .frame(minWidth: 30, alignment: .leading)

            HStack(spacing: 2) {
                modeMenu
                rateMenu
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .font(.caption.monospacedDigit())
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
    }

    static func format(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func format(rate: Float) -> String {
        rate == rate.rounded() ? "\(Int(rate))×" : "\(rate.formatted())×"
    }
}

extension Player.Mode {
    var symbol: String {
        switch self {
        case .continuous: "arrow.forward"
        case .pauseEach: "pause"
        case .repeatOne: "repeat.1"
        }
    }
}

/// The recording's length as a thin track, played up to the playhead, with the rest of the
/// sentence being played a shade lighter; drag to move the playhead.
private struct Scrubber: View {
    let player: Player
    /// iPhone: a thicker track and a bigger knob, for a thumb.
    var large = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let duration = max(player.duration, 1)
            let x = { (time: TimeInterval) in min(max(width * time / duration, 0), width) }
            let played = x(player.currentTime)
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if let index = player.sentenceIndex, player.isPlaying || player.currentTime > 0 {
                    let sentence = player.sentences[index]
                    Capsule()
                        .fill(.primary.opacity(0.3))
                        .frame(width: max(x(sentence.end) - x(sentence.start), 4))
                        .offset(x: x(sentence.start))
                }
                Capsule().fill(.tint).frame(width: played)
            }
            .frame(height: large ? (dragging ? 10 : 6) : 4)
            .overlay(alignment: .leading) {
                let knob: CGFloat = large ? (dragging ? 22 : 16) : 10
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: knob)
                    .offset(x: min(max(played - knob / 2, 0), width - knob))
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !dragging { withAnimation(.snappy(duration: 0.15)) { dragging = true } }
                    player.seek(to: duration * drag.location.x / max(width, 1))
                }
                .onEnded { _ in withAnimation(.snappy(duration: 0.2)) { dragging = false } })
        }
        .frame(height: large ? 28 : 24)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { player.currentTime }, set: { player.seek(to: $0) }), in: 0...max(player.duration, 1)) {
                Text("播放位置")
            }
        }
    }
}

/// After stopping, in place of the live card: playback of what was just heard (already in the
/// sidebar, saved).
struct RecordingCard: View {
    @Environment(LiveSession.self) private var session
    let player: Player
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard

    var body: some View {
        VStack(spacing: 8) {
            PlaybackBar(player: player)
                .frame(maxWidth: CaptionMetrics.measure(captionPoints) + 90)
            Label("已存進紀錄。點一句字幕就播那一句。", systemImage: "checkmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}
