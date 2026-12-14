import InstantCore
import SwiftUI

/// A recording's controls, by sentence, on a glass pill: the previous and next sentence around
/// play / pause, the position on a track that shows the sentence being played, what happens at
/// the end of a sentence (play on, pause, or repeat it), and the speed.
struct PlaybackBar: View {
    let player: Player

    var body: some View {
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
                Menu {
                    Picker("播完一句", selection: Bindable(player).mode) {
                        ForEach(Player.Mode.allCases, id: \.self) { mode in
                            Label(mode.description, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: player.mode.symbol)
                        .frame(width: 26, height: 24)
                        .foregroundStyle(player.mode == .continuous ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                }
                .help("播完一句之後：\(player.mode.description)")
                Menu {
                    Picker("速度", selection: Bindable(player).rate) {
                        ForEach(Player.rates, id: \.self) { rate in
                            Text(Self.format(rate: rate)).tag(rate)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(Self.format(rate: player.rate))
                        .frame(minWidth: 30, minHeight: 24)
                        .foregroundStyle(player.rate == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                }
                .help("播放速度")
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
            .frame(height: 4)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: 10, height: 10)
                    .offset(x: min(max(played - 5, 0), width - 10))
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                player.seek(to: duration * drag.location.x / max(width, 1))
            })
        }
        .frame(height: 24)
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
