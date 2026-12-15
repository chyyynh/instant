import Foundation

/// Where listenings are kept, one folder each (listening.json, audio.m4a, words.json), and reading
/// and writing them. The app is the only writer; instant-mcp only reads. Each write replaces the file
/// whole (atomically), so a reader never sees half of one.
public struct ListeningArchive: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// ~/Library/Application Support/Instant/Listenings.
    public static var standard: ListeningArchive {
        ListeningArchive(folder: URL.applicationSupportDirectory.appending(path: "Instant/Listenings", directoryHint: .isDirectory))
    }

    /// Where the app answers about what it's hearing now (LiveChannel): beside the listenings.
    public var liveSocket: URL {
        folder.deletingLastPathComponent().appending(path: "live.sock")
    }

    public func directory(_ id: SavedListening.ID) -> URL {
        folder.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public func audioURL(_ id: SavedListening.ID) -> URL {
        directory(id).appending(path: "audio.m4a")
    }

    /// Every listening that could be read, newest first.
    public func loadAll() -> [SavedListening] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { load(at: $0) }.sorted { $0.date > $1.date }
    }

    public func load(_ id: SavedListening.ID) -> SavedListening? {
        load(at: directory(id))
    }

    private func load(at directory: URL) -> SavedListening? {
        guard let data = try? Data(contentsOf: directory.appending(path: "listening.json")) else { return nil }
        return try? Self.decoder.decode(SavedListening.self, from: data)
    }

    public func write(_ listening: SavedListening) throws {
        try FileManager.default.createDirectory(at: directory(listening.id), withIntermediateDirectories: true)
        try Self.encoder.encode(listening).write(to: directory(listening.id).appending(path: "listening.json"), options: .atomic)
    }

    /// When each word of each caption was said, for playback: one list a caption, in their order,
    /// empty where that isn't known. Kept beside the listening, not in it: it's several times the
    /// captions' size, and only the listening being played needs it.
    public func loadWords(_ listening: SavedListening) -> [[Word]] {
        let stored = (try? Data(contentsOf: directory(listening.id).appending(path: "words.json")))
            .flatMap { try? JSONDecoder().decode([[Word]].self, from: $0) } ?? []
        // Only words that still spell their caption: a caption changed since has none.
        return listening.captions.enumerated().map { index, caption in
            index < stored.count && stored[index].map(\.text).joined() == caption.source ? stored[index] : []
        }
    }

    public func write(words: [[Word]], for id: SavedListening.ID) throws {
        let file = directory(id).appending(path: "words.json")
        guard words.contains(where: { !$0.isEmpty }) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try FileManager.default.createDirectory(at: directory(id), withIntermediateDirectories: true)
        try JSONEncoder().encode(words).write(to: file, options: .atomic)
    }

    /// Keeps the captions heard live (and their words) aside, before others take their place.
    /// Once: what's aside is always the live ones.
    public func keepLive(_ id: SavedListening.ID) {
        for name in ["listening", "words"] {
            let aside = directory(id).appending(path: "\(name)-live.json")
            guard !FileManager.default.fileExists(atPath: aside.path) else { continue }
            try? FileManager.default.copyItem(at: directory(id).appending(path: "\(name).json"), to: aside)
        }
    }

    /// The listening as it was heard live, if that was kept aside, and its words.
    public func live(_ id: SavedListening.ID) -> (listening: SavedListening, words: [[Word]])? {
        guard let data = try? Data(contentsOf: directory(id).appending(path: "listening-live.json")),
              let listening = try? Self.decoder.decode(SavedListening.self, from: data) else { return nil }
        let words = (try? Data(contentsOf: directory(id).appending(path: "words-live.json")))
            .flatMap { try? JSONDecoder().decode([[Word]].self, from: $0) } ?? []
        return (listening, words)
    }

    public func removeLive(_ id: SavedListening.ID) {
        for name in ["listening", "words"] {
            try? FileManager.default.removeItem(at: directory(id).appending(path: "\(name)-live.json"))
        }
    }

    public func delete(_ id: SavedListening.ID) {
        try? FileManager.default.removeItem(at: directory(id))
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}
