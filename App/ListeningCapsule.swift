import InstantCore
import SwiftUI

/// A listening's controls, on one glass capsule floating over its captions. It's the same size
/// whatever it holds, and the captions keep room for it, so nothing moves when listening stops:
/// before, 開始; while listening, the time, the level and 停止; stopped, the recording's playback
/// and 接著錄, which listens on into the same listening. The red button keeps its place throughout.
struct ListeningCapsule: View {
    enum Subject {
        /// The session: ready, preparing, listening, or saving what it heard.
        case session
        /// A saved listening, with its recording's player if it has one.
        case saved(SavedListening, Player?)
    }

    let subject: Subject
    @Environment(LiveSession.self) private var session
    @Environment(Library.self) private var library
    @Environment(AppUI.self) private var ui

    #if os(macOS)
    static let height: CGFloat = 60
    static let width: CGFloat = 560
    private static let buttonSize = CGSize(width: 112, height: 40)
    #else
    static let height: CGFloat = 64
    private static let buttonSize = CGSize(width: 108, height: 44)
    #endif
    /// Below it, to the card's or screen's edge.
    static let gap: CGFloat = 20
    /// What the captions keep clear for it.
    static var inset: CGFloat { height + gap + 8 }

    private enum Phase: Equatable {
        case ready, preparing(String), listening, saving, saved
    }

    var body: some View {
        HStack(spacing: 10) {
            switch phase {
            case .ready: ready
            case .preparing(let message): preparing(message)
            case .listening: listening
            case .saving: saving
            case .saved: saved
            }
        }
        .padding(.leading, phase == .saved ? 8 : 20)
        .padding(.trailing, 10)
        .frame(height: Self.height)
        #if os(macOS)
        .frame(width: Self.width)
        #else
        .frame(maxWidth: .infinity)
        #endif
        .glassEffect(.regular, in: .capsule)
        #if os(iOS)
        .padding(.horizontal, 16)
        #endif
        .padding(.bottom, Self.gap)
        .animation(.smooth(duration: 0.25), value: phase)
    }

    private var phase: Phase {
        switch subject {
        case .saved(let listening, _):
            return library.joiningID == listening.id ? .saving : .saved
        case .session:
            switch session.status {
            case .preparing(let message): return .preparing(message)
            case .running: return .listening
            case .idle, .failed: return library.liveID != nil ? .saving : .ready
            }
        }
    }

    // MARK: - Phases

    private var ready: some View {
        Group {
            Label(session.inputDisplay, systemImage: session.input == .microphone ? "mic" : "speaker.wave.2")
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            #if os(macOS)
            hint("Space 開始")
            #endif
            mainButton("開始", symbol: "circle.fill", prominent: true) { ui.start(session) }
                .disabled(library.joiningID != nil)
        }
    }

    private func preparing(_ message: String) -> some View {
        Group {
            ProgressView().controlSize(.small)
            Text(message)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            mainButton("取消", symbol: "xmark", prominent: false) { session.cancelStart() }
        }
    }

    private var listening: some View {
        Group {
            Circle()
                .fill(.red)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(PlaybackBar.format(session.timeOffset + max(0, context.date.timeIntervalSince(session.startedAt ?? context.date))))
                    .font(.body.weight(.semibold).monospacedDigit())
            }
            TimelineView(.animation(minimumInterval: 0.1)) { _ in
                Image(systemName: "waveform", variableValue: SoundLevel.meterValue(session.audioLevel))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("音量")
            }
            Spacer(minLength: 0)
            #if os(macOS)
            hint("Space 停止")
            #endif
            mainButton("停止", symbol: "stop.fill", prominent: true) { Task { await session.stop() } }
        }
    }

    private var saving: some View {
        Group {
            ProgressView().controlSize(.small)
            Text("儲存中…")
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            mainButton("接著錄", symbol: "circle.fill", prominent: false) {}
                .disabled(true)
        }
    }

    @ViewBuilder private var saved: some View {
        if case .saved(let listening, let player) = subject {
            if let player {
                PlaybackBar(player: player, bare: true)
            } else {
                Label("這筆沒有錄音", systemImage: "waveform.slash")
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
                Spacer(minLength: 0)
            }
            mainButton("接著錄", symbol: "circle.fill", prominent: false) {
                ui.player?.stop()
                Task { await library.continueListening(listening.id, with: session) }
            }
            .disabled(session.status.isActive || library.liveID != nil)
            .help("接在這筆後面繼續聽，字幕和錄音都接下去")
        }
    }

    // MARK: - Parts

    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .fixedSize()
    }

    /// The red button, in one place and one size in every phase: filled red to start or stop, an
    /// outline (with a red dot) to listen on or cancel.
    private func mainButton(_ title: LocalizedStringKey, symbol: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(prominent ? Color.white : symbol == "circle.fill" ? Color.red : Color.secondary)
                Text(title)
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .frame(width: Self.buttonSize.width, height: Self.buttonSize.height)
            .background(prominent ? Color.red : Color.clear, in: .capsule)
            .overlay {
                if !prominent { Capsule().strokeBorder(.secondary.opacity(0.45)) }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}
