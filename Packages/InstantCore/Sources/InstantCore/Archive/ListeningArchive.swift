import Foundation

/// Where listenings are kept, one folder each (listening.json, audio.m4a), and reading and
/// writing them. The app is the only writer; instant-mcp only reads. Each write replaces the file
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
