import Foundation

/// A listening as it's kept on disk: captions with their times, and (optionally) the audio, which
/// the captions' times point into. Shared by the app, which writes it, and instant-mcp, which
/// reads it for AI apps.
public struct SavedListening: Codable, Identifiable, Hashable, Sendable {
    public struct Caption: Codable, Hashable, Sendable {
        public var start: TimeInterval
        public var end: TimeInterval
        public var source: String
        public var translation: String

        public init(start: TimeInterval, end: TimeInterval, source: String, translation: String) {
            self.start = start
            self.end = end
            self.source = source
            self.translation = translation
        }
    }

    /// A message from a conversation with Claude, which listenings had before 0.2. Kept as it was
    /// in the file; nothing shows it any more.
    public struct Message: Codable, Hashable, Sendable {
        public var fromUser: Bool
        public var text: String

        public init(fromUser: Bool, text: String) {
            self.fromUser = fromUser
            self.text = text
        }
    }

    public let id: UUID
    public var title: String
    public let date: Date
    public var duration: TimeInterval
    /// "Mac 聲音", "麥克風", a file name. Stored as is in every language, so the app can tell them
    /// apart; show it with `displayInput`.
    public let input: String
    /// "日本語 → 中文".
    public let languages: String
    /// The spoken language as BCP 47 ("ja-JP"). Missing in listenings saved before 0.2.
    public var source: String?
    public var captions: [Caption]
    public var conversation: [Message]
    public var hasAudio: Bool
    /// The model its recording was heard again with, when its captions are from that and not
    /// the ones heard live ("Cohere Transcribe 2 Nano").
    public var relistened: String?

    public init(id: UUID = UUID(), title: String, date: Date, duration: TimeInterval = 0, input: String, languages: String,
                source: String?, captions: [Caption] = [], hasAudio: Bool = false) {
        self.id = id
        self.title = title
        self.date = date
        self.duration = duration
        self.input = input
        self.languages = languages
        self.source = source
        self.captions = captions
        self.conversation = []
        self.hasAudio = hasAudio
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        date = try container.decode(Date.self, forKey: .date)
        duration = try container.decode(TimeInterval.self, forKey: .duration)
        input = try container.decode(String.self, forKey: .input)
        languages = try container.decode(String.self, forKey: .languages)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        captions = try container.decode([Caption].self, forKey: .captions)
        conversation = try container.decodeIfPresent([Message].self, forKey: .conversation) ?? []
        hasAudio = try container.decode(Bool.self, forKey: .hasAudio)
        relistened = try container.decodeIfPresent(String.self, forKey: .relistened)
    }

    /// The transcript as plain text, like the live one.
    public var transcriptText: String {
        captions.map { "\($0.translation)\n\($0.source)" }.joined(separator: "\n\n")
    }

    /// The spoken language's code ("ja"), which the sidebar groups by. Older listenings only have
    /// its name, written in itself ("日本語"), so it's looked up from that.
    public var languageCode: String? {
        if let source { return Locale(identifier: source).language.languageCode?.identifier }
        let name = languages.components(separatedBy: " → ").first ?? ""
        return Locale.LanguageCode.isoLanguageCodes.lazy.map(\.identifier).first {
            Locale(identifier: $0).localizedString(forLanguageCode: $0) == name
        }
    }

    /// A title from what was said: the start of the first caption.
    public static func title(from captions: [Caption]) -> String? {
        guard let first = captions.first(where: { !($0.translation.isEmpty && $0.source.isEmpty) }) else { return nil }
        let text = (first.translation.isEmpty ? first.source : first.translation).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 24 ? String(text.prefix(24)) + "…" : text
    }
}

public extension SavedListening {
    /// The input, as it reads in the current language: the stored names are the Chinese ones.
    var displayInput: String { Self.displayInput(input) }

    static func displayInput(_ stored: String) -> String {
        switch stored {
        case "麥克風": String(localized: "麥克風", bundle: .module)
        case "Mac 聲音": String(localized: "Mac 聲音", bundle: .module)
        default: stored
        }
    }
}
