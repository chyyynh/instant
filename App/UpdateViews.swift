#if os(macOS)
import SwiftUI

/// A new version, as the sidebar shows it: what it is, what's new, and whether it's downloaded.
/// Kept apart from Sparkle (App/Updater.swift), so these views take only values.
struct UpdateOffer: Equatable {
    enum Stage: Equatable {
        /// Found, not downloaded (automatic downloads are off): installing goes through Sparkle's window.
        case available
        /// Downloaded and ready: installed on relaunch, or anyway when Instant quits.
        case ready
    }

    var version: String
    var stage: Stage
    var notes: [ReleaseNote]
}

/// One line of release notes, from the appcast's little HTML (script/release.sh writes it).
enum ReleaseNote: Hashable {
    case heading(String)
    case bullet(String)
    case paragraph(String)

    static func parse(html: String) -> [ReleaseNote] {
        let pattern = #/<(h[1-6]|li|p)>(.*?)</\1>/#.dotMatchesNewlines()
        return html.matches(of: pattern).compactMap { match in
            let text = plain(String(match.output.2))
            guard !text.isEmpty else { return nil }
            switch match.output.1 {
            case "li": return .bullet(text)
            case "p": return .paragraph(text)
            default: return .heading(text)
            }
        }
    }

    /// Tags dropped, entities read, white space as one space.
    private static func plain(_ html: String) -> String {
        var text = html.replacing(#/<[^>]+>/#, with: "")
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacing(entity, with: character)
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// At the foot of the sidebar when there's a new version: a small pill that opens what's new.
struct UpdatePill: View {
    let offer: UpdateOffer
    let listening: Bool
    let install: () -> Void
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Label(offer.stage == .ready ? "重新開啟以更新" : "有新版本", systemImage: "arrow.down.circle.fill")
                .font(.callout.weight(.medium))
        }
        .buttonStyle(.glassProminent)
        .controlSize(.small)
        .help("Instant \(offer.version)")
        .popover(isPresented: $shown, arrowEdge: .top) {
            UpdatePopover(offer: offer, listening: listening) {
                shown = false
                install()
            }
        }
    }
}

/// What's new in the version, and the one button that installs it.
struct UpdatePopover: View {
    let offer: UpdateOffer
    let listening: Bool
    let install: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage())
                    .resizable()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Instant \(offer.version)")
                        .font(.headline)
                    Text(offer.stage == .ready ? "已經下載好了" : "有新版本可以下載")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)

            if !offer.notes.isEmpty {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(offer.notes.enumerated()), id: \.offset) { _, note in
                            NoteLine(note: note)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 300)
                .fixedSize(horizontal: false, vertical: true)
                Divider()
            }

            VStack(alignment: .leading, spacing: 10) {
                Button(action: install) {
                    Text(offer.stage == .ready ? "重新開啟並更新" : "下載並更新")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(listening && offer.stage == .ready)
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .frame(width: 340)
    }

    private var footnote: String {
        switch (offer.stage, listening) {
        case (.ready, true): "正在聆聽：聽完再更新，或結束 Instant 時自動安裝。"
        case (.ready, false): "不急的話，下次結束 Instant 時會自動安裝。"
        case (.available, _): "下載完成後會問你要不要安裝。"
        }
    }
}

private struct NoteLine: View {
    let note: ReleaseNote

    var body: some View {
        switch note {
        case .heading(let text):
            Text(text)
                .font(.subheadline.weight(.semibold))
                .padding(.top, 4)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
        case .paragraph(let text):
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
