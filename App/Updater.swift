#if os(macOS)
import Sparkle
import SwiftUI

/// New versions of the Mac app, through Sparkle: it reads the appcast on the website (SUFeedURL in
/// Info.plist) and installs an update only if it's signed with the key whose public half is
/// SUPublicEDKey. script/release.sh signs each disk image and writes the appcast. (The iPhone app
/// is updated by TestFlight and the App Store.)
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    /// nil in a Debug build: the copy being developed is never replaced by the one released.
    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    /// False while a check is under way.
    private(set) var canCheck = false

    var isAvailable: Bool { controller != nil }

    /// Checking once a day on its own, as Sparkle schedules it; remembered by Sparkle.
    var checksAutomatically: Bool {
        get {
            access(keyPath: \.checksAutomatically)
            return controller?.updater.automaticallyChecksForUpdates ?? false
        }
        set {
            withMutation(keyPath: \.checksAutomatically) {
                controller?.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    private init() {
        #if DEBUG
        controller = nil
        #else
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let canCheck = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheck = canCheck }
        }
        #endif
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

/// 檢查更新…, under About Instant in the app menu.
struct UpdateCommands: Commands {
    let updater: Updater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if updater.isAvailable {
                Button("檢查更新…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheck)
            }
        }
    }
}
#endif
