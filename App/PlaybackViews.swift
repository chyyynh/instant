import InstantCore
import SwiftUI

/// Play / pause, position, and a scrubber showing where there was speech.
struct PlaybackBar: View {
    struct Segment: Equatable {
        let start: TimeInterval
        let end: TimeInterval
    }

    let player: Player
    let segments: [Segment]

    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .accessibilityLabel(player.isPlaying ? "暫停" : "播放")
            Text(Self.format(player.currentTime))
                .monospacedDigit()
            Scrubber(player: player, segments: segments)
            Text(Self.format(player.duration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Menu {
                Picker("速度", selection: Bindable(player).rate) {
                    ForEach(Player.rates, id: \.self) { rate in
                        Text(Self.format(rate: rate)).tag(rate)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(Self.format(rate: player.rate))
                    .monospacedDigit()
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("播放速度")
        }
        .font(.callout)
    }

    static func format(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func format(rate: Float) -> String {
        rate == rate.rounded() ? "\(Int(rate))×" : "\(rate.formatted())×"
    }
}

/// The recording's length as a track: where there was speech, and a playhead to drag.
private struct Scrubber: View {
    let player: Player
    let segments: [PlaybackBar.Segment]

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let duration = max(player.duration, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                    .frame(height: 6)
                ForEach(segments.indices, id: \.self) { index in
                    let segment = segments[index]
                    let x = width * segment.start / duration
                    Rectangle()
                        .fill(.tint)
                        .frame(width: max(width * (segment.end - segment.start) / duration - 1, 1), height: 6)
                        .offset(x: x)
                }
                Capsule()
                    .fill(.primary)
                    .frame(width: 3, height: 20)
                    .offset(x: min(max(width * player.currentTime / duration - 1.5, 0), width - 3))
            }
            .frame(maxHeight: .infinity)
            .clipShape(.rect)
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

extension PlaybackBar.Segment {
    /// Runs of captions less than 3s apart.
    static func runs(_ captions: [(start: TimeInterval, end: TimeInterval)]) -> [Self] {
        var runs: [Self] = []
        for caption in captions where caption.end > caption.start {
            if let last = runs.last, caption.start - last.end < 3 {
                runs[runs.count - 1] = Self(start: last.start, end: max(last.end, caption.end))
            } else {
                runs.append(Self(start: caption.start, end: caption.end))
            }
        }
        return runs
    }
}

/// After stopping, in place of the live card: playback of what was just heard (already in the
/// sidebar, saved).
struct RecordingCard: View {
    @Environment(LiveSession.self) private var session
    let player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PlaybackBar(player: player, segments: PlaybackBar.Segment.runs(session.captions.map { ($0.start, $0.end) }))
            Label("已存進紀錄。點字幕可以從那句播放。", systemImage: "checkmark.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}
