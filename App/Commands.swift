#if os(macOS)
import InstantCore
import SwiftUI

/// Every action in the windows, in the menu bar with its shortcut: a 字幕 menu, and caption
/// display commands in the View menu.
struct InstantCommands: Commands {
    let session: LiveSession
    let ui: AppUI
    let library: Library
    @AppStorage(Pref.captionPoints) private var captionPoints = CaptionMetrics.standard
    @AppStorage(Pref.showOriginal) private var showOriginal = true

    var body: some Commands {
        CommandMenu("字幕") {
            // Space: what the capsule's main control does there. On a saved listening, playing it.
            Button(transportTitle) {
                switch session.status {
                case .running: Task { await session.stop() }
                case .preparing: session.cancelStart()
                case .idle, .failed:
                    if viewingSaved, let player = ui.player { player.toggle() } else { ui.start(session) }
                }
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(ui.textEditing || library.joiningID != nil) // Space belongs to the text field then
            Button("接著錄") {
                guard case .listening(let id) = ui.selection else { return }
                ui.player?.stop()
                Task { await library.continueListening(id, with: session) }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!viewingSaved || session.status.isActive || library.liveID != nil || library.joiningID != nil)
            Divider()
            Toggle("麥克風", isOn: input(.microphone))
                .keyboardShortcut("1")
                .disabled(session.status.isActive)
            Toggle("Mac 聲音", isOn: input(.systemAudio))
                .keyboardShortcut("2")
                .disabled(session.status.isActive)
            Divider()
            Button("清除字幕") { ui.clear(session) }
                .keyboardShortcut("k")
                .disabled(session.status.isActive || session.captions.isEmpty)
        }

        // A recording, by sentence. Plain keys, as video players and language-learning players
        // use, given back while typing (the arrows move the cursor then).
        CommandMenu("播放") {
            Button(ui.player?.isPlaying == true ? "暫停錄音" : "播放錄音") { ui.player?.toggle() }
                .keyboardShortcut("p", modifiers: [])
                .disabled(!playable)
            Divider()
            Button("上一句") { ui.player?.step(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(!playable)
            Button("重播這句") { ui.player?.replay() }
                .keyboardShortcut("r", modifiers: [])
                .disabled(!playable)
            Button("下一句") { ui.player?.step(1) }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(!playable)
            Divider()
            Picker("播完一句", selection: Binding(get: { ui.player?.mode ?? .continuous }, set: { ui.player?.mode = $0 })) {
                ForEach(Player.Mode.allCases, id: \.self) { mode in
                    Text(mode.description).tag(mode)
                }
            }
            .disabled(ui.player == nil)
        }

        CommandGroup(after: .toolbar) {
            Button("放大字幕") { captionPoints = min(captionPoints + CaptionMetrics.step, CaptionMetrics.range.upperBound) }
                .keyboardShortcut("+")
                .disabled(captionPoints >= CaptionMetrics.range.upperBound)
            Button("縮小字幕") { captionPoints = max(captionPoints - CaptionMetrics.step, CaptionMetrics.range.lowerBound) }
                .keyboardShortcut("-")
                .disabled(captionPoints <= CaptionMetrics.range.lowerBound)
            Button("實際大小") { captionPoints = CaptionMetrics.standard }
                .keyboardShortcut("0")
                .disabled(captionPoints == CaptionMetrics.standard)
            Divider()
            Toggle("顯示原文", isOn: $showOriginal)
                .keyboardShortcut("o", modifiers: [.command, .option])
            Toggle("浮動字幕", isOn: Binding(get: { ui.overlayShown }, set: { ui.overlayShown = $0 }))
                .keyboardShortcut("f", modifiers: [.command, .option])
            Divider()
        }
    }

    /// A recording is open and no text is being typed or named.
    private var playable: Bool {
        guard let player = ui.player, !player.sentences.isEmpty || player.duration > 0 else { return false }
        return !ui.textEditing && ui.renaming == nil && ui.deleting == nil
    }

    private var transportTitle: String {
        switch session.status {
        case .running: String(localized: "停止聆聽")
        case .preparing: String(localized: "取消開始")
        case .idle, .failed:
            if viewingSaved, let player = ui.player { player.isPlaying ? String(localized: "暫停錄音") : String(localized: "播放錄音") }
            else { String(localized: "開始聆聽") }
        }
    }

    /// A saved listening is in the window (the one just heard included).
    private var viewingSaved: Bool {
        if case .listening = ui.selection { true } else { false }
    }

    private func input(_ input: LiveSession.Input) -> Binding<Bool> {
        Binding(get: { session.input == input }, set: { if $0 { session.input = input } })
    }
}
#endif
