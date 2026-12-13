import InstantCore
import SwiftUI

/// Renaming and deleting a listening, asked for anywhere (`AppUI.renaming`, `.deleting`).
private struct ListeningEditing: ViewModifier {
    @Environment(LiveSession.self) private var session
    @Environment(AppUI.self) private var ui
    @Environment(Library.self) private var library
    @State private var newTitle = ""

    func body(content: Content) -> some View {
        content
            .alert("重新命名", isPresented: Binding(get: { ui.renaming != nil }, set: { if !$0 { ui.renaming = nil } }),
                   presenting: ui.renaming) { listening in
                TextField("名稱", text: $newTitle)
                Button("取消", role: .cancel) {}
                Button("好") { library.rename(listening.id, to: newTitle.trimmingCharacters(in: .whitespaces)) }
            }
            .onChange(of: ui.renaming) { if let listening = ui.renaming { newTitle = listening.title } }
            .confirmationDialog("刪除「\(ui.deleting?.title ?? "")」？",
                                isPresented: Binding(get: { ui.deleting != nil }, set: { if !$0 { ui.deleting = nil } }),
                                presenting: ui.deleting) { listening in
                Button("刪除", role: .destructive) { delete(listening) }
            } message: { listening in
                Text(listening.hasAudio ? "字幕和錄音都會刪除，無法復原。" : "字幕會刪除，無法復原。")
            }
    }

    private func delete(_ listening: SavedListening) {
        if ui.selection == .listening(listening.id) { ui.selection = .now }
        // iPhone: still on screen as the session's last listening, that goes too.
        if listening.id == library.currentID, !session.status.isActive { ui.clear(session) }
        library.delete(listening.id)
    }
}

extension View {
    func listeningEditing() -> some View { modifier(ListeningEditing()) }
}
