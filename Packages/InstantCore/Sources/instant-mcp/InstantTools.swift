import Foundation
import InstantCore

/// What instant-mcp offers: finding and reading listenings, and what's being heard now. Answers
/// are text for a model to read: a heading, then a caption a line, the original with its
/// translation below.
struct InstantTools {
    let archive: ListeningArchive

    var all: [MCPServer.Tool] {
        [
            MCPServer.Tool(
                name: "list_listenings",
                title: "List listenings",
                description: """
                    List the user's saved listenings in Instant, newest first: title, when, how long, \
                    the languages, where it was heard, and its id for get_transcript. The one being \
                    heard now is included, marked live.
                    """,
                properties: [
                    "language": ["type": "string", "description": "Only this spoken language, as a code: ja, en, ko…"],
                    "query": ["type": "string", "description": "Only listenings whose title or captions contain this."],
                    "limit": ["type": "integer", "description": "At most this many. Default 20."],
                ],
                call: list),
            MCPServer.Tool(
                name: "get_transcript",
                title: "Read a listening",
                description: """
                    The captions of one listening: each line as said, in the spoken language, with \
                    its translation and the time into the listening. Long ones can be read a part at \
                    a time with from and to.
                    """,
                properties: [
                    "id": ["type": "string", "description": "A listening's id, from list_listenings or search_captions, or \"latest\"."],
                    "from": ["type": "number", "description": "Start at this many seconds in."],
                    "to": ["type": "number", "description": "Stop at this many seconds in."],
                ],
                required: ["id"],
                call: transcript),
            MCPServer.Tool(
                name: "search_captions",
                title: "Search captions",
                description: """
                    Search every listening's captions, the originals and their translations, for \
                    some text. Answers with each match, the listening it's in and when it was said.
                    """,
                properties: [
                    "query": ["type": "string", "description": "The text to look for, in either language."],
                    "language": ["type": "string", "description": "Only listenings in this spoken language, as a code."],
                    "limit": ["type": "integer", "description": "At most this many matches. Default 30."],
                ],
                required: ["query"],
                call: search),
            MCPServer.Tool(
                name: "get_live",
                title: "What's being heard",
                description: """
                    What Instant is hearing right now, if it's listening: the latest captions and the \
                    speech still being recognized. For questions like "what did they just say". Needs \
                    the Instant app to be open.
                    """,
                properties: [
                    "last": ["type": "integer", "description": "How many of the latest captions. Default 20; 0 for all of them."],
                ],
                call: live),
        ]
    }

    // MARK: - Tools

    private func list(_ arguments: [String: Any]) throws -> String {
        let (listenings, live) = current(language: arguments.string("language"))
        let limit = max(arguments.int("limit") ?? 20, 1)
        let matching = listenings
            .filter { listening in
                guard let query = arguments.string("query") else { return true }
                return listening.title.localizedCaseInsensitiveContains(query) || listening.captions.contains { $0.matches(query) }
            }
        guard !matching.isEmpty else { return "No listenings found." }
        var lines = ["\(matching.count) listening\(matching.count == 1 ? "" : "s")\(matching.count > limit ? ", the newest \(limit)" : ""):", ""]
        for listening in matching.prefix(limit) {
            let isLive = live?.status == .listening && live?.listeningID == listening.id
            lines.append("- \(listening.title)\(isLive ? " (live now)" : "")")
            lines.append("  \(Self.summary(listening, live: isLive)) · \(listening.captions.count) caption\(listening.captions.count == 1 ? "" : "s") · id: \(listening.id.uuidString)")
        }
        return lines.joined(separator: "\n")
    }

    private func transcript(_ arguments: [String: Any]) throws -> String {
        guard let id = arguments.string("id") else { throw MCPServer.ToolError("Give a listening's id, or \"latest\".") }
        let listening: SavedListening?
        if id.lowercased() == "latest" {
            listening = current(language: nil).listenings.first
        } else if let uuid = UUID(uuidString: id) {
            listening = current(language: nil).listenings.first { $0.id == uuid }
        } else {
            throw MCPServer.ToolError("\"\(id)\" isn't a listening id. list_listenings gives them.")
        }
        guard let listening else { throw MCPServer.ToolError("No listening with id \(id).") }
        let from = arguments.double("from") ?? 0
        let to = arguments.double("to") ?? .infinity
        let captions = listening.captions.filter { $0.start >= from && $0.start <= to }
        let isLive = current(language: nil).live.map { $0.status == .listening && $0.listeningID == listening.id } ?? false
        var lines = ["# \(listening.title)\(isLive ? " (live now)" : "")", Self.summary(listening, live: isLive), ""]
        if captions.isEmpty {
            lines.append(listening.captions.isEmpty ? "Nothing was captioned." : "No captions between \(Self.time(from)) and \(Self.time(to)).")
        }
        for caption in captions {
            lines.append(Self.line(caption))
        }
        return lines.joined(separator: "\n")
    }

