#if os(macOS)
import InstantCore
import Sparkle
import SwiftUI

/// New versions of the Mac app, through Sparkle: it reads the appcast on the website (SUFeedURL in
/// Info.plist) and installs an update only if it's signed with the key whose public half is
/// SUPublicEDKey. script/release.sh signs each disk image and writes the appcast. (The iPhone app
/// is updated by TestFlight and the App Store.)
///
/// As in Rex, an update found on the daily check never opens a window over what you're watching:
/// it downloads quietly, and a pill at the foot of the sidebar offers to relaunch into it (which
/// waits while you're listening). Not relaunched, it's installed when Instant quits. Only
/// 檢查更新… shows Sparkle's own window.
@MainActor
@Observable
final class Updater: NSObject {
    static let shared = Updater()

    /// nil in a Debug build: the copy being developed is never replaced by the one released.
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    /// Relaunches into the downloaded update, from Sparkle.
    @ObservationIgnored private var installNow: (() -> Void)?
    /// False while a check is under way.
    private(set) var canCheck = false
    /// The version waiting, for the sidebar's pill.
    private(set) var offer: UpdateOffer?

    var isAvailable: Bool { controller != nil }

    /// For trying an update end to end without publishing it: launched with
    /// INSTANT_UPDATE_FEED=http://127.0.0.1:<port>/appcast.xml (open --env …), Instant reads that
    /// appcast and checks it at once, as the daily check would. Only on this Mac; the update must
    /// still be signed with Instant's key.
    private static let testFeed: URL? = {
        guard let string = ProcessInfo.processInfo.environment["INSTANT_UPDATE_FEED"],
              let url = URL(string: string), ["127.0.0.1", "localhost"].contains(url.host()) else { return nil }
        return url
    }()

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

    /// Downloading a version found on the daily check without asking; remembered by Sparkle.
    var downloadsAutomatically: Bool {
        get {
            access(keyPath: \.downloadsAutomatically)
            return controller?.updater.automaticallyDownloadsUpdates ?? false
        }
        set {
            withMutation(keyPath: \.downloadsAutomatically) {
                controller?.updater.automaticallyDownloadsUpdates = newValue
            }
        }
    }

    private override init() {
        super.init()
        #if !DEBUG
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
            let canCheck = change.newValue ?? false
            Task { @MainActor in self?.canCheck = canCheck }
        }
        controller.startUpdater()
        if Self.testFeed != nil {
            controller.updater.checkForUpdatesInBackground()
        }
        #endif
    }

    /// 檢查更新…: Sparkle's window, which says whether there's anything new.
    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// The pill's button: relaunch into a downloaded update, or download one through Sparkle's window.
    func install() {
        if let installNow {
            installNow()
        } else {
            checkForUpdates()
        }
    }

    private func offer(_ item: SUAppcastItem, _ stage: UpdateOffer.Stage) {
        offer = UpdateOffer(
            version: item.displayVersionString,
            stage: stage,
            notes: ReleaseNote.parse(html: item.itemDescription ?? ""))
    }
}

extension Updater: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        Self.testFeed?.absoluteString
    }

    /// Downloaded on its own: offered in the sidebar, installed on relaunch or on quit.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        installNow = immediateInstallHandler
        offer(item, .ready)
        return true
    }
}

extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Found on the daily check with automatic downloads off: the pill, not a window.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate {
            offer(update, .available)
        }
    }

    /// Sparkle's window took over (from the pill or from 檢查更新…): it says the rest.
    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        if installNow == nil { offer = nil }
    }

    func standardUserDriverWillFinishUpdateSession() {
        if installNow == nil { offer = nil }
    }
}

/// 檢查更新…, under About Instant in the app menu; with an update downloaded, relaunching into it.
struct UpdateCommands: Commands {
    let updater: Updater
    let session: LiveSession

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if updater.isAvailable {
                if let offer = updater.offer, offer.stage == .ready {
                    Button("重新開啟以更新到 \(offer.version)") { updater.install() }
                        .disabled(session.status.isActive)
                } else {
                    Button("檢查更新…") { updater.checkForUpdates() }
                        .disabled(!updater.canCheck)
                }
            }
        }
    }
}
#endif
