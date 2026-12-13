#if os(iOS)
import InstantCore
import SwiftUI

/// iPhone: one saved listening, its captions (tap one to play from there) and its recording.
struct ListeningDetail: View {
    @Environment(Library.self) private var library
    @Environment(AppUI.self) private var ui
    let listening: SavedListening
    @State private var player: Player?

    var body: some View {
        CaptionsView(captions: listening.captions.map(CaptionsView.Item.init), live: false, player: player,
                     languageCode: listening.languageCode)
            .navigationTitle(listening.title)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaBar(edge: .bottom) {
                if let player {
                    PlaybackBar(player: player, segments: PlaybackBar.Segment.runs(listening.captions.map { ($0.start, $0.end) }))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .glassEffect(.regular, in: .rect(cornerRadius: 18))
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ShareLink(item: listening.transcriptText, subject: Text(listening.title)) {
                            Label("分享字幕與翻譯", systemImage: "doc.plaintext")
                        }
                        if listening.hasAudio {
                            ShareLink(item: library.audioURL(listening), subject: Text(listening.title)) {
                                Label("分享錄音", systemImage: "waveform")
                            }
                        }
                        Divider()
                        Button("重新命名…", systemImage: "pencil") { ui.renaming = listening }
                        Button("刪除…", systemImage: "trash", role: .destructive) { ui.deleting = listening }
                    } label: {
                        Label("更多", systemImage: "ellipsis")
                    }
                }
            }
            .onAppear {
                if listening.hasAudio { player = Player(url: library.audioURL(listening)) }
            }
            .onDisappear { player?.stop() }
    }
}
#endif
