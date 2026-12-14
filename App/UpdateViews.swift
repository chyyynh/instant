#if os(macOS)
import SwiftUI

/// A new version, as the sidebar shows it: which, and whether it's downloaded.
/// Kept apart from Sparkle (App/Updater.swift), so the pill takes only values.
struct UpdateOffer: Equatable {
    enum Stage: Equatable {
        /// Found, not downloaded (automatic downloads are off): installing goes through Sparkle's window.
        case available
        /// Downloaded and ready: installed on relaunch, or anyway when Instant quits.
        case ready
    }

    var version: String
    var stage: Stage
}

/// At the foot of the sidebar when there's a new version: one click relaunches into it, with no
/// window of release notes first (they're on GitHub and in the CHANGELOG). Not while listening,
/// which a relaunch would end.
struct UpdatePill: View {
    let offer: UpdateOffer
    let listening: Bool
    let install: () -> Void

    var body: some View {
        Button(action: install) {
            Label(offer.stage == .ready ? "重新開啟以更新" : "下載更新", systemImage: "arrow.down.circle.fill")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 2)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .disabled(listening && offer.stage == .ready)
        .help(help)
    }

    private var help: String {
        switch (offer.stage, listening) {
        case (.ready, true): String(localized: "Instant \(offer.version) 已經下載好。正在聆聽：聽完再更新，或結束 Instant 時自動安裝。")
        case (.ready, false): String(localized: "更新到 Instant \(offer.version)。不按的話，下次結束 Instant 時自動安裝。")
        case (.available, _): String(localized: "下載 Instant \(offer.version)")
        }
    }
}
#endif
