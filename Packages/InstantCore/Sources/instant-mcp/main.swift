// instant-mcp: Instant's listenings for AI apps on this Mac, over the Model Context Protocol.
//
// An AI app starts it (it's inside Instant.app, in Contents/MacOS) and asks over stdio. Saved
// listenings are read from their files, read-only; what's being heard now is asked of the app.
//
//   claude mcp add --scope user instant -- /Applications/Instant.app/Contents/MacOS/instant-mcp
//
// Each app starts its own; any number can run at once (Settings › AI has the line for each app).
//
// INSTANT_LIBRARY_DIR=<dir> reads listenings from there instead (as the app's debug builds can
// keep them).
import Foundation
import InstantCore

let archive = ProcessInfo.processInfo.environment["INSTANT_LIBRARY_DIR"]
    .map { ListeningArchive(folder: URL(fileURLWithPath: $0, isDirectory: true)) } ?? .standard

MCPServer(
    name: "instant",
    title: "Instant",
    version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
    instructions: """
        Instant captions and translates speech as it's heard on this Mac: meetings, videos, \
        conversations in a language the user is learning. Each listening is kept with its captions: \
        what was said in the spoken language, its translation, and when. Use list_listenings or \
        search_captions to find one, get_transcript to read it, and get_live for what's being heard \
        right now. Quote the original when it matters; the translation is machine-made.
        """,
    tools: InstantTools(archive: archive).all
).run()
