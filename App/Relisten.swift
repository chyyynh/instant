import AVFoundation
import InstantCore
import InstantRelisten
import SwiftUI

/// Hearing a listening's recording again once it's done, with a model more accurate than the
/// live one (`RelistenModel`): its captions take the live ones' place, translated again, with
/// when each word was said. On this device; the model is downloaded when it's first asked for.
///
/// It takes 570 MB of disk and a few hundred of memory while it runs. On an iPhone the work is
/// given a little time to finish if the app is left, and goes on when the app is back.
@MainActor
@Observable
final class Relisten {
    enum Model: Equatable {
        case missing
        /// This far (0…1).
        case downloading(Double)
        /// Compiling for this device, about a minute on a Mac.
        case preparing
        case installed
        case failed(String)
    }

    enum Phase: Equatable {
        /// Loading the model and recognizing: a minute at most to load, then about a second for
        /// each minute of the recording.
        case recognizing
        /// This far (0…1).
        case translating(Double)
    }

    private(set) var model: Model
    /// The listening being heard again, and how far that's got.
    private(set) var workingID: SavedListening.ID?
    private(set) var phase = Phase.recognizing
    /// The listening that couldn't be heard again, last time it was tried, and why.
    private(set) var failure: (id: SavedListening.ID, reason: String)?
    /// Whether every listening is heard again when it stops.
    var enabled: Bool {
        didSet { if !forced { UserDefaults.standard.set(enabled, forKey: Pref.relisten) } }
    }

    @ObservationIgnored private let folder: URL
    /// On for this run only, from the environment: nothing is saved.
    @ObservationIgnored private let forced: Bool
    /// One at a time: each waits for the one before.
    @ObservationIgnored private var last: Task<Void, Never>?

    init() {
        var folder = RelistenModel.standardFolder
        var forced = false
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["INSTANT_MODELS_DIR"] { folder = URL(fileURLWithPath: path, isDirectory: true) }
        forced = environment["INSTANT_RELISTEN"] == "1"
        #endif
        self.folder = folder
        self.forced = forced
        model = RelistenModel.isInstalled(in: folder) ? .installed : .missing
        enabled = forced || UserDefaults.standard.bool(forKey: Pref.relisten)
    }

    /// Whether `listening` can be heard again now: it has a recording in a language the model
    /// knows, and isn't being listened to.
    func canHear(_ listening: SavedListening) -> Bool {
        model == .installed && listening.hasAudio && workingID != listening.id
            && RelistenModel.supports(languageCode: listening.languageCode)
    }

    // MARK: - The model

    func install() {
        guard model == .missing || { if case .failed = model { true } else { false } }() else { return }
        model = .downloading(0)
        Task {
            do {
                try await RelistenModel.install(in: folder) { stage in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        switch (stage, model) {
                        case (.downloading(let fraction), .downloading(let shown)) where fraction > shown: model = .downloading(fraction)
                        case (.preparing, .downloading): model = .preparing
                        default: break
                        }
                    }
                }
                model = .installed
                // It was downloaded to be used.
                enabled = true
            } catch {
                Trace.shared.event("relisten.error", ["stage": "install", "error": "\(error)"])
                model = .failed(error.localizedDescription)
            }
        }
    }

    func remove() {
        guard workingID == nil, model == .installed || { if case .failed = model { true } else { false } }() else { return }
        RelistenModel.remove(from: folder)
        model = .missing
        enabled = false
    }

    // MARK: - Hearing again

    /// Hears `id`'s recording again and puts its captions in place of the live ones, translated
    /// into `target`. Waits its turn behind another being heard.
    func hear(_ id: SavedListening.ID, in library: Library, target: Locale.Language) {
        let previous = last
        last = Task {
            await previous?.value
            await run(id, in: library, target: target)
        }
    }

    private func run(_ id: SavedListening.ID, in library: Library, target: Locale.Language) async {
        guard let listening = library.listening(id), canHear(listening), id != library.liveID, let spoken = listening.source else { return }
        workingID = id
        phase = .recognizing
        if failure?.id == id { failure = nil }
        defer { workingID = nil }
        #if os(iOS)
        let awake = Awake()
        defer { awake.end() }
        #endif
        let started = ContinuousClock.now
        do {
            let recording = library.audioURL(listening)
            // A recording shorter than its captions isn't all of it (joining a continued one
            // failed): hearing it again would lose what the rest said.
            let length = try await AVURLAsset(url: recording).load(.duration).seconds
            guard (listening.captions.last?.end ?? 0) <= length + 5 else { throw Failure.partialRecording }
            let source = Locale(identifier: spoken)
            var untranslated = false
            #if DEBUG
            // The Simulator has no translation: INSTANT_RELISTEN_UNTRANSLATED=1 tries the rest there.
            untranslated = ProcessInfo.processInfo.environment["INSTANT_RELISTEN_UNTRANSLATED"] == "1"
            #endif
            if !untranslated {
                guard await AppleTranslator.status(from: source.language, to: target) == .installed else { throw Failure.noTranslation }
            }
            let lines = try await Relistener.lines(of: recording, source: source, modelFolder: folder)
            let recognized = ContinuousClock.now
            phase = .translating(0)
            let translator = AppleTranslator(source: source.language, target: target)
            var captions: [SavedListening.Caption] = []
            for (index, line) in lines.enumerated() {
                let translation = untranslated ? line.source : try await translator.translate(line.source, context: [])
                captions.append(SavedListening.Caption(start: line.start, end: line.end, source: line.source, translation: translation))
                phase = .translating(Double(index + 1) / Double(lines.count))
            }
            let words = await Task.detached { lines.map { $0.words ?? [] } }.value
            let replaced = library.replaceCaptions(of: id, with: captions, words: words, by: RelistenModel.name, ifStill: listening.captions)
            Trace.shared.event("relisten.done", [
                "seconds": (length * 10).rounded() / 10,
                "recognize_s": (Trace.seconds(recognized - started) * 10).rounded() / 10,
                "translate_s": (Trace.seconds(ContinuousClock.now - recognized) * 10).rounded() / 10,
                "captions": captions.count,
                "before": listening.captions.count,
                "replaced": replaced,
            ])
        } catch {
            Trace.shared.event("relisten.error", ["stage": "hear", "error": "\(error)"])
            failure = (id, (error as? Failure)?.reason ?? error.localizedDescription)
        }
    }

    #if os(iOS)
    /// While a recording is heard again: the screen doesn't lock by itself, and if the app is
    /// left for another or the phone locked, it gets about half a minute more, enough for a
    /// short listening. A longer one waits, suspended, for the app to come back.
    @MainActor private final class Awake {
        private var task = UIBackgroundTaskIdentifier.invalid

        init() {
            UIApplication.shared.isIdleTimerDisabled = true
            // The time ran out: said so, or the app is ended, not just suspended.
            task = UIApplication.shared.beginBackgroundTask(withName: "relisten") { [weak self] in self?.release() }
        }

        func end() {
            UIApplication.shared.isIdleTimerDisabled = false
            release()
        }

        private func release() {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
    }
    #endif

    private enum Failure: Error {
        case partialRecording, noTranslation

        var reason: String {
            switch self {
            case .partialRecording: String(localized: "錄音不完整")
            case .noTranslation: String(localized: "翻譯語言還沒下載")
            }
        }
    }

    /// "重新辨識中…", for a listening's header while it's heard again; nil when it isn't.
    func status(for id: SavedListening.ID) -> String? {
        if workingID == id {
            switch phase {
            case .recognizing: return String(localized: "重新辨識中…")
            case .translating(let fraction): return String(localized: "重新翻譯中 \(Int(fraction * 100))%")
            }
        }
        if let failure, failure.id == id { return String(localized: "無法重新辨識：\(failure.reason)") }
        return nil
    }
}

