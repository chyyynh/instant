#if os(iOS)
import InstantCore
import SwiftUI

/// iPhone: one saved listening, its captions (tap one to play from there) and its recording.
struct ListeningDetail: View {
    @Environment(Library.self) private var library
    @Environment(AppUI.self) private var ui
    @Environment(Relisten.self) private var relisten
    let listening: SavedListening
    @State private var player: Player?

    var body: some View {
        CaptionsView(captions: listening.captions.map(CaptionsView.Item.init), live: false, player: player,
                     languageCode: listening.languageCode, floatingInset: ListeningCapsule.inset)
            .navigationTitle(listening.title)
            .navigationSubtitle(relisten.status(for: listening.id) ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .bottom) { ListeningCapsule(subject: .saved(listening, player)) }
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
                        RelistenMenuItems(listening: listening)
                        Divider()
                        Button("重新命名…", systemImage: "pencil") { ui.renaming = listening }
                        Button("刪除…", systemImage: "trash", role: .destructive) { ui.deleting = listening }
                    } label: {
                        Label("更多", systemImage: "ellipsis")
                    }
                }
            }
            // Again when its captions are replaced or put back: the sentences to play are others.
            .onChange(of: listening.relistened, initial: true) {
                player?.stop()
                player = listening.hasAudio ? Player(url: library.audioURL(listening), captions: listening.captions.map { ($0.start, $0.end) }, words: library.words(for: listening)) : nil
            }
            .onDisappear { player?.stop() }
    }
}
#endif