    private func search(_ arguments: [String: Any]) throws -> String {
        guard let query = arguments.string("query") else { throw MCPServer.ToolError("Give some text to look for.") }
        let limit = max(arguments.int("limit") ?? 30, 1)
        var matches: [(SavedListening, SavedListening.Caption)] = []
        let (listenings, live) = current(language: arguments.string("language"))
        for listening in listenings {
            for caption in listening.captions where caption.matches(query) {
                matches.append((listening, caption))
            }
        }
        guard !matches.isEmpty else { return "No captions contain \"\(query)\"." }
        var lines = ["\(matches.count) caption\(matches.count == 1 ? " contains" : "s contain") \"\(query)\"\(matches.count > limit ? ", the newest \(limit)" : ""):"]
        var shown: SavedListening.ID?
        for (listening, caption) in matches.prefix(limit) {
            if listening.id != shown {
                let isLive = live?.status == .listening && live?.listeningID == listening.id
                lines += ["", "## \(listening.title)", "\(Self.summary(listening, live: isLive)) · id: \(listening.id.uuidString)"]
                shown = listening.id
            }
            lines.append(Self.line(caption))
        }
        return lines.joined(separator: "\n")
    }

    private func live(_ arguments: [String: Any]) throws -> String {
        guard let snapshot = try LiveChannel.live(socket: archive.liveSocket) else {
            return "Instant isn't open, so nothing is being heard. Saved listenings can still be read with list_listenings and get_transcript."
        }
        switch snapshot.status {
        case .idle:
            return "Instant is open but not listening right now. The latest saved listening can be read with get_transcript and id \"latest\"."
        case .preparing:
            return "Instant is getting ready to listen (\(snapshot.languages), \(snapshot.input)). Nothing has been heard yet."
        case .listening:
            let last = arguments.int("last") ?? 20
            let captions = last > 0 ? Array(snapshot.captions.suffix(last)) : snapshot.captions
            var heading = "Listening now: \(snapshot.languages), \(snapshot.input)"
            if let started = snapshot.startedAt {
                heading += ", for \(Self.time(Date.now.timeIntervalSince(started))) since \(started.formatted(date: .omitted, time: .shortened))"
            }
            var lines = ["# \(snapshot.title ?? "Live")", heading]
            if let id = snapshot.listeningID { lines.append("id: \(id.uuidString)") }
            lines.append("")
            if snapshot.captions.isEmpty {
                lines.append("No captions yet.")
            } else if captions.count < snapshot.captions.count {
                lines.append("The latest \(captions.count) of \(snapshot.captions.count) captions:")
            }
            lines += captions.map(Self.line)
            if !snapshot.pending.isEmpty {
                lines += ["", "Still being recognized (not yet translated): \(snapshot.pending)"]
            }
            return lines.joined(separator: "\n")
        }
    }

    // MARK: -

    /// Listenings with something in them, in one spoken language or all, newest first. The one
    /// being heard is as the app has it now: its file is written a moment behind.
    private func current(language: String?) -> (listenings: [SavedListening], live: LiveSnapshot?) {
        let live = try? LiveChannel.live(socket: archive.liveSocket)
        var listenings = archive.loadAll()
        if let live, live.status == .listening, let id = live.listeningID {
            if let index = listenings.firstIndex(where: { $0.id == id }) {
                listenings[index].captions = live.captions
            } else {
                listenings.insert(SavedListening(id: id, title: live.title ?? "Live", date: live.startedAt ?? .now, input: live.input,
                                                 languages: live.languages, source: nil, captions: live.captions), at: 0)
            }
        }
        let shown = listenings.filter { listening in
            !listening.captions.isEmpty && (language.map { listening.languageCode == $0.lowercased() } ?? true)
        }
        return (shown, live)
    }

    /// "2026-12-14 15:41 · 0:22 · 日本語 → 中文 · 麥克風 · recording kept"
    private static func summary(_ listening: SavedListening, live: Bool = false) -> String {
        let duration = listening.duration > 0 ? listening.duration : listening.captions.last?.end ?? 0
        return [dateFormatter.string(from: listening.date), time(duration), listening.languages, listening.input,
                live ? "still being heard" : listening.hasAudio ? "recording kept" : "captions only"].joined(separator: " · ")
    }

    /// "[02:09] 原文 / translation"
    private static func line(_ caption: SavedListening.Caption) -> String {
        let translation = caption.translation.isEmpty ? "" : "\n        → \(caption.translation)"
        return "[\(time(caption.start))] \(caption.source)\(translation)"
    }

    /// "2:09", "1:02:09".
    private static func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "the end" }
        let total = Int(max(seconds, 0))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    private static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }
}

private extension SavedListening.Caption {
    func matches(_ query: String) -> Bool {
        source.localizedCaseInsensitiveContains(query) || translation.localizedCaseInsensitiveContains(query)
    }
}