/// Settings › 一般: the switch, and the model it needs.
struct RelistenSettings: View {
    @Environment(Relisten.self) private var relisten
    @Environment(LiveSession.self) private var session

    private var size: String { ByteCountFormatter.string(fromByteCount: RelistenModel.bytes, countStyle: .file) }

    var body: some View {
        @Bindable var relisten = relisten
        Section {
            Toggle(isOn: $relisten.enabled) {
                Text("聽完再辨識一次")
                Text("停止聆聽後，用更準確的模型把整段錄音重新辨識，換掉即時字幕並重新翻譯，每個詞的時間也更準。全部在這台裝置上處理")
            }
            .disabled(relisten.model != .installed)
            switch relisten.model {
            case .missing:
                LabeledContent {
                    Button("下載") { relisten.install() }
                } label: {
                    Text("需要下載模型")
                    Text("\(RelistenModel.name)，\(size)")
                }
            case .downloading(let fraction):
                ProgressView(value: fraction) {
                    Text("正在下載模型…")
                }
            case .preparing:
                LabeledContent {
                    ProgressView().controlSize(.small)
                } label: {
                    Text("正在準備模型…")
                    Text("第一次要為這台裝置編譯，需要一兩分鐘")
                }
            case .installed:
                LabeledContent {
                    Button("移除") { relisten.remove() }
                        .disabled(relisten.workingID != nil)
                } label: {
                    Text("模型")
                    Text("\(RelistenModel.name)，\(size)")
                }
            case .failed(let reason):
                LabeledContent {
                    Button("再試一次") { relisten.install() }
                } label: {
                    Text("模型沒有下載完成")
                    Text(reason)
                }
            }
        } footer: {
            #if os(iOS)
            Text("需要開著「錄音」。支援日文、中文、韓文、英文等 14 種語言；雲端辨識的聆聽不會重新辨識。原本的即時字幕會留著，可以從聆聽的「⋯」選單還原。模型從 Hugging Face 下載一次，建議用 Wi-Fi。重新辨識時請讓 Instant 留在畫面上，長的錄音要一兩分鐘。")
            #else
            Text("需要開著「錄音」。支援日文、中文、韓文、英文等 14 種語言；雲端辨識的聆聽不會重新辨識。原本的即時字幕會留著，可以從聆聽的「⋯」選單還原。模型從 Hugging Face 下載一次。")
            #endif
        }
    }
}

/// A listening's menu: hear it again, or go back to the captions heard live.
struct RelistenMenuItems: View {
    @Environment(Relisten.self) private var relisten
    @Environment(Library.self) private var library
    @Environment(LiveSession.self) private var session
    let listening: SavedListening

    var body: some View {
        if listening.relistened != nil {
            Divider()
            Button("還原即時字幕", systemImage: "arrow.uturn.backward") { library.restoreLive(listening.id) }
                .disabled(relisten.workingID == listening.id)
        } else if relisten.canHear(listening) {
            Divider()
            Button("重新辨識", systemImage: "waveform.badge.magnifyingglass") {
                relisten.hear(listening.id, in: library, target: session.targetLanguage)
            }
        }
    }
}
